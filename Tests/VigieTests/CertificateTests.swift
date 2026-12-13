import Crypto
import Foundation
import NIOCore
import NIOPosix
import NIOSSL
import Roost
import RoostTest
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
private func tlsServer(presenting identity: (NIOSSLCertificate, NIOSSLPrivateKey)) async throws -> any NIOCore.Channel {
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

@Suite("Certificate rules")
struct CertificateRuleTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let day: TimeInterval = 86400

    private func monitor(_ url: String, kind: String = "http") -> Monitor {
        var monitor = Monitor()
        monitor.url = url
        monitor.kind = kind
        return monitor
    }

    @Test("Only an https check has a certificate to read, on its URL's port or 443")
    func tlsEndpoint() {
        #expect(monitor("https://example.com/health").tlsEndpoint?.host == "example.com")
        #expect(monitor("https://example.com/health").tlsEndpoint?.port == 443)
        #expect(monitor("https://example.com:8443").tlsEndpoint?.port == 8443)
        #expect(monitor("http://example.com").tlsEndpoint == nil)
        #expect(monitor("", kind: "heartbeat").tlsEndpoint == nil)
    }

    @Test("A certificate gets one warning in its last 14 days, and a renewed one gets its own")
    func warning() {
        #expect(!CertificatesContext.warns(expiry: now.addingTimeInterval(15 * day), lastWarning: nil, at: now))
        let expiry = now.addingTimeInterval(14 * day)
        #expect(CertificatesContext.warns(expiry: expiry, lastWarning: nil, at: now))
        #expect(!CertificatesContext.warns(expiry: expiry, lastWarning: now, at: now.addingTimeInterval(day)))
        // Renewed for 90 days: once inside the new certificate's last 14 days, a new warning.
        let renewed = now.addingTimeInterval(90 * day)
        #expect(!CertificatesContext.warns(expiry: renewed, lastWarning: now, at: now.addingTimeInterval(2 * day)))
        #expect(CertificatesContext.warns(expiry: renewed, lastWarning: now, at: renewed.addingTimeInterval(-13 * day)))
    }

    @Test("Says when a certificate expires or expired, in days")
    func expiryPhrase() {
        #expect(CertificatesContext.expiryPhrase(now.addingTimeInterval(12.5 * day), at: now) == "expires in 12 days")
        #expect(CertificatesContext.expiryPhrase(now.addingTimeInterval(1.2 * day), at: now) == "expires in 1 day")
        #expect(CertificatesContext.expiryPhrase(now.addingTimeInterval(3600), at: now) == "expires today")
        #expect(CertificatesContext.expiryPhrase(now.addingTimeInterval(-3600), at: now) == "expired today")
        #expect(CertificatesContext.expiryPhrase(now.addingTimeInterval(-3.5 * day), at: now) == "expired 3 days ago")
    }
}

/// Whole seconds: the database keeps microseconds, a Date keeps more.
private func wholeSecondsNow() -> Date {
    Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded())
}

private func createMonitor(_ fields: [String: String], for owner: User, in repo: any Repo) async throws -> Monitor {
    try await MonitorsContext(repo: repo, organizationId: organization(of: owner, in: repo)).create(FormValues(fields).decode(Monitor.editable))
}

@Test("Each https monitor's certificate is read once a day; http checks and heartbeats have none")
func certificatesDue() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let owner = try await makeUser("due@vigie.test", in: repo)
        let shop = try await createMonitor(["name": "Shop", "kind": "http", "url": "https://shop.example"], for: owner, in: repo)
        _ = try await createMonitor(["name": "Blog", "kind": "http", "url": "http://blog.example"], for: owner, in: repo)
        _ = try await createMonitor(["name": "Backups", "kind": "heartbeat", "url": "", "periodMinutes": "60"], for: owner, in: repo)
        let certificates = CertificatesContext(repo: repo, mailer: TestDelivery())
        let now = wholeSecondsNow()

        #expect(try await certificates.due(at: now).map(\.id) == [shop.id])
        try await certificates.record(now.addingTimeInterval(60 * 86400), for: shop, at: now)
        #expect(try await MonitorsContext(repo: repo, organizationId: organization(of: owner, in: repo)).certificate(of: shop)?.expiresAt == now.addingTimeInterval(60 * 86400))
        #expect(try await certificates.due(at: now.addingTimeInterval(23 * 3600)).isEmpty)
        #expect(try await certificates.due(at: now.addingTimeInterval(86400)).map(\.id) == [shop.id])
    }
}

@Test("A certificate in its last 14 days warns its owner once; a renewal or a failed read stays quiet")
func certificateWarnings() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let mailer = TestDelivery()
        let owner = try await makeUser("tls@vigie.test", in: repo)
        let shop = try await createMonitor(["name": "Shop", "kind": "http", "url": "https://shop.example"], for: owner, in: repo)
        let certificates = CertificatesContext(repo: repo, mailer: mailer)
        let stored = { try #require(try await repo.query(MonitorCertificate.self).where { $0.monitorId == shop.id }.first()) }
        let now = wholeSecondsNow()
        let expiry = now.addingTimeInterval(10 * 86400)

        try await certificates.record(expiry, for: shop, at: now)
        #expect(try await stored().expiresAt == expiry)
        #expect(try await stored().checkedAt == now)
        #expect(await mailer.sentEmails.map(\.subject) == ["Shop's certificate expires in 10 days"])
        #expect(await mailer.sentEmails.first?.body.hasPrefix("The TLS certificate of https://shop.example expires in 10 days") == true)

        // The next day's read finds the same certificate: no second mail.
        try await certificates.record(expiry, for: shop, at: now.addingTimeInterval(86400))
        // Renewed for 90 days, then a read that fails: the renewed expiry stays, without a mail.
        let renewed = now.addingTimeInterval(90 * 86400)
        try await certificates.record(renewed, for: shop, at: now.addingTimeInterval(2 * 86400))
        try await certificates.record(nil, for: shop, at: now.addingTimeInterval(3 * 86400))
        #expect(try await stored().expiresAt == renewed)
        #expect(try await stored().checkedAt == now.addingTimeInterval(3 * 86400))
        #expect(try await repo.query(MonitorCertificate.self).all().count == 1)
        #expect(await mailer.sentEmails.count == 1)
    }
}

@Test("An https monitor's page says when its certificate expires, highlighted in its last 14 days")
func certificateOnThePage() {
    var monitor = Monitor()
    monitor.name = "Shop"
    monitor.kind = "http"
    monitor.url = "https://shop.example"
    monitor.createdAt = .now
    func page(_ certificate: MonitorCertificate?) -> String {
        MonitorShowView(monitor: monitor, incidents: [], checks: [], since: .now, certificate: certificate).render().html
    }
    func read(expiringIn days: Double?) -> MonitorCertificate {
        var certificate = MonitorCertificate()
        certificate.checkedAt = .now
        certificate.expiresAt = days.map { Date.now.addingTimeInterval($0 * 86400) }
        return certificate
    }

    #expect(page(nil).contains("Not read yet"))
    // ESW escapes the apostrophe.
    #expect(page(read(expiringIn: nil)).contains("Couldn&#39;t read it"))
    let later = page(read(expiringIn: 58.5))
    #expect(later.contains("Expires in 58 days"))
    #expect(later.contains(Date.now.addingTimeInterval(58.5 * 86400).formatted(date: .abbreviated, time: .omitted)))
    #expect(!later.contains(#"class="soon""#))
    let soon = page(read(expiringIn: 10.5))
    #expect(soon.contains("Expires in 10 days"))
    #expect(soon.contains(#"class="soon""#))
    #expect(page(read(expiringIn: -2.5)).contains("Expired 2 days ago"))

    monitor.url = "http://blog.example"
    #expect(!page(nil).contains("Certificate"))
}
