import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Groups visually similar photos on-device (Vision feature prints); images never leave the Mac.
public struct SimilarImageFinder: Sendable {
    public struct Group: Hashable, Sendable {
        /// Members, best first; `files[0]` is the suggested keeper.
        public let files: [URL]
        public var keep: URL { files[0] }
        public var extras: ArraySlice<URL> { files.dropFirst() }
    }

    /// Candidate metadata used to choose which copy to keep.
    struct Candidate: Sendable {
        let url: URL
        let pixelCount: Int
        let fileSize: Int64
        let date: Date?
    }

    /// Feature-print distance under which two images count as similar
    /// (near-identical shots and bursts; unrelated photos are well above).
    public var threshold: Float

    public init(threshold: Float = 0.4) {
        self.threshold = threshold
    }

    public func groups(
        in files: [URL],
        progress: @escaping @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) async throws -> [Group] {
        let images = files.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
        var vectors: [Int: [Float]] = [:]
        var done = 0
        try await withThrowingTaskGroup(of: (Int, [Float]?).self) { group in
            var next = 0
            func addNext() {
                guard next < images.count else { return }
                let index = next
                let url = images[index]
                group.addTask { (index, try? Self.featurePrint(of: url)) }
                next += 1
            }
            for _ in 0 ..< min(4, images.count) { addNext() }
            while let (index, vector) = try await group.next() {
                try Task.checkCancellation()
                vectors[index] = vector
                done += 1
                progress(done, images.count)
                addNext()
            }
        }
        // Images Vision could not read are simply left out.
        let indexed: [(image: Int, vector: [Float])] = vectors.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        let clusters = Self.cluster(indexed.map(\.vector), threshold: threshold)
        return clusters.map { members in
            let candidates = members.map { Self.candidate(for: images[indexed[$0].image]) }
            return Group(files: Self.rankedBestFirst(candidates).map(\.url))
        }
        .sorted { $0.keep.path.localizedStandardCompare($1.keep.path) == .orderedAscending }
    }

    /// Groups images given as encoded data (e.g. phone thumbnails); `rank` orders a group best first.
    public func groups(
        inImageData images: [(id: String, data: Data)],
        rank: @Sendable ([String]) -> [String] = { $0 }
    ) async -> [[String]] {
        let vectors = await Task.detached(priority: .userInitiated) {
            images.compactMap { image -> (String, [Float])? in
                let request = VNGenerateImageFeaturePrintRequest()
                guard (try? VNImageRequestHandler(data: image.data).perform([request])) != nil,
                      let vector = Self.vector(from: request.results?.first) else { return nil }
                return (image.id, vector)
            }
        }.value
        return Self.cluster(vectors.map(\.1), threshold: threshold).map { members in rank(members.map { vectors[$0].0 }) }
    }

    // MARK: Pure helpers (tested)

    /// Single-linkage clusters of indices whose vectors are within `threshold`; singletons are dropped.
    static func cluster(_ vectors: [[Float]], threshold: Float) -> [[Int]] {
        var parent = Array(vectors.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i {
                parent[i] = parent[parent[i]]
                i = parent[i]
            }
            return i
        }
        for i in vectors.indices {
            for j in vectors.indices where j > i && distance(vectors[i], vectors[j]) < threshold {
                parent[root(j)] = root(i)
            }
        }
        let groups = Dictionary(grouping: vectors.indices, by: root).values
        return groups.filter { $0.count > 1 }.map { $0.sorted() }.sorted { $0[0] < $1[0] }
    }

    static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return .infinity }
        var sum: Float = 0
        for i in a.indices {
            let d = a[i] - b[i]
            sum += d * d
        }
        return sum.squareRoot()
    }

    /// Highest resolution first, then larger file (less compression), then the original (earliest).
    static func rankedBestFirst(_ candidates: [Candidate]) -> [Candidate] {
        candidates.sorted { a, b in
            if a.pixelCount != b.pixelCount { return a.pixelCount > b.pixelCount }
            if a.fileSize != b.fileSize { return a.fileSize > b.fileSize }
            switch (a.date, b.date) {
            case let (x?, y?) where x != y: return x < y
            default: return a.url.lastPathComponent.localizedStandardCompare(b.url.lastPathComponent) == .orderedAscending
            }
        }
    }

    // MARK: Image access

    private static func featurePrint(of url: URL) throws -> [Float]? {
        let request = VNGenerateImageFeaturePrintRequest()
        try VNImageRequestHandler(url: url).perform([request])
        return vector(from: request.results?.first)
    }

    private static func vector(from observation: VNFeaturePrintObservation?) -> [Float]? {
        guard let observation, observation.elementType == .float else { return nil }
        return observation.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(observation.elementCount)) }
    }

    private static func candidate(for url: URL) -> Candidate {
        var pixels = 0
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            pixels = ((properties[kCGImagePropertyPixelWidth] as? Int) ?? 0) * ((properties[kCGImagePropertyPixelHeight] as? Int) ?? 0)
        }
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
        return Candidate(url: url, pixelCount: pixels, fileSize: Int64(values?.fileSize ?? 0), date: values?.creationDate)
    }
}
