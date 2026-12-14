// TabReselect.swift
//
// Tapping the tab you are already on takes that section back: from a pushed page (a recipe, a
// save) to the section's first page, and from the first page to its top. UIKit's tab bar gives
// this away for free; the Stash bar is a custom pill (StashTabBar), so both are wired by hand.

import SwiftUI
import UIKit

/// The pop half of a tab reselect.
@MainActor
enum SectionNavigation {
    /// Pops every pushed page of the section on screen and says whether there was one. The
    /// sections push with value-less `NavigationLink`s, so there is no path to empty; the
    /// `UINavigationController` under each `NavigationStack` (see `SwipeBackDelegate`) is the
    /// one handle that reaches every depth at once. Only one section exists at a time, and
    /// search and sheets cover the bar, so the walk finds that section's stack and no other.
    static func popToRoot() -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let root = scenes.first(where: { $0.activationState == .foregroundActive })?
            .keyWindow?.rootViewController else { return false }
        var popped = false
        var pending = [root]
        while let controller = pending.popLast() {
            // Never mid-transition: a pop during a push is what corrupts the stack.
            if let stack = controller as? UINavigationController, stack.viewControllers.count > 1,
               stack.transitionCoordinator == nil {
                stack.popToRootViewController(animated: !UIAccessibility.isReduceMotionEnabled)
                popped = true
            }
            pending.append(contentsOf: controller.children)
        }
        return popped
    }
}

/// A reselect signal. The count is the whole point: reselecting never changes `tab`, so
/// without it `onChange` would fire once and never again.
struct TabReselect: Equatable {
    var tab: StashTab = .today
    var count: Int = 0

    mutating func bump(_ tab: StashTab) {
        self = TabReselect(tab: tab, count: count + 1)
    }
}

private struct TabReselectKey: EnvironmentKey {
    static let defaultValue = TabReselect()
}

extension EnvironmentValues {
    var tabReselect: TabReselect {
        get { self[TabReselectKey.self] }
        set { self[TabReselectKey.self] = newValue }
    }
}

/// The id of a section's whole content; a `scrollTo` here is "the very top of the page". The
/// TimeRail uses it for its newest stop, so that one lands on the header, not on the first
/// month's label halfway down. (A module constant: `StashScrollView` is generic, and generic
/// types cannot hold a static.)
let stashSectionTopID = "stash.section.top"

/// A section's scroll view: `ScrollView`, plus the return-to-top on tab reselect.
///
/// ponytail: the whole content is the scroll anchor rather than a zero-height marker planted
/// above it — one `.id`, no extra layout container to perturb what each section already lays
/// out. Scrolling to a container with `.top` is the same thing as scrolling to its first row.
struct StashScrollView<Content: View>: View {
    let tab: StashTab
    @ViewBuilder var content: Content

    @Environment(\.tabReselect) private var reselect
    private let topID = stashSectionTopID

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                content.id(topID)
            }
            // Every section is a view of the same cloud import, so every section can ask it.
            .refreshable { await PipelineCenter.shared.refresh() }
            .onChange(of: reselect) { _, signal in
                guard signal.tab == tab else { return }
                withAnimation(.stash(.easeOut(duration: 0.32))) {
                    proxy.scrollTo(topID, anchor: .top)
                }
            }
        }
    }
}
