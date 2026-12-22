// Tools.swift
//
// The Code screen lists tools, not videos. Four pieces:
//
//   ToolMention    → one tool one save names, and what that save says about it
//   ToolRepo       → where a tool lives on GitHub, and how it is installed
//   ShelfTool      → the same tool from every save that names it, merged
//   BoxToolsClient → POST {base}/tools and {base}/tools/repos
//
// The server's side of this contract is services/webhook/tools_api.py; which repository a name
// means, and what may be offered as an install line, are decided and tested there.

import Foundation

public struct ToolMention: Codable, Equatable, Sendable {
    /// What a tool helps with, in the order the Code screen lists them.
    public enum Job: String, Codable, CaseIterable, Sendable {
        case design, coding, agents, memory, data, local, automation, system, other

        public init(from decoder: Decoder) throws {
            self = Job(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
        }
    }

    public var name: String
    /// What the tool is, in a few words.
    public var what: String
    /// What this save says about it.
    public var said: String
    public var job: Job

    public init(name: String, what: String = "", said: String = "", job: Job = .other) {
        self.name = name
        self.what = what
        self.said = said
        self.job = job
    }

    public var key: String { Self.key(name) }

    /// "Taste Skill", "taste-skill" and "TasteSkill" are one name.
    public static func key(_ name: String) -> String {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
    }
}

public struct ToolRepo: Codable, Equatable, Sendable {
    /// "owner/name", as GitHub writes it.
    public var fullName: String
    public var url: URL
    public var about: String
    public var stars: Int
    public var license: String
    public var pushedAt: String
    /// Its owners closed it: it may still run, but nobody is fixing it.
    public var archived: Bool
    /// One line that installs it, from its own README, or "" when there is none to offer.
    public var install: String

    public init(fullName: String, url: URL, about: String = "", stars: Int = 0, license: String = "",
                pushedAt: String = "", archived: Bool = false, install: String = "") {
        self.fullName = fullName
        self.url = url
        self.about = about
        self.stars = stars
        self.license = license
        self.pushedAt = pushedAt
        self.archived = archived
        self.install = install
    }
}

public extension Video {
    /// The tools this save names; empty until the box has read it.
    var tools: [ToolMention] {
        guard let toolsJSON else { return [] }
        return (try? JSONDecoder().decode([ToolMention].self, from: toolsJSON)) ?? []
    }

    /// The word a creator wants commented before they send their links ("Comment 'designer' and
    /// I'll send you the links"), or nil when the post asks for nothing.
    var commentGate: String? {
        let text = caption + " " + (transcript ?? "")
        let pattern = #"(?i)\bcomment (?:the word |down )?["“”'‘’«]?([\p{L}\p{N}]+(?: \p{L}+)??)["“”'‘’»]?(?: below| down below)?,? (?:and|to|&) (?:I['’]?ll |I will )?(?:send|get|dm)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}

// MARK: - The shelf

/// One tool, from every save that names it.
public struct ShelfTool: Identifiable {
    public struct Mention {
        public let video: Video
        public let said: String
    }

    /// The repository when one is known, else the name: two spellings of one tool meet here.
    public let id: String
    public let name: String
    public let what: String
    public let job: ToolMention.Job
    public let repo: ToolRepo?
    /// Every normalized name it was found under.
    public let nameKeys: Set<String>
    /// Newest save first, one per save.
    public let mentions: [Mention]

    /// Different people, not videos: one creator posting twice is one recommendation.
    public var people: Int { Set(mentions.map { $0.video.author.lowercased() }).count }

    /// The tools `saves` name, most recommended first and then the newest. `saves` arrives newest
    /// first, and the newest save's words describe the tool.
    public static func shelf(from saves: [Video], repos: [String: ToolRepo]) -> [ShelfTool] {
        var order: [String] = []
        var found: [String: [(video: Video, tool: ToolMention)]] = [:]
        for video in saves {
            for tool in video.tools {
                let id = repos[tool.key]?.fullName.lowercased() ?? tool.key
                if found[id] == nil { order.append(id) }
                if found[id]?.contains(where: { $0.video === video }) != true {
                    found[id, default: []].append((video, tool))
                }
            }
        }
        let tools = order.map { id -> ShelfTool in
            let hits = found[id]!
            // The spelling most saves use; the newest wins a tie.
            let names = Dictionary(grouping: hits, by: \.tool.name).mapValues(\.count)
            let name = hits.map(\.tool.name).max { names[$0]! < names[$1]! }!
            return ShelfTool(
                id: id, name: name,
                what: hits.first { !$0.tool.what.isEmpty }?.tool.what ?? "",
                job: hits[0].tool.job, repo: repos[hits[0].tool.key],
                nameKeys: Set(hits.map(\.tool.key)),
                mentions: hits.map { Mention(video: $0.video, said: $0.tool.said) })
        }
        return tools.enumerated()
            .sorted { ($0.element.people, -$0.offset) > ($1.element.people, -$1.offset) }
            .map(\.element)
    }
}

// MARK: - Request

/// One save, as the box reads it: `AboutItem`'s clamps for the same reason, with more of the
/// on-screen text, because a tool's name is spelled right there more often than anywhere.
public struct ToolsItem: Encodable, Sendable {
    struct Point: Encodable, Sendable {
        let text: String
        let detail: String
    }

    let videoID: String
    let title: String
    let transcript: String
    let ocrText: String
    let caption: String
    let summary: String
    let points: [Point]

    public init(video: Video) {
        videoID = video.videoID
        title = String(video.title.prefix(200))
        transcript = String((video.transcript ?? "").prefix(4000))
        ocrText = String((video.ocrText ?? "").prefix(2000))
        caption = String(video.caption.prefix(1500))
        summary = String(video.summary.prefix(1000))
        let code = video.codeJSON.flatMap { try? JSONDecoder().decode(CodeData.self, from: $0) }
        points = (code?.items ?? []).map {
            Point(text: String($0.text.prefix(100)), detail: String($0.detail.prefix(100)))
        }
    }
}

public enum ToolsBackfill {
    /// Analyzed, available coding saves whose tools are owed, in the order given.
    public static func pending(in videos: [Video]) -> [Video] {
        videos.filter {
            $0.categoryRaw == Category.coding.rawValue && $0.toolsRevision < BoxToolsClient.revision
                && !$0.unavailable && !$0.isGuessed
        }
    }
}

/// What a repository is looked up by.
public struct ToolQuery: Encodable, Equatable, Sendable {
    public let name: String
    public let what: String
    /// A GitHub link the save itself gave for this tool; it answers without a search.
    public let link: String?

    public init(name: String, what: String, link: String? = nil) {
        self.name = name
        self.what = what
        self.link = link
    }
}

// MARK: - Client

public struct BoxToolsClient: Sendable {
    /// The server's caps, mirrored so the caller batches to them.
    public static let maxItemsPerRequest = 8
    public static let maxReposPerRequest = 3
    /// Which generation of tool list a stored one is. Bumping it reads every coding save again.
    public static let revision = 1
    /// Each lookup can wait for two of the box's ten GitHub searches a minute.
    private static let repoTimeout: TimeInterval = 100

    private let config: BoxConfig
    private let session: URLSession

    public init(config: BoxConfig, session: URLSession = .shared) {
        self.config = config
        self.session = session
    }

    /// The tools each save names, in the order the saves were sent.
    public func tools(in items: [ToolsItem]) async throws -> [[ToolMention]] {
        struct Answer: Decodable { let tools: [[ToolMention]] }
        guard !items.isEmpty else { return [] }
        let answer: Answer = try await post("tools", ["items": items], timeout: boxRequestTimeout)
        return try Self.matching(answer.tools, count: items.count)
    }

    /// Each tool's repository, by position; nil for one that has none of its own.
    public func repos(for tools: [ToolQuery]) async throws -> [ToolRepo?] {
        struct Answer: Decodable { let repos: [ToolRepo?] }
        guard !tools.isEmpty else { return [] }
        let answer: Answer = try await post("tools/repos", ["tools": tools], timeout: Self.repoTimeout)
        return try Self.matching(answer.repos, count: tools.count)
    }

    /// A short answer would file one tool's repository under another's name.
    private static func matching<T>(_ list: [T], count: Int) throws -> [T] {
        guard list.count == count else {
            throw BoxError.malformedPayload("tools response: \(list.count) answers for \(count)")
        }
        return list
    }

    private func post<Answer: Decodable>(_ path: String, _ body: some Encodable,
                                         timeout: TimeInterval) async throws -> Answer {
        var request = URLRequest(url: config.baseURL.appendingPathComponent(path), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let data = try await BoxHTTP.send(request, on: session, auth: config.auth)
        do {
            return try JSONDecoder().decode(Answer.self, from: data)
        } catch {
            throw BoxError.malformedPayload("tools response: \(error.localizedDescription)")
        }
    }
}
