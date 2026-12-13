import Foundation
import NIOCore
import NIOPosix
import NIOSSL
import NIOTLS

enum Certificates {
    static func expiry(host: String, port: Int = 443) async throws -> Date {
        var tls = TLSConfiguration.makeClientConfiguration()
        tls.certificateVerification = .none
        let context = try NIOSSLContext(configuration: tls)

        let serverName = (try? SocketAddress(ipAddress: host, port: port)) == nil ? host : nil
        let loop = MultiThreadedEventLoopGroup.singleton.next()
        let expiry = loop.makePromise(of: Date.self)

        do {
            let channel = try await ClientBootstrap(group: loop)
                .connectTimeout(.seconds(10))
                .channelInitializer { channel in
                    channel.eventLoop.makeCompletedFuture {
                        try channel.pipeline.syncOperations.addHandlers(
                            NIOSSLClientHandler(context: context, serverHostname: serverName),
                            ExpiryReader(expiry: expiry)
                        )
                    }
                }
                .connect(host: host, port: port)
                .get()

            let timeout = channel.eventLoop.scheduleTask(in: .seconds(10)) { channel.close(promise: nil) }
            defer {
                timeout.cancel()
                channel.close(promise: nil)
            }
            return try await expiry.futureResult.get()
        } catch {
            expiry.fail(error)
            throw error
        }
    }
}

private final class ExpiryReader: ChannelInboundHandler {
    typealias InboundIn = ByteBuffer
    private let expiry: EventLoopPromise<Date>

    init(expiry: EventLoopPromise<Date>) {
        self.expiry = expiry
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let event = event as? TLSUserEvent, case .handshakeCompleted = event,
           let tls = try? context.pipeline.syncOperations.handler(type: NIOSSLClientHandler.self),
           let certificate = tls.peerCertificate
        {
            expiry.succeed(Date(timeIntervalSince1970: TimeInterval(certificate.notValidAfter)))
        }
        context.fireUserInboundEventTriggered(event)
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        expiry.fail(error)
        context.close(promise: nil)
    }

    func channelInactive(context: ChannelHandlerContext) {
        expiry.fail(ChannelError.eof)
        context.fireChannelInactive()
    }
}
