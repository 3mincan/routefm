import Foundation

/// WebDAV (Nextcloud, ownCloud, Synology, …). Paths are relative to the configured folder URL.
public struct WebDAVFileSource: RemoteFileSource {
    let base: URL
    let authorization: String?
    let session: URLSession

    public var rootPath: String { "" }

    public init(connection: RemoteConnection, secret: RemoteSecret, session: URLSession = .shared) throws {
        guard var base = URL(string: connection.url.trimmingCharacters(in: .whitespaces)), base.scheme?.hasPrefix("http") == true else {
            throw RemoteError.invalidSettings("Enter the WebDAV folder URL (https://…).")
        }
        if !base.path().hasSuffix("/") { base.append(path: "", directoryHint: .isDirectory) }
        self.base = base
        self.session = session
        if !connection.username.isEmpty {
            let credentials = Data("\(connection.username):\(secret.password ?? "")".utf8).base64EncodedString()
            authorization = "Basic \(credentials)"
        } else {
            authorization = nil
        }
    }

    func url(for path: String, isDirectory: Bool = false) -> URL {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else { return base }
        return base.appending(path: trimmed, directoryHint: isDirectory ? .isDirectory : .notDirectory)
    }

    private func request(_ method: String, _ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 120
        if let authorization { request.setValue(authorization, forHTTPHeaderField: "Authorization") }
        return request
    }

    public func list(_ path: String) async throws -> [RemoteItem] {
        var request = request("PROPFIND", url(for: path, isDirectory: true))
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontentlength/><d:getlastmodified/></d:prop></d:propfind>
        """.utf8)
        let (data, response) = try await session.data(for: request)
        try Self.check(response, data)
        return WebDAVResponseParser.items(from: data, folder: url(for: path, isDirectory: true), base: base)
    }

    public func download(_ path: String, to local: URL) async throws {
        let (temporary, response) = try await session.download(for: request("GET", url(for: path)))
        try Self.check(response, nil)
        try? FileManager.default.removeItem(at: local)
        try FileManager.default.moveItem(at: temporary, to: local)
    }

    public func upload(_ local: URL, to path: String) async throws {
        let (data, response) = try await session.upload(for: request("PUT", url(for: path)), fromFile: local)
        try Self.check(response, data)
    }

    public func createDirectory(_ path: String) async throws {
        let (data, response) = try await session.data(for: request("MKCOL", url(for: path, isDirectory: true)))
        try Self.check(response, data)
    }

    public func delete(_ item: RemoteItem) async throws {
        let (data, response) = try await session.data(for: request("DELETE", url(for: item.path, isDirectory: item.isDirectory)))
        try Self.check(response, data)
    }

    public func rename(_ item: RemoteItem, to newPath: String) async throws {
        var request = request("MOVE", url(for: item.path, isDirectory: item.isDirectory))
        request.setValue(url(for: newPath, isDirectory: item.isDirectory).absoluteString, forHTTPHeaderField: "Destination")
        request.setValue("F", forHTTPHeaderField: "Overwrite")
        let (data, response) = try await session.data(for: request)
        try Self.check(response, data)
    }

    public func disconnect() async {}

    static func check(_ response: URLResponse, _ data: Data?) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200 ..< 300: return
        case 401, 403: throw RemoteError.unauthorized
        case 404: throw RemoteError.notFound
        default: throw RemoteError.server(status: status, message: data.flatMap { String(data: $0.prefix(300), encoding: .utf8) } ?? "")
        }
    }
}

/// Reads a PROPFIND `multistatus` reply (namespace prefixes vary between servers, so local names are used).
enum WebDAVResponseParser {
    static func items(from data: Data, folder: URL, base: URL) -> [RemoteItem] {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        parser.parse()
        let folderPath = normalized(folder.path(percentEncoded: false))
        let basePath = normalized(base.path(percentEncoded: false))
        return delegate.responses.compactMap { response in
            guard let href = response.href,
                  let path = (URL(string: href, relativeTo: base)?.path(percentEncoded: false)).map(normalized),
                  path != folderPath, path.hasPrefix(basePath) else { return nil }
            let relative = String(path.dropFirst(basePath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return RemoteItem(
                name: RemotePath.name(of: relative),
                path: relative,
                isDirectory: response.isCollection,
                size: response.isCollection ? nil : response.length,
                modified: response.modified
            )
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func normalized(_ path: String) -> String {
        var path = path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    struct Response {
        var href: String?
        var isCollection = false
        var length: Int64?
        var modified: Date?
    }

    final class Delegate: NSObject, XMLParserDelegate {
        var responses: [Response] = []
        private var current: Response?
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            text = ""
            switch name {
            case "response": current = Response()
            case "collection": current?.isCollection = true
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            text += string
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch name {
            case "href": current?.href = value
            case "getcontentlength": current?.length = Int64(value)
            case "getlastmodified": current?.modified = Self.httpDate.date(from: value)
            case "response":
                if let current { responses.append(current) }
                current = nil
            default: break
            }
            text = ""
        }

        static let httpDate: DateFormatter = {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "GMT")
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            return formatter
        }()
    }
}
