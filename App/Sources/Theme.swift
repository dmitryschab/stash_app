// Theme.swift
//
// Presentation layer for the app shell: the "Set List" design system — jewel tones on warm
// cream, Archivo type, ink pill chrome — plus display helpers on the Kit's public types and
// a couple of small shared views. No Kit API is invented here — everything is a computed
// convenience over the existing public surface (Task 1 contract).

import SwiftUI
import SwiftData
import TikTokBrainKit

/// `Category` (the Kit enum) collides with the Objective-C runtime's `Category` typedef that
/// Foundation imports. A module-local typealias shadows the Clang import so unqualified
/// `Category` unambiguously means the Kit type everywhere in the app target.
typealias Category = TikTokBrainKit.Category

// MARK: - Color palette (Set List handoff)

extension Color {
    /// Hex convenience, e.g. `Color(hex: 0xC43A26)`.
    init(hex: UInt) {
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255
        self.init(red: red, green: green, blue: blue)
    }

    /// Adaptive color: one hex for light, a brightened/darkened one for dark mode.
    init(light: UInt, dark: UInt) {
        self.init(uiColor: UIColor { trait in
            let hex = trait.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }

    // Category jewel tones (brightened on dark).
    // Every value here reads 4.5:1 both as small type on the page and under its `onJewel` text,
    // except the four light jewels in light mode, which `asType` deepens for type.
    static let categoryRecipe = Color(light: 0xC13926, dark: 0xDD4E33)   // brick red
    static let categoryFitness = Color(light: 0xE0661F, dark: 0xF27C35)  // orange
    static let categoryStyle = Color(light: 0xBA337A, dark: 0xDB4F98)    // magenta
    static let categoryTravel = Color(light: 0x1C8AA8, dark: 0x30A7C6)   // teal
    static let categoryHome = Color(light: 0x6F8A1E, dark: 0x88A63A)     // olive
    static let categoryLearning = Color(light: 0x5A3EC0, dark: 0x846DE8) // indigo
    static let categoryMusic = Color(light: 0x2743C7, dark: 0x5F77EC)    // cobalt
    static let categoryCoding = Color(light: 0x1A6F52, dark: 0x2A9271)   // forest green
    static let categoryFilm = Color(light: 0x1F6BA8, dark: 0x3389C6)     // steel blue
    static let categoryOther = Color(light: 0xC98A12, dark: 0xC98A12)    // amber

    /// Haul's accent. Not a category jewel — Haul is a query across all thirteen, so it takes a
    /// tone none of them uses: tanned leather, the colour of a shop rather than a subject.
    static let stashHaul = Color(light: 0x7A4A22, dark: 0xAB733E)        // saddle tan

    /// Lately's two tones. Like Haul these are not category jewels — a Lately card is about a
    /// relationship across categories, so borrowing one subject's colour would claim the story
    /// belongs to that subject. The card kind is always named in words as well; nothing here
    /// depends on telling plum from sage.
    static let stashLatelyNow = Color(light: 0x6B2D63, dark: 0x92457F)    // plum: what's live
    static let stashLatelyBack = Color(light: 0x4A6B4A, dark: 0x6B8F6B)   // sage: what returned

    // Chrome.
    static let stashBackground = Color(light: 0xF3ECDB, dark: 0x191408) // warm cream / near-black
    static let stashSurface = Color(light: 0xF7F1E1, dark: 0x241D0F)    // raised fields
    static let stashInk = Color(light: 0x201A12, dark: 0xF1E8D2)        // primary text + tab bar
    static let stashOnInk = Color(light: 0xF7F1E1, dark: 0x201A12)      // text on the ink pill
    static let stashOnAccent = Color(light: 0xF7F1E1, dark: 0x1D0E06)   // text on jewel cards
    static let stashCream = Color(hex: 0xF7F1E1)   // text on a fill that stays dark in both themes
    static let stashDeepInk = Color(hex: 0x1D0E06) // ink that stays ink: light jewels, shadows, scrims

    /// The second ink: everything that supports a name. A colour rather than an opacity, since
    /// regular-weight text needs more of it than the medium it used to be: 5.9:1 on the page.
    static let stashMuted = Color(light: 0x5F594D, dark: 0xC6BEAA)

    /// This jewel as a see-through surface: the page shows, and ink still reads on it.
    /// The dark page swallows more of a tint, so it takes more. Forest is the one drawn by eye.
    var wash: Color {
        if self == .categoryCoding { return Color(light: 0xC0D6C3, dark: 0x1E3A28) }
        let jewel = UIColor(self)
        return Color(uiColor: UIColor { trait in
            jewel.resolvedColor(with: trait).withAlphaComponent(trait.userInterfaceStyle == .dark ? 0.30 : 0.22)
        })
    }

    /// Forest as large type on its own wash: 3.9:1 in light, so 24pt and up only. The dark wash
    /// takes ink instead, where a green word on green read as neon.
    static let stashDeepForest = Color(light: 0x1A6F52, dark: 0xF1E8D2)

    // Pairings. Orange, teal, olive and amber are too light for cream in light mode: 2.6–3.6:1
    // under cream text and 2.5–3.4:1 as small type on the page, against a 4.5:1 floor.
    private static let lightJewels: [(jewel: Color, type: Color)] = {
        let table: [(jewel: Color, type: Color)] = [
            (.categoryFitness, Color(light: 0xB04C0D, dark: 0xF27C35)),
            (.categoryTravel, Color(light: 0x16748E, dark: 0x30A7C6)),
            (.categoryHome, Color(light: 0x5A7116, dark: 0x88A63A)),
            (.categoryOther, Color(light: 0x8F610A, dark: 0xC98A12)),
        ]
        // Both lookups below lean on Color equality holding for these statics.
        assert(table[3].jewel == Color.categoryOther && table[3].jewel != Color.categoryRecipe)
        return table
    }()

    /// Text and glyphs on this colour as a fill: dark ink on the four light jewels in both
    /// themes (dark mode already set it there), `stashOnAccent` on everything else.
    var onJewel: Color {
        Self.lightJewels.contains { $0.jewel == self } ? .stashDeepInk : .stashOnAccent
    }

    /// This colour as type or a glyph on the page: the four light jewels deepened for cream.
    var asType: Color {
        Self.lightJewels.first { $0.jewel == self }?.type ?? self
    }
}

// MARK: - Spacing

/// Two gaps, so spacing can say "same group" or "next group" and nothing in between.
/// Everything else is a literal on the same grid: 2, then steps of 4 with 6, 10, 14 and 18
/// between them. Radii are even steps from 6 to 22, and 11; type is whole points from 11.
enum StashSpacing {
    static let group: CGFloat = 24
    static let item: CGFloat = 10
}

// MARK: - Type (Archivo)

// The weights are the accent, so they are rules rather than taste:
//   - 24 and up is light or heavy, 17 and down is regular or semibold; nothing sits between.
//   - Small type is semibold when it is a row's name, coloured, or the chosen one; regular otherwise.
//   - A section where every item brings its own large picture (Cook, Music, Films) is loud:
//     heavy title, and its own weights below. Every other section is quiet: light title, light
//     headings, and at most one heavy thing on the page. A page about one thing (a tool, a
//     product) and a gate you pass once (sign-in, the paywall's price) may name it heavy.
//   - A solid jewel carries that one heavy thing. Any other card is a `wash`.
//   - Thin type on a heavy word means it is moving (`ArchivoMotion`); it lands heavy.
extension Font {
    /// Archivo at an explicit size; weights map onto the seven bundled static faces. Large type
    /// grows with a large text style, or a 40pt title would triple with the body.
    static func archivo(_ size: CGFloat, _ weight: Font.Weight = .regular,
                        relativeTo style: Font.TextStyle? = nil) -> Font {
        .custom(Font.archivoName(weight), size: size,
                relativeTo: style ?? (size >= 30 ? .largeTitle : size >= 24 ? .title : .body))
    }

    static func archivoName(_ weight: Font.Weight) -> String {
        // A custom face does not follow Settings › Bold Text by itself, and the thin ones are
        // the ones that setting is for.
        if UIAccessibility.isBoldTextEnabled {
            switch weight {
            case .light, .regular: return "Archivo-SemiBold"
            case .medium: return "Archivo-SemiBold"
            case .semibold, .bold: return "Archivo-ExtraBold"
            default: break
            }
        }
        return switch weight {
        case .light: "Archivo-Light"
        case .regular: "Archivo-Regular"
        case .black: "Archivo-Black"
        case .heavy: "Archivo-ExtraBold"
        case .bold: "Archivo-Bold"
        case .semibold: "Archivo-SemiBold"
        default: "Archivo-Medium"
        }
    }
}

/// One word whose weight can travel: `weight` animates, the frame does not. Drawn from the
/// variable face (300 to 800); at rest it matches the static ones.
struct ArchivoMotion: View, Animatable {
    let text: String
    let size: CGFloat
    var weight: Double
    @Environment(\.dynamicTypeSize) private var typeSize   // read, so a new text size redraws it

    var animatableData: Double {
        get { weight }
        set { weight = newValue }
    }

    var body: some View {
        // The heavy word reserves the room, so the page around it never moves.
        Text(text).font(Self.font(size, 800)).hidden()
            .overlay(alignment: .topLeading) {
                Text(text).font(Self.font(size, weight)).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
    }

    private static func font(_ size: CGFloat, _ weight: Double) -> Font {
        let floor = UIAccessibility.isBoldTextEnabled ? 600.0 : 300.0
        let style: UIFont.TextStyle = size >= 30 ? .largeTitle : .title1
        let axis = 0x7767_6874   // 'wght'
        let descriptor = UIFontDescriptor(fontAttributes: [
            .name: "ArchivoMotion-Regular",
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [axis: max(floor, weight)],
        ])
        return Font(UIFont(descriptor: descriptor, size: UIFontMetrics(forTextStyle: style).scaledValue(for: size)))
    }
}

/// A group's name inside a page: large and light, so it is found without shouting. `unit` names
/// what the numbers in the rows below count, once, instead of on every row.
struct StashHeading: View {
    let text: String
    var unit = ""
    /// Moves the unit in from the edge, to stand over numbers that have a chevron after them.
    var unitInset: CGFloat = 0
    var color: Color = .stashInk

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) { label; Spacer(minLength: 0); unitLabel }
            VStack(alignment: .leading, spacing: 2) { label; if !unit.isEmpty { unitLabel } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, StashSpacing.group)
        .padding(.bottom, 4)
    }

    private var label: some View {
        Text(text).font(.archivo(24, .light)).foregroundStyle(color).accessibilityAddTraits(.isHeader)
    }

    private var unitLabel: some View {
        Text(unit).font(.archivo(14)).foregroundStyle(Color.stashMuted).padding(.trailing, unitInset)
    }
}

/// The app's label voice, a step under the body: regular when it supports something, semibold
/// when it is coloured or chosen.
struct Micro: View {
    let text: String
    var size: CGFloat = 13
    var color: Color = .stashMuted
    var weight: Font.Weight = .regular

    var body: some View {
        Text(text)
            .font(.archivo(size, weight))
            .foregroundStyle(color)
    }
}

extension String {
    /// "quick dinners" reads "Quick dinners": topics and tags are stored lowercase.
    var sentenceCased: String { prefix(1).uppercased() + dropFirst() }
}

extension EnvironmentValues {
    /// Opens the shell's search. Nil outside the tab shell — the search screen itself, previews —
    /// and a nil hides the magnifier.
    @Entry var openSearch: (() -> Void)? = nil
}

/// The STASH wordmark row every section opens with, and the way into search. The magnifier
/// used to sit at the tab bar's right end, ringed and behind a divider; up here, where iOS
/// puts search anyway, the bar is left holding only tabs.
struct StashWordmarkRow: View {
    var trailing: String = ""
    @Environment(\.openSearch) private var openSearch

    var body: some View {
        HStack(spacing: 0) {
            // The wordmark is the one place capitals and tracking stay.
            Text("STASH").font(.archivo(11, .heavy)).tracking(3.4).foregroundStyle(Color.stashInk)
            Spacer()
            if !trailing.isEmpty {
                Micro(text: trailing, size: 14)
            }
            if let openSearch {
                Button(action: openSearch) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color.stashInk)
                        // 44pt to the thumb, one text line to the layout: the title below
                        // stays where it was.
                        .frame(width: 44, height: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                        .padding(.vertical, -16)
                }
                .buttonStyle(.stashPress)
                .accessibilityLabel("Search")
            }
        }
    }
}

/// The standard screen header: the STASH wordmark row plus a big Archivo title.
struct StashHeader: View {
    var title: String
    var trailing: String = ""
    /// A section carried by pictures keeps the heavy title; see the weight rules on `Font`.
    var loud = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StashWordmarkRow(trailing: trailing)
            Text(title)
                .font(.archivo(40, loud ? .heavy : .light))
                .accessibilityAddTraits(.isHeader)
                // One word, one line: at the largest text sizes the title shrinks to fit before it breaks.
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(Color.stashInk)
        }
    }
}

/// A full-width solid-ink pill — the design's single primary action.
struct StashPrimaryButton: View {
    let title: String
    var systemImage: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 15, weight: .semibold))
                }
                Text(title)
                    .font(.archivo(17, .semibold))
            }
            .foregroundStyle(Color.stashOnInk)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(Color.stashInk, in: Capsule())
        }
        .buttonStyle(.stashPress)
    }
}

/// The design's card container: 18pt radius, either a jewel fill or a 1.5pt ink outline.
extension View {
    func stashCard(fill: Color) -> some View {
        padding(18)
            .background(fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    func stashOutlineCard(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.stashInk.opacity(0.9), lineWidth: 1.5)
            )
    }
}

extension Animation {
    /// The app's motion, which is none under Reduce Motion: state still changes, it just does
    /// not travel. Read at each call, so the setting takes effect on the next change.
    static func stash(_ animation: Animation) -> Animation? {
        UIAccessibility.isReduceMotionEnabled ? nil : animation
    }

    /// For a change that only swaps what is showing (one screen for another, a line appearing):
    /// Reduce Motion asks for less movement, not a hard cut, so it still fades, briefly. Use
    /// `stash` instead wherever the same change also slides, grows or reorders something.
    static func stashFade(_ animation: Animation) -> Animation {
        UIAccessibility.isReduceMotionEnabled ? .easeOut(duration: 0.15) : animation
    }
}

/// The pressed state of the app's own buttons: 97% and dimmed while the finger is down.
/// Under Reduce Motion it only dims.
struct StashPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed && !UIAccessibility.isReduceMotionEnabled ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == StashPressStyle {
    static var stashPress: StashPressStyle { StashPressStyle() }
}

/// "1 save", "24 saves": a count with its noun, for the headers that print one.
func counted(_ count: Int, _ noun: String) -> String {
    count == 1 ? "1 \(noun)" : "\(count) \(noun)s"
}

/// A system `Form` in the app's own paper, ink and face, for Settings and the Archive under
/// it. Rows take `stashSurface` from `.listRowBackground` on the form's content, which a
/// modifier out here cannot reach.
extension View {
    func stashForm() -> some View {
        scrollContentBackground(.hidden)
            .background(Color.stashBackground)
            .tint(Color.stashInk)
            .font(.archivo(15))
            // For the form's own secondary text. A row that sets `.secondary` itself still gets
            // the system grey, so rows name `stashMuted`.
            .foregroundStyle(Color.stashInk, Color.stashMuted)
    }
}

/// The hit-area floor, applied where a control draws smaller than a thumb. It grows the
/// layout — the caller's drawing is centred in the larger frame, not stretched to fill it.
extension View {
    /// Grows the hit area to Apple's 44 pt minimum. The visual stays whatever the caller drew.
    func minTapTarget(_ side: CGFloat = 44) -> some View {
        frame(minWidth: side, minHeight: side).contentShape(Rectangle())
    }
}

// MARK: - Shimmer

/// A slow highlight sweep across a placeholder — the app's only loading texture. Static
/// under Reduce Motion: the dimmed block reads as a placeholder without moving.
struct ShimmerModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let phase = timeline.date.timeIntervalSinceReferenceDate
                    .truncatingRemainder(dividingBy: 1.5) / 1.5
                content.overlay {
                    GeometryReader { geo in
                        LinearGradient(
                            colors: [.clear, Color.stashCream.opacity(0.55), .clear],
                            startPoint: .leading, endPoint: .trailing)
                            .frame(width: geo.size.width * 0.6)
                            .offset(x: geo.size.width * 1.6 * phase - geo.size.width * 0.6)
                    }
                }
            }
        }
    }
}

/// A shimmering placeholder block, clipped to its rounded shape.
struct ShimmerBlock: View {
    var cornerRadius: CGFloat = 5

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.stashInk.opacity(0.09))
            .modifier(ShimmerModifier())
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - Category display

extension Category {
    /// The library segment title.
    var displayName: String {
        switch self {
        case .recipe: "Recipes"
        case .fitness: "Health & Fitness"
        case .style: "Style"
        case .travel: "Places"
        case .home: "Home & DIY"
        case .learning: "Learning"
        case .music: "Music"
        case .coding: "Tech"
        case .film: "Film & TV"
        case .other: "Other"
        }
    }

    /// Singular form used on badges.
    var singular: String {
        switch self {
        case .recipe: "Recipe"
        case .fitness: "Health"
        case .style: "Style"
        case .travel: "Place"
        case .home: "Home"
        case .learning: "Learning"
        case .music: "Music"
        case .coding: "Tech"
        case .film: "Film"
        case .other: "Other"
        }
    }

    var color: Color {
        switch self {
        case .recipe: .categoryRecipe
        case .fitness: .categoryFitness
        case .style: .categoryStyle
        case .travel: .categoryTravel
        case .home: .categoryHome
        case .learning: .categoryLearning
        case .music: .categoryMusic
        case .coding: .categoryCoding
        case .film: .categoryFilm
        case .other: .categoryOther
        }
    }

    var symbol: String {
        switch self {
        case .recipe: "fork.knife"
        case .fitness: "dumbbell.fill"
        case .style: "bag.fill"
        case .travel: "mappin.and.ellipse"
        case .home: "house.fill"
        case .learning: "graduationcap.fill"
        case .music: "music.note"
        case .coding: "chevron.left.forwardslash.chevron.right"
        case .film: "film"
        case .other: "sparkles"
        }
    }
}

/// The library segments, in tab order.
let librarySegments: [Category] = [
    .recipe, .fitness, .style, .travel, .home, .learning, .music, .coding, .film, .other,
]

/// The Library tab's shelves: every segment whose own tab is not currently on the pill.
///
/// Recipes live on Cook, music on Music and coding on Code, each richer than a list row, so a
/// Library copy of one of those is the same saves a second time. But the pill is configurable
/// now (`TabSlots`), and a category whose tab has been switched off has nowhere else to be —
/// hiding Code must not also hide every coding save in the app.
func libraryShelves(visible: [StashTab]) -> [Category] {
    let spokenFor = Set(visible.compactMap(\.ownedCategory))
    return librarySegments.filter { !spokenFor.contains($0) }
}

// MARK: - Stage state display

extension StageState {
    var symbol: String {
        switch self {
        case .pending: "clock"
        case .running: "arrow.triangle.2.circlepath"
        case .done: "checkmark.circle.fill"
        case .failed: "xmark.circle.fill"
        case .awaitingBox: "wifi.exclamationmark"
        case .skipped: "minus.circle"
        }
    }

    var tint: Color {
        switch self {
        case .pending: .stashInk.opacity(0.4)
        case .running: Color.categoryOther.asType
        case .done: .categoryCoding
        case .failed: .categoryRecipe
        case .awaitingBox: Color.categoryOther.asType
        case .skipped: .stashInk.opacity(0.4)
        }
    }

    var label: String {
        switch self {
        case .pending: "Pending"
        case .running: "Running"
        case .done: "Done"
        case .failed: "Failed"
        case .awaitingBox: "Awaiting box"
        case .skipped: "Skipped"
        }
    }
}

/// Pipeline stage order, matching the keys `Video` seeds into `stageStatesJSON`.
let pipelineStageOrder = ["enrich", "media", "transcribe", "ocr", "analyze"]

// MARK: - Video view helpers

extension Video {
    /// Decoded category, or `nil` until analysis has run.
    var category: Category? { Category(rawValue: categoryRaw) }

    /// Videos that failed extraction or have not been classified yet — the
    /// "needs a look" pile shown at the end of each library segment.
    var needsLook: Bool { unavailable || categoryRaw.isEmpty }

    /// Saves the pipeline gave up on: gone or private on TikTok, or an analysis that failed.
    /// They leave the Library for Settings › Archive, which retries them.
    var isArchived: Bool { unavailable || (categoryRaw.isEmpty && stageStates.values.contains(.failed)) }

    /// The recipe as the kitchen reads it: US quantities rewritten to metric on the way out
    /// (`Metric.localize`), so saves analyzed before the prompt asked for metric read right too.
    var recipe: RecipeData? {
        guard var recipe = Self.decode(recipeJSON, as: RecipeData.self) else { return nil }
        recipe.ingredients = recipe.ingredients.map(Metric.localize)
        recipe.steps = recipe.steps.map(Metric.localize)
        return recipe
    }
    var codeNote: CodeData? { Self.decode(codeJSON, as: CodeData.self) }

    /// Everything this save is selling, in the order the video presented it. Empty for most
    /// saves and for every save analyzed before `buys` existed — see `BuyPick`.
    var buys: [BuyPick] { Self.decode(buysJSON, as: [BuyPick].self) ?? [] }

    /// Every release this save recommends, in the order the video showed them.
    ///
    /// Falls back to the legacy single `trackJSON` so a library saved before multi-pick
    /// extraction still reads as one pick until the re-analysis pass rewrites it.
    var music: [MusicPick] {
        if let picks = Self.decode(musicJSON, as: [MusicPick].self) { return picks }
        guard let legacy = Self.decode(trackJSON, as: TrackData.self), !legacy.title.isEmpty else {
            return []
        }
        return [MusicPick(kind: .track, title: legacy.title,
                          artist: legacy.artist, link: legacy.universalLink)]
    }

    /// The single pick, when there is exactly one. Nil for a recommendation list — callers that
    /// show one song must not silently show the first of five.
    var soleMusicPick: MusicPick? {
        let picks = music
        return picks.count == 1 ? picks[0] : nil
    }

    var stageStates: [String: StageState] {
        (try? JSONDecoder().decode([String: StageState].self, from: stageStatesJSON)) ?? [:]
    }

    /// A short line for list rows: the caption, falling back to author or the id.
    var subtitle: String {
        if !caption.isEmpty { return caption }
        if !author.isEmpty { return "@\(author)" }
        return videoID
    }

    /// The best display title for a row, honoring the category payload.
    ///
    /// A recommendation list keeps the video's own title: naming it after the first of five
    /// releases would misrepresent four of them.
    var rowTitle: String {
        if let recipe, !recipe.name.isEmpty { return recipe.name }
        if let pick = soleMusicPick, !pick.title.isEmpty { return pick.title }
        if !title.isEmpty { return title }
        return subtitle
    }

    /// A one-line meta string for rows ("5 ingredients · 4 steps", "M83 · synthwave"…).
    var rowMeta: String {
        if let recipe { return "\(recipe.ingredients.count) ingredients · \(recipe.steps.count) steps" }
        if let pick = soleMusicPick {
            let tag = topics.first.map { " · \($0)" } ?? ""
            return pick.artist + tag
        }
        if music.count > 1 { return "\(music.count) releases" }
        if let codeNote, !codeNote.techTags.isEmpty {
            return codeNote.techTags.prefix(3).joined(separator: ", ")
        }
        if !author.isEmpty { return "@\(author)" }
        return topics.prefix(2).joined(separator: " · ")
    }

    /// Clears prior results and re-arms every stage so the pipeline reprocesses this video.
    func resetStagesToPending() {
        let pending: [String: StageState] = [
            "enrich": .pending, "media": .pending, "transcribe": .pending, "ocr": .pending, "analyze": .pending,
        ]
        stageStatesJSON = (try? JSONEncoder().encode(pending)) ?? stageStatesJSON
        unavailable = false
    }

    private static func decode<T: Decodable>(_ data: Data?, as type: T.Type) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}

// MARK: - Shared views

/// A rounded thumbnail; the placeholder is now a solid jewel tile with a cream symbol,
/// matching the Set List row tiles (offline-safe).
struct Thumbnail: View {
    let url: URL?
    let category: Category?
    var size: CGFloat = 44

    var body: some View {
        let tint = category?.color ?? Color.stashInk.opacity(0.35)
        StashImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            ZStack {
                tint
                Image(systemName: category?.symbol ?? "photo")
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(tint.onJewel)
            }
        }
        .frame(width: size, height: size)
        .clipped()                           // touch region too, not just the drawing
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// A small pill showing the category color and name.
struct CategoryBadge: View {
    let category: Category

    var body: some View {
        Micro(text: category.singular, size: 12, color: category.color.onJewel, weight: .semibold)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(category.color, in: Capsule())
    }
}

/// The one empty state every tab shows before anything has been imported: a jewel symbol, a
/// line naming what lands here, and — crucially — the way to fill it. Import is only reachable
/// from the Library header, so a brand-new account landing on Cook or Music would otherwise
/// read a dead end. Each caller must sit inside a `NavigationStack` (all five tabs do).
struct StashEmptyState: View {
    let symbol: String
    var tint: Color = .stashInk.opacity(0.35)
    let title: String
    let message: String
    /// Off when the caller already offers Import a tap away — the Library header has its own
    /// button, and a second one under a half-empty shelf is noise.
    var offersImport = true
    /// Seconds since 1970 when the user told the data guide they asked TikTok for the export;
    /// zero until then. While set, the empty library is a wait, not a dead end.
    @AppStorage(PipelineCenter.exportRequestedKey) private var exportRequestedAt = 0.0

    private var waitingOnTikTok: Bool { offersImport && exportRequestedAt > 0 }

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: waitingOnTikTok ? "envelope.badge.clock" : symbol)
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(tint)
            Text(waitingOnTikTok ? "Waiting on TikTok" : title)
                .font(.archivo(17, .semibold))
                .foregroundStyle(Color.stashInk)
            Text(waitingOnTikTok ? waitingMessage : message)
                .font(.archivo(13))
                .foregroundStyle(Color.stashMuted)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
            if offersImport {
                NavigationLink { ImportView() } label: {
                    // The chip draws ~31pt tall; the frame grows around it, so the capsule
                    // keeps its size and only the hit area reaches 44pt.
                    InfoChip(text: "Import your saves", systemImage: "square.and.arrow.down")
                        .minTapTarget()
                }
                .buttonStyle(.stashPress)
                .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var waitingMessage: String {
        let requested = Date(timeIntervalSince1970: exportRequestedAt)
            .formatted(.relative(presentation: .named))
        return "You asked for your export \(requested). TikTok emails when it is ready, "
            + "usually within the hour, sometimes a day or two. Then bring the file in here."
    }
}

/// The published policy pages. Guideline 5.1.1(i) wants both reachable from inside the app,
/// so they are linked from the sign-in gate — where continuing *is* the agreement — and again
/// from Settings.
/// ponytail: SignInView spells these two URLs out a second time inside a Markdown string,
/// because `Text` only parses link syntax in literal segments — an interpolated URL renders as
/// plain text. Changing the domain means changing both places.
enum StashLegal {
    static let terms = URL(string: "https://stash.dmitrijs.dev/terms")!
    static let privacy = URL(string: "https://stash.dmitrijs.dev/privacy")!
}

// MARK: - Time rail

/// One month's run of saves. Lists are newest-first, so consecutive grouping is enough.
struct MonthRun<Item>: Identifiable {
    let id: String
    /// Section heading — "March", or "March '24" once the year is not this one.
    let title: String
    let year: Int
    let month: Int
    var items: [Item]
}

/// Groups a newest-first list into month runs.
func monthRuns<Item>(_ items: [Item], date: (Item) -> Date) -> [MonthRun<Item>] {
    let calendar = Calendar.current
    let currentYear = calendar.component(.year, from: Date())
    var out: [MonthRun<Item>] = []
    for item in items {
        let parts = calendar.dateComponents([.year, .month], from: date(item))
        guard let year = parts.year, let month = parts.month else { continue }
        let id = "\(year)-\(month)"
        if out.last?.id != id {
            var title = calendar.monthSymbols[month - 1]
            if year != currentYear { title += " '\(String(year % 100))" }
            out.append(MonthRun(id: id, title: title, year: year, month: month, items: []))
        }
        out[out.count - 1].items.append(item)
    }
    return out
}

/// One rail stop: a label and the section id it jumps to.
struct TimeRailEntry: Identifiable {
    let label: String
    let target: String
    var id: String { target }
}

/// Rail stops for a set of month runs: month abbreviations for the current year, then a
/// single year marker per older year, each jumping to that year's newest section.
func timeRailEntries<Item>(for runs: [MonthRun<Item>]) -> [TimeRailEntry] {
    let calendar = Calendar.current
    let currentYear = calendar.component(.year, from: Date())
    var seenYears = Set<Int>()
    var out: [TimeRailEntry] = []
    for run in runs {
        if run.year == currentYear {
            out.append(TimeRailEntry(label: calendar.shortMonthSymbols[run.month - 1], target: run.id))
        } else if !seenYears.contains(run.year) {
            seenYears.insert(run.year)
            out.append(TimeRailEntry(label: "'\(String(run.year % 100))", target: run.id))
        }
    }
    return out
}

/// Right-edge jump rail. Tap a label to jump; press and drag up/down to scrub through
/// months continuously, Contacts-index style. ponytail: no scroll-position sync back into
/// the rail — add only if the highlight feels dead when scrolling.
struct TimeRail: View {
    let entries: [TimeRailEntry]
    let proxy: ScrollViewProxy

    @State private var railHeight: CGFloat = 0
    @State private var scrubTarget: String?
    private let inset: CGFloat = 10

    var body: some View {
        VStack(spacing: 8) {
            ForEach(entries) { entry in
                Button {
                    withAnimation(.stash(.default)) { proxy.scrollTo(destination(of: entry.target), anchor: .top) }
                } label: {
                    Micro(
                        text: entry.label,
                        size: 11,
                        color: scrubTarget == entry.target ? .stashInk : .stashMuted,
                        weight: .semibold
                    )
                }
                .buttonStyle(.stashPress)
            }
        }
        .padding(.vertical, inset)
        .padding(.horizontal, 4)
        .background(Capsule().fill(Color.stashBackground.opacity(0.92)))
        .overlay(Capsule().strokeBorder(Color.stashInk.opacity(0.12), lineWidth: 1))
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { railHeight = geo.size.height }
                    .onChange(of: geo.size.height) { _, new in railHeight = new }
            }
        )
        .contentShape(Capsule())
        // High priority: the per-label Buttons otherwise claim the touch and the drag only
        // ever reports its first point. Taps still land — minimumDistance 0 means touch-down
        // alone jumps — and VoiceOver activates the Buttons directly.
        .highPriorityGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard let target = target(at: value.location.y), target != scrubTarget else { return }
                    scrubTarget = target
                    proxy.scrollTo(destination(of: target), anchor: .top)
                }
                .onEnded { _ in scrubTarget = nil }
        )
        .sensoryFeedback(.selection, trigger: scrubTarget)
        .padding(.trailing, 4)
    }

    /// The newest stop is the top of the page, header and featured card included — landing
    /// on the first month's label leaves the rest of the way up to the thumb.
    private func destination(of target: String) -> String {
        target == entries.first?.target ? stashSectionTopID : target
    }

    /// Which rail entry sits under a finger `y` points down the rail.
    private func target(at y: CGFloat) -> String? {
        guard !entries.isEmpty, railHeight > inset * 2 else { return nil }
        let slot = (railHeight - inset * 2) / CGFloat(entries.count)
        let index = Int((y - inset) / slot)
        return entries[min(entries.count - 1, max(0, index))].target
    }
}

/// A thin outlined capsule chip — an icon plus a label — used for
/// reassurance and sync-status lines (e.g. the connect flow).
struct InfoChip: View {
    let text: String
    let systemImage: String
    var tint: Color = .stashInk

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage).font(.system(size: 11, weight: .bold))
            Micro(text: text, size: 12, color: tint, weight: .semibold)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule().strokeBorder(tint, lineWidth: 1.5))
    }
}

// MARK: - Pushed-screen navigation

/// The back control on every pushed screen — they all hide the navigation bar, so each
/// draws its own. A bare chevron, no ring, no fill. The 36pt footprint is what the ringed
/// circle it replaced occupied, so header rows keep their height and the glyph its spot;
/// the hit area is widened to the 44pt minimum without changing layout. `tint` is for the
/// one site that sits on a photo (the Cook hero) rather than the cream background.
struct StashBackButton: View {
    @Environment(\.dismiss) private var dismiss
    var tint: Color = .stashInk

    var body: some View {
        Button { dismiss() } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint.opacity(0.75))
                // The cream variant sits on a photo; a soft shadow keeps it legible on a bright one.
                .shadow(color: Color.stashDeepInk.opacity(tint == .stashInk ? 0 : 0.45), radius: 3, y: 1)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.stashPress)
        .accessibilityLabel("Back")
    }
}

/// Hiding the navigation bar (`.toolbar(.hidden, for: .navigationBar)`) also switches off
/// the swipe back: UIKit's own delegate on the pop gestures refuses to begin while the bar
/// is hidden. Re-own those delegates class-wide, so every NavigationStack in the app gets
/// the standard left-edge swipe with no per-screen wiring.
///
/// iOS 26 drives the pop through `interactiveContentPopGestureRecognizer` — a pan that may
/// start anywhere in the content — and the classic `interactivePopGestureRecognizer` never
/// begins on its own there. Both go to `SwipeBackDelegate`, which only lets a pan that
/// started in the left-edge strip through: the Mind map canvas drag, the horizontal shelves
/// and the right-edge TimeRail scrub stay untouched, and nothing starts at a stack root
/// (sheets, Cook Mode) or mid-transition, which is where a stray pop corrupts the stack.
extension UINavigationController {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = SwipeBackDelegate.shared
        if #available(iOS 26, *) {
            interactiveContentPopGestureRecognizer?.delegate = SwipeBackDelegate.shared
        }
    }
}

/// A separate object rather than the controller itself, so nothing SwiftUI's private
/// UINavigationController subclass implements can shadow it.
private final class SwipeBackDelegate: NSObject, UIGestureRecognizerDelegate {
    static let shared = SwipeBackDelegate()

    /// The strip a pop may start in — the system's screen-edge region.
    private let edge: CGFloat = 20
    private var startedAtEdge = false

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let view = recognizer.view else { return false }
        startedAtEdge = touch.location(in: view).x <= edge
        return true
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard startedAtEdge,
              let navigation = navigationController(of: recognizer),
              navigation.viewControllers.count > 1,
              navigation.transitionCoordinator == nil
        else { return false }
        // Rightward and mostly horizontal. Velocity, not translation: the pop recognizers
        // ask before they begin, while translation still reads zero.
        guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
        let velocity = pan.velocity(in: pan.view)
        return velocity.x >= abs(velocity.y)
    }

    private func navigationController(of recognizer: UIGestureRecognizer) -> UINavigationController? {
        var responder: UIResponder? = recognizer.view
        while let current = responder {
            if let navigation = current as? UINavigationController { return navigation }
            responder = current.next
        }
        return nil
    }
}

// MARK: - Sorting skeletons

/// A save that is on its way: the category's tint where the thumbnail and two lines will be,
/// a light sweep across every 1.4 s, and the category's symbol breathing in the square. Under
/// Reduce Motion it is a still, tinted placeholder.
struct SkeletonRow: View {
    let tint: Color
    let symbol: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep = false
    @State private var breathe = false

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tint.opacity(0.12))
                .frame(width: 52, height: 52)
                .overlay {
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(tint.opacity(reduceMotion ? 0.5 : (breathe ? 0.7 : 0.35)))
                }
            VStack(alignment: .leading, spacing: 8) {
                Capsule().fill(tint.opacity(0.12)).frame(width: 180, height: 12)
                Capsule().fill(tint.opacity(0.12)).frame(width: 110, height: 9)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 68)
        .overlay {
            if !reduceMotion {
                GeometryReader { geo in
                    LinearGradient(colors: [.clear, tint.opacity(0.10), .clear],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: geo.size.width * 0.5)
                        .offset(x: sweep ? geo.size.width : -geo.size.width * 0.5)
                }
                .allowsHitTesting(false)
            }
        }
        .clipped()
        .accessibilityLabel("Sorting a save")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { sweep = true }
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { breathe = true }
        }
    }
}

/// Up to five skeleton rows and a count of the rest — the same cap every shelf has, because
/// building hundreds of animated placeholders is what made Library slow the first time.
struct SkeletonShelf: View {
    let count: Int
    let tint: Color
    let symbol: String

    static let visible = 5

    var body: some View {
        if count > 0 {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<min(count, Self.visible), id: \.self) { _ in
                    SkeletonRow(tint: tint, symbol: symbol)
                    Divider().overlay(Color.stashInk.opacity(0.12))
                }
                if count > Self.visible {
                    Micro(text: "+\(count - Self.visible) more sorting", size: 11, color: tint.asType, weight: .semibold)
                        .padding(.top, 8)
                }
            }
            .transition(.opacity)
        }
    }
}

/// The library's shape as one bar: a tinted segment per category, proportional to its share,
/// and the four largest named under it. `ink` is the legend's colour — cream on the Import
/// hero's green card, ink everywhere else.
struct MapBar: View {
    let shares: [(category: Category, count: Int)]
    var ink: Color = .stashMuted

    var body: some View {
        let total = max(1, shares.reduce(0) { $0 + $1.count })
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let gaps = CGFloat(max(0, shares.count - 1)) * 2
                HStack(spacing: 2) {
                    ForEach(shares, id: \.category) { share in
                        Capsule()
                            .fill(share.category.color)
                            .frame(width: max(3, (geo.size.width - gaps) * CGFloat(share.count) / CGFloat(total)))
                    }
                }
            }
            .frame(height: 6)
            Micro(text: shares.prefix(4).map { "\($0.category.displayName) ~\($0.count)" }.joined(separator: "   "),
                  size: 11, color: ink, weight: .semibold)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shares.prefix(4).map { "\($0.category.displayName), about \($0.count)" }.joined(separator: ", "))
    }
}
