import Foundation

/// The start of an HTTP/1.1 request, read strictly: whatever is unclear is refused, never guessed.
struct HTTPHead: Equatable {
    /// The status to answer with before closing the connection.
    struct Refusal: Error, Equatable { let status: Int }

    static let maximumSize = 16 * 1024
    private static let end = Data("\r\n\r\n".utf8)

    let method: String
    let path: String
    /// Names in lower case; every name at most once.
    let headers: [String: String]
    let bodySize: Int

    /// Takes the head off the front of the buffer; nil if it is not complete yet.
    static func take(from buffer: inout Data) throws(Refusal) -> HTTPHead? {
        guard let end = buffer.range(of: Self.end) else {
            if buffer.count > maximumSize { throw Refusal(status: 431) }
            return nil
        }
        guard end.lowerBound - buffer.startIndex <= maximumSize else { throw Refusal(status: 431) }
        let head = try HTTPHead(buffer[..<end.lowerBound])
        buffer = Data(buffer[end.upperBound...])
        return head
    }

    private init(_ data: Data) throws(Refusal) {
        // Only visible ASCII, spaces and line ends: no control characters, no other line breaks.
        guard data.allSatisfy({ (0x20...0x7E).contains($0) || $0 == 0x0D || $0 == 0x0A || $0 == 0x09 }) else {
            throw Refusal(status: 400)
        }
        let lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n")
        guard lines.allSatisfy({ !$0.contains(where: \.isNewline) }) else { throw Refusal(status: 400) }
        let request = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard request.count == 3, request[2] == "HTTP/1.1", !request[0].isEmpty, request[1].hasPrefix("/") else {
            throw Refusal(status: 400)
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { throw Refusal(status: 400) }
            let name = line[..<colon].lowercased()
            guard !name.isEmpty, !name.contains(where: \.isWhitespace) else { throw Refusal(status: 400) }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            // Repeated harmless headers are joined; one that decides something may come only once.
            if let earlier = headers[name] {
                guard !["host", "origin", "authorization", "content-length"].contains(name) else {
                    throw Refusal(status: 400)
                }
                headers[name] = "\(earlier), \(value)"
            } else {
                headers[name] = value
            }
        }
        guard headers["transfer-encoding"] == nil else { throw Refusal(status: 411) }
        let size = headers["content-length"] ?? "0"
        guard !size.isEmpty, size.count <= 12, size.allSatisfy({ $0.isASCII && $0.isNumber }), let bodySize = Int(size)
        else { throw Refusal(status: 400) }

        method = String(request[0])
        path = String(request[1])
        self.headers = headers
        self.bodySize = bodySize
    }
}
