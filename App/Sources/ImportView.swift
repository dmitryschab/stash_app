// ImportView.swift
//
// The Import screen (pushed from Library), which doubles as pipeline status/history. It
// imports a TikTok or Instagram export (the zip as downloaded, an extracted folder, or the JSON file),
// runs the pipeline via `PipelineRunner`, shows live progress and model-box reachability,
// and hosts the box-config settings sheet.
//
// One thing is primary: the hero card only reports, the black pill only picks a file, and
// everything else is a row in the options card below it. This is also the screen where a
// library leaves the phone, so the third-party processing is disclosed on it — named
// providers, in their own card between the options and the error line.
// The `ConnectFlowView` mockup is reachable from here in DEBUG only; see `connectPrototype`.

import SwiftUI
import SwiftData
import Observation
import UIKit
import UniformTypeIdentifiers
import TikTokBrainKit

// MARK: - Box status

enum BoxStatus {
    case unknown, checking, online, offline

    var label: String {
        switch self {
        case .unknown: "Not checked"
        case .checking: "Checking…"
        case .online: "Online"
        case .offline: "Unreachable"
        }
    }

    var color: Color {
        switch self {
        case .unknown: .stashInk.opacity(0.45)
        case .checking: .categoryMusic
        case .online: .categoryCoding
        case .offline: Color.categoryOther.asType
        }
    }

    var symbol: String {
        switch self {
        case .unknown: "questionmark.circle"
        case .checking: "arrow.triangle.2.circlepath"
        case .online: "checkmark.circle.fill"
        case .offline: "wifi.exclamationmark"
        }
    }
}

// MARK: - Box config storage

/// Default box configuration: the cloud pipeline API. There is no compiled-in bearer any
/// more — every /v1 call carries the signed-in user's JWT from `StashSession` — but debug
/// builds can still point the base URL at a local box. Debug only: that field decides where
/// the session tokens are posted.
enum BoxDefaults {
    static let baseURL = "https://stash.dmitrijs.dev/v1"
    static let chatModel = "google.gemma-4-26b-a4b"   // pinned server-side; informational
    static let whisperModel = "whisper-large-v3-turbo" // pinned server-side; informational
}

func makeBoxConfig(baseURL: String, chatModel: String, whisperModel: String,
                   auth: StashAuthProvider = StashSession.authProvider) -> BoxConfig {
    BoxConfig(
        baseURL: URL(string: baseURL) ?? URL(string: "http://localhost:9")!,
        chatModel: chatModel,
        whisperModel: whisperModel,
        auth: auth
    )
}

// MARK: - View

struct ImportView: View {
    @Environment(\.modelContext) private var context
    @Query private var videos: [Video]
    private var controller = PipelineCenter.shared
    private var session = StashSession.shared
    @State private var showImporter = false
    @State private var showSettings = false
    @State private var showGuide = false
    @State private var showInstagramGuide = false
    /// Set when the clipboard held nothing importable, cleared by the next paste.
    @State private var pasteNotice: String?
    #if DEBUG
    @State private var showConnect = false
    #endif

    private var usesCloudImport: Bool { PipelineCenter.cloudImportEnabled }

    /// What one shared TikTok spends: the save, its transcript, and reading the words burned
    /// into its frames. Named so the paste row and the budget copy cannot drift apart.
    static let sharedVideoCost = 3

    var body: some View {
        // Importing is the first thing that needs an account, so this is where a sample
        // preview ends: every door into Import lands on the way to the sign-in gate.
        if StashSession.shared.isSamplePreview { samplePreviewGate } else { importBody }
    }

    private var samplePreviewGate: some View {
        VStack(spacing: StashSpacing.group) {
            StashEmptyState(symbol: "square.and.arrow.down",
                            title: "This is a sample library",
                            message: "Sign in to bring your own TikTok saves in. "
                                + "The sample goes away when you do.",
                            offersImport: false)
            StashPrimaryButton(title: "Sign in") { StashSession.shared.signOut() }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.stashBackground.ignoresSafeArea())
    }

    private var importBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                topBar
                    // The focus picker holds off while this screen is up (PipelineCenter.screenBusy).
                    .onAppear { controller.screenDidAppear() }
                    .onDisappear { controller.screenDidDisappear() }
                syncCard.padding(.top, 16)
                primaryAction.padding(.top, StashSpacing.group)
                optionCard.padding(.top, 16)
                cloudDisclosure.padding(.top, StashSpacing.group)
                if !usesCloudImport {
                    boxCard.padding(.top, 12)
                }
                #if DEBUG
                connectPrototype.padding(.top, 12)
                #endif
                if let error = controller.lastError {
                    errorLine(error).padding(.top, StashSpacing.group)
                }
                // Only once there is a finished library to count. Before that the tiles are a
                // grid of zeroes under a screen that is asking for a file.
                if heroState == .ready {
                    librarySection.padding(.top, StashSpacing.group)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, stashTabBarClearance)
        }
        .background(Color.stashBackground.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.json, .folder, .zip],
            allowsMultipleSelection: false
        ) { handleImport($0) }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showGuide) { DataDownloadGuideView() }
        .sheet(isPresented: $showInstagramGuide) { InstagramSavesGuideView() }
        .task {
            // The counter on this screen is the one the user reads before spending, so make it
            // authoritative rather than however fresh the last foreground left it.
            await session.refreshQuota()
            if usesCloudImport {
                controller.syncCloudImportIfNeeded()
            } else {
                await controller.pingBox()
            }
        }
    }

    // MARK: - Sections

    private var topBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                StashBackButton()
                Spacer()
                Button { showSettings = true } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.stashInk)
                }
                .buttonStyle(.stashPress)
                .accessibilityLabel("Settings")
            }
            Text("Import")
                .font(.archivo(40, .light))
                .accessibilityAddTraits(.isHeader)
                // One word, one line: at the largest text sizes the title shrinks to fit before it breaks.
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(Color.stashInk)
                .padding(.top, 4)
        }
        .padding(.top, 8)
    }

    /// The headline card: where the library stands, and nothing else. It used to be a button
    /// opening the same file picker as the black pill below it, so the screen had two primaries
    /// competing for the same tap — and before that it opened `ConnectFlowView`, the OAuth
    /// mockup, a promise the app cannot keep (guideline 2.2). Now it only reports: the state,
    /// the budget left, the progress bar.
    private var syncCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(heroTitleLine)
                .font(.archivo(24, .heavy))
                .foregroundStyle(Color.stashOnAccent)
            Text(subtitleLine)
                .font(.archivo(14))
                .foregroundStyle(Color.stashOnAccent)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            if let quota = session.quota { budgetBadge(quota).padding(.top, 10) }
            if let progress = localProgress, progress.total > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.stashOnAccent.opacity(0.25))
                        Capsule().fill(Color.stashOnAccent)
                            .frame(width: geo.size.width * CGFloat(progress.done) / CGFloat(progress.total))
                    }
                }
                .frame(height: 8)
                .padding(.top, 14)
            }
            if heroState == .syncing, controller.isShapingLibrary, !controller.mapShares.isEmpty {
                MapBar(shares: controller.mapShares, ink: .stashOnAccent)
                    .padding(.top, 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .stashCard(fill: .categoryCoding)
    }

    /// Both halves of the spent badge are pinned across themes, the same trick the guide's
    /// callout uses. `stashOnAccent` is cream in light and near-black in dark, so a capsule
    /// filled with it would swallow the dark text it is there to carry.
    private static let spentBadgeFill = Color.stashCream
    private static let spentBadgeInk = Color.stashDeepInk

    /// The screen's one budget number. Settings counts the same allowance out bucket by bucket;
    /// here it is the single figure spending is measured against.
    ///
    /// Spent, it inverts out of the jewel card instead of tinting itself: amber on forest green
    /// was about 1.8:1, and this is the number the user is looking for when nothing imports.
    /// Still the hourglass rather than a warning glyph — nothing broke and nothing is lost, the
    /// month simply has to turn over.
    @ViewBuilder
    private func budgetBadge(_ quota: Quota) -> some View {
        let text = Self.budgetBadge(remaining: quota.remaining)
        if quota.remaining == 0 {
            HStack(spacing: 6) {
                Image(systemName: "hourglass").font(.system(size: 10, weight: .bold))
                Micro(text: text, size: 11, color: Self.spentBadgeInk, weight: .semibold)
            }
            .foregroundStyle(Self.spentBadgeInk)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Self.spentBadgeFill))
        } else {
            Micro(text: text, size: 11, color: .stashOnAccent, weight: .semibold)
        }
    }

    static func budgetBadge(remaining: Int) -> String {
        switch remaining {
        case 0: "No videos left"
        case 1: "1 video left"
        default: "\(remaining) videos left"
        }
    }

    #if DEBUG
    /// The TikTok connect mockup, kept because it is the source of the screens in the Data
    /// Portability application — but there is no OAuth and no networking behind it, and its
    /// success screen states a favourite count it made up. Shipping it would be a
    /// non-functional demo the reviewer can reach (guideline 2.2), so the entry point, its
    /// state and its sheet all compile out of Release.
    private var connectPrototype: some View {
        Button { showConnect = true } label: {
            InfoChip(text: "Connect flow mockup", systemImage: "hammer.fill", tint: .stashInk.opacity(0.5))
        }
        .buttonStyle(.stashPress)
        .sheet(isPresented: $showConnect) { ConnectFlowView() }
    }
    #endif

    /// What the hero is reporting right now. Three states, one of which expires.
    enum HeroState { case idle, syncing, ready }

    private var heroState: HeroState {
        Self.heroState(cloud: controller.cloudStatus, isImporting: controller.isImporting, now: Date())
    }

    private var heroTitleLine: String {
        guard usesCloudImport else {
            return controller.isImporting ? "Syncing favorites" : "Import your saves"
        }
        return Self.heroTitle(heroState)
    }

    /// The hero's state as a function of values, so the day-long expiry and the reading case can
    /// be checked without a pipeline — the same shape as `PipelineCenter.shellStatus`.
    ///
    /// `lastSummary` is deliberately not an input: it is also written the moment a file is
    /// picked ("Reading your export…"), so a card reading it would announce a finished library
    /// while it is still parsing one.
    static func heroState(cloud: CloudImportStatus?, isImporting: Bool, now: Date) -> HeroState {
        guard let cloud else { return .idle }
        switch cloud.state {
        case .accepted, .fastPass:
            return .syncing
        case .completed:
            // A finished import stops being news after a day, and an export being read right
            // now must not still read as "ready".
            guard !isImporting, now.timeIntervalSince(cloud.updatedAt) < 86_400 else { return .idle }
            return .ready
        case .cancelled:
            return .idle
        }
    }

    static func heroTitle(_ state: HeroState) -> String {
        switch state {
        case .idle: "Import your saves"
        case .syncing: "Syncing your saves"
        case .ready: "Library ready"
        }
    }

    /// The line under the title, or nil when the card should fall through to whatever the
    /// controller last said. Counts the win first: the old copy read "Complete · 12 unavailable
    /// · 3 partial failures", which named only what went wrong and in words nobody owns.
    static func heroSubtitle(_ state: HeroState, _ cloud: CloudImportStatus?) -> String? {
        guard let cloud else { return nil }
        switch state {
        case .syncing:
            // While the map is still settling the library has no shape yet; say what is being
            // built from, not a count that reads as stalled at 0. Only until the fast pass has
            // passed the sample, so a map that stalled cannot hold the card for the whole import.
            if let map = cloud.map, map.done < map.sampled, cloud.fastPass.done < map.sampled {
                return "Shaping your library from \(map.sampled) saves · \(map.done) sorted so far"
            }
            let sorted = "Sorted \(cloud.fastPass.done) of \(cloud.fastPass.total)"
            if cloud.fastPass.total > CloudImportLimits.firstSlice,
               cloud.fastPass.done >= CloudImportLimits.firstSlice {
                return "Your newest saves are ready. Browse while the rest sorts · " + sorted
            }
            return sorted + " · you can close the app, Stash pings you when it is done"
        case .ready:
            // Clamped like `notifyLibraryReady`: an import that resolved nothing must not read
            // as a negative count.
            let sorted = max(0, cloud.fastPass.done - cloud.unavailable)
            let missed = cloud.unavailable + cloud.partialFailures
            return "\(counted(sorted, "video")) sorted onto your shelves"
                + (missed > 0 ? " · \(missed) could not be read (private or deleted on TikTok)" : "")
        case .idle:
            guard cloud.state == .cancelled else { return nil }
            return "Cancelled · \(cloud.fastPass.done) of \(cloud.fastPass.total) sorted"
        }
    }

    private var subtitleLine: String {
        if usesCloudImport {
            if let line = Self.heroSubtitle(heroState, controller.cloudStatus) { return line }
            if controller.cloudSyncing { return "Checking with Stash…" }
            if let summary = controller.lastSummary { return summary }
            // Reached on a fresh account, and once a finished import is a day old, so it says
            // what to do next rather than what the build is configured for.
            return "Pick your TikTok or Instagram export and Stash builds the library."
        }
        if let progress = controller.progress {
            return "\(progress.done) of \(progress.total) processed"
        }
        if let summary = controller.lastSummary { return summary }
        return "Sync the videos you favorite, or import an export below."
    }

    #if DEBUG
    /// The hero is the first thing on this screen and its three states hang on a timestamp and a
    /// flag, neither of them visible from any single call site — so the table gets checked.
    static func selfTest() -> Bool {
        let now = Date()
        func box(_ state: CloudImportState, _ done: Int, _ total: Int, unavailable: Int = 0,
                 partial: Int = 0, ago: TimeInterval = 0, map: CloudImportMap? = nil) -> CloudImportStatus {
            CloudImportStatus(importID: "imp-1", state: state,
                              fastPass: CloudImportProgress(done: done, total: total),
                              unavailable: unavailable, partialFailures: partial,
                              estimatedCostUSD: 0, updatedAt: now.addingTimeInterval(-ago), map: map)
        }
        func hero(_ cloud: CloudImportStatus?, importing: Bool = false) -> HeroState {
            heroState(cloud: cloud, isImporting: importing, now: now)
        }
        let finished = box(.completed, 941, 941, unavailable: 12, ago: 3_600)
        return hero(nil) == .idle
            && hero(nil, importing: true) == .idle
            && hero(box(.accepted, 0, 941)) == .syncing
            && hero(box(.fastPass, 412, 941)) == .syncing
            && hero(finished) == .ready
            && hero(finished, importing: true) == .idle          // a new export is being read
            && hero(box(.completed, 941, 941, ago: 25 * 3_600)) == .idle
            && hero(box(.cancelled, 3, 941)) == .idle
            && heroTitle(hero(finished)) == "Library ready"
            && heroTitle(hero(box(.fastPass, 1, 2))) == "Syncing your saves"
            && heroTitle(hero(nil)) == "Import your saves"
            && heroSubtitle(.ready, finished)
                == "929 videos sorted onto your shelves · 12 could not be read (private or deleted on TikTok)"
            && heroSubtitle(.ready, box(.completed, 20, 20)) == "20 videos sorted onto your shelves"
            && heroSubtitle(.syncing, box(.fastPass, 4, 9))
                == "Sorted 4 of 9 · you can close the app, Stash pings you when it is done"
            && heroSubtitle(.idle, box(.completed, 20, 20, ago: 25 * 3_600)) == nil
            && heroSubtitle(.idle, nil) == nil
            // While the map settles the card says what it is building from, not "0 of 941".
            && heroSubtitle(.syncing, box(.fastPass, 0, 941, map: CloudImportMap(sampled: 60, done: 12)))
                == "Shaping your library from 60 saves · 12 sorted so far"
            && heroSubtitle(.syncing, box(.fastPass, 412, 941, map: CloudImportMap(sampled: 60, done: 60)))
                == "Your newest saves are ready. Browse while the rest sorts · Sorted 412 of 941"
            // A map that stalled must not hold the card: once the fast pass has passed the
            // sample, progress is the honest line.
            && heroSubtitle(.syncing, box(.fastPass, 412, 941, map: CloudImportMap(sampled: 60, done: 12)))
                == "Your newest saves are ready. Browse while the rest sorts · Sorted 412 of 941"
            // The box sorts newest first in slices of 100: the line changes at the slice, and a
            // library that is one slice never shows it.
            && heroSubtitle(.syncing, box(.fastPass, 99, 941))
                == "Sorted 99 of 941 · you can close the app, Stash pings you when it is done"
            && heroSubtitle(.syncing, box(.fastPass, 100, 941))
                == "Your newest saves are ready. Browse while the rest sorts · Sorted 100 of 941"
            && heroSubtitle(.syncing, box(.fastPass, 60, 100))
                == "Sorted 60 of 100 · you can close the app, Stash pings you when it is done"
            // A spent budget has to say so in words, not only in the badge's colour.
            && budgetBadge(remaining: 120) == "120 videos left"
            && budgetBadge(remaining: 1) == "1 video left"
            && budgetBadge(remaining: 0) == "No videos left"
    }
    #endif

    /// Guideline 5.1.2(i): the third parties that will see the library, named immediately above
    /// the button that hands it over — not in a policy page the user would have to go hunting
    /// for. The three names match the sub-processors the privacy policy lists, and the split is
    /// the real one: Groq gets the audio track, Bedrock gets text only, and Clef (through
    /// OpenRouter) gets the caption and hashtags for the first sort.
    private var cloudDisclosure: some View {
        VStack(alignment: .leading, spacing: 8) {
            Micro(text: "Processed in the cloud", size: 14, color: .stashInk, weight: .semibold)
            Text("Stash servers download each video you submit. Its audio goes to Groq, Inc. "
                 + "(United States) for speech-to-text; the caption, transcript and on-screen "
                 + "text go to AWS Bedrock (Frankfurt) to write the summary and pick the "
                 + "category. The caption, hashtags, creator name and sound title also go to "
                 + "Cloudflare's Clef model, through OpenRouter, Inc. (United States), for a first "
                 + "sort while that runs, and a photo post's images go to OpenRouter to be read. "
                 + "The downloaded video is deleted straight after, and nothing is used to train "
                 + "models.")
                .font(.archivo(13))
                .foregroundStyle(Color.stashMuted)
                .fixedSize(horizontal: false, vertical: true)
            Link(destination: StashLegal.privacy) {
                Micro(text: "Read the privacy policy", size: 12, color: .stashInk, weight: .semibold)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .stashOutlineCard()
    }

    /// The screen's one primary action, and a caption naming every shape the picker accepts —
    /// the zip included, which used to be greyed out in the sheet with no explanation.
    private var primaryAction: some View {
        VStack(spacing: StashSpacing.item) {
            StashPrimaryButton(title: "Choose your export", systemImage: "square.and.arrow.down") {
                showImporter = true
            }
            .disabled(controller.isImporting)
            .opacity(controller.isImporting ? 0.5 : 1)
            Text("TikTok or Instagram: zip, folder or JSON. Stash unpacks it.")
                .font(.archivo(12))
                .foregroundStyle(Color.stashMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
    }

    /// Everything that is not the primary action, as two rows of the same shape. The guide used
    /// to be a 15pt link nobody could hit, and the share extension was a sentence of static
    /// text — a way in nobody knows about is not a way in.
    private var optionCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            // No chevron: this row acts where it stands. `chevron.right` is reserved for the
            // rows that put another screen in front of you, like the guide below.
            optionRow(
                title: "Paste a TikTok link",
                subtitle: "Costs \(Self.sharedVideoCost) of your budget: the save, its transcript "
                    + "and the words on screen.",
                pushes: false,
                action: pasteLink
            )
            if let pasteNotice {
                Text(pasteNotice)
                    .font(.archivo(12, .semibold))
                    .foregroundStyle(Color.categoryOther.asType)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }
            Rectangle()
                .fill(Color.stashInk.opacity(0.15))
                .frame(height: 1)
            optionRow(
                title: "How to get your TikTok data",
                subtitle: "TikTok takes up to 2 days",
                action: { showGuide = true }
            )
            Rectangle()
                .fill(Color.stashInk.opacity(0.15))
                .frame(height: 1)
            optionRow(
                title: "How to get your Instagram saves",
                subtitle: "Saved reels only · Meta emails you when it's ready",
                action: { showInstagramGuide = true }
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .stashOutlineCard(padding: 0)
    }

    /// One row of `optionCard`: a title, the cost or the wait underneath, and — only where the
    /// tap puts another screen in front of you — the chevron that says so. 56pt tall before the
    /// text wraps, so the whole row is the target rather than the glyph at its edge.
    private func optionRow(title: String, subtitle: String, pushes: Bool = true,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.archivo(15, .semibold))
                        .foregroundStyle(Color.stashInk)
                    Text(subtitle)
                        .font(.archivo(12))
                        .foregroundStyle(Color.stashMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if pushes {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.stashMuted)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.stashPress)
    }

    /// Takes the TikTok link off the clipboard and hands it to the share extension's inbox, so
    /// a pasted link and a shared one travel the identical path — `drainSharedInbox` is what
    /// the app already runs on every foreground.
    ///
    /// ponytail: reads `UIPasteboard.general.string` directly rather than wiring up a
    /// `PasteButton`, so iOS shows its own "Allow Paste?" alert first. A denial is
    /// indistinguishable here from an empty clipboard and reads as the same notice.
    private func pasteLink() {
        pasteNotice = nil
        guard UIPasteboard.general.hasStrings,
              let text = UIPasteboard.general.string,
              let link = TikTokLink.firstLink(in: text) else {
            pasteNotice = "No TikTok link on the clipboard."
            return
        }
        // Nil only when the app group is missing from the signed entitlements, which is the
        // same failure the share extension reports in the same words.
        guard let inbox = SharedInbox(), (try? inbox.write(link)) != nil else {
            controller.lastError = "Stash can't save right now"
            return
        }
        controller.drainSharedInbox()
        // The drain is a round trip; without a word here a good paste and a dead button look
        // identical until the save lands in the Library.
        pasteNotice = "Saved. Stash is fetching it."
    }

    private func errorLine(_ error: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 13, weight: .bold))
            Text(error)
                .font(.archivo(13, .semibold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            // An error that only clears itself on the next import is a permanent one to anybody
            // who decided not to retry.
            Button { controller.dismissShellStatus() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .minTapTarget()
            }
            .buttonStyle(.stashPress)
            .accessibilityLabel("Dismiss")
        }
        .foregroundStyle(Color.categoryRecipe)
    }

    private var boxCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Micro(text: "Model box", size: 12)
                Spacer()
                HStack(spacing: 8) {
                    Image(systemName: controller.boxStatus.symbol)
                        .font(.system(size: 12, weight: .bold))
                    Micro(text: controller.boxStatus.label, size: 12, color: controller.boxStatus.color, weight: .semibold)
                }
                .foregroundStyle(controller.boxStatus.color)
            }
            Button {
                Task { await controller.pingBox() }
            } label: {
                Micro(text: "Check again", size: 12, color: .stashInk, weight: .semibold)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Capsule().strokeBorder(Color.stashInk, lineWidth: 1.5))
            }
            .buttonStyle(.stashPress)
            .disabled(controller.boxStatus == .checking)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .stashOutlineCard()
    }

    private var librarySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            StashHeading(text: "Library")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                ForEach(librarySegments, id: \.self) { category in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(count(category))")
                            .font(.archivo(26, .light))
                            .foregroundStyle(Color.stashInk)
                        Micro(text: category.displayName, size: 13, color: .stashInk)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(category.color.wash, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            let flagged = videos.filter { $0.needsLook && !$0.isArchived }.count
            if flagged > 0 {
                HStack {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 12, weight: .bold))
                        Micro(text: "Needs a look", size: 12, color: Color.categoryOther.asType, weight: .semibold)
                    }
                    .foregroundStyle(Color.categoryOther.asType)
                    Spacer()
                    Text("\(flagged)")
                        .font(.archivo(15, .semibold))
                        .foregroundStyle(Color.stashInk)
                        .monospacedDigit()
                }
                .stashOutlineCard()
            }
        }
    }

    // MARK: - Helpers

    private var localProgress: (done: Int, total: Int)? {
        guard !usesCloudImport else {
            guard let status = controller.cloudStatus else { return nil }
            return (status.fastPass.done, status.fastPass.total)
        }
        return controller.progress
    }

    private func count(_ category: Category) -> Int {
        videos.filter { !$0.needsLook && $0.category == category }.count
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            Task { await controller.runImport(url: url) }
        case .failure(let error):
            controller.lastError = error.localizedDescription
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var videos: [Video]
    private var controller = PipelineCenter.shared
    private var session = StashSession.shared
    @State private var confirmDelete = false
    @State private var isDeleting = false
    @State private var exportFile: URL?
    @State private var isExporting = false
    @State private var accountError: String?
    @State private var showPaywall = false
    /// Debug and TestFlight only for now; see `TikTokConnectSection.isOffered`.
    @State private var offersTikTok = false
    /// See `TikTokConnectSection.regionStorefront`. Read before the section shows, so its
    /// connect button never flashes in and out.
    @State private var tiktokStorefront: String?
    /// The pill's slots. See `TabSlots` for the two rules this editor has to respect.
    @AppStorage(TabSlots.key) private var slotsRaw = TabSlots.encode(TabSlots.fallback)
    @AppStorage(MusicService.key) private var musicService = ""
    /// Saves still classified from the caption alone — the backfill's work queue.
    private var missingTranscripts: Int { videos.filter(\.needsTranscript).count }
    /// Saves whose frames have not been read yet.
    private var missingVisualText: Int { videos.filter(\.needsVisualRead).count }
    // Development-only overrides, and gated because of what the first one does: the base URL
    // is where `StashSession` posts the Apple identity token and the rotating refresh token,
    // and where every /v1 call carries the session JWT. An editable field in a shipping build
    // is a way to talk a user into handing all three to another host. The two model names
    // never had an effect to begin with — the server pins both.
    #if DEBUG
    @AppStorage("boxBaseURL") private var boxBaseURL = BoxDefaults.baseURL
    @AppStorage("chatModel") private var chatModel = BoxDefaults.chatModel
    @AppStorage("whisperModel") private var whisperModel = BoxDefaults.whisperModel
    @AppStorage(CloudImportFeatureFlag.forceLocalKey) private var forceLocalImport = false
    #endif

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if session.isSamplePreview {
                        Section("Account") {
                            Text("You are looking at a sample library. Sign in to import your own saves.")
                                .font(.archivo(13))
                                .foregroundStyle(Color.stashMuted)
                            Button("Sign in") { session.signOut() }
                        }
                    } else {
                        if offersTikTok { TikTokConnectSection(storefront: tiktokStorefront) }
                        accountSection
                        subscriptionSection
                    }
                    if let quota = session.quota { quotaSection(quota) }
                    tabBarSection
                    Section("Music") {
                        Picker("Open releases in", selection: $musicService) {
                            Text("Ask on first tap").tag("")
                            ForEach(MusicService.allCases) { Text($0.label).tag($0.rawValue) }
                        }
                    }
                    #if DEBUG
                    Section("Stash cloud") {
                        field("Base URL", text: $boxBaseURL, placeholder: BoxDefaults.baseURL, disableAutocaps: true)
                        field("Chat model", text: $chatModel, placeholder: BoxDefaults.chatModel)
                        field("Whisper model", text: $whisperModel, placeholder: BoxDefaults.whisperModel)
                    }
                    Section {
                        Text("Analysis and transcription run on the Stash cloud by default. Point the base URL at your own model box for local development; models are pinned server-side either way.")
                            .font(.archivo(13))
                            .foregroundStyle(Color.stashMuted)
                    }
                    #endif
                    // Every action here needs a real TikTok video id, and the seeded demo library's
                    // ids are invented — on a reviewer's account these are buttons that can only
                    // fail, and re-analyze would spend budget rewriting the curated sample.
                    if StashSession.shared.isDemoAccount {
                        Section("Library") {
                            Text("This is a demo library, so the analysis actions are off. Import your own TikTok export to enable them.")
                                .font(.archivo(13))
                                .foregroundStyle(Color.stashMuted)
                        }
                    } else {
                    Section("Library") {
                        NavigationLink { ArchiveView() } label: {
                            LabeledContent("Archive", value: "\(videos.filter(\.isArchived).count)")
                        }
                        Button {
                            controller.reanalyzeLibrary()
                        } label: {
                            if controller.isImporting, let p = controller.progress {
                                Text("Working… \(p.done)/\(p.total)")
                            } else {
                                Text("Re-analyze library (\(counted(videos.count, "video")))")
                            }
                        }
                        .disabled(controller.isImporting)
                        Text("Re-runs classification on every saved video against the current categories, using text already fetched, with no re-download. Costs a few cents and can take several minutes.")
                            .font(.archivo(13))
                            .foregroundStyle(Color.stashMuted)

                        Button {
                            controller.backfillTranscripts()
                        } label: {
                            Text("Fetch missing transcripts (\(missingTranscripts))")
                        }
                        .disabled(controller.isImporting || missingTranscripts == 0)
                        Text("Most saves were never transcribed, so their summaries come from the caption alone. This fetches the audio transcript and re-analyzes each one with it. It spends one unit of your budget per video, and transcription is rate-limited hourly, so run it again until the count reaches zero.")
                            .font(.archivo(13))
                            .foregroundStyle(Color.stashMuted)

                        Button {
                            controller.backfillVisualText()
                        } label: {
                            Text("Read on-screen text (\(missingVisualText))")
                        }
                        .disabled(controller.isImporting || missingVisualText == 0)
                        Text("Reads the words burned into each video's frames, often the real content on TikTok, and re-analyzes with them. Reading is done on your device, but each video has to be fetched through Stash first, so this spends one unit of your budget per video.")
                            .font(.archivo(13))
                            .foregroundStyle(Color.stashMuted)
                    }
                    }
                    legalSection
                    #if DEBUG
                    Section("Developer") {
                        Toggle("Force on-device import", isOn: $forceLocalImport)
                        Text("Cloud import is the default: the box processes the whole library in the background. Enable this to run the on-device pipeline instead (local-box development).")
                            .font(.archivo(13))
                            .foregroundStyle(Color.stashMuted)
                    }
                    #endif
                }
                .listRowBackground(Color.stashSurface)
            }
            .stashForm()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            // A sheet under this one would fail to present; the picker waits (PipelineCenter.screenBusy).
            .onAppear { controller.screenDidAppear() }
            .onDisappear { controller.screenDidDisappear() }
            // The bar draws its title and button in the system face unless handed the text.
            .toolbar {
                ToolbarItem(placement: .principal) { Text("Settings").font(.archivo(17, .semibold)) }
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Text("Done").font(.archivo(16, .semibold)) }
                }
            }
            .task {
                tiktokStorefront = await TikTokConnectSection.regionStorefront()
                offersTikTok = await TikTokConnectSection.isOffered()
            }
            .sheet(isPresented: $showPaywall) {
                NavigationStack {
                    PaywallView(showsAccountLinks: false)
                        .navigationTitle("Stash Pro")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showPaywall = false }
                            }
                        }
                }
            }
            // Guideline 5.1.1(v) asks for deletion the user can actually find and understand,
            // so the dialog names each store instead of saying "everything".
            .confirmationDialog("Delete your Stash account?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete account and all data", role: .destructive) { deleteAccount() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("""
                    Deletes on the Stash server: your account, your sign-in, your remaining \
                    budget, and every import record and analysis result stored for you.
                    Deletes on this iPhone: all \(videos.count) saved videos with their \
                    transcripts and on-screen text, the cached thumbnails and album covers, \
                    and your session.
                    Your videos on TikTok are untouched. This cannot be undone.
                    """)
            }
        }
    }

    // MARK: - Subscription

    /// The only way into the paywall once you are past it, and the reason this section exists.
    ///
    /// Build 28 was rejected under guideline 2.1(b): App Review could not find the In-App
    /// Purchase. They were right — `RootView.paidShell` renders the paywall *instead of* the
    /// shell, so the screen is unreachable by construction the moment an account is entitled,
    /// and a demo account is entitled unconditionally (`stash_subscription.is_entitled`). The
    /// reviewer had no path to Stash Pro at all. Neither did a subscriber wanting to see what
    /// they pay or hit Restore. One row fixes both.
    private var subscriptionSection: some View {
        Section("Subscription") {
            Button { showPaywall = true } label: {
                LabeledContent("Stash Pro") {
                    Text(subscriptionStatus).foregroundStyle(Color.stashMuted)
                }
            }
            Text("Opens the Stash Pro page, where you can subscribe, see the price and renewal terms, or restore a purchase.")
                .font(.archivo(13))
                .foregroundStyle(Color.stashMuted)
        }
    }

    /// Three states, not two: paid, on the free trial, and neither. A trial user told
    /// "Not subscribed" learns nothing about the fifty videos they are in the middle of.
    private var subscriptionStatus: String {
        if session.isEntitled { return "Subscribed" }
        if let quota = session.quota, quota.isOnTrial { return "\(quota.trialRemaining) free left" }
        return "Not subscribed"
    }

    // MARK: - Tab bar

    /// Which sections get a slot on the pill. Five is the ceiling and Library is not optional —
    /// both rules are `TabSlots`', and this editor only has to make them legible: the row that
    /// cannot be turned off says so, and the rest go dim once the last slot is spoken for.
    private var tabBarSection: some View {
        let slots = TabSlots.decode(slotsRaw)
        return Section("Tab bar") {
            ForEach(StashTab.allCases) { tab in
                let isOn = slots.contains(tab)
                let pinned = tab == TabSlots.pinned
                let full = slots.count >= TabSlots.maximum
                Button {
                    slotsRaw = TabSlots.encode(isOn ? slots.filter { $0 != tab } : slots + [tab])
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 22)
                            .foregroundStyle(isOn ? Color.accentColor : .stashMuted)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(tab.label)
                            Text(pinned ? "Always on: Import and Settings live here" : tab.blurb)
                                .font(.archivo(13))
                                .foregroundStyle(Color.stashMuted)
                        }
                        Spacer()
                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isOn ? Color.accentColor : .stashMuted)
                    }
                }
                // Pinned can never come off; the rest can always come off, and can only go on
                // while there is a slot left.
                .disabled(pinned || (!isOn && full))
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
            // Seven toggles with no default is a bar the user can quietly make worse and has no
            // way back from; the recommended set is one row away.
            Button("Reset to recommended") { slotsRaw = TabSlots.encode(TabSlots.fallback) }
                .disabled(slots == TabSlots.fallback)
            Text("Up to \(TabSlots.maximum) sections fit on the bar. Whatever you leave off keeps its saves; anything with its own shelf goes back to Library.")
                .font(.archivo(13))
                .foregroundStyle(Color.stashMuted)
        }
    }

    // MARK: - Account (App Store guideline 5.1.1(v): in-app deletion and data export)

    private var accountSection: some View {
        Section("Account") {
            LabeledContent("Signed in as") {
                Text(session.userID ?? "—")
                    .font(.footnote.monospaced())
                    .foregroundStyle(Color.stashMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Button { exportData() } label: {
                if isExporting { Text("Preparing…") } else { Text("Export my data") }
            }
            .disabled(isExporting)
            // ShareLink is the share sheet; it only appears once there is a file to hand over.
            if let exportFile {
                ShareLink(item: exportFile) {
                    Label("Share the export", systemImage: "square.and.arrow.up")
                }
            }
            Text("Writes one JSON file with everything Stash holds about you: your imports, results and budget from the server, plus every save on this iPhone with its transcript and on-screen text.")
                .font(.archivo(13))
                .foregroundStyle(Color.stashMuted)
            Button("Sign out") { session.signOut() }
            Button(role: .destructive) { confirmDelete = true } label: {
                // The role's system red reads 3.3:1 on the cream row; the app's brick red, 4.8:1.
                Text(isDeleting ? "Deleting…" : "Delete account").foregroundStyle(Color.categoryRecipe)
            }
            .disabled(isDeleting)
            if let accountError {
                Text(accountError).font(.archivo(13)).foregroundStyle(Color.categoryRecipe)
            }
        }
    }

    /// Guideline 5.1.1(i): the sign-in gate links both documents, but a signed-in user has no
    /// way back to that screen, so Settings carries the second, permanent copy.
    private var legalSection: some View {
        Section("Legal") {
            Link("Terms of service", destination: StashLegal.terms)
            Link("Privacy policy", destination: StashLegal.privacy)
            Text("The privacy policy names everything Stash holds and the providers that process it: Groq for speech-to-text, OpenRouter and Cloudflare for the first sort and photo posts, AWS for hosting and analysis.")
                .font(.archivo(13))
                .foregroundStyle(Color.stashMuted)
        }
    }

    private func quotaSection(_ quota: Quota) -> some View {
        Section("Budget") {
            // Only while it is the bucket being spent. A subscriber has no trial left and does
            // not need a row of zeroes explaining an offer that is over.
            if quota.isOnTrial {
                LabeledContent("Free trial", value: "\(quota.trialRemaining) of \(quota.trialLimit) left")
            }
            LabeledContent("Initial import", value: "\(quota.initialRemaining) of \(quota.initialLimit) left")
            LabeledContent("This month", value: "\(quota.monthRemaining) of \(quota.monthLimit) left")
            LabeledContent("Resets", value: quota.monthResetDate.formatted(date: .abbreviated, time: .omitted))
            Text(quota.isOnTrial
                 ? "The free trial is spent first, then the initial budget. Importing a video, fetching its transcript and reading its on-screen text each cost one unit."
                 : "The initial budget is spent first. Importing a video, fetching its transcript and reading its on-screen text each cost one unit.")
                .font(.archivo(13))
                .foregroundStyle(Color.stashMuted)
        }
    }

    private func exportData() {
        isExporting = true
        accountError = nil
        exportFile = nil
        Task {
            do {
                exportFile = try await writeExport()
            } catch {
                accountError = error.localizedDescription
            }
            isExporting = false
        }
    }

    /// One file with both halves of the user's data: what the box holds (import records,
    /// results, quota state) and what only this device holds (transcripts, on-screen text and
    /// the analysis attached to each save). Merged here because the box has never seen the
    /// local library, and an export that silently omits half of it is not an export.
    private func writeExport() async throws -> URL {
        let serverData = try await session.serverExport()
        // Embedded as parsed, not re-encoded field by field: whatever the box adds later ships
        // with it. An unparseable body is carried through as text rather than dropped.
        let server = (try? JSONSerialization.jsonObject(with: serverData))
            ?? ["unparsed": String(decoding: serverData, as: UTF8.self)]
        var payload: [String: Any] = [
            "exportedAt": Date().ISO8601Format(),
            "userID": session.userID ?? "",
            "server": server,
            "device": ["videos": videos.map(Self.exportRow)],
        ]
        // Lately is derived from the saves above, but what the user hid is a choice they made
        // and not reconstructable from anything else here, so it ships with the rest.
        if let lately = LatelyStore.shared.exportPayload { payload["lately"] = lately }
        let data = try JSONSerialization.data(withJSONObject: payload,
                                              options: [.prettyPrinted, .sortedKeys])
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("stash-export-\(Int(Date().timeIntervalSince1970)).json")
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Every stored field of one save, listed by hand rather than reflected: adding a column to
    /// `Video` should be a deliberate decision about what the user is owed, not a silent gap.
    /// Optional values assign as `Any?`, so a nil transcript drops the key instead of writing null.
    private static func exportRow(_ video: Video) -> [String: Any] {
        var row: [String: Any] = [
            "videoID": video.videoID,
            "url": video.url.absoluteString,
            "bookmarkedAt": video.bookmarkedAt.ISO8601Format(),
            "author": video.author,
            "caption": video.caption,
            "hashtags": video.hashtags,
            "title": video.title,
            "summary": video.summary,
            "category": video.categoryRaw,
            "topics": video.topics,
            "unavailable": video.unavailable,
            "stages": video.stageStates.mapValues(\.rawValue),
        ]
        row["transcript"] = video.transcript
        row["ocrText"] = video.ocrText
        row["thumbnailURL"] = video.thumbnailURL?.absoluteString
        for (key, json) in [("recipe", video.recipeJSON), ("track", video.trackJSON),
                            ("music", video.musicJSON), ("code", video.codeJSON),
                            ("buys", video.buysJSON), ("haulStates", video.haulStatesJSON),
                            ("tools", video.toolsJSON)] {
            if let json, let object = try? JSONSerialization.jsonObject(with: json) { row[key] = object }
        }
        return row
    }

    /// Server first: if the account deletion fails there is nothing to gain from wiping the
    /// device, and the user can retry. Only once the server is done do we drop local data —
    /// `session.deleteAccount` has already cleared the Keychain, so what is left here is the
    /// library, the cached pixels and the sync bookkeeping. Signing out flips RootView back
    /// to the gate on its own.
    private func deleteAccount() {
        isDeleting = true
        accountError = nil
        // Captured before the await: `session.deleteAccount` clears authentication, so by the
        // time it returns there is no `userID` left to name the digest file with.
        let owner = session.userID
        Task {
            do {
                try await session.deleteAccount()
            } catch {
                accountError = error.localizedDescription
                isDeleting = false
                return
            }
            try? context.delete(model: Video.self)
            try? context.save()
            LatelyStore.shared.adopt(userID: nil)
            if let owner { LatelyStore.discardState(for: owner) }
            LocalImageCache.shared.removeAll()
            try? FileManager.default.removeItem(at: ThumbnailStore.directory)
            try? FileManager.default.removeItem(at: AlbumStore.cacheURL)
            try? FileManager.default.removeItem(at: OfferStore.cacheURL)
            ToolStore.shared.forget()
            DeliveryAddress.forget()
            controller.forgetCloudState()
            isDeleting = false
            dismiss()
        }
    }

    #if DEBUG
    private func field(_ title: String, text: Binding<String>, placeholder: String, disableAutocaps: Bool = false) -> some View {
        LabeledContent(title) {
            TextField(placeholder, text: text)
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .textInputAutocapitalization(disableAutocaps ? .never : .sentences)
        }
    }
    #endif
}

#Preview {
    NavigationStack {
        ImportView()
    }
    .modelContainer(SampleData.previewContainer)
}

/// Saves Stash gave up on — deleted or private TikToks, and analyses that failed — kept out of
/// the Library but not lost. Failed ones retry on their own (`PipelineCenter.retryArchived`).
struct ArchiveView: View {
    @Query(filter: #Predicate<Video> { $0.unavailable || $0.categoryRaw == "" },
           sort: \Video.bookmarkedAt, order: .reverse)
    private var candidates: [Video]
    private var controller = PipelineCenter.shared

    private var archived: [Video] { candidates.filter(\.isArchived) }

    var body: some View {
        let archived = self.archived
        Form {
            Group {
                Section {
                    Button("Retry all (\(archived.count))") { controller.retryArchived(manual: true) }
                        .disabled(archived.isEmpty || controller.isImporting)
                } footer: {
                    Text("Saves Stash couldn't read. Failed ones retry automatically up to 3 times; retries don't use your budget. Deleted or private TikToks stay here until they come back.")
                }
                Section {
                    ForEach(archived, id: \.videoID) { video in
                        NavigationLink { VideoDetailView(video: video) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(video.rowTitle).lineLimit(1)
                                Text(video.unavailable ? "Unavailable on TikTok" : "Couldn't classify")
                                    .font(.archivo(13))
                                    .foregroundStyle(Color.stashMuted)
                            }
                        }
                    }
                }
            }
            .listRowBackground(Color.stashSurface)
        }
        .stashForm()
        .navigationTitle("Archive")
        .toolbar {
            ToolbarItem(placement: .principal) { Text("Archive").font(.archivo(17, .semibold)) }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}
