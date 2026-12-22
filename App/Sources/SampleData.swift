// SampleData.swift
//
// Seed content for three callers: the simulator smoke run (`-seedSample`), SwiftUI previews,
// and the App Review demo library. Real data arrives through the Import screen; a reviewer has
// no TikTok export, so an account created from a `--demo` invite comes back `"demo": true` and
// seeds this same content once (see StashSession.isDemoAccount and RootView).
//
// ponytail: one body of sample content for all three, seeded on the client. The library is
// local SwiftData, so seeding it server-side would mean inventing a whole discovery path for
// imports the client never created — this is one flag on the invite and no new data pipeline.
// The ceiling is that the demo library is obviously demo content: invented handles, URLs that
// do not resolve, no thumbnails.
//
// The category payloads (RecipeData / TrackData / CodeData) expose public fields but no public
// memberwise init, so we build the same JSON the pipeline would have encoded onto `Video` and
// store it directly — no invented Kit API.

import Foundation
import SwiftData
import TikTokBrainKit

enum SampleData {
    /// Seeds the sample videos when launched with `-seedSample` and the store is empty.
    static func seedIfRequested(_ container: ModelContainer) {
        let context = ModelContext(container)
        // `-seedFile <path>`: load a pre-processed dataset (simulator testing with real data).
        if let i = CommandLine.arguments.firstIndex(of: "-seedFile"), i + 1 < CommandLine.arguments.count {
            try? context.delete(model: Video.self)
            for video in loadSeedFile(CommandLine.arguments[i + 1]) { context.insert(video) }
            try? context.save()
            return
        }
        // `-seedLately`: the qualifying fixture, for checking Lately's cards render. The
        // general sample set is a spread of categories and rarely qualifies, which is correct
        // behaviour and useless for looking at the cards.
        if CommandLine.arguments.contains("-seedLately") {
            try? context.delete(model: Video.self)
            let videos = latelyPreviewVideos()
            SampleCovers.draw(for: videos)
            for video in videos { context.insert(video) }
            try? context.save()
            return
        }
        guard CommandLine.arguments.contains("-seedSample") else { return }
        let existing = (try? context.fetchCount(FetchDescriptor<Video>())) ?? 0
        guard existing == 0 else { return }
        for video in makeSampleVideos() { context.insert(video) }
        try? context.save()
    }

    private static let demoSeedKey = "demoLibrarySeededFor"

    /// Seeds the App Review demo library. Keyed on the user id rather than a bare "done" bool:
    /// a relaunch must not duplicate it, and a second demo account signing in on the same
    /// device has had the previous library wiped (RootView.discardForeignLibrary) so it needs
    /// its own copy.
    static func seedDemoLibrary(into context: ModelContext, userID: String) {
        guard UserDefaults.standard.string(forKey: demoSeedKey) != userID else { return }
        for video in makeSampleVideos() { context.insert(video) }
        try? context.save()
        UserDefaults.standard.set(userID, forKey: demoSeedKey)
    }

    /// Forgets that marker. Deleting the account wipes the library but not the user id, so a
    /// reviewer who exercises guideline 5.1.1(v) and then signs back in would otherwise land
    /// in the empty app the demo library exists to prevent.
    static func forgetDemoSeed() {
        UserDefaults.standard.removeObject(forKey: demoSeedKey)
    }

    /// Parses a JSON array of processed videos (see scratchpad pipeline) into `Video` rows.
    static func loadSeedFile(_ path: String) -> [Video] {
        guard let data = FileManager.default.contents(atPath: path),
              let items = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
        else { return [] }
        let seedDir = URL(fileURLWithPath: path).deletingLastPathComponent()
        let formatter = makeSeedDateFormatter()
        return items.enumerated().compactMap { index, item in
            guard let id = item["videoID"] as? String,
                  let urlString = item["url"] as? String,
                  let url = URL(string: urlString) else { return nil }
            // Real save date from the export when present; fabricated spacing otherwise.
            let date = (item["date"] as? String).flatMap(formatter.date(from:))
                ?? Date().addingTimeInterval(-Double(index) * 14_400) // 4h apart, newest first
            let video = Video(videoID: id, url: url, bookmarkedAt: date)
            // Thumbnail path relative to the seed file (pipeline downloads the jpgs).
            if let thumb = item["thumbnail"] as? String {
                video.thumbnailURL = seedDir.appendingPathComponent(thumb)
            }
            video.author = item["author"] as? String ?? ""
            video.caption = item["caption"] as? String ?? ""
            video.title = item["title"] as? String ?? ""
            video.summary = item["summary"] as? String ?? ""
            video.topics = item["topics"] as? [String] ?? []
            video.transcript = item["transcript"] as? String
            video.categoryRaw = (item["category"] as? String).flatMap { Category(rawValue: $0) }?.rawValue ?? ""
            if let recipe = item["recipe"] as? [String: Any] { video.recipeJSON = json(recipe) }
            if let track = item["track"] as? [String: Any] { video.trackJSON = json(track) }
            if let code = item["code"] as? [String: Any] { video.codeJSON = json(code) }
            if let buys = item["buys"] as? [[String: Any]] { video.buysJSON = json(buys) }
            if let films = item["films"] as? [[String: Any]] { video.filmsJSON = json(films) }
            if let tools = item["tools"] as? [[String: Any]] {
                video.toolsJSON = json(tools)
                video.toolsRevision = BoxToolsClient.revision
            }
            let done: [String: StageState] = [
                "enrich": .done, "media": .done,
                "transcribe": video.transcript == nil ? .skipped : .done,
                "ocr": .skipped, "analyze": .done,
            ]
            video.stageStatesJSON = (try? JSONEncoder().encode(done)) ?? video.stageStatesJSON
            return video
        }
    }

    /// Twenty-one analyzed videos covering eleven library segments — Cook, Music, Today, Search
    /// and the mind map each need real content of their own — plus one "needs a look" entry.
    static func makeSampleVideos() -> [Video] {
        let videos = sampleVideos()
        // These ids are invented, so nothing on TikTok will ever answer for them — the covers
        // have to be drawn here or every tile stays a grey placeholder.
        SampleCovers.draw(for: videos)
        return videos
    }

    private static func sampleVideos() -> [Video] {
        [
            make(
                id: "7234567890123456789",
                url: "https://www.tiktok.com/@noodleworship/video/7234567890123456789",
                daysAgo: 1,
                author: "noodleworship",
                caption: "POV: 15-minute miso ramen #recipe #ramen",
                hashtags: ["recipe", "ramen"],
                category: .recipe,
                title: "15-minute miso ramen",
                summary: "A fast weeknight ramen built on instant dashi and white miso.",
                topics: ["ramen", "noodles", "quick dinners"],
                transcript: "Today we're making a quick weeknight miso ramen you can pull together in about fifteen minutes.",
                recipeJSON: json([
                    "name": "15-minute miso ramen",
                    "ingredients": ["2 cups dashi", "2 tbsp white miso", "1 pack ramen noodles", "1 soft-boiled egg", "2 scallions, sliced"],
                    "steps": ["Warm the dashi", "Whisk in the miso off the heat", "Cook the noodles separately", "Combine and top with the egg and scallions"],
                ])
            ),
            make(
                id: "7234567890000000001",
                url: "https://www.tiktok.com/@breadhead/video/7234567890000000001",
                daysAgo: 3,
                author: "breadhead",
                caption: "No-knead focaccia, minimum effort #recipe #bread",
                hashtags: ["recipe", "bread"],
                category: .recipe,
                title: "No-knead rosemary focaccia",
                summary: "An overnight, no-knead focaccia with a rosemary and flaky-salt top.",
                topics: ["bread", "baking"],
                transcript: "This focaccia is basically no work, you just have to plan a day ahead.",
                recipeJSON: json([
                    "name": "No-knead rosemary focaccia",
                    "ingredients": ["500g bread flour", "400g water", "10g salt", "5g instant yeast", "olive oil", "rosemary", "flaky salt"],
                    "steps": ["Mix and rest overnight in the fridge", "Dimple with oiled fingers", "Top with rosemary and flaky salt", "Bake at 220C for about 20 minutes"],
                ])
            ),
            make(
                id: "7234567890000000008",
                url: "https://www.tiktok.com/@panfriday/video/7234567890000000008",
                daysAgo: 7,
                author: "panfriday",
                caption: "one pan lemon orzo, nothing to drain #recipe #dinner",
                hashtags: ["recipe", "dinner"],
                category: .recipe,
                title: "One-pan lemon orzo",
                summary: "Orzo cooked straight in the stock with lemon and spinach, one pan, no draining.",
                topics: ["one pan", "quick dinners"],
                transcript: "The orzo cooks in the stock, so the starch stays in the pan and thickens the sauce.",
                recipeJSON: json([
                    "name": "One-pan lemon orzo",
                    "ingredients": ["300g orzo", "700ml chicken stock", "1 lemon", "2 cloves garlic", "100g spinach", "parmesan"],
                    "steps": ["Soften the garlic in oil", "Add the orzo and the stock", "Simmer 9 minutes, stirring", "Fold in the spinach, lemon and parmesan"],
                ])
            ),
            make(
                id: "7234567890000000009",
                url: "https://www.tiktok.com/@picklejar/video/7234567890000000009",
                daysAgo: 9,
                author: "picklejar",
                caption: "smashed cucumbers, five minutes, no cooking #recipe",
                hashtags: ["recipe", "sides"],
                category: .recipe,
                title: "Smashed cucumber salad",
                summary: "Cucumbers smashed so the dressing sticks, salted first to draw the water out.",
                topics: ["salads", "quick dinners"],
                transcript: "Smash them instead of slicing. The torn edges hold about twice as much dressing.",
                recipeJSON: json([
                    "name": "Smashed cucumber salad",
                    "ingredients": ["4 mini cucumbers", "1 tsp salt", "2 tbsp rice vinegar", "1 tbsp soy sauce", "1 tsp chilli oil", "1 clove garlic"],
                    "steps": ["Smash and tear the cucumbers", "Salt them and rest 15 minutes", "Pour off the water", "Toss with the dressing just before serving"],
                ])
            ),
            make(
                id: "7234567890000000010",
                url: "https://www.tiktok.com/@sweetlab/video/7234567890000000010",
                daysAgo: 12,
                author: "sweetlab",
                caption: "two ingredient chocolate mousse, no eggs #recipe #dessert",
                hashtags: ["recipe", "dessert"],
                category: .recipe,
                title: "Two-ingredient chocolate mousse",
                summary: "Chocolate and water whipped over ice, no eggs, no cream.",
                topics: ["dessert", "baking"],
                transcript: "It is only chocolate and water. Whipping it over ice is what turns it into mousse.",
                recipeJSON: json([
                    "name": "Two-ingredient chocolate mousse",
                    "ingredients": ["200g dark chocolate", "200ml water", "pinch of salt"],
                    "steps": ["Melt the chocolate into the hot water", "Set the bowl over ice", "Whisk until it thickens", "Stop the moment it holds a peak"],
                ])
            ),
            // A recommendation list: one clip, five albums. The music wall files it as one unit
            // and wears the five sleeves as a strip on its typographic cover.
            make(
                id: "7234567890000000021",
                url: "https://www.tiktok.com/@cratedigger/video/7234567890000000021",
                daysAgo: 1,
                author: "cratedigger",
                caption: "five albums that raised me, no skips #albums #musictok",
                hashtags: ["albums", "musictok"],
                category: .music,
                title: "5 albums that raised me",
                summary: "Five full records the creator grew up on, one reason each.",
                topics: ["albums", "classics"],
                transcript: "Rumours, then In Rainbows, then Discovery, then DAMN, and finally SOS.",
                musicJSON: json([
                    ["kind": "album", "title": "Rumours", "artist": "Fleetwood Mac"],
                    ["kind": "album", "title": "In Rainbows", "artist": "Radiohead"],
                    ["kind": "album", "title": "Discovery", "artist": "Daft Punk"],
                    ["kind": "album", "title": "DAMN.", "artist": "Kendrick Lamar"],
                    ["kind": "album", "title": "SOS", "artist": "SZA"],
                ])
            ),
            make(
                id: "7234567890000000002",
                url: "https://www.tiktok.com/@nightdrive/video/7234567890000000002",
                daysAgo: 5,
                author: "nightdrive",
                caption: "this song on a night drive hits different",
                hashtags: ["music", "synthwave"],
                category: .music,
                title: "Midnight City",
                summary: "Synth anthem used as the backing track, resolved to a universal link.",
                topics: ["synthwave", "night drive"],
                transcript: nil,
                trackJSON: json([
                    "title": "Midnight City",
                    "artist": "M83",
                    "universalLink": "https://song.link/https%3A%2F%2Fmusic.apple.com%2Fus%2Falbum%2Fmidnight-city%2F1440843425%3Fi%3D1440843426",
                ])
            ),
            make(
                id: "7234567890000000006",
                url: "https://www.tiktok.com/@basslinediaries/video/7234567890000000006",
                daysAgo: 4,
                author: "basslinediaries",
                caption: "that bassline never misses",
                hashtags: ["music", "psychrock"],
                category: .music,
                title: "The Less I Know the Better",
                summary: "Psych-pop staple used as the backing track.",
                topics: ["psych pop"],
                transcript: nil,
                trackJSON: json([
                    "title": "The Less I Know the Better",
                    "artist": "Tame Impala",
                ])
            ),
            make(
                id: "7234567890000000007",
                url: "https://www.tiktok.com/@psychpopdaily/video/7234567890000000007",
                daysAgo: 2,
                author: "psychpopdaily",
                caption: "the drop at 1:52 is unreal",
                hashtags: ["music", "psychrock"],
                category: .music,
                title: "Let It Happen",
                summary: "Eight-minute opener condensed into a fifteen-second edit.",
                topics: ["psych pop"],
                transcript: nil,
                trackJSON: json([
                    "title": "Let It Happen",
                    "artist": "Tame Impala",
                ])
            ),
            make(
                id: "7234567890000000011",
                url: "https://www.tiktok.com/@vinylhours/video/7234567890000000011",
                daysAgo: 19,
                author: "vinylhours",
                caption: "the bassline that owns every slow motion edit",
                hashtags: ["music", "funk"],
                category: .music,
                title: "Redbone",
                summary: "Funk-soul slow burn used as the backing track.",
                topics: ["funk", "soul"],
                transcript: nil,
                trackJSON: json([
                    "title": "Redbone",
                    "artist": "Childish Gambino",
                ])
            ),
            make(
                id: "7234567890000000012",
                url: "https://www.tiktok.com/@lateshiftfm/video/7234567890000000012",
                daysAgo: 11,
                author: "lateshiftfm",
                caption: "when the beat switches at 3:00",
                hashtags: ["music", "rnb"],
                category: .music,
                title: "Nights",
                summary: "The mid-song beat switch everyone clips, used as the backing track.",
                topics: ["r&b"],
                transcript: nil,
                trackJSON: json([
                    "title": "Nights",
                    "artist": "Frank Ocean",
                ])
            ),
            // A film recommendation list: one clip naming five movies in the order it showed
            // them — the same "one clip, several picks" shape as the albums entry above, just
            // resolved against Wikipedia instead of iTunes (see FilmResolver).
            make(
                id: "7234567890000000022",
                url: "https://www.tiktok.com/@reelnotes/video/7234567890000000022",
                daysAgo: 2,
                author: "reelnotes",
                caption: "5 films that fixed my brain this year #movies #filmtok",
                hashtags: ["movies", "filmtok"],
                category: .film,
                title: "5 films that fixed my brain this year",
                summary: "Five films the creator credits with resetting their taste this year, in the order they came up.",
                topics: ["films", "watchlist"],
                transcript: "Arrival, then Past Lives, then Paddington 2, then Aftersun, and finally The Grand Budapest Hotel.",
                filmsJSON: json([
                    ["title": "Arrival", "year": 2016],
                    ["title": "Past Lives", "year": 2023],
                    ["title": "Paddington 2", "year": 2017],
                    ["title": "Aftersun", "year": 2022],
                    ["title": "The Grand Budapest Hotel", "year": 2014],
                ])
            ),
            make(
                id: "7234567890000000031",
                url: "https://www.tiktok.com/@pixelshift/video/7234567890000000031",
                daysAgo: 3,
                author: "pixelshift",
                caption: "Comment \"design\" and I'll send you the links #uidesign #vibecoding",
                hashtags: ["uidesign", "vibecoding"],
                category: .coding,
                title: "2 skills that stop AI sites looking the same",
                summary: "Two free agent skills that give generated pages real type, spacing and motion.",
                topics: ["ui design", "ai agents"],
                transcript: "First Impeccable, run polish before you ship. Then Taste Skill, it looks at real references.",
                codeJSON: json([
                    "summary": "Install both once and every page the agent builds starts from real design rules.",
                    "links": [], "techTags": ["ui/ux", "ai agents"], "kind": "tools",
                    "items": [["text": "Impeccable", "detail": ""], ["text": "Taste Skill", "detail": ""]],
                ]),
                toolsJSON: json([
                    ["name": "Impeccable", "what": "design commands for a coding agent", "said": "Run polish before you ship and it tidies the whole page.", "job": "design"],
                    ["name": "Taste Skill", "what": "teaches an agent good design", "said": "It works from real references instead of defaults.", "job": "design"],
                ])
            ),
            make(
                id: "7234567890000000032",
                url: "https://www.tiktok.com/@nightbuild/video/7234567890000000032",
                daysAgo: 9,
                author: "nightbuild",
                caption: "my whole side project setup #devtools #selfhosted",
                hashtags: ["devtools", "selfhosted"],
                category: .coding,
                title: "The three tools behind my side projects",
                summary: "Design, local AI and automation, all free.",
                topics: ["developer tools"],
                transcript: "Impeccable for the look, Ollama for the model, n8n to wire it together.",
                codeJSON: json([
                    "summary": "One tool each for the look, the model and the wiring.",
                    "links": [], "techTags": ["devtools", "ai"], "kind": "tools",
                    "items": [["text": "Impeccable", "detail": ""], ["text": "Ollama", "detail": ""], ["text": "n8n", "detail": ""]],
                ]),
                toolsJSON: json([
                    ["name": "Impeccable", "what": "design commands for a coding agent", "said": "One command instead of guessing at spacing.", "job": "design"],
                    ["name": "Ollama", "what": "runs AI models on your computer", "said": "Keeps the model on your own machine.", "job": "local"],
                    ["name": "n8n", "what": "automations built out of blocks", "said": "Wires the pieces together without code.", "job": "automation"],
                ])
            ),
            make(
                id: "7234567890000000003",
                url: "https://www.tiktok.com/@swiftbits/video/7234567890000000003",
                daysAgo: 6,
                author: "swiftbits",
                caption: "actors explained in 60 seconds #swift #ios",
                hashtags: ["swift", "ios"],
                category: .coding,
                title: "Swift actors in 60 seconds",
                summary: "Why actors serialize access to their state and how that prevents data races.",
                topics: ["swift", "concurrency"],
                transcript: "An actor protects its own state by letting only one task touch it at a time.",
                codeJSON: json([
                    "summary": "Actors serialize access to mutable state, so cross-task access is race-free by construction.",
                    "links": ["https://developer.apple.com/documentation/swift/actor", "https://www.swift.org/documentation/concurrency/"],
                    "techTags": ["swift", "concurrency", "actors"],
                    "kind": "explainer",
                    "items": [
                        ["text": "An actor lets one task touch its state at a time", "detail": "Every call queues behind the one running, so two tasks never write the same property together."],
                        ["text": "Calls from outside are async", "detail": "The await is where your task waits its turn."],
                        ["text": "Reach for an actor before a lock", "detail": "The compiler checks an actor; a lock it cannot."],
                    ],
                ])
            ),
            make(
                id: "7234567890000000013",
                url: "https://www.tiktok.com/@terminalhabits/video/7234567890000000013",
                daysAgo: 13,
                author: "terminalhabits",
                caption: "stop stashing, start worktreeing #git #devtools",
                hashtags: ["git", "devtools"],
                category: .coding,
                title: "git worktree instead of git stash",
                summary: "Check the other branch out into its own directory instead of putting work in progress down.",
                topics: ["git", "developer tools"],
                transcript: "A worktree gives the other branch its own folder, so nothing has to be stashed first.",
                codeJSON: json([
                    "summary": "git worktree add ../hotfix main checks a branch out beside the repo and leaves the current tree untouched.",
                    "links": ["https://git-scm.com/docs/git-worktree"],
                    "techTags": ["git", "cli"],
                    "before": "Stash, switch, fix, switch back, pop, and resolve whatever the stash picked up.",
                    "after": "A second folder for the hotfix: fix, commit, delete the folder. Nothing was ever put down.",
                    "kind": "howto",
                    "items": [
                        ["text": "git worktree add ../hotfix main", "detail": "Checks main out into a sibling folder."],
                        ["text": "Fix and commit inside ../hotfix", "detail": ""],
                        ["text": "git worktree remove ../hotfix", "detail": "Back in the original tree nothing was ever stashed."],
                    ],
                ]),
                buysJSON: json([
                    ["name": "Keychron K3 Pro low profile", "kind": "keyboard", "price": "$94"],
                ])
            ),
            make(
                id: "7234567890000000014",
                url: "https://www.tiktok.com/@gridwitch/video/7234567890000000014",
                daysAgo: 15,
                author: "gridwitch",
                caption: "subgrid is why your cards finally line up #css #webdev",
                hashtags: ["css", "webdev"],
                category: .coding,
                title: "CSS subgrid in one minute",
                summary: "Subgrid lets a child inherit the parent's tracks, so every card's title lands on one line.",
                topics: ["css", "layout"],
                transcript: "Without subgrid each card lays itself out alone, which is why the titles never agree.",
                codeJSON: json([
                    "summary": "grid-template-rows: subgrid makes a nested grid use its parent's track lines instead of its own.",
                    "links": ["https://developer.mozilla.org/en-US/docs/Web/CSS/CSS_grid_layout/Subgrid"],
                    "techTags": ["css", "layout", "frontend"],
                    "kind": "explainer",
                    "items": [
                        ["text": "grid-template-rows: subgrid", "detail": "The child grid adopts its parent's row lines."],
                        ["text": "Titles align because they share a track", "detail": ""],
                        ["text": "Cards still size themselves", "detail": "Only the named tracks are shared."],
                    ],
                ])
            ),
            make(
                id: "7234567890000000023",
                url: "https://www.tiktok.com/@shipcheck/video/7234567890000000023",
                daysAgo: 4,
                author: "shipcheck",
                caption: "before you put it on the internet #vibecoding #webdev",
                hashtags: ["vibecoding", "webdev"],
                category: .coding,
                title: "Ship checklist for a vibe coded app",
                summary: "Twelve things to lock down before a side project takes real users.",
                topics: ["security", "launch"],
                transcript: "These are the things I check before anything I built goes live.",
                codeJSON: json([
                    "summary": "The pre-launch pass: limits, validation, secrets, states, monitoring.",
                    "links": [],
                    "techTags": ["security", "webdev", "launch"],
                    "kind": "checklist",
                    "items": [
                        ["text": "Rate limit every public endpoint", "detail": ""],
                        ["text": "Put a spending cap on every API key", "detail": ""],
                        ["text": "Validate input on the server, not just the form", "detail": ""],
                        ["text": "Keep secrets in env vars, never in the bundle", "detail": ""],
                        ["text": "Add error handling to every fetch", "detail": ""],
                        ["text": "Add loading and empty states", "detail": ""],
                        ["text": "Paginate long results", "detail": ""],
                        ["text": "Index the columns you filter on", "detail": ""],
                        ["text": "Limit upload size", "detail": ""],
                        ["text": "Cache repeat requests", "detail": ""],
                        ["text": "Set up uptime monitoring", "detail": ""],
                        ["text": "Back up the database on a schedule", "detail": ""],
                    ],
                ])
            ),
            make(
                id: "7234567890000000015",
                url: "https://www.tiktok.com/@slowmileclub/video/7234567890000000015",
                daysAgo: 14,
                author: "slowmileclub",
                caption: "if it feels too easy you are doing zone 2 right #running",
                hashtags: ["running", "fitness"],
                category: .fitness,
                title: "Zone 2 is meant to feel slow",
                summary: "Why most easy runs get run too hard, and the talk test that fixes it.",
                topics: ["running", "endurance"],
                transcript: "If you cannot hold a full sentence while you run, that is not zone two any more."
            ),
            make(
                id: "7234567890000000016",
                url: "https://www.tiktok.com/@closetmath/video/7234567890000000016",
                daysAgo: 16,
                author: "closetmath",
                caption: "three colours, that is the whole rule #style",
                hashtags: ["style", "outfits"],
                category: .style,
                title: "The three-colour rule",
                summary: "Hold an outfit to three colours and let texture carry the rest.",
                topics: ["outfits", "colour"],
                transcript: "Three colours maximum. Past that it reads as busy no matter how good the pieces are.",
                // Filed under style, shelved under Haul: `BuyPick` does not follow the category,
                // and the sample library has to show that or Haul looks like a fourth tab for
                // one more kind of video.
                buysJSON: json([
                    ["name": "Uniqlo U crew neck tee", "kind": "t-shirt", "price": "€14.90"],
                    ["name": "Levi's 501 '93 straight", "kind": "jeans", "price": ""],
                ])
            ),
            make(
                id: "7234567890000000017",
                url: "https://www.tiktok.com/@slowtrains/video/7234567890000000017",
                daysAgo: 18,
                author: "slowtrains",
                caption: "Lisbon in a day, no car, no queues #travel",
                hashtags: ["travel", "lisbon"],
                category: .travel,
                title: "Lisbon in a day on foot",
                summary: "A walking route that takes the viewpoints downhill and skips the tram queue entirely.",
                topics: ["lisbon", "city walks"],
                transcript: "Start at the top and walk down. Every viewpoint on this route is below the last one."
            ),
            make(
                id: "7234567890000000018",
                url: "https://www.tiktok.com/@rentersfix/video/7234567890000000018",
                daysAgo: 20,
                author: "rentersfix",
                caption: "a shelf that holds 20kg and leaves zero holes #home #renting",
                hashtags: ["home", "diy"],
                category: .home,
                title: "A shelf with no drilling",
                summary: "Two tension rods and a plank: a shelf that comes down without patching the wall.",
                topics: ["renting", "storage"],
                transcript: "The load sits on the rods, not the wall, which is the whole point when you are renting.",
                buysJSON: json([
                    ["name": "Umbra Anywhere tension rod", "kind": "shelf", "price": "€22"],
                ])
            ),
            make(
                id: "7234567890000000019",
                url: "https://www.tiktok.com/@factminute/video/7234567890000000019",
                daysAgo: 22,
                author: "factminute",
                caption: "Greenland is not that big #maps",
                hashtags: ["maps", "learning"],
                category: .learning,
                title: "Why the Mercator map lies",
                summary: "A projection that keeps angles honest has to stretch area, and it stretches most at the poles.",
                topics: ["maps", "geography"],
                transcript: "Greenland looks about the size of Africa on a wall map. It is roughly fourteen times smaller."
            ),
            make(
                id: "7234567890000000020",
                url: "https://www.tiktok.com/@deskjob/video/7234567890000000020",
                daysAgo: 17,
                author: "deskjob",
                caption: "every standup, every morning #comedy #wfh",
                hashtags: ["comedy", "work"],
                category: .other,
                title: "Every standup meeting ever",
                summary: "The nine-minute status round that could have been one line in a channel.",
                topics: ["work", "meetings"],
                transcript: "Yesterday I was in meetings. Today I am in meetings. No blockers."
            ),
            make(
                id: "7234567890000000004",
                url: "https://www.tiktok.com/@wandernotes/video/7234567890000000004",
                daysAgo: 8,
                author: "wandernotes",
                caption: "the one train pass that pays for itself in Japan #travel",
                hashtags: ["travel", "japan"],
                category: .other,
                title: "The train pass worth buying in Japan",
                summary: "When a regional rail pass beats paying per ride, with a quick break-even rule.",
                topics: ["travel", "japan"],
                transcript: "If you're doing more than two long trips, the regional pass basically pays for itself."
            ),
            unavailableSample(
                id: "7234567890000000005",
                url: "https://www.tiktok.com/@unknown/video/7234567890000000005",
                daysAgo: 10
            ),
        ]
    }

    // MARK: - Builders

    private static func make(
        id: String,
        url: String,
        daysAgo: Int,
        author: String,
        caption: String,
        hashtags: [String],
        category: Category,
        title: String,
        summary: String,
        topics: [String],
        transcript: String?,
        recipeJSON: Data? = nil,
        trackJSON: Data? = nil,
        musicJSON: Data? = nil,
        filmsJSON: Data? = nil,
        codeJSON: Data? = nil,
        buysJSON: Data? = nil,
        toolsJSON: Data? = nil
    ) -> Video {
        let video = Video(
            videoID: id,
            url: URL(string: url)!,
            bookmarkedAt: Date().addingTimeInterval(-Double(daysAgo) * 86_400)
        )
        video.author = author
        video.caption = caption
        video.hashtags = hashtags
        video.categoryRaw = category.rawValue
        video.title = title
        video.summary = summary
        video.topics = topics
        video.transcript = transcript
        video.recipeJSON = recipeJSON
        video.trackJSON = trackJSON
        video.musicJSON = musicJSON
        video.filmsJSON = filmsJSON
        video.codeJSON = codeJSON
        video.buysJSON = buysJSON
        video.toolsJSON = toolsJSON
        video.toolsRevision = BoxToolsClient.revision   // the sample library is never read

        let done: [String: StageState] = [
            "enrich": .done,
            "media": .done,
            "transcribe": transcript == nil ? .skipped : .done,
            "ocr": .done,
            "analyze": .done,
        ]
        video.stageStatesJSON = (try? JSONEncoder().encode(done)) ?? video.stageStatesJSON
        return video
    }

    private static func unavailableSample(id: String, url: String, daysAgo: Int) -> Video {
        let video = Video(
            videoID: id,
            url: URL(string: url)!,
            bookmarkedAt: Date().addingTimeInterval(-Double(daysAgo) * 86_400)
        )
        video.unavailable = true
        let states: [String: StageState] = [
            "enrich": .failed, "media": .skipped, "transcribe": .skipped, "ocr": .skipped, "analyze": .skipped,
        ]
        video.stageStatesJSON = (try? JSONEncoder().encode(states)) ?? video.stageStatesJSON
        return video
    }

    /// The sample tools' repositories, as the box answered on 2026-12-22: the sample library never
    /// asks it anything.
    static let toolRepos: [String: ToolRepo] = [
        "impeccable": repo("pbakaus/impeccable", 129_712, "Apache-2.0", "npx impeccable install"),
        "tasteskill": repo("Leonxlnx/taste-skill", 132_424, "MIT", "npx skills add Leonxlnx/taste-skill"),
        "ollama": repo("ollama/ollama", 191_082, "MIT"),
        "n8n": repo("n8n-io/n8n", 214_990),
    ]

    private static func repo(_ name: String, _ stars: Int, _ license: String = "", _ install: String = "") -> ToolRepo {
        ToolRepo(fullName: name, url: URL(string: "https://github.com/\(name)")!, stars: stars,
                 license: license, pushedAt: "2026-12-22T00:00:00Z", install: install)
    }

    /// Encodes a JSON object the same way the pipeline would store a category payload.
    private static func json(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    /// The array form, for a `[MusicPick]` list.
    private static func json(_ array: [[String: Any]]) -> Data {
        (try? JSONSerialization.data(withJSONObject: array)) ?? Data()
    }

    /// Same date format the TikTok export uses (and `ExportParser` parses).
    private static func makeSeedDateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }
}

extension SampleData {
    /// In-memory container populated with the sample videos, for SwiftUI previews.
    @MainActor
    static var previewContainer: ModelContainer {
        let container = try! ModelContainer(
            for: Video.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        for video in makeSampleVideos() { container.mainContext.insert(video) }
        return container
    }

    /// A library built to qualify. The general sample set is a spread of categories, which is
    /// the right shape for Library and the wrong shape for Lately — its rules need three saves
    /// on one topic, a rare topic on both sides of the window, and a real gap, none of which a
    /// varied demo library reliably contains. Preview this to see all three cards at once; a
    /// real library showing fewer is the rules working, not a bug.
    @MainActor
    static var latelyPreviewContainer: ModelContainer {
        let container = try! ModelContainer(
            for: Video.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let videos = latelyPreviewVideos()
        SampleCovers.draw(for: videos)
        for video in videos { container.mainContext.insert(video) }
        return container
    }

    private static func latelyPreviewVideos() -> [Video] {
        func save(_ index: Int, daysAgo: Int, _ title: String, _ topics: [String],
                  _ category: Category) -> Video {
            make(id: "90000000000000000\(index)",
                 url: "https://www.tiktok.com/@stashpreview/video/90000000000000000\(index)",
                 daysAgo: daysAgo, author: "stashpreview", caption: title, hashtags: [],
                 category: category, title: title, summary: title, topics: topics,
                 transcript: nil)
        }
        return [
            // Current interest: three saves on one topic inside the window.
            save(1, daysAgo: 1, "Sourdough starter, day 7", ["sourdough", "baking"], .recipe),
            save(2, daysAgo: 3, "Why your crumb is tight", ["sourdough", "baking"], .recipe),
            save(3, daysAgo: 6, "Scoring patterns that work", ["sourdough"], .recipe),
            // Returning interest: four recent, two from before a long gap.
            save(4, daysAgo: 2, "Running a 7B model on a laptop", ["local models"], .coding),
            save(5, daysAgo: 4, "Quantization, plainly", ["local models"], .coding),
            save(6, daysAgo: 5, "Local models and privacy", ["local models"], .coding),
            save(7, daysAgo: 8, "A local model that writes SQL", ["local models"], .coding),
            save(8, daysAgo: 96, "First look at running models offline", ["local models"], .coding),
            save(9, daysAgo: 140, "Offline inference on a Mac", ["local models"], .coding),
            // Connection: one recent and one old save sharing two topics nothing else uses.
            save(10, daysAgo: 7, "Resin minis without the mess",
                 ["resin printing", "miniatures"], .home),
            save(11, daysAgo: 120, "Curing resin prints properly",
                 ["resin printing", "miniatures"], .home),
        ]
    }
}
