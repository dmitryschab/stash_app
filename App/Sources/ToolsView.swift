// ToolsView.swift
//
// The Code tab's first section: the tools its saves recommend, merged across videos. The most
// recommended one leads in a forest card, then the ones named by more than one person, then a
// way in by what you need to do. Each row opens the tool's own page, which says what every
// creator said about it, how it is installed, and lets you keep or dismiss it.

import SwiftUI
import SwiftData
import TikTokBrainKit

extension ToolMention.Job {
    /// The question's answer on the Code screen: what you would be doing, not a tag.
    var label: String {
        switch self {
        case .design: "UI/UX: make it look good"
        case .coding: "Write and check code"
        case .agents: "Get more out of AI agents"
        case .memory: "Give an agent a memory"
        case .data: "Collect and read data"
        case .local: "Run AI on your own machine"
        case .automation: "Connect apps together"
        case .system: "Set up your computer"
        case .other: "Everything else"
        }
    }
}

// MARK: - The section

struct CodeToolsSection: View {
    /// Coding saves, newest first.
    let saves: [Video]

    @State private var shelf: [ShelfTool] = []
    private var store: ToolStore { ToolStore.shared }

    /// What the shelf is built from: rebuilding decodes every save's tools, so it happens when
    /// one of these moves rather than on every render.
    private struct Inputs: Hashable {
        let saves: Int
        let read: Int
        let answers: Int
        let isSample: Bool
    }

    private var inputs: Inputs {
        Inputs(saves: saves.count, read: saves.lazy.filter { $0.toolsJSON != nil }.count,
               answers: store.revision, isSample: StashSession.shared.isSampleLibrary)
    }

    /// Dismissed tools leave this screen; their saves still lead to them.
    private var tools: [ShelfTool] { shelf.filter { store.state(of: $0) != .notForMe } }

    /// The card is a suggestion, so it skips what you already use and what nobody maintains.
    static func hero(in tools: [ShelfTool], state: (ShelfTool) -> ToolState?) -> ShelfTool? {
        let open = tools.filter { state($0) != .using && $0.repo?.archived != true }
        // Something you can install beats a bigger name with nothing to do next.
        return open.first { $0.people > 1 && $0.repo?.install.isEmpty == false } ?? open.first
    }

    #if DEBUG
    static func selfTest() -> Bool {
        func tool(_ name: String, people: Int, install: String = "", archived: Bool = false) -> ShelfTool {
            let saves = (0..<people).map { index in
                let video = Video(videoID: "\(name)\(index)", url: URL(string: "https://x.y")!, bookmarkedAt: .now)
                video.author = "\(index)"
                video.toolsJSON = try? JSONEncoder().encode([ToolMention(name: name)])
                return video
            }
            let repo = ToolRepo(fullName: "a/\(name)", url: URL(string: "https://x.y")!, archived: archived, install: install)
            return ShelfTool.shelf(from: saves, repos: [ToolMention.key(name): repo])[0]
        }
        let big = tool("big", people: 5), handy = tool("handy", people: 3, install: "npx handy")
        let gone = tool("gone", people: 9, install: "npx gone", archived: true)
        return hero(in: [gone, big, handy], state: { _ in nil })?.name == "handy"
            && hero(in: [big, handy], state: { $0.name == "handy" ? .using : nil })?.name == "big"
            && hero(in: [], state: { _ in nil }) == nil
    }
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if tools.isEmpty {
                emptyState.padding(.top, 48)
            } else {
                let hero = Self.hero(in: tools, state: store.state)
                if let hero { ToolHeroCard(tool: hero).padding(.top, 14) }
                let repeated = tools.filter { $0.people > 1 && $0.id != hero?.id }.prefix(5)
                if !repeated.isEmpty {
                    heading("Named more than once")
                    ForEach(repeated) { ToolRow(tool: $0) }
                }
                heading("What do you need to do?")
                ForEach(ToolMention.Job.allCases, id: \.self) { job in
                    let matching = tools.filter { $0.job == job }
                    if !matching.isEmpty { jobRow(job, matching) }
                }
                let archived = tools.filter { $0.repo?.archived == true }
                if !archived.isEmpty { archivedCard(archived) }
            }
        }
        .onChange(of: inputs, initial: true) { _, _ in
            shelf = ShelfTool.shelf(from: saves, repos: store.repos)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.archivo(19, .heavy))
            .foregroundStyle(Color.stashInk)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, StashSpacing.group)
            .padding(.bottom, 4)
    }

    private func jobRow(_ job: ToolMention.Job, _ tools: [ShelfTool]) -> some View {
        ToolLine(title: job.label, detail: tools.prefix(4).map(\.name).joined(separator: ", ")) {
            ToolListView(title: job.label, tools: tools)
        } trailing: {
            Text("\(tools.count)").font(.archivo(13, .semibold)).foregroundStyle(Color.stashInk.opacity(0.62))
        }
    }

    private func archivedCard(_ tools: [ShelfTool]) -> some View {
        NavigationLink { ToolListView(title: "No longer maintained", tools: tools) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(tools.count == 1 ? "1 tool here is no longer maintained"
                                      : "\(tools.count) tools here are no longer maintained")
                    .font(.archivo(15, .bold))
                Text("\(tools.map(\.name).formatted(.list(type: .and))) may still run, but nobody is fixing \(tools.count == 1 ? "it" : "them").")
                    .font(.archivo(13))
                    .foregroundStyle(Color.stashInk.opacity(0.62))
            }
            .foregroundStyle(Color.stashInk)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .stashOutlineCard()
        }
        .buttonStyle(.stashPress)
        .padding(.top, StashSpacing.group)
    }

    private var emptyState: some View {
        let unread = saves.contains { $0.toolsRevision == 0 }
        return StashEmptyState(
            symbol: "wrench.and.screwdriver",
            tint: .categoryCoding,
            title: saves.isEmpty ? "Nothing in code yet" : unread ? "Looking for tools" : "No tools yet",
            message: saves.isEmpty
                ? "Tools from your coding saves land here once your favorites are in."
                : unread ? "Stash is reading your code saves for the tools they recommend. They appear here as they are found."
                : "None of your code saves recommends a tool. They are all under All saves.",
            offersImport: saves.isEmpty
        )
    }
}

// MARK: - Rows

/// Title over detail, pushing `destination`: the one row shape every tool list uses.
struct ToolLine<Destination: View, Trailing: View>: View {
    let title: String
    let detail: String
    /// Off when something belonging to the row follows it; the caller then draws the line.
    var divided = true
    @ViewBuilder let destination: () -> Destination
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.archivo(16, .bold))
                        .foregroundStyle(Color.stashInk)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.archivo(13))
                            .foregroundStyle(Color.stashInk.opacity(0.62))
                            .lineLimit(2)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                trailing()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.stashInk.opacity(0.4))
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.stashPress)
        if divided { Divider().overlay(Color.stashInk.opacity(0.12)) }
    }
}

struct ToolRow: View {
    let tool: ShelfTool

    var body: some View {
        ToolLine(title: tool.name, detail: tool.what.sentenceCased) {
            ToolDetailView(nameKey: tool.nameKeys.min() ?? tool.id)
        } trailing: {
            if tool.mentions.count > 1 {
                Text(counted(tool.mentions.count, "save"))
                    .font(.archivo(13, .bold))
                    .foregroundStyle(Color.categoryCoding)
            } else if let repo = tool.repo {
                ToolStars(count: repo.stars)
            }
        }
    }
}

struct ToolStars: View {
    let count: Int

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "star").font(.system(size: 10, weight: .bold))
            Text(count.formatted(.number.notation(.compactName))).font(.archivo(13, .semibold))
        }
        .foregroundStyle(Color.stashInk.opacity(0.62))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count.formatted()) stars on GitHub")
    }
}

/// The command and its Copy button. Copying is the point: Universal Clipboard carries it to the
/// Mac the command is for.
struct InstallLine: View {
    let command: String
    /// Drawn on a jewel card rather than on the page.
    var onJewel = false
    @State private var copied = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Beside the button, a command at the largest text sizes breaks after every word.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Text(command)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(onJewel ? Color.stashOnAccent : .stashInk)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            CopyButton(text: command, copied: $copied) {
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.archivo(14, .bold))
                    .foregroundStyle(onJewel ? Color.stashInk : .stashOnInk)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(onJewel ? Color.stashBackground : .stashInk,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .accessibilityLabel(copied ? "Copied" : "Copy the install command")
        }
        .padding(4)
        .padding(.leading, 10)
        .padding(.top, typeSize.isAccessibilitySize ? 8 : 0)
        .background {
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            if onJewel { shape.fill(Color.stashInk.opacity(0.22)) } else { shape.strokeBorder(Color.stashInk, lineWidth: 1.5) }
        }
    }
}

/// Puts text on the clipboard and says so for two seconds.
struct CopyButton<Label: View>: View {
    let text: String
    @Binding var copied: Bool
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            copied = true
        } label: { label() }
            .buttonStyle(.stashPress)
            .sensoryFeedback(.success, trigger: copied) { _, now in now }
            .task(id: copied) {
                guard copied, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
                copied = false
            }
    }
}

private struct ToolHeroCard: View {
    let tool: ShelfTool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            NavigationLink { ToolDetailView(nameKey: tool.nameKeys.min() ?? tool.id) } label: {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Micro(text: tool.people > 1 ? "\(tool.people) people told you about this" : "Your latest find",
                              size: 13, color: .stashOnAccent)
                        Text(tool.name).font(.archivo(30, .heavy))
                        if !tool.what.isEmpty { Text(tool.what.sentenceCased).font(.archivo(14)) }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 15, weight: .bold))
                }
                .foregroundStyle(Color.stashOnAccent)
                .contentShape(Rectangle())
            }
            .buttonStyle(.stashPress)
            if let install = tool.repo?.install, !install.isEmpty { InstallLine(command: install, onJewel: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .stashCard(fill: .categoryCoding)
    }
}

// MARK: - A list of tools

struct ToolListView: View {
    let title: String
    let tools: [ShelfTool]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StashBackButton().padding(.top, 8)
                Text(title)
                    .font(.archivo(30, .heavy))
                    .foregroundStyle(Color.stashInk)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.vertical, 10)
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(tools) { ToolRow(tool: $0) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, stashTabBarClearance)
        }
        .background(Color.stashBackground.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}

// MARK: - One tool

struct ToolDetailView: View {
    /// Any of the tool's names; its row may merge with another while this page is open.
    let nameKey: String

    @Query(filter: #Predicate<Video> { $0.categoryRaw == "coding" },
           sort: \Video.bookmarkedAt, order: .reverse) private var saves: [Video]
    private var store: ToolStore { ToolStore.shared }

    var body: some View {
        // ponytail: merged on each render of this one page; cache it if a library of thousands drags.
        let shelf = ShelfTool.shelf(from: saves, repos: store.repos)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StashBackButton().padding(.top, 8)
                if let tool = shelf.first(where: { $0.nameKeys.contains(nameKey) }) {
                    page(tool, alongside: Self.alongside(tool, in: shelf))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, stashTabBarClearance)
        }
        .background(Color.stashBackground.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    /// The tools most often in the same videos.
    private static func alongside(_ tool: ShelfTool, in shelf: [ShelfTool]) -> [(tool: ShelfTool, videos: Int)] {
        let ids = Set(tool.mentions.map(\.video.videoID))
        return shelf.filter { $0.id != tool.id }
            .map { other in (tool: other, videos: other.mentions.filter { ids.contains($0.video.videoID) }.count) }
            .filter { $0.videos > 0 }
            .sorted { $0.videos > $1.videos }
            .prefix(3).map { $0 }
    }

    @ViewBuilder
    private func page(_ tool: ShelfTool, alongside: [(tool: ShelfTool, videos: Int)]) -> some View {
        Text(tool.name)
            .font(.archivo(34, .heavy))
            .foregroundStyle(Color.stashInk)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 10)
        if !tool.what.isEmpty {
            Text(tool.what.sentenceCased)
                .font(.archivo(15))
                .foregroundStyle(Color.stashInk)
                .padding(.top, 4)
        }
        if let repo = tool.repo { facts(repo).padding(.top, 10) }
        if let repo = tool.repo, !repo.install.isEmpty {
            InstallLine(command: repo.install).padding(.top, 18)
            Text("From \(repo.fullName) on GitHub. Copy here, paste on your computer.")
                .font(.archivo(13))
                .foregroundStyle(Color.stashInk.opacity(0.62))
                .padding(.top, 8)
        }
        choices(tool).padding(.top, 18)
        heading("What they said", counted(tool.mentions.count, "video"))
        ForEach(tool.mentions, id: \.video.videoID) { mention in
            ToolLine(title: mention.video.author.isEmpty ? mention.video.rowTitle : "@\(mention.video.author)",
                     detail: mention.said) {
                VideoDetailView(video: mention.video)
            } trailing: { EmptyView() }
        }
        if !alongside.isEmpty {
            heading("Shown alongside it", "")
            ForEach(alongside, id: \.tool.id) { ToolRow(tool: $0.tool) }
        }
        openButton(tool).padding(.top, StashSpacing.group)
    }

    private func heading(_ text: String, _ trailing: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(.archivo(19, .heavy)).foregroundStyle(Color.stashInk)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Micro(text: trailing, size: 12)
        }
        .padding(.top, StashSpacing.group)
        .padding(.bottom, 4)
    }

    private func facts(_ repo: ToolRepo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                ToolStars(count: repo.stars)
                if !repo.license.isEmpty { Micro(text: repo.license, size: 13) }
                if let pushed = try? Date(repo.pushedAt, strategy: .iso8601) {
                    Micro(text: "Updated \(pushed.formatted(.dateTime.month(.abbreviated).year()))", size: 13)
                }
            }
            if repo.archived {
                Micro(text: "No longer maintained: its owners archived it.", size: 13, color: .categoryRecipe)
            }
        }
    }

    private func choices(_ tool: ShelfTool) -> some View {
        let current = store.state(of: tool)
        return HStack(spacing: 0) {
            ForEach(ToolState.allCases, id: \.self) { state in
                let on = current == state
                Button { store.set(on ? nil : state, for: tool) } label: {
                    Text(state.label)
                        .font(.archivo(14, .bold))
                        .foregroundStyle(on ? Color.stashOnInk : .stashInk)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background { if on { Capsule().fill(Color.stashInk) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.stashPress)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .overlay(Capsule().strokeBorder(Color.stashInk, lineWidth: 1.5))
    }

    /// Its repository, else a link one of its videos gave for it, else a search for it.
    private func openButton(_ tool: ShelfTool) -> some View {
        let stated = tool.mentions.lazy
            .flatMap { $0.video.codeNote?.links ?? [] }
            .first { link in tool.nameKeys.contains { ToolMention.key(link.absoluteString).contains($0) } }
        var search = URLComponents(string: "https://duckduckgo.com/")!
        search.queryItems = [URLQueryItem(name: "q", value: "\(tool.name) \(tool.what)")]
        let (label, url) = tool.repo.map { ("Open on GitHub", $0.url) }
            ?? stated.map { ("Open its website", $0) } ?? ("Search the web", search.url!)
        return Link(destination: url) {
            HStack(spacing: 8) {
                Text(label).font(.archivo(17, .heavy))
                Image(systemName: "arrow.up.right").font(.system(size: 14, weight: .bold))
            }
            .foregroundStyle(Color.stashOnInk)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(Color.stashInk, in: Capsule())
        }
    }
}

// MARK: - On a save's page

/// The tools one save names, each with its install line: what the save was for. When the creator
/// kept the links behind a comment, says they were found without one.
struct SaveToolsSection: View {
    let video: Video
    @State private var copiedAll = false

    var body: some View {
        let repos = ToolStore.shared.repos
        let tools = video.tools
        let found = tools.filter { repos[$0.key] != nil }.count
        let installs = tools.compactMap { repos[$0.key]?.install }.filter { !$0.isEmpty }
        VStack(alignment: .leading, spacing: 0) {
            if let gate = video.commentGate, found > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No need to comment “\(gate)”").font(.archivo(17, .heavy))
                    Text(Self.foundLine(found, of: tools.count)).font(.archivo(14))
                }
                .foregroundStyle(Color.stashInk)
                .frame(maxWidth: .infinity, alignment: .leading)
                .stashOutlineCard()
                .padding(.top, 12)
            }
            Micro(text: tools.count == 1 ? "The tool" : "\(tools.count) tools", size: 13, color: .categoryCoding)
                .padding(.top, 34)
            ForEach(tools, id: \.key) { tool in
                ToolLine(title: tool.name, detail: (tool.said.isEmpty ? tool.what : tool.said).sentenceCased, divided: false) {
                    ToolDetailView(nameKey: tool.key)
                } trailing: {
                    if let repo = repos[tool.key] { ToolStars(count: repo.stars) }
                }
                if let install = repos[tool.key]?.install, !install.isEmpty {
                    InstallLine(command: install).padding(.bottom, 14)
                }
                Divider().overlay(Color.stashInk.opacity(0.12))
            }
            if installs.count > 1 {
                CopyButton(text: installs.joined(separator: "\n"), copied: $copiedAll) {
                    Text(copiedAll ? "Copied" : "Copy all \(installs.count) commands")
                        .font(.archivo(17, .heavy))
                        .foregroundStyle(Color.stashOnInk)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Color.stashInk, in: Capsule())
                }
                .padding(.top, 14)
            }
        }
    }

    static func foundLine(_ found: Int, of total: Int) -> String {
        if found < total { return "The links are kept behind a comment. Stash found \(found) of \(total)." }
        return total == 1 ? "The link is kept behind a comment. Stash found it."
                          : "The links are kept behind a comment. Stash found all \(total)."
    }
}
