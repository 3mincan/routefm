import Foundation

/// S3-compatible storage. Folders are key prefixes ending in "/"; paths are keys (no leading "/").
public struct S3FileSource: RemoteFileSource {
    let endpoint: URL
    let bucket: String
    let signer: S3Signer
    let session: URLSession

    public var rootPath: String { "" }

    public init(connection: RemoteConnection, secret: RemoteSecret, session: URLSession = .shared) throws {
        guard let endpoint = URL(string: connection.endpoint.trimmingCharacters(in: .whitespaces)), endpoint.scheme?.hasPrefix("http") == true else {
            throw RemoteError.invalidSettings("Enter the S3 endpoint (https://…).")
        }
        guard !connection.bucket.isEmpty, !connection.accessKeyID.isEmpty, let secretKey = secret.s3SecretKey, !secretKey.isEmpty else {
            throw RemoteError.invalidSettings("Enter the bucket, access key ID and secret access key.")
        }
        self.endpoint = endpoint
        bucket = connection.bucket
        signer = S3Signer(accessKeyID: connection.accessKeyID, secretKey: secretKey, region: connection.region.isEmpty ? "us-east-1" : connection.region)
        self.session = session
    }

    /// Path-style URLs (`endpoint/bucket/key`) work with every S3-compatible service.
    /// Encoded exactly as SigV4 canonicalizes it, so the signature matches what the server sees.
    func url(key: String, query: [URLQueryItem] = []) -> URL {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        let basePath = components.percentEncodedPath.hasSuffix("/") ? String(components.percentEncodedPath.dropLast()) : components.percentEncodedPath
        components.percentEncodedPath = basePath + "/" + S3Signer.encode(bucket, keepSlash: false) + (key.isEmpty ? "" : "/" + S3Signer.encode(key, keepSlash: true))
        if !query.isEmpty {
            components.percentEncodedQuery = query
                .map { "\(S3Signer.encode($0.name, keepSlash: false))=\(S3Signer.encode($0.value ?? "", keepSlash: false))" }
                .joined(separator: "&")
        }
        return components.url!
    }

    private func signed(_ method: String, _ url: URL, headers: [String: String] = [:]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 300
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        signer.sign(&request)
        return request
    }

    public func list(_ path: String) async throws -> [RemoteItem] {
        try await listPage(prefix: path, delimiter: "/")
    }

    private func listPage(prefix: String, delimiter: String?) async throws -> [RemoteItem] {
        var items: [RemoteItem] = []
        var token: String?
        repeat {
            var query = [URLQueryItem(name: "list-type", value: "2"), URLQueryItem(name: "prefix", value: prefix)]
            if let delimiter { query.append(URLQueryItem(name: "delimiter", value: delimiter)) }
            if let token { query.append(URLQueryItem(name: "continuation-token", value: token)) }
            let (data, response) = try await session.data(for: signed("GET", url(key: "", query: query)))
            try WebDAVFileSource.check(response, data)
            let page = S3ListParser.parse(data, prefix: prefix)
            items += page.items
            token = page.nextToken
        } while token != nil
        return items
    }

    public func download(_ path: String, to local: URL) async throws {
        let (temporary, response) = try await session.download(for: signed("GET", url(key: path)))
        try WebDAVFileSource.check(response, nil)
        try? FileManager.default.removeItem(at: local)
        try FileManager.default.moveItem(at: temporary, to: local)
    }

    public func upload(_ local: URL, to path: String) async throws {
        let (data, response) = try await session.upload(for: signed("PUT", url(key: path)), fromFile: local)
        try WebDAVFileSource.check(response, data)
    }

    public func createDirectory(_ path: String) async throws {
        let key = path.hasSuffix("/") ? path : path + "/"
        let (data, response) = try await session.upload(for: signed("PUT", url(key: key)), from: Data())
        try WebDAVFileSource.check(response, data)
    }

    public func delete(_ item: RemoteItem) async throws {
        let keys = item.isDirectory ? try await listPage(prefix: item.path, delimiter: nil).map(\.path) + [item.path] : [item.path]
        for key in keys {
            let (data, response) = try await session.data(for: signed("DELETE", url(key: key)))
            try WebDAVFileSource.check(response, data)
        }
    }

    /// S3 has no rename: copy each object to the new key, then delete the old one.
    public func rename(_ item: RemoteItem, to newPath: String) async throws {
        let objects = item.isDirectory ? try await listPage(prefix: item.path, delimiter: nil).map(\.path) + [item.path] : [item.path]
        for key in objects {
            let target = newPath + key.dropFirst(item.path.count)
            let source = "/\(bucket)/\(S3Signer.encode(key, keepSlash: true))"
            let (data, response) = try await session.data(for: signed("PUT", url(key: target), headers: ["x-amz-copy-source": source]))
            try WebDAVFileSource.check(response, data)
        }
        try await delete(item)
    }

    public func disconnect() async {}
}

/// Reads a `ListObjectsV2` reply: `CommonPrefixes` are folders, `Contents` are files.
enum S3ListParser {
    static func parse(_ data: Data, prefix: String) -> (items: [RemoteItem], nextToken: String?) {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        var items = delegate.prefixes.map { folder in
            RemoteItem(name: RemotePath.name(of: folder), path: folder, isDirectory: true)
        }
        items += delegate.objects.filter { $0.key != prefix }.map { object in
            RemoteItem(name: RemotePath.name(of: object.key), path: object.key, isDirectory: false, size: object.size, modified: object.modified)
        }
        return (items, delegate.isTruncated ? delegate.nextToken : nil)
    }

    final class Delegate: NSObject, XMLParserDelegate {
        struct Object { var key = ""; var size: Int64?; var modified: Date? }
        var prefixes: [String] = []
        var objects: [Object] = []
        var isTruncated = false
        var nextToken: String?
        private var current: Object?
        private var inPrefixes = false
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            text = ""
            if name == "Contents" { current = Object() }
            if name == "CommonPrefixes" { inPrefixes = true }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "Key": current?.key = text
            case "Size": current?.size = Int64(text)
            case "LastModified": current?.modified = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text)
            case "Contents": if let current { objects.append(current) }; current = nil
            case "Prefix" where inPrefixes: prefixes.append(text)
            case "CommonPrefixes": inPrefixes = false
            case "IsTruncated": isTruncated = text == "true"
            case "NextContinuationToken": nextToken = text
            default: break
            }
            text = ""
        }
    }
}
