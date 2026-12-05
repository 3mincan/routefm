#!/usr/bin/env swift
// Verifies the string catalogs so a missing translation cannot ship silently.
// Usage: swift scripts/check-localizations.swift [repo-root]
//
// Checks, for Apps/Shared/Localizable.xcstrings and both InfoPlist.xcstrings:
// - every key without "shouldTranslate": false has a non-empty value in every language;
// - plural variations are non-empty, and English pluralizes whenever another language does
//   (String(localized:) would otherwise never pick a plural form in the base language);
// - format specifiers survive translation, including reordered positional ones ("%2$@");
// - every String(localized: "…") literal in Apps/ and Packages/ resolves to a catalog key,
//   which Xcode cannot check because it does not extract strings from package code.

import Foundation

let repoRoot = (CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0) }
    ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).resolvingSymlinksInPath()

let catalogPaths = [
    "Apps/Shared/Localizable.xcstrings",
    "Apps/macOS/InfoPlist.xcstrings",
    "Apps/iOS/InfoPlist.xcstrings",
]

// MARK: - Format specifiers

struct Specifier: Hashable {
    let index: Int
    let conversion: Character
}

/// The argument list of a format string, keyed by position. `nil` when the string mixes
/// positional and implicit specifiers, which printf renders as garbage.
func specifiers(in string: String) -> [Int: Character]? {
    var result: [Int: Character] = [:]
    var explicitCount = 0
    var implicitCount = 0
    var i = string.startIndex

    while i < string.endIndex {
        guard string[i] == "%" else {
            i = string.index(after: i)
            continue
        }
        var j = string.index(after: i)
        guard j < string.endIndex else { return nil }
        // "%%" is a literal percent sign, not an argument.
        if string[j] == "%" {
            i = string.index(after: j)
            continue
        }

        var explicitIndex: Int?
        var digits = ""
        var k = j
        while k < string.endIndex, string[k].isNumber {
            digits.append(string[k])
            k = string.index(after: k)
        }
        if !digits.isEmpty, k < string.endIndex, string[k] == "$" {
            guard let value = Int(digits) else { return nil }
            explicitIndex = value
            explicitCount += 1
            j = string.index(after: k)
        } else {
            implicitCount += 1
        }

        let flags: Set<Character> = ["-", "+", " ", "#", "0"]
        while j < string.endIndex, flags.contains(string[j]) { j = string.index(after: j) }
        while j < string.endIndex, string[j].isNumber { j = string.index(after: j) }
        if j < string.endIndex, string[j] == "." {
            j = string.index(after: j)
            while j < string.endIndex, string[j].isNumber { j = string.index(after: j) }
        }
        for modifier in ["hh", "ll", "h", "l", "q", "z", "t", "j"] {
            if string[j...].hasPrefix(modifier) {
                j = string.index(j, offsetBy: modifier.count)
                break
            }
        }
        guard j < string.endIndex else { return nil }
        let conversion = string[j]
        guard "@dioufFeEgGxXscpaA".contains(conversion) else { return nil }

        let index = explicitIndex ?? (result.count + 1)
        result[index] = conversion
        i = string.index(after: j)
    }

    if explicitCount > 0, implicitCount > 0 { return nil }
    return result
}

let formatPattern = try! NSRegularExpression(
    pattern: "%(\\d+\\$)?[-+ #0]*\\d*(\\.\\d+)?(hh|h|ll|l|q|z|t|j)?[@dioufFeEgGxXscpaA%]"
)
let placeholder = "\u{1}"

/// Collapses format specifiers so a key and its Swift interpolation compare equal.
func formatFree(_ string: String) -> String {
    var value = string.replacingOccurrences(of: "%%", with: "\u{2}")
    value = formatPattern.stringByReplacingMatches(
        in: value,
        range: NSRange(value.startIndex..., in: value),
        withTemplate: placeholder
    )
    return value.replacingOccurrences(of: "\u{2}", with: "%")
}

// MARK: - String literal scanning

/// Returns the index just past the ")" that closes the interpolation opened at `open`.
func interpolationEnd(in source: String, afterOpen open: String.Index) -> String.Index? {
    var depth = 0
    var inString = false
    var i = open
    while i < source.endIndex {
        let character = source[i]
        if inString {
            if character == "\\" {
                guard let next = source.index(i, offsetBy: 2, limitedBy: source.endIndex) else { return nil }
                i = next
                continue
            }
            if character == "\"" { inString = false }
        } else if character == "\"" {
            inString = true
        } else if character == "(" {
            depth += 1
        } else if character == ")" {
            depth -= 1
            if depth == 0 { return source.index(after: i) }
        }
        i = source.index(after: i)
    }
    return nil
}

/// Reads the Swift string literal starting at the opening quote, keeping interpolations.
func stringLiteral(in source: String, from start: String.Index) -> (literal: String, end: String.Index)? {
    var literal = ""
    var i = source.index(after: start)
    while i < source.endIndex {
        let character = source[i]
        if character == "\\" {
            guard let next = source.index(i, offsetBy: 1, limitedBy: source.endIndex), next < source.endIndex else { return nil }
            if source[next] == "(" {
                guard let end = interpolationEnd(in: source, afterOpen: next) else { return nil }
                literal += source[i..<end]
                i = end
                continue
            }
            literal.append(character)
            literal.append(source[next])
            i = source.index(after: next)
        } else if character == "\"" {
            return (literal, source.index(after: i))
        } else {
            literal.append(character)
            i = source.index(after: i)
        }
    }
    return nil
}

/// Replaces every `\(…)` with a placeholder so a literal matches its catalog key.
func interpolationFree(_ literal: String) -> String {
    var out = ""
    var i = literal.startIndex
    while i < literal.endIndex {
        if literal[i] == "\\",
           let next = literal.index(i, offsetBy: 1, limitedBy: literal.endIndex),
           next < literal.endIndex, literal[next] == "(",
           let end = interpolationEnd(in: literal, afterOpen: next) {
            out += placeholder
            i = end
        } else {
            out.append(literal[i])
            i = literal.index(after: i)
        }
    }
    return out
}

func localizedLiterals(in source: String) -> [(literal: String, line: Int)] {
    var found: [(String, Int)] = []
    let marker = "String(localized:"
    var searchStart = source.startIndex
    while let range = source.range(of: marker, range: searchStart..<source.endIndex) {
        searchStart = range.upperBound
        var i = range.upperBound
        while i < source.endIndex, source[i].isWhitespace { i = source.index(after: i) }
        guard i < source.endIndex, source[i] == "\"" else { continue }
        guard let parsed = stringLiteral(in: source, from: i) else { continue }
        let line = source[source.startIndex..<range.lowerBound].reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
        found.append((parsed.literal, line))
    }
    return found
}

func swiftFiles(in relative: String) -> [String] {
    let root = repoRoot.appendingPathComponent(relative)
    guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
    var files: [String] = []
    for case let url as URL in walker {
        guard url.pathExtension == "swift" else { continue }
        if url.path.contains("/.build/") { continue }
        files.append(url.path)
    }
    return files
}

// MARK: - Catalog checks

func catalog(at relativePath: String) -> [String: Any]? {
    let url = repoRoot.appendingPathComponent(relativePath)
    guard let data = try? Data(contentsOf: url),
          let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let strings = root["strings"] as? [String: Any]
    else { return nil }
    return strings
}

var problems: [String] = []
var catalogs: [(path: String, strings: [String: Any])] = []

for path in catalogPaths {
    guard let strings = catalog(at: path) else {
        problems.append("\(path): missing or unreadable")
        continue
    }
    catalogs.append((path, strings))
}

// Every language used anywhere must be complete everywhere, so adding one is a deliberate act.
var languages = Set<String>()
for entry in catalogs.flatMap({ $0.strings.values }) {
    guard let localizations = entry as? [String: Any],
          let localized = localizations["localizations"] as? [String: Any] else { continue }
    languages.formUnion(localized.keys)
}
languages.remove("en")
let requiredLanguages = languages.sorted()

func value(of localization: Any?) -> String? {
    guard let localization = localization as? [String: Any] else { return nil }
    if let unit = localization["stringUnit"] as? [String: Any] {
        return unit["value"] as? String
    }
    return nil
}

func pluralVariations(of localization: Any?) -> [String: String?]? {
    guard let localization = localization as? [String: Any],
          let variations = localization["variations"] as? [String: Any],
          let plural = variations["plural"] as? [String: Any] else { return nil }
    var categories: [String: String?] = [:]
    for (category, unit) in plural {
        categories[category] = (unit as? [String: Any])
            .flatMap { $0["stringUnit"] as? [String: Any] }
            .flatMap { $0["value"] as? String }
    }
    return categories
}

for (path, strings) in catalogs {
    for (key, rawEntry) in strings {
        guard let entry = rawEntry as? [String: Any] else { continue }
        if entry["shouldTranslate"] as? Bool == false { continue }

        let localizations = entry["localizations"] as? [String: Any] ?? [:]
        let base = specifiers(in: key)

        for language in requiredLanguages {
            guard let localization = localizations[language] else {
                problems.append("\(path) [\(language)] “\(key)”: missing translation")
                continue
            }
            if let categories = pluralVariations(of: localization) {
                for (category, text) in categories {
                    guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty else {
                        problems.append("\(path) [\(language)] “\(key)”: empty plural “\(category)”")
                        continue
                    }
                    if let translated = specifiers(in: text), translated != base {
                        problems.append("\(path) [\(language)] “\(key)” [\(category)]: format specifiers changed (\(describe(base)) → \(describe(translated)))")
                    }
                }
            } else if let text = value(of: localization) {
                if text.trimmingCharacters(in: .whitespaces).isEmpty {
                    problems.append("\(path) [\(language)] “\(key)”: empty translation")
                } else if let translated = specifiers(in: text), translated != base {
                    problems.append("\(path) [\(language)] “\(key)”: format specifiers changed (\(describe(base)) → \(describe(translated)))")
                }
            } else {
                problems.append("\(path) [\(language)] “\(key)”: no string value")
            }
        }

        // A plural in another language without one in English means English never pluralizes.
        let othersPluralize = requiredLanguages.contains { pluralVariations(of: localizations[$0]) != nil }
        if othersPluralize {
            let english = pluralVariations(of: localizations["en"])
            if english == nil || !english!.keys.contains("one") || !english!.keys.contains("other") {
                problems.append("\(path) “\(key)”: plural translations exist but English lacks one/other")
            }
        }
    }
}

func describe(_ specs: [Int: Character]?) -> String {
    guard let specs = specs else { return "mixed positional specifiers" }
    if specs.isEmpty { return "none" }
    return specs.keys.sorted().map { "%\($0)$\(specs[$0]!)" }.joined(separator: " ")
}

// MARK: - Swift call sites

var normalizedKeys: [String: [String]] = [:]
if let shared = catalogs.first(where: { $0.path == catalogPaths[0] }) {
    for key in shared.strings.keys {
        normalizedKeys[formatFree(key), default: []].append(key)
    }
}

var checkedCallSites = 0
for directory in ["Apps", "Packages"] {
    for file in swiftFiles(in: directory) {
        guard let source = try? String(contentsOfFile: file, encoding: .utf8) else { continue }
        let relative = URL(fileURLWithPath: file).resolvingSymlinksInPath().path
            .replacingOccurrences(of: repoRoot.path + "/", with: "")
        for literal in localizedLiterals(in: source) {
            checkedCallSites += 1
            let normalized = formatFree(interpolationFree(literal.literal))
            if normalizedKeys[normalized] != nil { continue }
            problems.append("\(relative):\(literal.line): “\(literal.literal)” has no key in \(catalogPaths[0])")
        }
    }
}

// MARK: - Report

if problems.isEmpty {
    print("Localizations OK: \(requiredLanguages.count) languages, \(catalogs.reduce(0) { $0 + $1.strings.count }) keys, \(checkedCallSites) String(localized:) call sites.")
    exit(0)
}

for problem in problems.sorted() {
    print("error: \(problem)")
}
print("\(problems.count) localization problem(s).")
exit(1)
