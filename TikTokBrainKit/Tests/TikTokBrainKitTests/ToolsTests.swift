import XCTest
@testable import TikTokBrainKit

/// Tools from coding saves: which saves are owed a read, and how one tool named by several
/// creators becomes one row.
final class ToolsTests: XCTestCase {

    private func save(_ id: String, by author: String = "a", tools: [ToolMention] = [],
                      caption: String = "", transcript: String? = nil) -> Video {
        let video = Video(videoID: id, url: URL(string: "https://tiktok.com/x/\(id)")!, bookmarkedAt: .now)
        video.categoryRaw = Category.coding.rawValue
        video.title = "t"
        video.author = author
        video.caption = caption
        video.transcript = transcript
        video.toolsJSON = try! JSONEncoder().encode(tools)
        return video
    }

    private func repo(_ name: String) -> ToolRepo {
        ToolRepo(fullName: name, url: URL(string: "https://github.com/\(name)")!)
    }

    func testSpellingsMergeAndPeopleRankTheShelf() {
        let shelf = ShelfTool.shelf(from: [
            save("1", by: "ann", tools: [ToolMention(name: "n8n", said: "wires apps")]),
            save("2", by: "bob", tools: [ToolMention(name: "taste-skill", said: "one")]),
            save("3", by: "cat", tools: [ToolMention(name: "Taste Skill", what: "design taste", said: "two")]),
            save("4", by: "ann", tools: [ToolMention(name: "n8n")]),
        ], repos: [:])
        XCTAssertEqual(shelf.map(\.id), ["tasteskill", "n8n"])   // two people beat one posting twice
        XCTAssertEqual(shelf[0].mentions.map(\.said), ["one", "two"])
        XCTAssertEqual(shelf[0].what, "design taste")
        XCTAssertEqual(shelf[1].people, 1)
        XCTAssertEqual(shelf[1].mentions.count, 2)
    }

    func testOneRepositoryUnderTwoNamesIsOneTool() {
        let shelf = ShelfTool.shelf(from: [
            save("1", by: "ann", tools: [ToolMention(name: "Nexus"), ToolMention(name: "GitNexus")]),
            save("2", by: "bob", tools: [ToolMention(name: "GitNexus")]),
        ], repos: ["nexus": repo("x/GitNexus"), "gitnexus": repo("x/GitNexus")])
        XCTAssertEqual(shelf.count, 1)
        XCTAssertEqual(shelf[0].nameKeys, ["nexus", "gitnexus"])
        XCTAssertEqual(shelf[0].mentions.count, 2)               // one save counts once
    }

    func testPendingIsUnreadCodingSaves() {
        let owed = save("1"), read = save("2"), cooking = save("3"), gone = save("4")
        read.toolsRevision = BoxToolsClient.revision
        cooking.categoryRaw = Category.recipe.rawValue
        gone.unavailable = true
        XCTAssertEqual(ToolsBackfill.pending(in: [owed, read, cooking, gone]).map(\.videoID), ["1"])
        read.wordsChanged()
        XCTAssertEqual(ToolsBackfill.pending(in: [read]).count, 1)
    }

    func testCommentGate() {
        func gate(_ caption: String, _ transcript: String? = nil) -> String? {
            save("1", caption: caption, transcript: transcript).commentGate
        }
        XCTAssertEqual(gate("Comment \"designer\" and I'll send you the links! 3 skills"), "designer")
        XCTAssertEqual(gate("Comment “Claude” to get the GitHub link."), "Claude")
        XCTAssertEqual(gate("Comment DESIGN and I’ll DM you all the links"), "DESIGN")
        XCTAssertEqual(gate("", "If you want the GitHub link, comment Nexus down below and I'll send it over"), "Nexus")
        XCTAssertNil(gate("Full version in comments"))
        XCTAssertNil(gate("No comment on this and that"))
    }

    func testAnswersDecode() throws {
        let tools = try JSONDecoder().decode([ToolMention].self, from: Data(
            #"[{"name":"X","what":"w","said":"s","job":"a job from later"}]"#.utf8))
        XCTAssertEqual(tools, [ToolMention(name: "X", what: "w", said: "s", job: .other)])
        let repos = try JSONDecoder().decode([ToolRepo?].self, from: Data(
            #"[null,{"fullName":"a/b","url":"https://github.com/a/b","about":"","stars":5,"license":"MIT","pushedAt":"","archived":true,"install":""}]"#.utf8))
        XCTAssertNil(repos[0])
        XCTAssertEqual(repos[1]?.archived, true)
    }

    func testNameKey() {
        XCTAssertEqual(ToolMention.key("Émil Kowalski's skills"), "emilkowalskisskills")
        XCTAssertEqual(ToolMention.key("21st.dev"), "21stdev")
    }
}
