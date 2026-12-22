// CodeView.swift
//
// The Code tab. It opens on the tools its saves recommend (ToolsView); How-to, Ideas and All
// are the saves themselves. Coding saves are screencasts and talking heads, so Cook's photo
// wall would say nothing here — rows carry the tech tag and a link glyph with its count instead. Every row and the featured card push the save's page, so
// they all wear a chevron; the links live on that page. Built on Cook's bones: StashHeader,
// tag chips (TopicChip / TopicPicker over CodeData.techTags), a featured card for the newest
// save, month runs with the TimeRail.

import SwiftUI
import SwiftData
import TikTokBrainKit

struct CodeView: View {
    @Query(sort: \Video.bookmarkedAt, order: .reverse) private var videos: [Video]
    @State private var part = Part.tools
    @State private var focus: String?   // selected tech tag, under All; nil = all
    @State private var browsingTags = false
    private var center: PipelineCenter { PipelineCenter.shared }

    enum Part: String, CaseIterable {
        case tools = "Tools", howto = "How-to", ideas = "Ideas", all = "All saves"
    }

    private var saves: [Video] {
        videos.filter { !$0.needsLook && $0.category == .coding }
    }

    private func matches(_ video: Video) -> Bool {
        switch part {
        case .howto: return [.howto, .checklist].contains(video.codeNote?.shape)
        case .ideas: return video.codeNote?.shape == .explainer
        case .tools, .all: break
        }
        guard let focus else { return true }
        return video.codeNote?.techTags.contains(focus) ?? false
    }

    /// A chosen tag removes the rest rather than dimming them (see CookView.shown).
    private var shown: [Video] {
        saves.filter(matches)
    }

    /// Every tech tag across the shelf with how many saves carry it, most-used first.
    private var tags: [TopicCount] {
        var counts: [String: Int] = [:]
        for video in saves {
            for tag in video.codeNote?.techTags ?? [] { counts[tag, default: 0] += 1 }
        }
        return counts
            .map { TopicCount(name: $0.key, count: $0.value) }
            .sorted { ($0.count, $1.name) > ($1.count, $0.name) }
    }

    /// UI/UX is a subsection of Code, not a tag that has to earn its place: its chip leads the
    /// row as soon as one save carries it. The box's analysis prompt writes this exact tag.
    static let pinnedTag = "ui/ux"

    /// The pinned tag, then the most-used ones, five in all — plus whatever is in focus, which
    /// the picker may have set to something far down the tail (see CookView.rowTopics).
    static func rowTags(_ tags: [TopicCount], focus: String?) -> [TopicCount] {
        let pinned = tags.filter { $0.name == pinnedTag }
        let popular = tags.filter { $0.count >= TopicPicker.browseFloor && $0.name != pinnedTag }
        let head = Array((pinned + popular).prefix(5))
        guard let focus, !head.contains(where: { $0.name == focus }) else { return head }
        let selected = tags.first { $0.name == focus } ?? TopicCount(name: focus, count: 0)
        return [selected] + head.dropLast()
    }

    private var rowTags: [TopicCount] { Self.rowTags(tags, focus: focus) }

    #if DEBUG
    static func selfTest() -> Bool {
        let tags = [("ai", 40), ("python", 30), ("docker", 20), ("linux", 10), ("git", 5), ("ui/ux", 1), ("vim", 1)]
            .map { TopicCount(name: $0.0, count: $0.1) }
        return rowTags(tags, focus: nil).map(\.name) == ["ui/ux", "ai", "python", "docker", "linux"]   // one save is enough
            && rowTags(tags, focus: "vim").map(\.name) == ["vim", "ui/ux", "ai", "python", "docker"]   // a tail focus joins it
            && rowTags(Array(tags.prefix(5)), focus: nil).map(\.name) == ["ai", "python", "docker", "linux", "git"]
    }
    #endif

    private var trailing: String {
        guard part != .tools, shown.count != saves.count else { return counted(saves.count, "save") }
        return "\(shown.count) of \(saves.count)"
    }

    /// Rows after the featured card, in month runs so the time rail has something to jump to.
    private var runs: [MonthRun<Video>] {
        monthRuns(Array(shown.dropFirst())) { $0.bookmarkedAt }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                StashScrollView(tab: .code) {
                    VStack(alignment: .leading, spacing: 0) {
                        StashHeader(title: "Code", trailing: trailing)
                            .padding(.top, 8)
                        parts.padding(.top, 8)
                        if part == .tools {
                            CodeToolsSection(saves: saves)
                        } else {
                            if part == .all, !tags.isEmpty { chips }
                            if let featured = shown.first {
                                NavigationLink { VideoDetailView(video: featured) } label: { featuredCard(featured) }
                                    .buttonStyle(.stashPress)
                                    .padding(.top, 14)
                            }
                            if shown.isEmpty {
                                emptyState.padding(.top, 48)
                            } else {
                                rows
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, stashTabBarClearance)
                }
                .background(Color.stashBackground.ignoresSafeArea())
                .toolbar(.hidden, for: .navigationBar)
                // A tag tapped on a save's page (VideoDetailView) arrives as the focus here.
                .onChange(of: center.codeFocusCount, initial: true) { _, _ in
                    guard let tag = center.codeFocus else { return }
                    focus = tag
                    part = .all
                    center.codeFocus = nil
                }
                .overlay(alignment: .trailing) {
                    let entries = part == .tools ? [] : timeRailEntries(for: runs)
                    if entries.count >= 2 {
                        TimeRail(entries: entries, proxy: proxy)
                    }
                }
            }
        }
    }

    private var parts: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Part.allCases, id: \.self) { item in
                    TopicChip(label: item.rawValue, isOn: part == item) {
                        part = item
                        focus = nil
                    }
                }
            }
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                TopicChip(label: "All", isOn: focus == nil) { focus = nil }
                ForEach(rowTags) { tag in
                    // The pinned chip is a section name, so it is written as one.
                    TopicChip(label: tag.name == Self.pinnedTag ? "UI/UX" : tag.name, count: tag.count,
                              isOn: focus == tag.name) {
                        focus = focus == tag.name ? nil : tag.name
                    }
                }
                TopicChip(label: "More", symbol: "ellipsis", isOn: false) { browsingTags = true }
            }
        }
        .sheet(isPresented: $browsingTags) {
            TopicPicker(topics: tags, focus: $focus)
        }
    }

    /// Library's "Latest save" card, but the body line is the code note's summary and the
    /// foot carries tag chips — it reads like a changelog entry.
    private func featuredCard(_ video: Video) -> some View {
        let note = video.codeNote
        let summary = note.flatMap { $0.summary.isEmpty ? nil : $0.summary } ?? video.summary
        return VStack(alignment: .leading, spacing: 0) {
            Text(video.rowTitle)
                .font(.archivo(24, .heavy))
                .foregroundStyle(Color.stashOnAccent)
                .multilineTextAlignment(.leading)
            // What this card is and when, after the title it describes rather than over it.
            HStack {
                Micro(text: "Latest save, \(video.bookmarkedAt.formatted(.relative(presentation: .named)))",
                      size: 12, color: .stashOnAccent.opacity(0.8))
                Spacer()
                if let shelf = note?.shelfLabel {
                    Micro(text: shelf.sentenceCased, size: 12, color: .stashOnAccent.opacity(0.8))
                }
            }
            .padding(.top, 4)
            if !summary.isEmpty {
                Text(summary)
                    .font(.archivo(14, .semibold))
                    .foregroundStyle(Color.stashOnAccent.opacity(0.8))
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .padding(.top, 4)
            }
            HStack(spacing: 6) {
                ForEach((note?.techTags ?? []).prefix(2), id: \.self) { tag in
                    Micro(text: tag, size: 11, color: .stashOnAccent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().strokeBorder(Color.stashOnAccent.opacity(0.5), lineWidth: 1.2))
                }
                Spacer()
                // The card opens the save's page inside Stash, so it is a chevron.
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.stashOnAccent)
                    .frame(width: 32, height: 32)
                    .background(Circle().strokeBorder(Color.stashOnAccent.opacity(0.6), lineWidth: 1.5))
            }
            .padding(.top, 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .stashArtCard(fill: .categoryCoding, art: video.thumbnailURL)
    }

    private var rows: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(runs) { run in
                Micro(text: run.title, size: 12, color: .stashInk.opacity(0.62))
                    .padding(.top, 18)
                    .padding(.bottom, 4)
                    .id(run.id)
                ForEach(run.items, id: \.videoID) { video in
                    NavigationLink { VideoDetailView(video: video) } label: { CodeRow(video: video) }
                        .buttonStyle(.stashPress)
                    Divider().overlay(Color.stashInk.opacity(0.12))
                }
            }
        }
        .animation(.stash(.easeOut(duration: 0.35)), value: focus)
    }

    private var emptyState: some View {
        StashEmptyState(
            symbol: Category.coding.symbol,
            tint: .categoryCoding,
            title: saves.isEmpty ? "Nothing in code yet" : "Nothing here yet",
            message: !saves.isEmpty
                ? "None of your code saves is one of these. They are all under All saves."
                : videos.isEmpty
                ? "Coding saves land here, links first, once your favorites are in."
                : "None of your saves came back as code yet. The shelf fills as they are analyzed.",
            offersImport: videos.isEmpty
        )
    }
}

// MARK: - Row

/// Compact row: the first tech tag in green, then what the save holds — "checklist · 20",
/// "6 tools" — falling back to the author when the save has nothing else to say. A green link
/// glyph with its count says the save carries links; the row itself pushes the save's page,
/// which is where those links are, so its glyph is a chevron.
private struct CodeRow: View {
    let video: Video

    var body: some View {
        let note = video.codeNote
        let tag = note?.techTags.first
        let links = note?.links.count ?? 0
        HStack(spacing: 12) {
            Thumbnail(url: video.thumbnailURL, category: .coding, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(video.rowTitle)
                    .font(.archivo(15, .bold))
                    .foregroundStyle(Color.stashInk)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if let tag {
                        Micro(text: tag, size: 12, color: .categoryCoding)
                    }
                    let meta = meta(label: note?.shelfLabel, tagged: tag != nil)
                    if !meta.isEmpty {
                        Text(meta)
                            .font(.archivo(12))
                            .foregroundStyle(Color.stashInk.opacity(0.62))
                            .lineLimit(1)
                    }
                    if links > 0 { linkMark(links) }
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.stashInk.opacity(0.4))
        }
        .padding(.vertical, 8)
    }

    /// "Carries links" is a property of the save, not a door out of the app — a glyph, never
    /// the outbound arrow.
    private func linkMark(_ links: Int) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "link").font(.system(size: 9, weight: .bold))
            Text("\(links)").font(.archivo(12))
        }
        .foregroundStyle(Color.categoryCoding)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(links) link\(links == 1 ? "" : "s")")
    }

    private func meta(label: String?, tagged: Bool) -> String {
        let tail: String
        if let label {
            tail = label
        } else if !video.author.isEmpty {
            tail = "@\(video.author)"
        } else {
            return ""
        }
        return tagged ? "· \(tail)" : tail
    }
}

#Preview {
    CodeView()
        .modelContainer(SampleData.previewContainer)
}
