import Crypto
import Foundation
import NIOCore
import NIOPosix
import NIOSSL
import Testing
import X509
@testable import Vigie

/// A real TLS handshake with a server on this machine: no network, and a certificate whose
/// expiry the test chooses.
@Test("Reads when a server's certificate expires, even an expired, self-signed one", arguments: [
    Date(timeIntervalSince1970: 1_900_000_000), // in 2030
    Date(timeIntervalSince1970: 1_600_000_000), // in 2020, long expired
])
func certificateExpiry(_ expiry: Date) async throws {
    let server = try await tlsServer(presenting: certificate(expiring: expiry))
    let port = try #require(server.localAddress?.port)
    #expect(try await Certificates.expiry(host: "127.0.0.1", port: port) == expiry)
    try await server.close().get()
}

@Test("A port with no TLS server behind it is an error, not a date")
func certificateExpiryWithoutServer() async throws {
    // Bind a port, then free it: nothing listens there any more.
    let channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton).bind(host: "127.0.0.1", port: 0).get()
    let port = try #require(channel.localAddress?.port)
    try await channel.close().get()
    await #expect(throws: (any Error).self) { try await Certificates.expiry(host: "127.0.0.1", port: port) }
}

/// A self-signed certificate valid until `expiry`, and its key.
private func certificate(expiring expiry: Date) throws -> (NIOSSLCertificate, NIOSSLPrivateKey) {
    let key = P256.Signing.PrivateKey()
    let name = try DistinguishedName { CommonName("vigie.test") }
    let certificate = try Certificate(
        version: .v3, serialNumber: .init(), publicKey: .init(key.publicKey),
        notValidBefore: expiry.addingTimeInterval(-90 * 86400), notValidAfter: expiry,
        issuer: name, subject: name, extensions: Certificate.Extensions(), issuerPrivateKey: .init(key)
    )
    return try (
        NIOSSLCertificate(bytes: Array(certificate.serializeAsPEM().pemString.utf8), format: .pem),
        NIOSSLPrivateKey(bytes: Array(key.pemRepresentation.utf8), format: .pem)
    )
}

/// A TLS server on a free port of 127.0.0.1 that presents `identity`.
private func tlsServer(presenting identity: (NIOSSLCertificate, NIOSSLPrivateKey)) async throws -> any Channel {
    let tls = TLSConfiguration.makeServerConfiguration(certificateChain: [.certificate(identity.0)], privateKey: .privateKey(identity.1))
    let context = try NIOSSLContext(configuration: tls)
    return try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
        .childChannelInitializer { channel in
            channel.eventLoop.makeCompletedFuture {
                try channel.pipeline.syncOperations.addHandler(NIOSSLServerHandler(context: context))
            }
        }
        .bind(host: "127.0.0.1", port: 0)
        .get()
}
