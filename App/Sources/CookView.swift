// CookView.swift
//
// The Cook tab (design: "Cook Tab Options" 4a → 5a → 5b): every recipe save on a photo
// wall whose filter chips dim tiles instead of hiding them, a cook-focused recipe screen
// (hero, ingredients, the pipeline's summarized method), and a full-screen Cook Mode that
// walks one step per screen in kitchen-distance type while keeping the screen awake.

import SwiftUI
import SwiftData
import TikTokBrainKit

// MARK: - The wall (4a)

struct CookView: View {
    @Query(sort: \Video.bookmarkedAt, order: .reverse) private var videos: [Video]
    @State private var focus: String?   // selected topic chip; nil = all
    @State private var browsingTopics = false

    /// Checks for the payload rather than decoding it: `recipe` also runs the metric rewrite over
    /// every line, and this is read several times per body — on a 233-recipe phone that was most
    /// of what opening Cook cost.
    private var recipes: [Video] {
        videos.filter { $0.category == .recipe && $0.recipeJSON != nil }
    }

    private func matches(_ video: Video) -> Bool {
        guard let focus else { return true }
        return video.topics.contains(focus)
    }

    /// What the wall draws. A chosen filter removes the rest rather than dimming them: at 233
    /// recipes the dimmed majority was most of the scroll, so "chicken" still meant paging past
    /// two hundred greyed tiles to find thirty.
    private var shown: [Video] {
        recipes.filter(matches)
    }

    /// Every topic across the recipe saves with how many carry it, most-used first.
    /// A 233-recipe library runs to ~350 of these, so the row shows the head and the
    /// picker owns the rest.
    private var topics: [TopicCount] {
        var counts: [String: Int] = [:]
        for video in recipes {
            for topic in video.topics { counts[topic, default: 0] += 1 }
        }
        return counts
            .map { TopicCount(name: $0.key, count: $0.value) }
            .sorted { ($0.count, $1.name) > ($1.count, $0.name) }
    }

    /// The five most-used topics — plus whatever is in focus, which the picker may have set
    /// to something far down the tail. A selected chip you cannot see reads as no selection.
    ///
    /// A topic on one recipe is a label, not a way through the library, so it never pads the
    /// row: a sparse shelf shows three real chips rather than three plus two one-offs.
    private var rowTopics: [TopicCount] {
        let head = Array(topics.filter { $0.count >= TopicPicker.browseFloor }.prefix(5))
        guard let focus, !head.contains(where: { $0.name == focus }) else { return head }
        let selected = topics.first { $0.name == focus } ?? TopicCount(name: focus, count: 0)
        return [selected] + head.dropLast()
    }

    private var trailing: String {
        guard focus != nil else { return counted(recipes.count, "recipe") }
        return "\(shown.count) of \(recipes.count)"
    }

    /// The wall in month runs, so the time rail has something to jump to.
    private var runs: [MonthRun<Video>] {
        monthRuns(shown) { $0.bookmarkedAt }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                StashScrollView(tab: .cook) {
                    VStack(alignment: .leading, spacing: 0) {
                        StashHeader(title: "Cook", trailing: trailing)
                            .padding(.top, 8)
                        if !topics.isEmpty {
                            chips.padding(.top, 8)
                        }
                        if recipes.isEmpty {
                            emptyState.padding(.top, 48)
                        } else {
                            wall.padding(.top, 4)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, stashTabBarClearance)
                }
                .background(Color.stashBackground.ignoresSafeArea())
                .toolbar(.hidden, for: .navigationBar)
                .overlay(alignment: .trailing) {
                    let entries = timeRailEntries(for: runs)
                    if entries.count >= 2 {
                        TimeRail(entries: entries, proxy: proxy)
                    }
                }
            }
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                TopicChip(label: "All", isOn: focus == nil) { focus = nil }
                ForEach(rowTopics) { topic in
                    TopicChip(label: topic.name, count: topic.count, isOn: focus == topic.name) {
                        focus = focus == topic.name ? nil : topic.name
                    }
                }
                TopicChip(label: "More", symbol: "ellipsis", isOn: false) { browsingTopics = true }
            }
        }
        .sheet(isPresented: $browsingTopics) {
            TopicPicker(topics: topics, focus: $focus)
        }
    }

    private var wall: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(runs) { run in
                Micro(text: run.title, size: 12, color: .stashInk.opacity(0.62))
                    .padding(.top, 14)
                    .padding(.bottom, 8)
                    .id(run.id)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 3), spacing: 12) {
                    ForEach(run.items, id: \.videoID) { video in
                        NavigationLink { RecipeDetailView(video: video) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                WallTile(video: video)
                                // Films names every poster; thumbnails alone left recipes to be
                                // told apart by picture, and by nothing while they load.
                                Text(video.rowTitle)
                                    .font(.archivo(12, .bold))
                                    .foregroundStyle(Color.stashInk)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .buttonStyle(.stashPress)
                        .accessibilityLabel(video.rowTitle)
                    }
                }
            }
        }
        .animation(.stash(.easeOut(duration: 0.35)), value: focus)
    }

    private var emptyState: some View {
        StashEmptyState(
            symbol: "fork.knife",
            tint: .categoryRecipe,
            title: "Nothing to cook yet",
            message: videos.isEmpty
                ? "Recipes land here as a wall once your favorites are in."
                : "None of your saves came back as a recipe yet. The wall fills as they are analyzed.",
            offersImport: videos.isEmpty
        )
    }
}

// MARK: - Topic filters

/// A topic and how many recipes carry it.
struct TopicCount: Identifiable, Equatable {
    let name: String
    let count: Int
    var id: String { name }
}

/// One filter chip. The pill stays small; the tap target does not.
///
/// The old chip was ~28 pt tall with its hit area ending at the pill's edge, sitting in a
/// horizontal strip nested inside the vertical scroll view — so a tap that drifted a few
/// points became a scroll and the chip "wasn't pressable". A 44 pt `contentShape` (Apple's
/// minimum) around the same visual pill is the whole fix.
struct TopicChip: View {
    let label: String
    var count: Int? = nil
    var symbol: String? = nil
    /// What `count` counts, for VoiceOver: recipes on Cook, saves on Films.
    var unit = "recipes"
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .black))
                    .foregroundStyle(foreground)
            }
            Micro(text: label, size: 11, color: foreground)
            if let count {
                // Quieter than the label, but an unselected chip sits on the cream page, where
                // 9.5 pt has an ink floor of 0.62 — 0.4 of an already dimmed ink was 0.26.
                Micro(text: "\(count)", size: 11,
                      color: isOn ? foreground.opacity(0.6) : .stashInk.opacity(0.62))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background {
            if isOn {
                Capsule().fill(Color.stashInk)
            } else {
                Capsule().strokeBorder(Color.stashInk.opacity(0.28), lineWidth: 1.2)
            }
        }
        .padding(.vertical, 8)          // pads the target, not the pill
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(count.map { "\(label), \($0) \(unit)" } ?? label)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : [.isButton])
    }

    private var foreground: Color { isOn ? .stashOnInk : .stashInk.opacity(0.65) }
}

/// The full topic list behind the row's "more" chip: every topic, most-used first, with a
/// search field for the long tail. A real library runs to ~350 topics of which two thirds
/// sit on a single recipe, so scrolling to one is hopeless and searching for it is not.
struct TopicPicker: View {
    let topics: [TopicCount]
    @Binding var focus: String?
    /// The noun in "All …": recipes on Cook, saves on Films.
    var unit = "recipes"

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    /// Below this a topic is a label on one recipe, not a way through the library. They stay
    /// out of the browse list and out of the chip row, and stay findable by name.
    static let browseFloor = 2

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var shown: [TopicCount] {
        guard !trimmed.isEmpty else { return topics.filter { $0.count >= Self.browseFloor } }
        return topics.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    private var hiddenCount: Int { topics.count - topics.filter { $0.count >= Self.browseFloor }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            field.padding(.horizontal, 20).padding(.top, 14)
            if shown.isEmpty {
                Text("No topic matched.")
                    .font(.archivo(14, .semibold))
                    .foregroundStyle(Color.stashInk.opacity(0.62))
                    .padding(.horizontal, 20)
                    .padding(.top, 28)
                Spacer()
            } else {
                list
            }
        }
        .background(Color.stashBackground.ignoresSafeArea())
    }

    private var header: some View {
        HStack {
            Text("Filter")
                .font(.archivo(28, .heavy))
                .foregroundStyle(Color.stashInk)
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.stashInk)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.stashPress)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Color.stashInk)
            TextField("chicken, soup, meal prep", text: $query)
                .font(.archivo(15, .semibold))
                .foregroundStyle(Color.stashInk)
                .autocorrectionDisabled()
                .submitLabel(.search)
        }
        .padding(.horizontal, 18)
        .frame(height: 50)
        .background(Color.stashSurface, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.stashInk, lineWidth: 1.5))
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                row(label: "All \(unit)", count: nil, isOn: focus == nil) { focus = nil }
                ForEach(shown) { topic in
                    row(label: topic.name, count: topic.count, isOn: focus == topic.name) {
                        focus = topic.name
                    }
                }
                if trimmed.isEmpty, hiddenCount > 0 {
                    Text("\(hiddenCount) more topics sit on one save each. Search to find them.")
                        .font(.archivo(12, .medium))
                        .foregroundStyle(Color.stashInk.opacity(0.62))
                        .padding(.vertical, 18)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .padding(.top, 8)
    }

    private func row(label: String, count: Int?, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Text(label)
                    .font(.archivo(15, isOn ? .heavy : .semibold))
                    .foregroundStyle(Color.stashInk)
                Spacer()
                if let count {
                    Micro(text: "\(count)", size: 12, color: .stashInk.opacity(0.62))
                }
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isOn ? Color.categoryRecipe : Color.stashInk.opacity(0.2))
            }
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.stashPress)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.stashInk.opacity(0.08)).frame(height: 1)
        }
    }
}

/// One wall tile: the thumbnail edge to edge, jewel placeholder until it loads.
private struct WallTile: View {
    let video: Video

    var body: some View {
        // Overlay on a clear colour: the image never gets a say in the tile's size. Letting a
        // scaledToFill image be the layout subject let one landscape thumbnail widen its grid
        // column and shove the whole row off screen.
        Color.clear
            .overlay {
                StashImage(url: video.thumbnailURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    ZStack {
                        Color.categoryRecipe
                        Image(systemName: "fork.knife")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Color.stashOnAccent)
                    }
                }
            }
        .frame(height: 104)
        .frame(maxWidth: .infinity)
        // `clipShape` clips the drawing, not the touch region: a scaledToFill image overflows
        // its frame, so without this each tile was tappable well beyond its own square — far
        // enough up to swallow the filter chips' taps.
        .clipped()
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Recipe detail (5a)

struct RecipeDetailView: View {
    let video: Video

    @State private var isCooking = false

    private let cream = Color.stashCream

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                VStack(alignment: .leading, spacing: 0) {
                    Text(video.rowTitle)
                        .font(.archivo(26, .heavy))
                        .foregroundStyle(Color.stashInk)
                        .padding(.top, 16)
                    Text(byline)
                        .font(.archivo(12, .semibold))
                        .foregroundStyle(Color.stashInk.opacity(0.62))
                        .padding(.top, 6)
                    // Read straight out of the log rather than held in state: finishing Cook
                    // Mode flips `isCooking`, which re-runs this body with the stamp in place.
                    // Same day says "today", as the end of Cook Mode does — the relative style
                    // counts seconds, and "cooked 40 seconds ago" is nobody's idea of a stamp.
                    if let cookedAt = CookedLog.date(for: video.videoID) {
                        let when = Calendar.current.isDateInToday(cookedAt)
                            ? "today" : cookedAt.formatted(.relative(presentation: .named))
                        Micro(text: "Cooked \(when)", size: 12, color: .categoryRecipe)
                            .padding(.top, 8)
                    }
                    if let recipe = video.recipe {
                        ingredientsSection(recipe.ingredients)
                        methodSection(recipe.steps)
                    }
                    actionBar.padding(.top, 26)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, stashTabBarClearance)
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(Color.stashBackground.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(isPresented: $isCooking) {
            CookModeView(title: video.rowTitle,
                         steps: video.recipe?.steps ?? [],
                         ingredients: video.recipe?.ingredients ?? [],
                         videoID: video.videoID)
        }
    }

    private var byline: String {
        var parts: [String] = []
        if !video.author.isEmpty { parts.append("@\(video.author)") }
        parts.append("saved \(video.bookmarkedAt.formatted(.relative(presentation: .named)))")
        return parts.joined(separator: " · ")
    }

    // MARK: Hero

    private var hero: some View {
        ZStack(alignment: .top) {
            StashImage(url: video.thumbnailURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.categoryRecipe
            }
            .frame(height: 216)
            .frame(maxWidth: .infinity)
            .clipped()
            LinearGradient(
                colors: [Color.stashDeepInk.opacity(0.55), Color.stashDeepInk.opacity(0.12)],
                startPoint: .bottom, endPoint: .top
            )
            VStack {
                HStack {
                    StashBackButton(tint: cream)
                    Spacer()
                    Micro(text: "Recipe", size: 12, color: cream)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.categoryRecipe, in: Capsule())
                }
                .padding(.top, 58)
                Spacer()
                HStack(spacing: 8) {
                    ForEach(video.topics.prefix(3), id: \.self) { topic in
                        Micro(text: topic, size: 11, color: cream)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Capsule().strokeBorder(cream.opacity(0.6), lineWidth: 1.2))
                    }
                    Spacer()
                }
                .padding(.bottom, 14)
            }
            .padding(.horizontal, 20)
        }
        .frame(height: 216)
    }

    // MARK: Sections

    @ViewBuilder
    private func ingredientsSection(_ ingredients: [String]) -> some View {
        if !ingredients.isEmpty {
            Micro(text: "Ingredients · \(ingredients.count)", size: 12, color: .categoryRecipe)
                .padding(.top, 18)
            VStack(spacing: 0) {
                ForEach(ingredients, id: \.self) { ingredient in
                    HStack(spacing: 12) {
                        Rectangle().fill(Color.categoryRecipe).frame(width: 8, height: 8)
                        Text(ingredient)
                            .font(.archivo(14, .semibold))
                            .foregroundStyle(Color.stashInk)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 8)
                    if ingredient != ingredients.last {
                        Divider().overlay(Color.stashInk.opacity(0.12))
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private func methodSection(_ steps: [String]) -> some View {
        if !steps.isEmpty {
            Micro(text: "Method · Summarized from the video", size: 12, color: .categoryRecipe)
                .padding(.top, 16)
            VStack(spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1)")
                            .font(.archivo(17, .heavy))
                            .foregroundStyle(Color.categoryRecipe)
                            // 26pt fits two digits — recipes routinely run past step 9.
                            .frame(width: 26, alignment: .leading)
                        Text(step)
                            .font(.archivo(14))
                            .foregroundStyle(Color.stashInk)
                            .lineSpacing(3)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 8)
                }
            }
            .padding(.top, 6)
        }
    }

    // MARK: Actions

    private var actionBar: some View {
        HStack(spacing: 10) {
            if !(video.recipe?.steps.isEmpty ?? true) {
                StashPrimaryButton(title: "Start cooking") { isCooking = true }
            }
            Link(destination: video.url) {
                Image(systemName: "play.rectangle")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.stashInk)
                    .frame(width: 52, height: 52)
                    .background(Circle().strokeBorder(Color.stashInk, lineWidth: 1.5))
            }
            .accessibilityLabel("Open in TikTok")
        }
    }
}

// MARK: - Cook Mode (5b)

/// One step per screen, readable from across the counter. The screen stays awake while open.
///
/// Ingredients travel with the steps: checking a quantity used to mean leaving full screen and
/// losing your place (F15), so they sit behind a capsule here and under the step that needs
/// them. The last step ends the session instead of dropping you back on the recipe (F38).
struct CookModeView: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let steps: [String]
    let ingredients: [String]
    let videoID: String

    @State private var step = 0
    @State private var showingIngredients = false
    @State private var finished = false

    private let cream = Color.stashCream

    private var currentStep: String { steps.indices.contains(step) ? steps[step] : "" }

    var body: some View {
        Group {
            if finished { finishedFrame } else { stepFrame }
        }
        .background(Color.categoryRecipe.ignoresSafeArea())
        .sensoryFeedback(.success, trigger: finished)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    // MARK: The step

    private var stepFrame: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(cream)
                        .frame(width: 36, height: 36)
                        .background(Circle().strokeBorder(cream, lineWidth: 1.5))
                }
                .buttonStyle(.stashPress)
                .accessibilityLabel("Close")
                Spacer()
                Micro(text: title, size: 12, color: cream.opacity(0.75))
                    .lineLimit(1)
                Spacer()
                Micro(text: "\(step + 1) / \(steps.count)", size: 12, color: cream.opacity(0.75))
            }
            HStack(spacing: 6) {
                ForEach(steps.indices, id: \.self) { index in
                    Capsule()
                        .fill(index <= step ? cream : cream.opacity(0.3))
                        .frame(height: 4)
                }
            }
            .padding(.top, 18)
            ingredientsButton
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("\(step + 1)")
                        .font(.archivo(84, .black))
                        .foregroundStyle(cream.opacity(0.35))
                    Text(currentStep)
                        .font(.archivo(30, .black))
                        .foregroundStyle(cream)
                        .lineSpacing(6)
                    forThisStep
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 28)
            }
            HStack(spacing: 12) {
                Button {
                    if step > 0 { step -= 1 }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(cream)
                        .frame(width: 52, height: 52)
                        .background(Circle().strokeBorder(cream, lineWidth: 1.5))
                }
                .buttonStyle(.stashPress)
                .opacity(step == 0 ? 0.35 : 1)
                .disabled(step == 0)
                .accessibilityLabel("Previous step")
                Button {
                    if step + 1 < steps.count { step += 1 } else { finish() }
                } label: {
                    Text(step + 1 < steps.count ? "Next step" : "Done")
                        .font(.archivo(17, .heavy))
                        .foregroundStyle(Color.categoryRecipe)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(cream, in: Capsule())
                }
                .buttonStyle(.stashPress)
            }
            Micro(text: "Screen stays awake", size: 11, color: cream.opacity(0.55))
                .frame(maxWidth: .infinity)
                .padding(.top, 14)
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .sheet(isPresented: $showingIngredients) { ingredientsSheet }
    }

    /// The whole list, one sheet away, over the step rather than instead of it: `step` is this
    /// view's own state, so the sheet cannot cost you your place.
    @ViewBuilder
    private var ingredientsButton: some View {
        if !ingredients.isEmpty {
            Button { showingIngredients = true } label: {
                Micro(text: "Ingredients · \(ingredients.count)", size: 12, color: cream)
                    .padding(.horizontal, 18)
                    .frame(height: 44)
                    .background(Capsule().strokeBorder(cream, lineWidth: 1.5))
            }
            .buttonStyle(.stashPress)
            .padding(.top, 16)
            .accessibilityLabel("Ingredients, \(ingredients.count)")
            .accessibilityHint("Shows the full list")
        }
    }

    /// Only what this step is about, under the step itself — the answer to "how much of it?"
    /// without leaving the step you are standing in.
    @ViewBuilder
    private var forThisStep: some View {
        let used = CookMatcher.ingredients(in: currentStep, from: ingredients)
        if !used.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Micro(text: "For this step", size: 11, color: cream.opacity(0.7))
                ForEach(used, id: \.self) { ingredient in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Rectangle().fill(cream.opacity(0.75)).frame(width: 6, height: 6)
                        Text(ingredient)
                            .font(.archivo(15, .semibold))
                            .foregroundStyle(cream.opacity(0.9))
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(.top, 10)
        }
    }

    private var ingredientsSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Ingredients")
                    .font(.archivo(26, .heavy))
                    .foregroundStyle(cream)
                Micro(text: "\(ingredients.count) in this recipe", size: 12,
                      color: cream.opacity(0.75))
                    .padding(.top, 6)
                ForEach(ingredients, id: \.self) { ingredient in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Rectangle().fill(cream).frame(width: 8, height: 8)
                        Text(ingredient)
                            .font(.archivo(16, .semibold))
                            .foregroundStyle(cream)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 10)
                }
                .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 22)
        }
        .background(Color.categoryRecipe.ignoresSafeArea())
        .presentationDetents([.medium])
    }

    // MARK: The ending

    /// "DONE" used to just drop you back on the recipe, which reads as the app losing interest.
    /// The session ends on a frame that says so, and the cook is written down (F38).
    private func finish() {
        CookedLog.mark(videoID)
        finished = true
    }

    private var finishedFrame: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
            Image(systemName: "checkmark")
                .font(.system(size: 32, weight: .black))
                .foregroundStyle(Color.categoryRecipe)
                .frame(width: 84, height: 84)
                .background(Circle().fill(cream))
            Text("Cooked.")
                .font(.archivo(52, .black))
                .foregroundStyle(cream)
                .padding(.top, 22)
            Text("\(title) · \(steps.count) steps")
                .font(.archivo(15, .semibold))
                .foregroundStyle(cream.opacity(0.85))
                .padding(.top, 6)
            Micro(text: "Marked as cooked · today", size: 12, color: cream.opacity(0.7))
                .padding(.top, 16)
            Spacer()
            Button { dismiss() } label: {
                Text("Back to the recipe")
                    .font(.archivo(17, .heavy))
                    .foregroundStyle(Color.categoryRecipe)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(cream, in: Capsule())
            }
            .buttonStyle(.stashPress)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }
}

// MARK: - Cooked log

/// Which recipes you have actually cooked, and when. A flat `[videoID: Date]` in UserDefaults
/// rather than a field on `Video`: cooking is a fact about you, not about the save, and it has
/// to outlive a re-run of the pipeline rewriting the row it belongs to.
enum CookedLog {
    static let key = "cookedRecipes"

    static func all(in defaults: UserDefaults = .standard) -> [String: Date] {
        (defaults.dictionary(forKey: key) ?? [:]).compactMapValues { $0 as? Date }
    }

    static func date(for videoID: String, in defaults: UserDefaults = .standard) -> Date? {
        all(in: defaults)[videoID]
    }

    static func mark(_ videoID: String, at date: Date = Date(), in defaults: UserDefaults = .standard) {
        guard !videoID.isEmpty else { return }
        var log = all(in: defaults)
        log[videoID] = date
        defaults.set(log, forKey: key)
    }

    #if DEBUG
    /// Runs on every debug launch, next to the other shell asserts. Its own suite, so the
    /// check never touches what you actually cooked.
    static func selfTest() -> Bool {
        let suite = "CookedLog.selfTest"
        guard let defaults = UserDefaults(suiteName: suite) else { return false }
        defaults.removePersistentDomain(forName: suite)
        let when = Date(timeIntervalSince1970: 1_000)
        mark("abc", at: when, in: defaults)
        mark("", at: when, in: defaults)                    // an empty id is not a recipe
        let ok = date(for: "abc", in: defaults) == when     // survives the plist round trip
            && date(for: "xyz", in: defaults) == nil
            && all(in: defaults).count == 1
        defaults.removePersistentDomain(forName: suite)
        return ok
    }
    #endif
}

// MARK: - Step to ingredient

/// Which of the recipe's ingredients a step is actually about. Nothing links the two — the
/// pipeline returns a list of ingredient lines and a list of step lines — so the only signal
/// is the words: strip the amount off "100 g pecorino romano, grated" and look for what is
/// left in the step's own text.
///
/// ponytail: whole-word phrase match with regular plurals — it reads words, not cooking, so a
/// synonym ("scallion" for "spring onion") is a miss. Swap for the recipe model's own
/// step↔ingredient links if it grows them.
enum CookMatcher {
    /// Units as recipes write them, so "2 tbsp olive oil" loses both the 2 and the tbsp.
    private static let units: Set<String> = [
        "g", "kg", "mg", "ml", "l", "dl", "cl", "oz", "lb", "lbs",
        "tsp", "tsps", "teaspoon", "teaspoons", "tbsp", "tbsps", "tablespoon", "tablespoons",
        "cup", "cups", "clove", "cloves", "pinch", "pinches", "dash", "dashes",
        "handful", "handfuls", "can", "cans", "jar", "jars", "slice", "slices",
        "stick", "sticks", "sprig", "sprigs", "piece", "pieces", "bunch", "bunches",
    ]
    private static let articles: Set<String> = ["a", "an", "of"]

    /// The ingredient's name: no amount in front, nothing after the comma or bracket that
    /// holds the preparation note. "100 g pecorino romano, finely grated" → "pecorino romano".
    static func name(of ingredient: String) -> String {
        let head = ingredient.lowercased()
            .components(separatedBy: CharacterSet(charactersIn: ",("))
            .first ?? ""
        var words = head.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        while let first = words.first, isAmount(first) || units.contains(first) || articles.contains(first) {
            words.removeFirst()
        }
        return words.joined(separator: " ")
    }

    /// The ingredients this step names, in the recipe's own order and in its own words — the
    /// line is shown with its amount, which is the whole point of showing it here.
    static func ingredients(in step: String, from ingredients: [String]) -> [String] {
        let text = words(in: step)
        return ingredients.filter { ingredient in
            let name = name(of: ingredient)
            // Two letters is noise, not a name: "1 l water" would leave "l" to match anything.
            return name.count >= 3 && mentions(words(in: name), in: text)
        }
    }

    /// Lowercased words, punctuation and hyphens dropped, each folded to its singular. Matching
    /// on these rather than on the raw string is what keeps "oil" out of "bring to the boil"
    /// and "egg" out of "eggplant", while "flat-leaf parsley" still meets "the flat leaf parsley".
    private static func words(in text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .map(singular)
    }

    /// The regular plurals, and only those: "eggs" → "egg", "tomatoes" → "tomato". An irregular
    /// one simply has to be written the same way in both lists.
    private static func singular(_ word: String) -> String {
        guard word.count > 3 else { return word }
        for ending in ["oes", "ses", "xes", "zes", "ches", "shes"] where word.hasSuffix(ending) {
            return String(word.dropLast(2))
        }
        if word.hasSuffix("ss") { return word }
        return word.hasSuffix("s") ? String(word.dropLast()) : word
    }

    /// The name as a consecutive run of the step's words, so a two-word name stays a phrase.
    private static func mentions(_ name: [String], in text: [String]) -> Bool {
        guard !name.isEmpty, name.count <= text.count else { return false }
        return (0...(text.count - name.count)).contains { start in
            zip(name, text[start...]).allSatisfy { $0 == $1 }
        }
    }

    /// "200", "1/2", "1½", "2-3", "200g" — an amount in any of the shapes a recipe writes it.
    private static func isAmount(_ word: String) -> Bool {
        let digits = CharacterSet(charactersIn: "0123456789./-¼½¾⅓⅔⅛")
        let amount = word.prefix { $0.unicodeScalars.allSatisfy(digits.contains) }
        guard !amount.isEmpty else { return false }
        let unit = String(word.dropFirst(amount.count))
        return unit.isEmpty || units.contains(unit)
    }

    #if DEBUG
    /// Runs on every debug launch, next to the other shell asserts.
    static func selfTest() -> Bool {
        let list = [
            "200 g spaghetti",
            "100g pecorino romano, finely grated",
            "2 tsp black pepper",
            "a handful of flat-leaf parsley",
            "Salt",
        ]
        let step = "Mash the Pecorino Romano with a splash of cool pasta water, then crack the black pepper over it."
        return name(of: "200 g spaghetti") == "spaghetti"
            && name(of: "100g pecorino romano, finely grated") == "pecorino romano"
            && name(of: "a handful of flat-leaf parsley") == "flat-leaf parsley"
            && name(of: "Salt") == "salt"
            && name(of: "1½ cups plain flour") == "plain flour"
            // The recipe's order and the recipe's own words, amounts included.
            && ingredients(in: step, from: list) == ["100g pecorino romano, finely grated", "2 tsp black pepper"]
            && ingredients(in: "Bring a large pan of water to the boil.", from: list).isEmpty
            && ingredients(in: step, from: []).isEmpty
            // Whole words only: a name inside a longer word is a different ingredient.
            && ingredients(in: "Bring to the boil.", from: ["1 tbsp oil"]).isEmpty
            && ingredients(in: "Slice the eggplant.", from: ["1 egg"]).isEmpty
            // A regular plural is the same ingredient, and a two-word name is still a phrase.
            && ingredients(in: "Beat the eggs.", from: ["1 egg"]) == ["1 egg"]
            && ingredients(in: "Stir in the pecorino romano.", from: ["100g pecorino romano, finely grated"])
                == ["100g pecorino romano, finely grated"]
    }
    #endif
}

#Preview("Cook wall") {
    CookView()
        .modelContainer(SampleData.previewContainer)
}

#Preview("Cook mode") {
    CookModeView(
        title: "Cacio e pepe",
        steps: [
            "Toast the cracked pepper in the dry pan until fragrant.",
            "Cook the spaghetti right in the pan, just shy of al dente.",
            "Mash pecorino with a splash of cool pasta water into a paste.",
        ],
        ingredients: [
            "200 g spaghetti",
            "100 g pecorino romano, finely grated",
            "2 tsp black pepper, cracked",
        ],
        videoID: "preview"
    )
}
