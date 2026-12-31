import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// One item as it appears in a feed, before it is stored.
public struct ParsedItem: Sendable, Hashable {
    public var guid: String?
    public var link: String?
    public var title: String
    /// A short plain-text summary, at most `FeedParser.summaryLimit` characters.
    public var summary: String?
    /// The whole post, when the feed carries more than the summary shows. Plain text with paragraph breaks.
    public var fullText: String?
    public var author: String?
    public var published: Date?
    /// A podcast episode's length, from `<itunes:duration>`.
    public var durationSeconds: Int?
    /// The categories the site gave the item, for filters.
    public var tags: [String]

    public init(guid: String? = nil, link: String? = nil, title: String, summary: String? = nil, fullText: String? = nil, author: String? = nil, published: Date? = nil, durationSeconds: Int? = nil, tags: [String] = []) {
        self.guid = guid
        self.link = link
        self.title = title
        self.summary = summary
        self.fullText = fullText
        self.author = author
        self.published = published
        self.durationSeconds = durationSeconds
        self.tags = tags
    }

    /// The value `ItemID` hashes: the guid, then the link, then the title plus date.
    public var identity: String {
        if let guid, !guid.isEmpty { return guid }
        if let link, !link.isEmpty { return link }
        let date = published.map { String(Int($0.timeIntervalSince1970)) } ?? ""
        return title + "|" + date
    }
}

public struct ParsedFeed: Sendable, Hashable {
    public var title: String?
    public var items: [ParsedItem]
}

public enum FeedParserError: Error, Equatable {
    case notAFeed
    case malformed(String)
}

/// Reads RSS 2.0, RSS 1.0 (RDF) and Atom feeds.
public enum FeedParser {
    /// Summaries keep at most this many characters, as plain text.
    public static let summaryLimit = 600
    /// Full posts are cut at this many characters.
    public static let fullTextLimit = 50_000
    /// Titles are cut at this many characters.
    public static let titleLimit = 300
    /// The most text kept from any one element, in bytes, before it is cleaned: well past the longest
    /// full post, so a hostile or broken feed can't fill memory.
    static let fieldLimit = 400_000
    /// An item keeps at most this many of its categories.
    static let maxTags = 20
    /// A feed keeps at most this many items, the newest. Real feeds send 10 to 100.
    public static let maxItems = 200

    public static func parse(_ data: Data) throws -> ParsedFeed {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        let ok = parser.parse()
        guard delegate.sawFeedRoot else { throw FeedParserError.notAFeed }
        if !ok && delegate.items.isEmpty {
            throw FeedParserError.malformed(parser.parserError?.localizedDescription ?? "unknown")
        }
        return ParsedFeed(title: delegate.feedTitle, items: newest(delegate.items, limit: maxItems))
    }

    /// A person's name from a feed's author field. RSS 2.0 asks for an email address, often written
    /// "jane@site.com (Jane Doe)": that gives "Jane Doe", and an address alone gives nothing.
    static func authorName(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let open = text.firstIndex(of: "("), let close = text.lastIndex(of: ")"), open < close {
            let inside = text[text.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            let outside = text[..<open].trimmingCharacters(in: .whitespaces)
            if outside.contains("@") || outside.isEmpty { text = inside }
        }
        // "Jane Doe <jane@site.com>" keeps the name before the address.
        if let angle = text.firstIndex(of: "<") {
            text = text[..<angle].trimmingCharacters(in: .whitespaces)
        }
        guard !text.isEmpty, !text.contains("@") else { return nil }
        return text
    }

    /// The newest `limit` items, in the feed's own order.
    static func newest(_ items: [ParsedItem], limit: Int) -> [ParsedItem] {
        guard items.count > limit else { return items }
        let kept = Set(items.indices.sorted {
            (items[$0].published ?? .distantPast) > (items[$1].published ?? .distantPast)
        }.prefix(limit))
        return items.indices.filter(kept.contains).map { items[$0] }
    }

    /// A title for an item that has none: its link without the scheme or "www.", cut to fit one line.
    static func shortLink(_ link: String, limit: Int = 60) -> String {
        var text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://", "www."] where text.lowercased().hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        if text.hasSuffix("/") { text.removeLast() }
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)) + "…"
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var sawFeedRoot = false
        var feedTitle: String?
        var items: [ParsedItem] = []

        private var isAtom = false
        private var current: ItemBuilder?
        /// The text gathered inside each open element. A child's text also counts toward its parent,
        /// so a title wrapped in markup, like `<title><a href="…">Story</a></title>`, keeps its words.
        private var texts: [String] = []
        private var path: [String] = []
        private static let containers: Set<String> = ["rss", "rdf:rdf", "channel", "feed", "item", "entry"]

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {
            let name = elementName.lowercased()
            if path.isEmpty {
                switch name {
                case "rss", "rdf:rdf": sawFeedRoot = true
                case "feed": sawFeedRoot = true; isAtom = true
                default: break
                }
            }
            path.append(name)
            texts.append("")

            if name == "item" || (isAtom && name == "entry") {
                let item = ItemBuilder()
                item.guid = attributes["rdf:about"]
                current = item
            } else if let current, isAtom, name == "link" {
                // Atom: prefer rel="alternate" (or no rel) for the article link.
                let rel = attributes["rel"] ?? "alternate"
                if rel == "alternate", current.link == nil, let href = attributes["href"] {
                    current.link = href
                }
            } else if let current, isAtom, name == "category", let tag = attributes["label"] ?? attributes["term"] {
                current.add(tag: tag)
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            add(string)
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            add(String(decoding: CDATABlock, as: UTF8.self))
        }

        /// Adds text to the open element, up to `fieldLimit`.
        private func add(_ string: String) {
            guard !texts.isEmpty, texts[texts.count - 1].utf8.count < FeedParser.fieldLimit else { return }
            texts[texts.count - 1] += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let name = elementName.lowercased()
            let raw = texts.popLast() ?? ""
            // Pass the text up to a parent that holds text, not to the feed, channel or item around it.
            if let parent = path.dropLast().last, !Self.containers.contains(parent), !texts.isEmpty {
                add(raw)
            }
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            defer {
                if !path.isEmpty { path.removeLast() }
            }

            guard let current else {
                // Feed-level title: a direct child of <channel> (RSS) or <feed> (Atom).
                if name == "title", feedTitle == nil, let parent = path.dropLast().last, parent == "channel" || parent == "feed" {
                    feedTitle = HTMLText.plain(value, limit: FeedParser.titleLimit)
                }
                return
            }

            if name == "item" || (isAtom && name == "entry") {
                if let item = current.build() { items.append(item) }
                self.current = nil
                return
            }

            let ancestors = path.dropLast()
            let parent = ancestors.last
            // Atom authors are <author><name>…</name></author>.
            if name == "name", parent == "author", current.author == nil, !value.isEmpty {
                current.author = value
                return
            }
            // Only read direct children of the item, so nested elements (like Atom <source>) don't leak in.
            guard parent == "item" || parent == "entry" else { return }

            switch name {
            case "title": current.title = value
            case "link" where !isAtom: if !value.isEmpty { current.link = value }
            case "guid", "id": if !value.isEmpty { current.guid = value }
            case "description", "summary": if current.summary == nil { current.summary = value }
            case "content:encoded", "content": if current.content == nil { current.content = value }
            case "pubdate", "published", "dc:date": if current.published == nil { current.published = FeedDate.parse(value) }
            case "updated": if current.updated == nil { current.updated = FeedDate.parse(value) }
            case "author", "dc:creator", "itunes:author": if current.author == nil, !value.isEmpty { current.author = value }
            case "category" where !isAtom: current.add(tag: value)
            case "dc:subject": current.add(tag: value)
            case "itunes:summary": if current.itunesSummary == nil, !value.isEmpty { current.itunesSummary = value }
            case "itunes:duration": if current.duration == nil { current.duration = PodcastRules.durationSeconds(value) }
            default: break
            }
        }
    }

    private final class ItemBuilder {
        var guid: String?
        var link: String?
        var title = ""
        var summary: String?
        var content: String?
        var author: String?
        var published: Date?
        var updated: Date?
        var itunesSummary: String?
        var duration: Int?
        var tags: [String] = []

        func add(tag: String) {
            let clean = HTMLText.plain(tag, limit: 100)
            guard !clean.isEmpty, tags.count < FeedParser.maxTags, !tags.contains(clean) else { return }
            tags.append(clean)
        }

        func build() -> ParsedItem? {
            let cleanTitle = HTMLText.plain(title, limit: FeedParser.titleLimit)
            let source = summary ?? content ?? itunesSummary
            let cleanSummary = source.map { HTMLText.plain($0, limit: FeedParser.summaryLimit) }
            guard !cleanTitle.isEmpty || link != nil else { return nil }
            // The longest body the feed sends counts as the full post if it says more than the summary.
            let bodies = [content, summary, itunesSummary].compactMap { $0 }.map { HTMLText.paragraphs($0) }
            let longest = bodies.max { $0.count < $1.count }
            let fullText = longest.flatMap { $0.count > FeedParser.summaryLimit ? $0 : nil }
            return ParsedItem(
                guid: guid,
                link: link,
                title: cleanTitle.isEmpty ? FeedParser.shortLink(link ?? "") : cleanTitle,
                summary: (cleanSummary?.isEmpty ?? true) ? nil : cleanSummary,
                fullText: fullText,
                author: author.flatMap { FeedParser.authorName(HTMLText.plain($0)) },
                published: published ?? updated,
                durationSeconds: duration,
                tags: tags
            )
        }
    }
}
