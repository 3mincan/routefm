import Foundation

/// A search field's text, split into words and folded once, plus the scoring that orders matches.
///
/// Every word has to appear somewhere in a name, in any order: `invoice 2026` finds
/// `2026 Invoice.pdf`. Matching ignores case, diacritics, width and the Turkish dotless i, so `isik`
/// finds `Işık.txt`. Ranking puts the names people mean first: the whole name, then a name that starts
/// with the text, then a word inside the name that starts with it, then any substring, with recent
/// and shallow items ahead of old ones buried deep in a tree.
public struct SearchQuery: Sendable, Equatable {
    /// The text as typed, trimmed.
    public let text: String
    /// The folded words; empty when the text is blank.
    public let words: [String]
    /// The folded words joined by single spaces, for the whole-name and phrase checks.
    let phrase: String

    public init(_ text: String) {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Wildcards people type out of habit (`*.pdf`) are dropped: every word already matches anywhere.
        words = Self.fold(self.text)
            .split(whereSeparator: \.isWhitespace)
            .map { $0.filter { $0 != "*" && $0 != "?" } }
            .filter { !$0.isEmpty }
        phrase = words.joined(separator: " ")
    }

    public var isEmpty: Bool { words.isEmpty }

    /// True when every word appears in `name`; a blank query matches everything.
    public func matches(_ name: String) -> Bool {
        matches(folded: Self.fold(name))
    }

    /// `matches(_:)` for a name already passed through `fold(_:)`.
    public func matches(folded name: String) -> Bool {
        words.allSatisfy { name.contains($0) }
    }

    /// How well `item` answers the query, higher first; nil when it does not match.
    public func score(_ item: FileItem, now: Date = Date()) -> Double? {
        score(item, folded: Self.fold(item.name), now: now)
    }

    /// `score(_:now:)` for an item whose name is already folded.
    public func score(_ item: FileItem, folded name: String, now: Date = Date()) -> Double? {
        guard matches(folded: name) else { return nil }
        var score = 0.0
        if !words.isEmpty {
            let stem = Self.stem(of: name, isDirectory: item.isDirectory)
            if name == phrase || stem == phrase {
                score += 1_000
            } else if words.count > 1, name.contains(phrase) {
                // The words typed in order, as one run of text.
                score += 150
            }
            var wordScore = 0.0
            for word in words {
                wordScore += Self.placement(of: word, in: name, original: item.name)
            }
            score += wordScore / Double(words.count)
            // Of two names that both match, the one with less else in it is closer to what was typed.
            score -= min(Double(name.count - phrase.count), 60) * 0.5
        }
        score += Self.recencyBonus(item.modificationDate, now: now)
        score -= Self.locationPenalty(item.url)
        return score
    }

    /// Orders `items` by score and keeps the best `limit`; ties keep a stable, name-sorted order.
    public func ranked(_ items: [FileItem], limit: Int = .max, now: Date = Date()) -> [FileItem] {
        var scored: [(item: FileItem, score: Double)] = []
        scored.reserveCapacity(items.count)
        for item in items {
            if let score = score(item, now: now) { scored.append((item, score)) }
        }
        return Self.ordered(scored, limit: limit)
    }

    /// Sorts pairs a caller already scored, best first, and keeps `limit` of them.
    public static func ordered(_ scored: [(item: FileItem, score: Double)], limit: Int = .max) -> [FileItem] {
        scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.item.name.localizedStandardCompare(rhs.item.name) == .orderedAscending
            }
            .prefix(limit)
            .map(\.item)
    }

    // MARK: Folding

    /// Case-, diacritic- and width-insensitive form of `text`. The Turkish dotless ı has no base letter
    /// to fold to, so it is mapped to i by hand: people type either one.
    public static func fold(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return folded.contains("ı") ? folded.replacingOccurrences(of: "ı", with: "i") : folded
    }

    // MARK: Scoring

    /// The name without its extension, so `report` is a whole-name match for `Report.pdf`.
    private static func stem(of name: String, isDirectory: Bool) -> String {
        guard !isDirectory, let dot = name.lastIndex(of: "."), dot != name.startIndex else { return name }
        return String(name[..<dot])
    }

    /// Where the best occurrence of `word` sits: the start of the name, the start of a word in it, or
    /// anywhere.
    private static func placement(of word: String, in name: String, original: String) -> Double {
        if name.hasPrefix(word) { return 300 }
        // Only compare cases when folding kept the length, so positions line up with the original.
        let originalCharacters = Array(original)
        let alignsWithOriginal = originalCharacters.count == name.count
        var best = 100.0
        var searchStart = name.startIndex
        while let range = name.range(of: word, range: searchStart..<name.endIndex) {
            let before = name[name.index(before: range.lowerBound)]
            if !before.isLetter && !before.isNumber {
                return 220
            }
            if alignsWithOriginal {
                let offset = name.distance(from: name.startIndex, to: range.lowerBound)
                let current = originalCharacters[offset]
                let previous = originalCharacters[offset - 1]
                // camelCase and letter-digit edges: "Route" in "myRouteFM", "2026" in "Invoice2026".
                if (current.isUppercase && previous.isLowercase) || (current.isNumber != previous.isNumber) {
                    best = max(best, 200)
                }
            }
            searchStart = name.index(after: range.lowerBound)
        }
        return best
    }

    private static func recencyBonus(_ date: Date?, now: Date) -> Double {
        guard let date else { return 0 }
        let age = now.timeIntervalSince(date)
        switch age {
        case ..<(2 * 86_400): return 40
        case ..<(14 * 86_400): return 25
        case ..<(90 * 86_400): return 12
        case ..<(365 * 86_400): return 5
        default: return 0
        }
    }

    /// Folders filled by tools rather than people.
    private static let generatedFolders: Set<String> = [
        "node_modules", "DerivedData", "Pods", "build", "dist", "ephemeral", "vendor", "site-packages", "__pycache__",
    ]

    private static let home = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory).standardizedFileURL.pathComponents.count

    /// Items deep in a tree, inside hidden folders or under Library are rarely the ones being looked
    /// for; they still match, below the rest.
    private static func locationPenalty(_ url: URL) -> Double {
        let components = url.pathComponents
        var penalty = Double(max(components.count - home - 1, 0)) * 3
        penalty = min(penalty, 45)
        let folders = components.dropLast()
        // Large enough that a name starting with the text in Documents outranks the same name in a
        // dependency or cache folder, small enough that an exact name there still beats a loose match.
        if folders.contains(where: { $0.hasPrefix(".") && $0 != "." }) || folders.contains(where: Self.generatedFolders.contains) {
            penalty += 400
        } else if folders.contains("Library") && !folders.contains("Mobile Documents") {
            penalty += 200
        }
        return penalty
    }
}
