import Foundation

/// Version of the wire protocol; peers with a different major version refuse each other.
public let linkProtocolVersion = 2

/// Optional requests a phone understands, listed in its `hello`. A request an older phone does not
/// know would close the connection, so the Mac sends one only when the phone lists it.
public enum LinkFeature: String, Codable, Sendable {
    /// `libraryRevision`: a number that changes when photos are added to or removed from the library.
    case libraryRevision
    /// `uploadStart` … `uploadEnd`: the phone saves a photo or video from the Mac to its library.
    case saveToPhotos
}

/// Bonjour service type the iOS app advertises (also listed under `NSBonjourServices`).
public let linkServiceType = "_routefm._tcp"

/// A photo or video offered by the phone.
public struct LinkMediaItem: Codable, Sendable, Hashable {
    public let id: String
    public let name: String
    public let typeIdentifier: String?
    /// Original file size when the phone knows it without exporting.
    public let size: Int64?
    public let creationDate: Date?
    public let duration: TimeInterval?
    public let pixelWidth: Int
    public let pixelHeight: Int

    public init(
        id: String,
        name: String,
        typeIdentifier: String?,
        size: Int64? = nil,
        creationDate: Date?,
        duration: TimeInterval? = nil,
        pixelWidth: Int = 0,
        pixelHeight: Int = 0
    ) {
        self.id = id
        self.name = name
        self.typeIdentifier = typeIdentifier
        self.size = size
        self.creationDate = creationDate
        self.duration = duration
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

/// Mac → phone.
public enum LinkRequest: Codable, Sendable, Equatable {
    case hello(clientName: String, version: Int)
    case listMedia
    case thumbnail(id: String, maxPixelSize: Int)
    case download(id: String)
    /// The Mac is about to copy `itemCount` files (to the phone when `toPhone`); the phone keeps running
    /// in the background until `endTransfer`.
    case beginTransfer(itemCount: Int, toPhone: Bool? = nil)
    case endTransfer
    /// Needs `LinkFeature.libraryRevision`.
    case libraryRevision
    /// Needs `LinkFeature.saveToPhotos`: `uploadStart`, any number of `uploadChunk` (bytes in the frame
    /// body), then `uploadEnd`; the phone answers `ok` once the file is in its library.
    case uploadStart(name: String, size: Int64)
    case uploadChunk
    case uploadEnd
}

/// Phone → Mac. Every request gets one response, except `uploadStart` and `uploadChunk`. File downloads are `fileStart`, any number of `fileChunk` (bytes in the frame body), then `fileEnd`.
public enum LinkResponse: Codable, Sendable, Equatable {
    /// `features` is missing from phones that predate it.
    case hello(deviceName: String, version: Int, features: [String]? = nil)
    case media([LinkMediaItem])
    /// JPEG in the frame body.
    case thumbnail
    case fileStart(name: String, size: Int64)
    case fileChunk
    case fileEnd
    case ok
    case libraryRevision(Int)
    case failure(String)
}

public enum LinkError: LocalizedError, Equatable {
    case closed
    case malformedFrame
    case incompatibleVersion(Int)
    case unexpectedResponse
    case remote(String)

    public var errorDescription: String? {
        switch self {
        case .closed: String(localized: "The connection to the phone was closed.")
        case .malformedFrame: String(localized: "The phone sent data RouteFM could not read.")
        case .incompatibleVersion: String(localized: "Update RouteFM on both devices to connect wirelessly.")
        case .unexpectedResponse: String(localized: "The phone sent an unexpected reply.")
        case .remote(let message): message
        }
    }
}

/// Length-prefixed frames: `[UInt32 header length][UInt32 body length][JSON header][body]`, big-endian.
public enum LinkFrame {
    public static let maxHeaderLength = 64 << 20
    public static let maxBodyLength = 8 << 20

    public static func encode(header: Data, body: Data = Data()) -> Data {
        var data = Data(capacity: 8 + header.count + body.count)
        withUnsafeBytes(of: UInt32(header.count).bigEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(body.count).bigEndian) { data.append(contentsOf: $0) }
        data.append(header)
        data.append(body)
        return data
    }

    public static func encode(_ message: some Encodable, body: Data = Data()) throws -> Data {
        encode(header: try JSONEncoder.link.encode(message), body: body)
    }
}

/// Splits a byte stream into frames; feed it whatever the connection delivers.
public struct LinkFrameParser: Sendable {
    private var buffer = Data()

    public init() {}

    public mutating func append(_ data: Data) {
        buffer.append(data)
    }

    /// The next complete frame, or `nil` until more bytes arrive.
    public mutating func next() throws -> (header: Data, body: Data)? {
        guard buffer.count >= 8 else { return nil }
        let start = buffer.startIndex
        let headerLength = Int(buffer.readUInt32(at: start))
        let bodyLength = Int(buffer.readUInt32(at: start + 4))
        guard headerLength <= LinkFrame.maxHeaderLength, bodyLength <= LinkFrame.maxBodyLength else {
            throw LinkError.malformedFrame
        }
        let total = 8 + headerLength + bodyLength
        guard buffer.count >= total else { return nil }
        let header = buffer.subdata(in: start + 8 ..< start + 8 + headerLength)
        let body = buffer.subdata(in: start + 8 + headerLength ..< start + total)
        buffer = buffer.count == total ? Data() : buffer.subdata(in: start + total ..< buffer.endIndex)
        return (header, body)
    }
}

extension Data {
    fileprivate func readUInt32(at index: Index) -> UInt32 {
        self[index ..< index + 4].reduce(0) { $0 << 8 | UInt32($1) }
    }
}

extension JSONEncoder {
    static let link: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }()
}

extension JSONDecoder {
    static let link: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }()
}
