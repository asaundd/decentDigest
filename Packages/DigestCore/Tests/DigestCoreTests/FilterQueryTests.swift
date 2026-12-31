import Foundation
import Testing
@testable import DigestCore

private func matches(_ query: String, _ title: String, summary: String? = nil, author: String? = nil, link: String? = nil, tags: [String] = [], kind: PostKind = .summary) throws -> Bool {
    try FilterQuery(query).matches(.init(title: title, summary: summary, author: author, link: link, tags: tags, kind: kind))
}

private func problem(_ query: String) -> FilterQuery.Problem? {
    do throws(FilterQuery.Problem) {
        _ = try FilterQuery(query)
        return nil
    } catch {
        return error
    }
}

@Suite struct FilterQueryTests {
    @Test func aWordMatchesWholeWordsInTheTitleOrSummary() throws {
        #expect(try matches("video", "Watch the VIDEO: a tour"))
        #expect(try matches("video", "A tour", summary: "In this video, we walk."))
        #expect(try !matches("video", "Videography tips"))
        #expect(try matches("video*", "Videography tips"))
        #expect(try matches("resume", "Polish your résumé"))
        #expect(try matches("don't", "Things you don’t need"))
    }

    @Test func phrasesMatchWordsInARow() throws {
        #expect(try matches("\"drug development\"", "New drug-development pipeline"))
        #expect(try matches("“drug development”", "A drug development update"))
        #expect(try !matches("\"drug development\"", "Development of a drug"))
        #expect(try matches("\"clinical trial*\"", "Two clinical trials begin"))
        // A phrase never runs from the title into the summary.
        #expect(try !matches("\"drug development\"", "A new drug", summary: "Development continues."))
    }

    @Test func operatorsCombine() throws {
        #expect(try matches("drug trial", "Trial of a new drug"))
        #expect(try !matches("drug trial", "A new drug"))
        #expect(try matches("webinar OR sponsored", "Sponsored: a tour"))
        #expect(try matches("webinar or sponsored", "Sponsored: a tour"))
        #expect(try !matches("drug NOT policy", "Drug policy changes"))
        #expect(try !matches("drug -policy", "Drug policy changes"))
        #expect(try matches("drug -policy", "Drug trial begins"))
        #expect(try !matches("drug* NOT (policy OR pricing)", "Drugs and pricing"))
        // AND binds before OR.
        #expect(try matches("a OR b AND c", "a"))
        #expect(try !matches("(a OR b) AND c", "a"))
        #expect(try matches("\"or\"", "Now or never"))
    }

    @Test func fieldsLookInOnePlace() throws {
        #expect(try !matches("title:video", "A tour", summary: "A video"))
        #expect(try matches("title: video", "Video tour"))
        #expect(try matches("title:\"video tour\"", "Video tour"))
        #expect(try matches("author:doe", "A tour", author: "Jane Doe"))
        #expect(try matches("link:YouTube.com", "A tour", link: "https://www.youtube.com/watch?v=1"))
        #expect(try matches("link:/video/", "A tour", link: "https://example.com/video/1"))
        #expect(try matches("tag:\"drug trials\"", "A tour", tags: ["Health", "Drug Trials"]))
        #expect(try matches("type:link", "A tour", kind: .titleOnly))
        #expect(try !matches("type:link", "A tour", kind: .fullPost))
        // An unknown name is only words.
        #expect(try matches("watch:now", "Watch now"))
    }

    @Test func problemsSayWhatToFix() {
        #expect(problem("") == .empty)
        #expect(problem("\"drug") == .openQuote)
        #expect(problem("(drug") == .openParenthesis)
        #expect(problem("drug)") == .extraParenthesis)
        #expect(problem(")") == .extraParenthesis)
        #expect(problem("drug AND") == .missingWord(after: "AND"))
        #expect(problem("drug OR OR trial") == .missingWord(after: "OR"))
        #expect(problem("title:") == .missingWord(after: "title:"))
        #expect(problem("type:video") == .unknownType)
        #expect(problem("...") == .empty)
        #expect(problem("drug trial") == nil)
    }

    @Test func aFilterThatHidesEverythingIsRefused() {
        #expect(problem("NOT video") == .matchesEverything)
        #expect(problem("-video") == .matchesEverything)
        #expect(problem("drug OR NOT video") == .matchesEverything)
        #expect(problem("drug NOT video") == nil)
    }
}

@Test func feedCategoriesAreRead() throws {
    let rss = """
    <rss version="2.0"><channel><title>T</title><item><title>A</title><link>https://example.com/a</link>
    <category>Video</category><category><![CDATA[Drug &amp; device]]></category><category>Video</category></item></channel></rss>
    """
    #expect(try FeedParser.parse(Data(rss.utf8)).items.first?.tags == ["Video", "Drug & device"])
    let atom = """
    <feed xmlns="http://www.w3.org/2005/Atom"><title>T</title><entry><title>A</title><id>1</id>
    <category term="vid" label="Video"/><category term="health"/></entry></feed>
    """
    #expect(try FeedParser.parse(Data(atom.utf8)).items.first?.tags == ["Video", "health"])
}
