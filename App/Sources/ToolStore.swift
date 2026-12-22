// ToolStore.swift
//
// Behind the Code screen's tools: reads the tools out of coding saves, finds each one's
// repository, and keeps what the user decided about it.

import Foundation
import Observation
import os
import SwiftData
import TikTokBrainKit

/// What the user decided about a tool. Unset until they say.
enum ToolState: String, CaseIterable {
    case toTry, using, notForMe

    var label: String {
        switch self {
        case .toTry: "To try"
        case .using: "Using it"
        case .notForMe: "Not for me"
        }
    }
}

@MainActor @Observable
final class ToolStore {
    static let shared = ToolStore()

    struct Entry: Codable {
        var repo: ToolRepo?   // nil: looked for, and it has none of its own
        var fetchedAt: Date
    }

    private var entries: [String: Entry] = [:]
    private var found: [String: ToolRepo] = [:]
    /// Known repositories by normalized tool name.
    var repos: [String: ToolRepo] {
        guard StashSession.shared.isSampleLibrary else { return found }
        return SampleData.toolRepos.merging(found) { _, live in live }
    }
    private var states: [String: String]
    /// Raised by every answer, so a screen can rebuild its shelf without comparing it.
    private(set) var revision = 0
    private(set) var isReading = false

    /// Stars and upkeep drift slowly; the box keeps an answer as long.
    private static let maxAge: TimeInterval = 7 * 24 * 60 * 60
    private static let statesKey = "toolStates"

    /// Not private: account deletion removes it, as it does the other answers about saves.
    static let cacheURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("ToolRepoCache.json")
    }()

    init() {
        states = UserDefaults.standard.dictionary(forKey: Self.statesKey) as? [String: String] ?? [:]
        if let data = try? Data(contentsOf: Self.cacheURL),
           let stored = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = stored
        }
        found = entries.compactMapValues(\.repo)
    }

    /// Account deletion: the answers and the choices both go.
    func forget() {
        sweepTask?.cancel()
        entries = [:]
        found = [:]
        states = [:]
        revision += 1
        try? FileManager.default.removeItem(at: Self.cacheURL)
        UserDefaults.standard.removeObject(forKey: Self.statesKey)
    }

    // MARK: - Choices

    /// Kept under every name the tool goes by, so a choice made before its repository was found
    /// is still there after two spellings merge.
    func state(of tool: ShelfTool) -> ToolState? {
        tool.nameKeys.sorted().lazy.compactMap { self.states[$0] }.first.flatMap(ToolState.init(rawValue:))
    }

    func set(_ state: ToolState?, for tool: ShelfTool) {
        for key in tool.nameKeys { states[key] = state?.rawValue }
        UserDefaults.standard.set(states, forKey: Self.statesKey)
    }

    // MARK: - Library sweep

    private var sweepTask: Task<Void, Never>?
    /// A sweep asked for mid-sweep fetched its list before those saves landed; the same problem
    /// and fix as `PipelineCenter.embeddingsPending`.
    private var sweepPending = false
    private let skipped = OSAllocatedUnfairLock(initialState: Set<String>())
    private var failedNames: Set<String> = []

    /// Reads the tools out of coding saves that are owed it, then looks up the repositories of
    /// tools without one, most recommended first. Costs no quota. Stops at the first failure
    /// that is the same for every tool; the next foreground resumes.
    func sweep(container: ModelContainer) {
        guard sweepTask == nil else {
            sweepPending = true
            return
        }
        let client = BoxToolsClient(config: PipelineCenter.currentConfig())
        let reader = ToolsReader(container: container, client: client, skipped: skipped)
        sweepTask = Task { [weak self] in
            self?.isReading = true
            await reader.run()
            self?.isReading = false
            self?.revision += 1
            await self?.findRepos(await reader.queries(), with: client)
            guard let self else { return }
            sweepTask = nil
            if sweepPending {
                sweepPending = false
                sweep(container: container)
            }
        }
    }

    private func findRepos(_ queries: [ToolQuery], with client: BoxToolsClient) async {
        let pending = queries.filter {
            let key = ToolMention.key($0.name)
            guard !failedNames.contains(key) else { return false }
            return entries[key].map { Date().timeIntervalSince($0.fetchedAt) > Self.maxAge } ?? true
        }
        let size = BoxToolsClient.maxReposPerRequest
        for start in stride(from: 0, to: pending.count, by: size) {
            if Task.isCancelled { return }
            let batch = Array(pending[start..<min(start + size, pending.count)])
            do {
                let found = try await client.repos(for: batch)
                if Task.isCancelled { return }
                for (query, repo) in zip(batch, found) {
                    let key = ToolMention.key(query.name)
                    entries[key] = Entry(repo: repo, fetchedAt: Date())
                    self.found[key] = repo
                }
                revision += 1
                try? JSONEncoder().encode(entries).write(to: Self.cacheURL)
            } catch where EmbeddingBackfill.isAboutTheSave(error) {
                // One of these names, not the box: leave them until the next launch.
                failedNames.formUnion(batch.map { ToolMention.key($0.name) })
            } catch {
                return
            }
        }
    }
}

/// The sweep's database half, off the main actor because it reads the whole library.
actor ToolsReader {
    private let container: ModelContainer
    private let client: BoxToolsClient
    /// Saves the box would not read even alone, left until the app relaunches.
    private let skipped: OSAllocatedUnfairLock<Set<String>>

    init(container: ModelContainer, client: BoxToolsClient, skipped: OSAllocatedUnfairLock<Set<String>>) {
        self.container = container
        self.client = client
        self.skipped = skipped
    }

    private func codingSaves(_ context: ModelContext) -> [Video] {
        (try? context.fetch(FetchDescriptor<Video>(
            predicate: #Predicate { $0.categoryRaw == "coding" },
            sortBy: [SortDescriptor(\.bookmarkedAt, order: .reverse)]))) ?? []
    }

    /// Batches of the box's size, saved as they land. A batch the box refuses over what it holds
    /// is sent again one save at a time, for the reason `EmbeddingBackfill.writeAbouts` gives.
    func run() async {
        let context = ModelContext(container)
        let skip = skipped.withLock { $0 }
        let pending = ToolsBackfill.pending(in: codingSaves(context)).filter { !skip.contains($0.videoID) }
        let size = BoxToolsClient.maxItemsPerRequest
        for start in stride(from: 0, to: pending.count, by: size) {
            if Task.isCancelled { return }
            let batch = Array(pending[start..<min(start + size, pending.count)])
            do {
                try await read(batch)
            } catch where EmbeddingBackfill.isAboutTheSave(error) && batch.count > 1 {
                var refused: [String] = []
                for video in batch {
                    do {
                        try await read([video])
                    } catch where EmbeddingBackfill.isAboutTheSave(error) {
                        refused.append(video.videoID)
                    } catch {
                        try? context.save()
                        return
                    }
                }
                try? context.save()
                // All of them refused says the box is failing, not the saves.
                guard refused.count < batch.count else { return }
                let ids = refused
                skipped.withLock { $0.formUnion(ids) }
            } catch {
                return
            }
            try? context.save()
        }
    }

    private func read(_ batch: [Video]) async throws {
        let answers = try await client.tools(in: batch.map(ToolsItem.init(video:)))
        for (video, tools) in zip(batch, answers) {
            video.toolsJSON = try? JSONEncoder().encode(tools)
            video.toolsRevision = BoxToolsClient.revision
        }
    }

    /// Every tool the library names, most recommended first, with the GitHub link a save gave.
    func queries() -> [ToolQuery] {
        let saves = codingSaves(ModelContext(container))
        var links: [String: String] = [:]
        for video in saves {
            let github = (video.codeNote?.links ?? []).filter { $0.host?.hasSuffix("github.com") == true }
            for tool in video.tools where links[tool.key] == nil {
                links[tool.key] = github.first { ToolMention.key($0.path).contains(tool.key) }?.absoluteString
            }
        }
        return ShelfTool.shelf(from: saves, repos: [:]).map {
            ToolQuery(name: $0.name, what: $0.what, link: links[$0.id])
        }
    }
}
