import Crypto
import Foundation

/// AWS Signature Version 4 for S3 (also used by R2, B2, MinIO, Wasabi, …).
struct S3Signer: Sendable {
    let accessKeyID: String
    let secretKey: String
    let region: String
    static let unsignedPayload = "UNSIGNED-PAYLOAD"

    /// Adds `Authorization`, `x-amz-date` and `x-amz-content-sha256` to the request.
    func sign(_ request: inout URLRequest, payloadHash: String = unsignedPayload, date: Date = .now) {
        guard let url = request.url, let host = url.host() else { return }
        let stamp = Self.timestamp(date)
        let day = String(stamp.prefix(8))
        request.setValue(payloadHash, forHTTPHeaderField: "x-amz-content-sha256")
        request.setValue(stamp, forHTTPHeaderField: "x-amz-date")

        var headers = (request.allHTTPHeaderFields ?? [:]).reduce(into: [String: String]()) { result, entry in
            result[entry.key.lowercased()] = entry.value.trimmingCharacters(in: .whitespaces)
        }
        headers["host"] = url.port.map { "\(host):\($0)" } ?? host
        headers["authorization"] = nil
        let signedNames = headers.keys.filter { $0 == "host" || $0.hasPrefix("x-amz-") || $0 == "range" || $0 == "content-type" || $0 == "content-md5" }.sorted()
        let canonicalHeaders = signedNames.map { "\($0):\(headers[$0]!)\n" }.joined()
        let signedHeaders = signedNames.joined(separator: ";")

        let canonicalRequest = [
            request.httpMethod ?? "GET",
            Self.canonicalPath(url),
            Self.canonicalQuery(url),
            canonicalHeaders,
            signedHeaders,
            payloadHash,
        ].joined(separator: "\n")

        let scope = "\(day)/\(region)/s3/aws4_request"
        let stringToSign = ["AWS4-HMAC-SHA256", stamp, scope, Self.hex(SHA256.hash(data: Data(canonicalRequest.utf8)))].joined(separator: "\n")

        var key = SymmetricKey(data: Data("AWS4\(secretKey)".utf8))
        for part in [day, region, "s3", "aws4_request"] {
            key = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(part.utf8), using: key)))
        }
        let signature = Self.hex(HMAC<SHA256>.authenticationCode(for: Data(stringToSign.utf8), using: key))
        request.setValue(
            "AWS4-HMAC-SHA256 Credential=\(accessKeyID)/\(scope), SignedHeaders=\(signedHeaders), Signature=\(signature)",
            forHTTPHeaderField: "Authorization"
        )
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }

    /// RFC 3986 encoding, as SigV4 requires (`/` kept in paths).
    static func encode(_ string: String, keepSlash: Bool) -> String {
        var allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        if keepSlash { allowed.insert("/") }
        return string.addingPercentEncoding(withAllowedCharacters: allowed) ?? string
    }

    static func canonicalPath(_ url: URL) -> String {
        let path = url.path(percentEncoded: false)
        return path.isEmpty ? "/" : encode(path, keepSlash: true)
    }


    static func canonicalQuery(_ url: URL) -> String {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let pairs: [(name: String, value: String)] = items.map { item in
            (encode(item.name, keepSlash: false), encode(item.value ?? "", keepSlash: false))
        }
        let sorted = pairs.sorted { lhs, rhs in lhs.name == rhs.name ? lhs.value < rhs.value : lhs.name < rhs.name }
        return sorted.map { "\($0.name)=\($0.value)" }.joined(separator: "&")
    }

    static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
