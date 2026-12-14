// LibraryView.swift
//
// The Library tab as a desk: STASH header, then one scroll over intent shelves — To watch,
// To try, To buy, Moodboard, Reference — each shaped like its content (poster strips for the
// watchable, rows for the doable, a wall for the lookable), plus the shared "needs a look"
// pile. Import/pipeline lives behind the header's import button, Settings — account deletion,
// data export, legal — behind its gear.
//
// The desk replaced the category pills after measuring the real 855-save library: two shelves
// held ~480 saves while four pills pointed at fewer than 16 each, and the biggest shelf was
// text-dense Tech while the mid shelves (film, home, style) were visual — one flat row list
// fit none of them. Intent comes from `SaveIntent.classify`, derived on the fly from the
// analysis; categories still exist underneath (rows keep their tints, `libraryShelves` still
// scopes what this tab owns), they just stopped being the navigation.

import SwiftUI
import SwiftData
import TikTokBrainKit

struct LibraryView: View {
    /// The category shelves this library is responsible for, passed in because it depends on
    /// which sections the pill is currently showing — Library takes back the ones switched
    /// off. See `libraryShelves(visible:)`.
    let shelves: [Category]
    /// False when the Haul tab is on the pill and owns the buys — the same take-back rule,
    /// one payload over. A buys-carrying save then files by its next intent instead.
    let includeBuyShelf: Bool

    // Spelled out because `@Query private var videos` makes the synthesized memberwise
    // initializer private, and RootView is in another file.
    init(shelves: [Category] = libraryShelves(visible: TabSlots.fallback),
         includeBuyShelf: Bool = false) {
        self.shelves = shelves
        self.includeBuyShelf = includeBuyShelf
    }

    @Query(sort: \Video.bookmarkedAt, order: .reverse) private var videos: [Video]
    @State private var showSettings = false
    // Drives the incoming-share card; observed the same way RootView observes the sync pill.
    // `@Bindable` because the shell's status pill routes here through `importRouteRequested`,
    // and `.navigationDestination(isPresented:)` needs that flag as a two-way binding.
    @Bindable private var center = PipelineCenter.shared

    var body: some View {
        NavigationStack {
            StashScrollView(tab: .library) {
                VStack(alignment: .leading, spacing: 0) {
                    header

                    if !center.pendingShares.isEmpty {
                        IncomingShareCard(shares: center.pendingShares)
                            .padding(.top, 14)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    // Read once per render: each is a pass over the library with a JSON decode
                    // per save, and the desk used to ask for them five times per body — on
                    // every save the pipeline wrote while an import was running.
                    let desked = self.desked, buyPicks = self.buyPicks
                    if desked.isEmpty && buyPicks.isEmpty {
                        emptyState.padding(.top, 48)
                    } else {
                        justSaved
                        desk(desked, buyPicks)
                    }

                    needsLookSection
                }
                .padding(.horizontal, 20)
                .padding(.bottom, stashTabBarClearance)
                .animation(.stash(.spring(duration: 0.45, bounce: 0)), value: center.pendingShares)
            }
            .background(Color.stashBackground.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            // The one way into Import: the shell's status pill has no screen of its own to push
            // from, so it raises a flag and the tab that owns Import answers it — and the header
            // capsule raises the same flag, so the pill cannot stack a second Import on the
            // first. SwiftUI writes the binding back to false when the push is popped, which is
            // what keeps it from firing twice.
            .navigationDestination(isPresented: $center.importRouteRequested) { ImportView() }
            .sheet(isPresented: $showSettings) { SettingsView() }
        }
    }

    // MARK: - Data

    /// Every save on this tab's shelves, filed by intent. Classified on the fly — intent is
    /// derived, so the rules can move without touching stored data.
    private var desked: [SaveIntent: [Video]] {
        let scope = Set(shelves)
        var out: [SaveIntent: [Video]] = [:]
        for video in videos where !video.needsLook && !video.isGuessed {
            guard let category = video.category, scope.contains(category) else { continue }
            let intent = SaveIntent.classify(category: category, topics: video.topics,
                                             hasBuys: !video.buys.isEmpty,
                                             includeBuy: includeBuyShelf)
            out[intent, default: []].append(video)
        }
        return out
    }

    /// The three newest saves across every shelf, so the tab opens on what you just added
    /// before it opens on the desk. `videos` is already newest-first.
    private var justSavedVideos: [Video] {
        let scope = Set(shelves)
        return Array(videos.lazy.filter { video in
            guard !video.needsLook, !video.isGuessed, let category = video.category else { return false }
            return scope.contains(category)
        }.prefix(3))
    }

    @ViewBuilder
    private var justSaved: some View {
        let newest = justSavedVideos
        if !newest.isEmpty {
            Micro(text: "Just saved", size: 12, color: .stashInk)
                .frame(height: 44)
                .padding(.top, 16)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(newest.enumerated()), id: \.element.videoID) { index, video in
                    if index > 0 { Divider().overlay(Color.stashInk.opacity(0.12)) }
                    NavigationLink { VideoDetailView(video: video) } label: {
                        JustSavedRow(video: video, intent: SaveIntent.classify(
                            category: video.category ?? .other, topics: video.topics,
                            hasBuys: !video.buys.isEmpty, includeBuy: includeBuyShelf))
                    }
                    .buttonStyle(.stashPress)
                }
            }
        }
    }

    /// Guessed rows per desk: a category and nothing else, which is exactly what
    /// `SaveIntent.classify` files on when topics are empty. Drawn as skeletons, never as rows.
    private var guessedByIntent: [SaveIntent: Int] {
        // Only while an import is sorting: outside one a guessed row is a save the fast pass
        // never finished, and a shimmer nobody can open is not how to show that.
        guard center.isShapingLibrary else { return [:] }
        let scope = Set(shelves)
        var out: [SaveIntent: Int] = [:]
        for video in videos where video.isGuessed && !video.unavailable {
            guard let category = video.category, scope.contains(category) else { continue }
            let intent = SaveIntent.classify(category: category, topics: [], hasBuys: false,
                                             includeBuy: includeBuyShelf)
            out[intent, default: 0] += 1
        }
        return out
    }

    /// Skeleton rows owed to a desk: guessed rows already here, plus what the map still expects.
    private func sorting(_ intent: SaveIntent) -> Int {
        (guessedByIntent[intent] ?? 0) + center.expected(intent, includeBuy: includeBuyShelf, shelves: shelves)
    }

    private func sortingShelf(_ intent: SaveIntent) -> some View {
        SkeletonShelf(count: sorting(intent), tint: intent.deskTint, symbol: intent.deskSymbol)
    }

    /// A desk with nothing landed yet, named so the skeletons under it read as a shelf.
    private func sortingHeader(_ intent: SaveIntent) -> some View {
        Micro(text: "\(intent.deskTitle) · sorting", size: 12, color: intent.deskTint)
            .frame(height: 44)
            .padding(.top, 16)
    }

    /// The buy shelf's unit is a pick, not a video, and it is cross-category on purpose —
    /// exactly Haul's query, shown here only while Haul has no tab of its own.
    private var buyPicks: [(video: Video, pick: BuyPick, index: Int)] {
        guard includeBuyShelf else { return [] }
        return videos.filter { !$0.needsLook }.flatMap { video in
            video.buys.enumerated().map { (video, $1, $0) }
        }
    }

    /// In-flight shares are excluded: until the fast pass classifies them, the incoming card
    /// at the top is their representation — a second "Not classified yet" row would show the
    /// same save twice.
    /// Archived saves are excluded too — they live in Settings › Archive.
    private var needsLook: [Video] {
        let inFlight = center.pendingShareVideoIDs
        return videos.filter { $0.needsLook && !$0.isArchived && !inFlight.contains($0.videoID) }
    }

    // MARK: - Header

    /// The three doors out of the desk, as one labelled row under the title.
    ///
    /// They were 38 pt unlabelled circles in the top-right corner: under the thumb's reach,
    /// under the 44 pt floor, and — for Import, the app's core action — legible only to
    /// whoever already knew the glyph. A capsule that says its own name costs one row.
    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            StashWordmarkRow(trailing: counted(videos.count, "save"))
            Text("Library")
                .font(.archivo(40, .heavy))
                // One word, one line: at the largest text sizes the title shrinks to fit before it breaks.
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(Color.stashInk)
            // A wrap, not a row: at the accessibility text sizes three capsules outgrow the
            // width, and a row squeezed them until "IMPORT" broke mid-word.
            FlexibleWrap(spacing: 8) {
                // Raises the same flag the shell's status pill does rather than pushing on its
                // own: two doors into one stack meant tapping the pill while Import was already
                // showing pushed a second copy over the first.
                Button { center.importRouteRequested = true } label: {
                    headerAction("Import", symbol: "square.and.arrow.down", primary: true)
                }
                .buttonStyle(.stashPress)
                .accessibilityLabel("Import")
                // Mind map lives here rather than in the tab bar — it is a view of this library.
                NavigationLink { MindMapView() } label: {
                    headerAction("Map", symbol: "circle.hexagongrid.fill")
                }
                .buttonStyle(.stashPress)
                .accessibilityLabel("Mind map")
                // Delete account and Export my data live in Settings, and guideline
                // 5.1.1(v) asks for a deletion path the user can actually find. Behind
                // the Import screen's gear it was two unlabelled icons deep, on a screen
                // called "Import" — present, but not findable. This is the only top-level
                // entry point; the Import one stays where the box config already is.
                Button { showSettings = true } label: {
                    headerAction("Settings", symbol: "gearshape")
                }
                .buttonStyle(.stashPress)
                .accessibilityLabel("Settings")
            }
            .padding(.top, 4)
        }
        .padding(.top, 8)
    }

    /// Import is the app's core action, so it is the one filled capsule; the other two doors
    /// stay outlined and quieter beside it.
    private func headerAction(_ label: String, symbol: String, primary: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
            Micro(text: label, size: 12, color: primary ? .stashOnInk : .stashInk)
        }
        .foregroundStyle(primary ? Color.stashOnInk : Color.stashInk)
        .padding(.horizontal, primary ? 16 : 12)
        .frame(height: 44)
        .background {
            if primary { Capsule().fill(Color.stashInk) }
            else { Capsule().strokeBorder(Color.stashInk.opacity(0.35), lineWidth: 1.5) }
        }
        .contentShape(Capsule())
    }

    // MARK: - The desk

    /// Fixed order, not biggest-first: a desk sorts by urgency of use — things to act on
    /// first, the archive last — and a stable order is what makes shelves findable by thumb.
    @ViewBuilder
    private func desk(_ desked: [SaveIntent: [Video]],
                      _ buyPicks: [(video: Video, pick: BuyPick, index: Int)]) -> some View {
        // Under every desk, the rows still being sorted; a desk with nothing landed yet gets a
        // bare header so its skeletons read as a shelf. Buys get none — a buy is a pick inside
        // a save, and the map knows nothing about picks.
        if let watch = desked[.watch] { watchShelf(watch) } else if sorting(.watch) > 0 { sortingHeader(.watch) }
        sortingShelf(.watch)
        if let doable = desked[.tryIt] { rowShelf(.tryIt, doable, badge: "Try it") } else if sorting(.tryIt) > 0 { sortingHeader(.tryIt) }
        sortingShelf(.tryIt)
        if !buyPicks.isEmpty { buyShelf(buyPicks) }
        if let mood = desked[.mood] { moodShelf(mood) } else if sorting(.mood) > 0 { sortingHeader(.mood) }
        sortingShelf(.mood)
        if let reference = desked[.reference] { rowShelf(.reference, reference) } else if sorting(.reference) > 0 { sortingHeader(.reference) }
        sortingShelf(.reference)
    }

    /// The shelf's name, its size, and the only door past its cap.
    ///
    /// That door used to be the word "all ›" — about 35×11 pt of hit area for the one control
    /// that reaches the other eight hundred saves. It is now a capsule that says how many are
    /// behind it, in a 44 pt row; the row gives back the height the capsule takes, so the
    /// header's top gap drops from 24 to 16 and the desk's rhythm is unchanged.
    private func shelfHeader(_ title: String, count: Int, tint: Color,
                             @ViewBuilder destination: @escaping () -> some View) -> some View {
        HStack(alignment: .center, spacing: 6) {
            // Colour marks the shelf; it no longer fills it. The name is the only tint left
            // here, and the capsule beside it carries the count.
            Micro(text: title, size: 12, color: tint.asType)
            Spacer()
            NavigationLink { destination() } label: {
                HStack(spacing: 4) {
                    Micro(text: "All \(count)", size: 11)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.stashInk.opacity(0.62))
                }
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Capsule().strokeBorder(Color.stashInk.opacity(0.28), lineWidth: 1.2))
                .minTapTarget()
            }
            .buttonStyle(.stashPress)
            .accessibilityLabel("All \(count) \(title.lowercased()) saves")
        }
        .frame(height: 44)
        .padding(.top, 16)
    }

    /// The watchable, as a poster rail — the one shelf whose saves are chosen by look.
    @ViewBuilder
    private func watchShelf(_ shelf: [Video]) -> some View {
        let intent = SaveIntent.watch
        shelfHeader(intent.deskTitle, count: shelf.count, tint: intent.deskTint) {
            IntentListView(title: intent.deskTitle, tint: intent.deskTint, videos: shelf)
        }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(shelf.prefix(12), id: \.videoID) { video in
                    NavigationLink { VideoDetailView(video: video) } label: {
                        PosterCard(video: video)
                    }
                    .buttonStyle(.stashPress)
                }
            }
        }
        .padding(.top, 8)
    }

    /// The doable and the archive share one shape: compact rows, three deep, the rest behind
    /// "all ›". `badge` marks the doable rows — the shelf that is a to-do list says so.
    @ViewBuilder
    private func rowShelf(_ intent: SaveIntent, _ shelf: [Video], badge: String? = nil) -> some View {
        shelfHeader(intent.deskTitle, count: shelf.count, tint: intent.deskTint) {
            IntentListView(title: intent.deskTitle, tint: intent.deskTint, videos: shelf)
        }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shelf.prefix(3).enumerated()), id: \.element.videoID) { index, video in
                if index > 0 { Divider().overlay(Color.stashInk.opacity(0.12)) }
                NavigationLink { VideoDetailView(video: video) } label: {
                    LibraryRow(video: video, tint: intent.deskTint, badge: badge,
                               badgeTint: intent.deskTint)
                }
                .buttonStyle(.stashPress)
            }
        }
        .padding(.top, 2)
    }

    /// Picks wearing prices: the stated one, or the checked one once the pick page has looked
    /// it up (cache-only here — a shelf row never spends a lookup).
    @ViewBuilder
    private func buyShelf(_ picks: [(video: Video, pick: BuyPick, index: Int)]) -> some View {
        let intent = SaveIntent.buy
        shelfHeader(intent.deskTitle, count: picks.count, tint: intent.deskTint) {
            BuyListView(picks: picks)
        }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(picks.prefix(3).enumerated()), id: \.offset) { index, item in
                if index > 0 { Divider().overlay(Color.stashInk.opacity(0.12)) }
                BuyShelfRow(video: item.video, pick: item.pick, pickIndex: item.index)
            }
        }
        .padding(.top, 2)
    }

    /// The lookable, two-up — a wall, not a list, because these saves are their pictures.
    @ViewBuilder
    private func moodShelf(_ shelf: [Video]) -> some View {
        let intent = SaveIntent.mood
        shelfHeader(intent.deskTitle, count: shelf.count, tint: intent.deskTint) {
            IntentListView(title: intent.deskTitle, tint: intent.deskTint, videos: shelf)
        }
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                  spacing: 8) {
            ForEach(shelf.prefix(4), id: \.videoID) { video in
                NavigationLink { VideoDetailView(video: video) } label: {
                    MoodTile(video: video)
                }
                .buttonStyle(.stashPress)
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var needsLookSection: some View {
        let needsLook = self.needsLook
        if !needsLook.isEmpty {
            shelfHeader("Needs a look", count: needsLook.count, tint: .categoryOther) {
                IntentListView(title: "Needs a look", tint: .categoryOther, videos: needsLook)
            }
            // Five, like every other shelf: this pile runs to hundreds of rows on a synced
            // library, and building every one of them (each with its own thumbnail) was most
            // of what opening Library cost — under five capped shelves, at that. The rest is
            // behind "All N", where the list builds its rows lazily.
            VStack(spacing: 0) {
                ForEach(needsLook.prefix(5), id: \.videoID) { video in
                    NavigationLink { VideoDetailView(video: video) } label: {
                        HStack(spacing: 12) {
                            Thumbnail(url: video.thumbnailURL, category: nil, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(video.rowTitle)
                                    .font(.archivo(16, .bold))
                                    .foregroundStyle(Color.stashInk)
                                    .lineLimit(1)
                                Text("Not classified yet")
                                    .font(.archivo(13))
                                    .foregroundStyle(Color.categoryOther.asType)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color.stashInk.opacity(0.4))
                        }
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.stashPress)
                    Divider().overlay(Color.stashInk.opacity(0.12))
                }
            }
        }
    }

    private var emptyState: some View {
        StashEmptyState(
            symbol: "tray",
            title: videos.isEmpty ? "Your library is empty" : "Nothing on the desk yet",
            message: videos.isEmpty
                ? "Import your TikTok favorites and Stash sorts them onto these shelves."
                : "Saves land here once they are analyzed.",
            offersImport: false   // the header's import button is already one tap away
        )
    }
}

// MARK: - Intent display

extension SaveIntent {
    /// The shelf's spoken name — a purpose, not a taxonomy label.
    var deskTitle: String {
        switch self {
        case .buy: "To buy"
        case .watch: "To watch"
        case .tryIt: "To try"
        case .mood: "Moodboard"
        case .reference: "Reference"
        }
    }

    /// Borrowed jewel tones: an intent is not a category, but it reads through the same
    /// palette — film's steel for the watchable, Haul's tan for the buyable.
    var deskTint: Color {
        switch self {
        case .buy: .stashHaul
        case .watch: .categoryFilm
        case .tryIt: .categoryCoding
        case .mood: .categoryStyle
        // 0.62 is the floor for the micro type this tints, not a taste call.
        case .reference: .stashInk.opacity(0.62)
        }
    }

    /// The skeleton's glyph while a shelf is still being sorted: the desk's verb, not a category.
    var deskSymbol: String {
        switch self {
        case .watch: "play.rectangle"
        case .tryIt: "checklist"
        case .buy: "bag"
        case .mood: "photo.on.rectangle"
        case .reference: "bookmark"
        }
    }
}

// MARK: - Shelf cells

/// A shelf cell's frame, shown as it is: no wash, the category's tile when there is no
/// thumbnail. The art takes no touches, same rule as `stashArtCard`; the cell's own
/// `contentShape` is the target.
private struct ShelfArt: View {
    let video: Video
    let width: CGFloat?
    let height: CGFloat

    var body: some View {
        let tint = video.category?.color ?? Color.stashInk.opacity(0.35)
        StashImage(url: video.thumbnailURL) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            ZStack {
                tint
                Image(systemName: video.category?.symbol ?? "photo")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint.onJewel)
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .allowsHitTesting(false)
    }
}

/// A watchable save as a small poster: the frame uncovered, title under it in ink, the first
/// topic as a quiet line below. The wash went: it made To watch a row of steel-blue slabs.
private struct PosterCard: View {
    let video: Video

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ShelfArt(video: video, width: 104, height: 128)
            Text(video.rowTitle)
                .font(.archivo(12, .bold))
                .foregroundStyle(Color.stashInk)
                .multilineTextAlignment(.leading)
                .lineLimit(2, reservesSpace: true)
            Text(video.topics.first ?? video.category?.singular ?? "")
                .font(.archivo(11))
                .foregroundStyle(Color.stashInk.opacity(0.62))
                .lineLimit(1)
        }
        .frame(width: 104, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// A mood save as a wall tile — the picture uncovered, a short caption in ink under it.
private struct MoodTile: View {
    let video: Video

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ShelfArt(video: video, width: nil, height: 104)
            Text(video.rowTitle)
                .font(.archivo(12, .bold))
                .foregroundStyle(Color.stashInk)
                .multilineTextAlignment(.leading)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// One of the three newest saves: a 58×74 frame on the left, title, the one-line summary, and
/// a category dot before "Film · to watch · today".
struct JustSavedRow: View {
    let video: Video
    let intent: SaveIntent

    private var when: String {
        Calendar.current.isDateInToday(video.bookmarkedAt)
            ? "today" : video.bookmarkedAt.formatted(.relative(presentation: .named))
    }

    var body: some View {
        let tint = video.category?.color ?? .stashInk
        HStack(alignment: .top, spacing: 12) {
            ShelfArt(video: video, width: 58, height: 74)
            VStack(alignment: .leading, spacing: 4) {
                Text(video.rowTitle)
                    .font(.archivo(15, .bold))
                    .foregroundStyle(Color.stashInk)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                if !video.summary.isEmpty {
                    Text(video.summary)
                        .font(.archivo(12))
                        .foregroundStyle(Color.stashInk.opacity(0.62))
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                // Kind and intent read as one phrase, then when: one separator a line.
                Micro(text: [[video.category?.singular, intent.deskTitle.lowercased()]
                                 .compactMap { $0 }.joined(separator: ", ").sentenceCased, when]
                          .compactMap { $0 }.joined(separator: " · "),
                      size: 11, color: tint.asType)
                    .lineLimit(2)
            }
            .frame(minHeight: 74)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

/// One pick on the buy shelf: its own frame when one is extracted, the stated or checked
/// price as the badge, and the pick page behind it.
private struct BuyShelfRow: View {
    let video: Video
    let pick: BuyPick
    let pickIndex: Int

    private var price: String {
        if !pick.price.isEmpty { return pick.price }
        return OfferStore.shared.cachedTopOffer(name: pick.name, country: DeliveryAddress.country)?.price ?? ""
    }

    var body: some View {
        NavigationLink { HaulDetailView(video: video, pick: pick, pickIndex: pickIndex) } label: {
            HStack(spacing: 12) {
                Thumbnail(url: PickFrameStore.shared.frame(videoID: video.videoID, pickIndex: pickIndex)
                              ?? video.thumbnailURL,
                          category: video.category, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pick.name)
                        .font(.archivo(14, .bold))
                        .foregroundStyle(Color.stashInk)
                        .lineLimit(1)
                    Text([pick.kind, video.author.isEmpty ? "" : "@\(video.author)"]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.archivo(12))
                        .foregroundStyle(Color.stashInk.opacity(0.62))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if !price.isEmpty {
                    Micro(text: price, size: 11, color: .stashHaul)
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .background(Capsule().strokeBorder(Color.stashHaul, lineWidth: 1.2))
                } else {
                    Image(systemName: "bag")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.stashHaul)
                }
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.stashPress)
        .accessibilityLabel("Open \(pick.name)")
    }
}

// MARK: - Row

/// A desk row: 52 pt art, two-line title (the p90 title in the real library is 46 characters
/// and one line was clipping it), and the save's one-line summary — or, on a save without
/// one, a meta line that leads with its first topic in the shelf's tint.
struct LibraryRow: View {
    let video: Video
    var tint: Color = .stashInk
    var badge: String? = nil
    var badgeTint: Color = .stashInk

    var body: some View {
        HStack(spacing: 12) {
            Thumbnail(url: video.thumbnailURL, category: video.category, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(video.rowTitle)
                    .font(.archivo(15, .bold))
                    .foregroundStyle(Color.stashInk)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                // The one-line summary the pipeline already writes is the line you scan to
                // find the save you mean; the topic/meta line stays for saves without one.
                if !video.summary.isEmpty {
                    Text(video.summary)
                        .font(.archivo(12))
                        .foregroundStyle(Color.stashInk.opacity(0.62))
                        .multilineTextAlignment(.leading)
                        .lineLimit(1)
                } else {
                    HStack(spacing: 4) {
                        if let topic = video.topics.first {
                            Micro(text: topic, size: 11, color: tint.asType)
                        }
                        Text(meta)
                            .font(.archivo(12))
                            .foregroundStyle(Color.stashInk.opacity(0.62))
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            if let badge {
                // A label, not a control — the row behind it is the target. It only has to be
                // readable, which at 7.5 pt it was not.
                Micro(text: badge, size: 11, color: badgeTint)
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .background(Capsule().strokeBorder(badgeTint, lineWidth: 1.2))
            } else if let link = video.soleMusicPick?.link {
                // This one is a control, and it leaves Stash. The 52 pt row has the height to
                // spare, so it gets the full 44 pt rather than the glyph's own 14.
                Link(destination: link) {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.categoryMusic)
                        .minTapTarget()
                }
                .accessibilityLabel("Open in your music app")
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.stashInk.opacity(0.4))
            }
        }
        .padding(.vertical, 8)
    }

    private var meta: String {
        let base = video.rowMeta
        guard let topic = video.topics.first else { return base }
        // The topic already leads the line; rowMeta repeating it would read stuttered.
        return base == topic ? (video.author.isEmpty ? "" : "@\(video.author)") : "· \(base)"
    }
}

// MARK: - The "all ›" lists

/// One intent shelf, whole: the month-run list the segments used to be, under the shelf's
/// own name. Pushed, so the desk stays the tab's root.
private struct IntentListView: View {
    let title: String
    let tint: Color
    let videos: [Video]

    private var sections: [MonthRun<Video>] {
        monthRuns(videos) { $0.bookmarkedAt }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        StashBackButton()
                        Spacer()
                        Micro(text: counted(videos.count, "save"), size: 12,
                              color: .stashInk.opacity(0.62))
                    }
                    .padding(.top, 8)
                    Text(title)
                        .font(.archivo(28, .heavy))
                        .foregroundStyle(tint.asType)
                        .padding(.top, 16)
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(sections, id: \.id) { section in
                            Micro(text: section.title, size: 12, color: .stashInk.opacity(0.62))
                                .padding(.top, 18)
                                .padding(.bottom, 4)
                                .id(section.id)
                            ForEach(section.items, id: \.videoID) { video in
                                NavigationLink { VideoDetailView(video: video) } label: {
                                    LibraryRow(video: video, tint: tint)
                                }
                                .buttonStyle(.stashPress)
                                Divider().overlay(Color.stashInk.opacity(0.12))
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .background(Color.stashBackground.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .trailing) {
                let entries = timeRailEntries(for: sections)
                if entries.count >= 2 {
                    TimeRail(entries: entries, proxy: proxy)
                }
            }
        }
    }
}

/// Every pick, priced where a price is known — the buy shelf, whole.
private struct BuyListView: View {
    let picks: [(video: Video, pick: BuyPick, index: Int)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    StashBackButton()
                    Spacer()
                    Micro(text: counted(picks.count, "pick"), size: 12,
                          color: .stashInk.opacity(0.62))
                }
                .padding(.top, 8)
                Text("To buy")
                    .font(.archivo(28, .heavy))
                    .foregroundStyle(Color.stashHaul)
                    .padding(.top, 16)
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(picks.enumerated()), id: \.offset) { index, item in
                        if index > 0 { Divider().overlay(Color.stashInk.opacity(0.12)) }
                        BuyShelfRow(video: item.video, pick: item.pick, pickIndex: item.index)
                    }
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .background(Color.stashBackground.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}

// MARK: - Featured art

/// The featured card's ground: the save's thumbnail under a deep wash of the jewel colour —
/// enough to give the card a face, not enough to fight the type on it. No thumbnail, plain
/// jewel fill, same as before.
struct FeaturedArt: View {
    let url: URL?
    let tint: Color

    var body: some View {
        ZStack {
            tint
            if let url {
                // Overlay on a clear colour: the image never gets a say in the card's size.
                Color.clear
                    .overlay {
                        StashImage(url: url) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Color.clear
                        }
                    }
                    .clipped()
                tint.opacity(0.78)
                LinearGradient(colors: [tint.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom)
            }
        }
    }
}

extension View {
    /// `stashCard`, with the save's thumbnail dimmed into the fill.
    ///
    /// The art takes no touches: `scaledToFill` makes the image taller than the card, and
    /// `clipped()` trims what is drawn, not what is hit — build 21 shipped a Library whose
    /// header buttons and shelf pills were all "inside" the featured card's thumbnail.
    func stashArtCard(fill: Color, art: URL?) -> some View {
        padding(18)
            .background { FeaturedArt(url: art, tint: fill).allowsHitTesting(false) }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// MARK: - Incoming share

/// The optimistic entry for a shared TikTok: on screen from the moment the app notices the
/// share-extension inbox — before any network — and shimmering until the fast pass files the
/// save onto its real shelf. The caption follows the pipeline's actual checkpoints, so a slow
/// stage holds its line rather than pretending progress.
private struct IncomingShareCard: View {
    let shares: [PipelineCenter.PendingShare]

    private var stage: PipelineCenter.PendingShare.Stage { shares.first?.stage ?? .fetching }

    private var caption: String {
        let base: String = switch stage {
        case .fetching: "Fetching link…"
        case .saving: "Saving…"
        case .reading: "Reading the video…"
        case .failed(let message): message
        }
        return shares.count > 1 ? "\(shares.count) shares · \(base)" : base
    }

    private var isFailed: Bool { if case .failed = stage { true } else { false } }

    var body: some View {
        HStack(spacing: 12) {
            ShimmerBlock(cornerRadius: 10)
                .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 6) {
                ShimmerBlock().frame(width: 150, height: 11)
                ShimmerBlock().frame(width: 90, height: 9)
                Micro(text: caption, size: 12,
                      color: isFailed ? .categoryOther : .categoryMusic)
                    .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .stashOutlineCard(padding: 12)
        .animation(.stash(.easeOut(duration: 0.25)), value: caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Syncing a shared TikTok: \(caption)")
    }
}

#Preview {
    LibraryView(includeBuyShelf: true)
        .modelContainer(SampleData.previewContainer)
}
