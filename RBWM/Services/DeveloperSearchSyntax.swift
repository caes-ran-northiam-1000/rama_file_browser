import Foundation

enum DeveloperSearchSyntaxError: LocalizedError, Equatable {
    case unmatchedQuote
    case trailingEscape
    case emptyValue(String)
    case unsupportedRegularExpression

    var errorDescription: String? {
        switch self {
        case .unmatchedQuote: "Search syntax has an unmatched quote. Close the quoted value and try again."
        case .trailingEscape: "Search syntax ends with an escape character. Add a character after the backslash."
        case .emptyValue(let name): "The \(name): filter needs a value."
        case .unsupportedRegularExpression: "Regular-expression search is not supported. Use path globs with * and ** instead."
        }
    }
}

/// Plain text remains compatible. Positive extension/path filters are OR groups; exclusions apply
/// afterward. This language deliberately does not implement regular expressions.
struct DeveloperSearchQuery: Equatable, Sendable {
    let textTerms: [String]
    let includedExtensions: Set<String>
    let excludedExtensions: Set<String>
    let includedPathGlobs: [String]
    let excludedPathGlobs: [String]

    var hasOperators: Bool {
        !includedExtensions.isEmpty || !excludedExtensions.isEmpty
            || !includedPathGlobs.isEmpty || !excludedPathGlobs.isEmpty
    }

    var hasPathFilters: Bool { !includedPathGlobs.isEmpty || !excludedPathGlobs.isEmpty }
    var isEmpty: Bool { textTerms.isEmpty && !hasOperators }

    static func parse(_ source: String) throws -> DeveloperSearchQuery {
        let tokens = try tokenize(source)
        var terms: [String] = []
        var includeExt = Set<String>()
        var excludeExt = Set<String>()
        var includePaths: [String] = []
        var excludePaths: [String] = []

        for token in tokens {
            let lowered = token.lowercased()
            if lowered.hasPrefix("regex:") || lowered.hasPrefix("-regex:") {
                throw DeveloperSearchSyntaxError.unsupportedRegularExpression
            }
            if let value = operatorValue(token, name: "ext") {
                includeExt.formUnion(try extensionValues(value))
            } else if let value = operatorValue(token, name: "-ext") {
                excludeExt.formUnion(try extensionValues(value))
            } else if let value = operatorValue(token, name: "path") {
                guard !value.isEmpty else { throw DeveloperSearchSyntaxError.emptyValue("path") }
                includePaths.append(value)
            } else if let value = operatorValue(token, name: "-path") {
                guard !value.isEmpty else { throw DeveloperSearchSyntaxError.emptyValue("-path") }
                excludePaths.append(value)
            } else {
                terms.append(token)
            }
        }
        return DeveloperSearchQuery(
            textTerms: terms,
            includedExtensions: includeExt,
            excludedExtensions: excludeExt,
            includedPathGlobs: includePaths,
            excludedPathGlobs: excludePaths
        )
    }

    func matchesText(_ value: String) -> Bool {
        textTerms.allSatisfy {
            value.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    func matchesPath(_ path: String, fileExtension: String) -> Bool {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        if !includedPathGlobs.isEmpty && !includedPathGlobs.contains(where: { Self.globMatches($0, normalized) }) {
            return false
        }
        if excludedPathGlobs.contains(where: { Self.globMatches($0, normalized) }) { return false }
        let ext = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        if !includedExtensions.isEmpty && !includedExtensions.contains(ext) { return false }
        return !excludedExtensions.contains(ext)
    }

    private static func operatorValue(_ token: String, name: String) -> String? {
        let prefix = name + ":"
        return token.lowercased().hasPrefix(prefix) ? String(token.dropFirst(prefix.count)) : nil
    }

    private static func extensionValues(_ value: String) throws -> Set<String> {
        let values = value.split(separator: ",").map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        }
        guard !values.isEmpty,
              values.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" } }) else {
            throw DeveloperSearchSyntaxError.emptyValue("ext")
        }
        return Set(values)
    }

    // swiftlint:disable:next cyclomatic_complexity
    private static func tokenize(_ source: String) throws -> [String] {
        var tokens: [String] = []
        var current = ""
        var quote: Character?
        var escaping = false
        for character in source {
            if escaping {
                current.append(character)
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else if let activeQuote = quote {
                if character == activeQuote { quote = nil } else { current.append(character) }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character.isWhitespace {
                if !current.isEmpty { tokens.append(current); current = "" }
            } else {
                current.append(character)
            }
        }
        if escaping { throw DeveloperSearchSyntaxError.trailingEscape }
        if quote != nil { throw DeveloperSearchSyntaxError.unmatchedQuote }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    private static func globMatches(_ pattern: String, _ value: String) -> Bool {
        let patternCharacters = Array(pattern.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current))
        let valueCharacters = Array(value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current))
        var memo: [UInt64: Bool] = [:]

        // swiftlint:disable:next cyclomatic_complexity
        func match(_ patternIndex: Int, _ valueIndex: Int) -> Bool {
            let key = (UInt64(patternIndex) << 32) | UInt64(valueIndex)
            if let result = memo[key] { return result }
            let result: Bool
            if patternIndex == patternCharacters.count {
                result = valueIndex == valueCharacters.count
            } else if patternCharacters[patternIndex] == "*" {
                let doubleStar = patternIndex + 1 < patternCharacters.count && patternCharacters[patternIndex + 1] == "*"
                let next = patternIndex + (doubleStar ? 2 : 1)
                if doubleStar && next < patternCharacters.count && patternCharacters[next] == "/" {
                    if match(next + 1, valueIndex) {
                        result = true
                    } else {
                        var cursor = valueIndex
                        var found = false
                        while cursor < valueCharacters.count {
                            if valueCharacters[cursor] == "/", match(next + 1, cursor + 1) {
                                found = true
                                break
                            }
                            cursor += 1
                        }
                        result = found
                    }
                } else if match(next, valueIndex) {
                    result = true
                } else {
                    var cursor = valueIndex
                    var found = false
                    while cursor < valueCharacters.count && (doubleStar || valueCharacters[cursor] != "/") {
                        cursor += 1
                        if match(next, cursor) { found = true; break }
                    }
                    result = found
                }
            } else if patternCharacters[patternIndex] == "?" {
                result = valueIndex < valueCharacters.count && valueCharacters[valueIndex] != "/" && match(patternIndex + 1, valueIndex + 1)
            } else {
                result = valueIndex < valueCharacters.count && patternCharacters[patternIndex] == valueCharacters[valueIndex] && match(patternIndex + 1, valueIndex + 1)
            }
            memo[key] = result
            return result
        }
        return match(0, 0)
    }
}
