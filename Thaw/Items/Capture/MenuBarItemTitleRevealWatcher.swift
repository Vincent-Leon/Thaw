//
//  MenuBarItemTitleRevealWatcher.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import Foundation
import MenuBarModel
import ThawAXProvider

/// Watches titles and VPN status even when the hidden item has no pixels to capture.
@MainActor
final class MenuBarItemTitleRevealWatcher {
    private let diagLog = DiagLog(category: "MenuBarItemTitleRevealWatcher")
    private static let holder = "Thaw.titleWatcher"
    static let pollInterval = Duration.seconds(3)
    static let revealRetry = Duration.seconds(10)

    private(set) var shownUntilNormal: Set<String> = []
    private var lastReveals: [String: ContinuousClock.Instant] = [:]
    private var missingTitles = Set<String>()
    private let chatItems = ChatMenuBarTitles()
    private var observations = [String: String]()
    private var positiveBadges = Set<String>()
    private var pollTask: Task<Void, Never>?
    private weak var appState: AppState?
    var holds: HeldItemReveals?

    /// Bind the currently drawn items before the runtime hides them at launch.
    func prepareForConcealment(in appState: AppState) async {
        let watched = Self.watched(triggersOn: appState.moduleHost.isEnabled(.triggers))
        let apps = Self.missingChatApps(watched: watched, titles: [:])
        guard !apps.isEmpty else { return }
        let live = await chatItems.read(apps, discover: true)
        diagLog.debug("Status items available before concealment: \(live.count)/\(apps.count)")
    }

    func performSetup(with appState: AppState) {
        self.appState = appState
        holds = LiveApp.delegate?.heldItemReveals
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while self != nil, !Task.isCancelled {
                do {
                    try await Task.sleep(for: Self.pollInterval)
                } catch {
                    return
                }
                await self?.poll()
            }
        }
    }

    static func watched(triggersOn: Bool) -> Set<String> {
        MenuBarItemAlertReveals.watched(saved: MenuBarItemAlertReveals.identifiers(), triggersOn: triggersOn)
            .intersection(MenuBarItemAlertReveals.stateItems)
    }

    private func poll() async {
        guard let appState else { return }
        let watched = Self.watched(triggersOn: appState.moduleHost.isEnabled(.triggers))
        guard !watched.isEmpty || !shownUntilNormal.isEmpty else { return }
        let revision = MenuBarItemSwitchRevision.shared.value
        let vpn = TailscaleConnection.itemIdentifier
        var titles = await Self.readTitles(for: watched.subtracting([vpn]), among: appState.itemManager.managedItems)
        let controller = appState.menuBarManager.sectionController
        let missing = Self.missingChatApps(watched: watched, titles: [:])
        let discover = missing.keys.contains { !controller.effectivelyConcealedIdentifiers.contains($0) || observations[$0] == nil }
        let hosted = missing.isEmpty ? [:] : await chatItems.read(missing, discover: discover)
        let needsBadge = missing.filter { titles[$0.key] == nil && hosted[$0.key] == nil }
        let diagnose = needsBadge.keys.contains { observations[$0] == nil }
        let badges = needsBadge.isEmpty ? [:] : await ChatDockBadges.read(needsBadge, diagnose: diagnose)
        let connection: TailscaleConnection = watched.contains(vpn) ? await TailscaleConnection.read() : .unknown
        guard !Task.isCancelled, revision == MenuBarItemSwitchRevision.shared.value else { return }
        titles.merge(hosted) { title, _ in title }
        for (id, badge) in badges {
            if ChatDockBadges.hasCount(badge) {
                positiveBadges.insert(id)
                titles[id] = badge
            } else if positiveBadges.contains(id) {
                titles[id] = badge
            }
        }
        positiveBadges.formIntersection(needsBadge.keys)
        observations = observations.filter { watched.contains($0.key) }
        if watched.contains(vpn) {
            record(vpn, signal: "connection=\(connection.rawValue)", controller: controller)
        }
        for id in watched where MenuBarItemNormalTitles.usesUnreadCount(id) {
            let source = badges[id] != nil ? "dock" : hosted[id] != nil ? "status or inventory" : "inventory"
            let count = titles[id].map { String(ChatDockBadges.hasCount($0)) } ?? "unknown"
            record(id, signal: "source=\(source) count=\(count)", controller: controller)
        }
        process(
            titles,
            tailscale: connection,
            sectionController: appState.menuBarManager.sectionController,
            triggersOn: appState.moduleHost.isEnabled(.triggers)
        )
    }

    private func record(_ id: String, signal: String, controller: any MenuBarSectionControlling) {
        let section = controller.sectionAssignment[id]?.rawValue ?? "unassigned"
        let state = "\(signal) section=\(section) concealed=\(controller.effectivelyConcealedIdentifiers.contains(id))"
        if observations.updateValue(state, forKey: id) != state {
            diagLog.debug("Watching \(id) \(state)")
        }
    }

    static func missingChatApps(watched: Set<String>, titles: [String: String]) -> [String: String] {
        MenuBarItemNormalTitles.chatApps.filter { watched.contains($0.key) && titles[$0.key] == nil }
    }

    /// A targeted walk leaves unrelated apps stale. Only a screenshot needs
    /// their frames to rule out overlaps. Keep each fresh title independently.
    static func readTitles(
        for watched: Set<String>,
        among items: [MenuBarItem],
        running: (String) -> [pid_t] = ItemOwnerLookup.runningPIDs(forBundleID:),
        read: (Set<pid_t>, Bool) async -> [MenuBarItem]? = { owners, requireAll in
            await MenuBarItemAXProvider.menuBarItemsForCaptureConcurrent(knownOwners: owners, requireAllOwners: requireAll)
        }
    ) async -> [String: String] {
        let targets = items.filter { watched.contains($0.tag.tagIdentifier) }
        // A hidden item can be absent at launch or listed with PID zero.
        var owners = Set(targets.map(\.ownerPID).filter { $0 > 0 })
        for identifier in watched {
            guard let bundle = MenuBarItemNormalTitles.chatApps[identifier] else { continue }
            let pids = running(bundle)
            if pids.count == 1, let pid = pids.first { owners.insert(pid) }
        }
        guard !owners.isEmpty, let fresh = await read(owners, false) else { return [:] }
        var titles: [String: String] = [:]
        for item in fresh where owners.contains(item.ownerPID) && watched.contains(item.tag.tagIdentifier) {
            let id = item.tag.tagIdentifier
            if MenuBarItemNormalTitles.usesUnreadCount(id), let title = item.title,
               !ChatDockBadges.hasCount(title), title != "Item-0", !MenuBarItemNormalTitles.normalized(title).isEmpty
            {
                continue
            }
            titles[id] = item.title
        }
        return titles
    }

    /// Missing observations leave an existing reveal alone until the app
    /// answers again or the user turns it off.
    func process(
        _ titles: [String: String],
        tailscale: TailscaleConnection = .unknown,
        sectionController: any MenuBarSectionControlling,
        triggersOn: Bool = true,
        now: ContinuousClock.Instant = .now
    ) {
        let watched = Self.watched(triggersOn: triggersOn)
        let missing = watched.subtracting(titles.keys).subtracting([TailscaleConnection.itemIdentifier])
        for identifier in missing.subtracting(missingTitles).sorted() {
            diagLog.debug("Waiting for a fresh title from \(identifier)")
        }
        missingTitles = missing
        for identifier in shownUntilNormal.subtracting(watched).sorted() {
            release(identifier, sectionController: sectionController)
        }
        for identifier in watched.sorted() {
            guard let differs = differsFromNormal(identifier, title: titles[identifier], tailscale: tailscale) else { continue }
            let section = sectionController.sectionAssignment[identifier] ?? sectionController.authoredSection(for: identifier)
            if differs, section != .visible {
                reveal(identifier, sectionController: sectionController, now: now)
            } else {
                release(identifier, sectionController: sectionController)
            }
        }
    }

    private func differsFromNormal(_ identifier: String, title raw: String?, tailscale: TailscaleConnection) -> Bool? {
        if identifier == TailscaleConnection.itemIdentifier {
            return tailscale == .unknown ? nil : tailscale == .disconnected
        }
        guard let raw, let saved = MenuBarItemNormalTitles.title(for: identifier) else { return nil }
        let title = MenuBarItemNormalTitles.normalized(raw)
        if saved == MenuBarItemNormalTitles.pendingRead {
            MenuBarItemNormalTitles.setNormal(title, for: identifier)
            diagLog.info("Saved normal title for \(identifier)")
        }
        if MenuBarItemNormalTitles.usesUnreadCount(identifier) {
            return ChatDockBadges.hasCount(title)
        }
        return saved != MenuBarItemNormalTitles.pendingRead && title != saved
    }

    private func reveal(
        _ identifier: String,
        sectionController: any MenuBarSectionControlling,
        now: ContinuousClock.Instant
    ) {
        if shownUntilNormal.contains(identifier), !sectionController.effectivelyConcealedIdentifiers.contains(identifier) {
            return
        }
        if let last = lastReveals[identifier], last.duration(to: now) < Self.revealRetry { return }
        diagLog.info("Keeping \(identifier) shown until it returns to normal")
        shownUntilNormal.insert(identifier)
        lastReveals[identifier] = now
        if let holds {
            holds.hold(identifier, for: Self.holder)
        } else {
            sectionController.revealItemTemporarily(identifier)
        }
    }

    private func release(_ identifier: String, sectionController: any MenuBarSectionControlling) {
        guard shownUntilNormal.remove(identifier) != nil else { return }
        diagLog.info("Releasing held reveal for \(identifier)")
        lastReveals[identifier] = nil
        if let holds {
            holds.release(identifier, for: Self.holder)
        } else {
            sectionController.concealTemporarilyRevealedItemUnlessHeld(identifier)
        }
    }
}
