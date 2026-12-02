import NIOCore
import NIOEmbedded
import NIOHTTP1
import NIOHTTPCompression

/// Unpacks a gzip body with SwiftNIO's own decompressor, the one Vapor's client runs when an app turns it on.
enum Gzip {
    /// The most an answer may unpack to: the API's largest is a few MB.
    static let limit = 256 * 1024 * 1024

    /// The body unpacked when it is gzip (its first two bytes 1f 8b), else the body as it came: an app whose client
    /// already unpacks gets JSON here, whatever its Content-Encoding still says.
    static func unpack(_ body: ByteBuffer) throws -> ByteBuffer {
        guard body.readableBytesView.starts(with: [0x1F, 0x8B]) else {
            return body
        }
        let channel = EmbeddedChannel(handler: NIOHTTPResponseDecompressor(limit: .size(Self.limit)))
        defer { _ = try? channel.finish() }
        do {
            let head = HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Content-Encoding": "gzip"])
            try channel.writeInbound(HTTPClientResponsePart.head(head))
            try channel.writeInbound(HTTPClientResponsePart.body(body))
            try channel.writeInbound(HTTPClientResponsePart.end(nil))
            var unpacked = channel.allocator.buffer(capacity: body.readableBytes * 8)
            while let part = try channel.readInbound(as: HTTPClientResponsePart.self) {
                if case .body(var piece) = part {
                    unpacked.writeBuffer(&piece)
                }
            }
            return unpacked
        } catch {
            throw DatacircleError.badGateway("datacircle: the API's gzip answer did not unpack: \(error)", apiStatus: nil)
        }
    }
}
