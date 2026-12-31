import Foundation

/// A news filter's search, written in Lucene's query syntax (the part of it that fits short text):
/// words, "exact phrases", AND, OR, NOT, parentheses, a trailing *, and fields such as `title:`.
///
/// Two choices are ours. Words side by side must all match, as in Google and Gmail. AND, OR and NOT
/// work in lowercase too, since a phone's keyboard makes capitals a chore; quotes make them plain words.
public struct FilterQuery: Sendable, Equatable {
    /// The parts of a news item a filter can look at.
    public enum Field: String, Sendable, CaseIterable {
        case title, summary, author, link, tag, type
    }

    /// What a filter reads from a news item.
    public struct Text: Sendable {
        public var title: String
        public var summary: String?
        public var author: String?
        public var link: String?
        public var tags: [String]
        public var kind: PostKind

        public init(title: String, summary: String? = nil, author: String? = nil, link: String? = nil, tags: [String] = [], kind: PostKind = .summary) {
            self.title = title
            self.summary = summary
            self.author = author
            self.link = link
            self.tags = tags
            self.kind = kind
        }
    }

    /// Why a search can't be used, in words for the reader.
    public enum Problem: Error, Equatable, Sendable {
        case empty, openQuote, openParenthesis, extraParenthesis, missingWord(after: String), unknownType, matchesEverything

        public var message: String {
            switch self {
            case .empty: "Type a word or phrase to hide."
            case .openQuote: "Add the closing quotation mark."
            case .openParenthesis: "Add the closing parenthesis."
            case .extraParenthesis: "There’s a closing parenthesis with no opening one."
            case .missingWord(let after): "Add a word after \(after)."
            case .unknownType: "For type:, use full, excerpt, summary, or link."
            case .matchesEverything: "This would hide almost everything. Start with the words to hide, then use NOT for exceptions."
            }
        }
    }

    indirect enum Node: Sendable, Equatable {
        /// Words in a row; `prefix` when the last one ended in *.
        case words([String], prefix: Bool, field: Field?)
        /// Part of a web address.
        case link(String)
        case type(PostKind)
        case not(Node)
        case all([Node])
        case any([Node])
    }

    public let source: String
    let root: Node

    public init(_ source: String) throws(Problem) {
        self.source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        var parser = Parser(tokens: try Self.tokens(in: source))
        root = try parser.parse()
        // "NOT video" alone, or as one side of OR, would match an item that says nothing at all.
        if Self.matches(root, Prepared(Text(title: ""), blank: true)) { throw .matchesEverything }
    }

    public func matches(_ text: Text) -> Bool {
        Self.matches(root, Prepared(text))
    }

    // MARK: Matching

    /// An item's text split into plain words once, however many words the search has.
    struct Prepared {
        var title: [String]
        var summary: [String]
        var author: [String]
        var tags: [[String]]
        var link: String
        /// Nil for the blank item, which has no type.
        var kind: PostKind?

        init(_ text: Text, blank: Bool = false) {
            title = FilterQuery.words(in: text.title)
            summary = FilterQuery.words(in: text.summary ?? "")
            author = FilterQuery.words(in: text.author ?? "")
            tags = text.tags.map { FilterQuery.words(in: $0) }
            link = (text.link ?? "").lowercased()
            kind = blank ? nil : text.kind
        }
    }

    private static func matches(_ node: Node, _ item: Prepared) -> Bool {
        switch node {
        case .words(let words, let prefix, let field):
            let places: [[String]] = switch field {
            case .title: [item.title]
            case .summary: [item.summary]
            case .author: [item.author]
            case .tag: item.tags
            // With no field, the words the reader sees in the list and on the card.
            default: [item.title, item.summary]
            }
            return places.contains { contains(words, prefix: prefix, in: $0) }
        case .link(let part): return item.link.contains(part)
        case .type(let kind): return item.kind == kind
        case .not(let inner): return !matches(inner, item)
        case .all(let nodes): return nodes.allSatisfy { matches($0, item) }
        case .any(let nodes): return nodes.contains { matches($0, item) }
        }
    }

    private static func contains(_ words: [String], prefix: Bool, in text: [String]) -> Bool {
        guard !words.isEmpty, text.count >= words.count else { return false }
        let last = words.count - 1
        return (0...(text.count - words.count)).contains { start in
            words.indices.allSatisfy { index in
                let word = text[start + index]
                return prefix && index == last ? word.hasPrefix(words[index]) : word == words[index]
            }
        }
    }

    /// Text as plain words: lowercase, without accents, split at anything but letters and digits.
    /// An apostrophe stays inside its word ("don’t" is one word, however it was typed).
    static func words(in text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "’", with: "")
            .replacingOccurrences(of: "'", with: "")
            .lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    // MARK: Reading the search

    enum Token: Equatable {
        case open, close
        case and(String), or(String), not(String)
        case term(String, quoted: Bool, field: Field?)
    }

    private static let quotes: Set<Character> = ["\"", "“", "”", "„"]

    static func tokens(in source: String) throws(Problem) -> [Token] {
        var tokens: [Token] = []
        let text = Array(source)
        var index = 0

        /// The words up to the closing quotation mark, starting after the opening one.
        func quoted() throws(Problem) -> String {
            let start = index
            while index < text.count, !quotes.contains(text[index]) { index += 1 }
            guard index < text.count else { throw .openQuote }
            defer { index += 1 }
            return String(text[start..<index])
        }

        while index < text.count {
            let character = text[index]
            if character.isWhitespace { index += 1; continue }
            if character == "(" { tokens.append(.open); index += 1; continue }
            if character == ")" { tokens.append(.close); index += 1; continue }
            // -word and !word are NOT, and +word is the word: Lucene's short forms.
            if character == "-" || character == "!" || character == "–" || character == "—" {
                index += 1
                if index < text.count, !text[index].isWhitespace { tokens.append(.not(String(character))) }
                continue
            }
            if character == "+" { index += 1; continue }
            if quotes.contains(character) {
                index += 1
                tokens.append(.term(try quoted(), quoted: true, field: nil))
                continue
            }
            let start = index
            while index < text.count, !text[index].isWhitespace, text[index] != "(", text[index] != ")", !quotes.contains(text[index]) {
                index += 1
            }
            let word = String(text[start..<index])
            switch word.lowercased() {
            case "and", "&&": tokens.append(.and(word)); continue
            case "or", "||": tokens.append(.or(word)); continue
            case "not": tokens.append(.not(word)); continue
            default: break
            }
            // title:video, title:"drug trial", title: video. An unknown name before the colon is only words.
            if let colon = word.firstIndex(of: ":"), let field = Field(rawValue: word[..<colon].lowercased()) {
                let rest = String(word[word.index(after: colon)...])
                if !rest.isEmpty {
                    tokens.append(.term(rest, quoted: false, field: field))
                    continue
                }
                while index < text.count, text[index].isWhitespace { index += 1 }
                guard index < text.count, text[index] != "(", text[index] != ")" else { throw .missingWord(after: word) }
                if quotes.contains(text[index]) {
                    index += 1
                    tokens.append(.term(try quoted(), quoted: true, field: field))
                } else {
                    let valueStart = index
                    while index < text.count, !text[index].isWhitespace, text[index] != "(", text[index] != ")" { index += 1 }
                    tokens.append(.term(String(text[valueStart..<index]), quoted: false, field: field))
                }
                continue
            }
            tokens.append(.term(word, quoted: false, field: nil))
        }
        return tokens
    }

    /// NOT binds tightest, then AND (or a space), then OR.
    private struct Parser {
        var tokens: [Token]
        var index = 0
        /// The last operator read, for the message when nothing follows it.
        var lastOperator = ""

        private var next: Token? { index < tokens.count ? tokens[index] : nil }

        mutating func parse() throws(Problem) -> Node {
            guard !tokens.isEmpty else { throw .empty }
            let node = try any()
            if next == .close { throw .extraParenthesis }
            return node
        }

        private mutating func any() throws(Problem) -> Node {
            var nodes = [try all()]
            while case .or(let word) = next {
                index += 1
                lastOperator = word
                nodes.append(try all())
            }
            return nodes.count == 1 ? nodes[0] : .any(nodes)
        }

        private mutating func all() throws(Problem) -> Node {
            var nodes = [try one()]
            while let token = next {
                if case .and(let word) = token {
                    index += 1
                    lastOperator = word
                } else if case .or = token {
                    break
                } else if token == .close {
                    break
                }
                nodes.append(try one())
            }
            return nodes.count == 1 ? nodes[0] : .all(nodes)
        }

        private mutating func one() throws(Problem) -> Node {
            guard let token = next else { throw lastOperator.isEmpty ? .empty : .missingWord(after: lastOperator) }
            index += 1
            switch token {
            case .not(let word):
                lastOperator = word
                return .not(try one())
            case .open:
                lastOperator = "("
                let node = try any()
                guard next == .close else { throw .openParenthesis }
                index += 1
                return node
            case .close:
                throw lastOperator.isEmpty ? .extraParenthesis : .missingWord(after: lastOperator)
            case .and(let word), .or(let word):
                throw .missingWord(after: lastOperator.isEmpty ? word : lastOperator)
            case .term(let text, let quoted, let field):
                return try term(text, quoted: quoted, field: field)
            }
        }

        private func term(_ text: String, quoted: Bool, field: Field?) throws(Problem) -> Node {
            switch field {
            case .link:
                let part = text.trimmingCharacters(in: CharacterSet(charactersIn: "* ")).lowercased()
                guard !part.isEmpty else { throw .missingWord(after: "link:") }
                return .link(part)
            case .type:
                switch text.lowercased() {
                case "full": return .type(.fullPost)
                case "excerpt": return .type(.excerpt)
                case "summary": return .type(.summary)
                case "link": return .type(.titleOnly)
                default: throw .unknownType
                }
            default:
                let words = FilterQuery.words(in: text)
                guard !words.isEmpty else { throw .empty }
                return .words(words, prefix: text.hasSuffix("*"), field: field)
            }
        }
    }
}
