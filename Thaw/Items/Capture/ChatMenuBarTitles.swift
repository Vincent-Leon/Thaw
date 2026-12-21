//
//  ChatMenuBarTitles.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import ApplicationServices
import MenuBarModel
import ThawAXCore
import ThawAXProvider

/// A chat app can return no extras bar even as MenuBarAgent draws its item.
/// Retain the element and ask it for a fresh title while it is parked.
actor ChatMenuBarTitles {
    private let diagLog = DiagLog(category: "ChatMenuBarTitles")
    private var items: [String: AXElement] = [:]
    private var diagnostics: [String: String] = [:]

    func read(_ bundles: [String: String], discover: Bool) -> [String: String] {
        var titles: [String: String] = [:]
        var needed: [pid_t: String] = [:]
        for (id, bundle) in bundles {
            let pids = ItemOwnerLookup.runningPIDs(forBundleID: bundle)
            guard pids.count == 1, let pid = pids.first else {
                items[id] = nil
                continue
            }
            // A newly published menu item supersedes an old proxy with a blank title.
            if let current = Self.singleItem(for: pid) {
                items[id] = current
            }
            if let saved = items[id], saved.pid == pid, let title = readItem(saved, for: id, pid: pid) {
                titles[id] = title
            } else {
                needed[pid] = id
            }
        }
        guard discover, !needed.isEmpty, let agent = AXPrimitives.menuBarAgentPID() else { return titles }
        discoverItems(for: needed, agent: agent, titles: &titles)
        return titles
    }

    private static func singleItem(for pid: pid_t) -> AXElement? {
        guard let bar = AXPrimitives.extrasMenuBar(pid: pid) else { return nil }
        let wrapped = AXElement(bar)
        wrapped.setMessagingTimeout(AXPrimitives.defaultMessagingTimeout)
        let children = AXHelpers.children(for: wrapped)
        guard children.count == 1, let item = children.first, item.pid == pid else { return nil }
        return item
    }

    /// The agent's wrapper can be untitled even with a count in the underlying menu item.
    /// An empty wrapper is not evidence that the user has read their messages.
    private func readItem(_ item: AXElement, for id: String, pid: pid_t, depth: Int = 0) -> String? {
        item.setMessagingTimeout(AXPrimitives.defaultMessagingTimeout)
        let info = item.values([kAXRoleAttribute, kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute, "AXFrame"])
        guard let role = info[kAXRoleAttribute] as? String, role != kAXMenuRole else { return nil }
        let title = info[kAXTitleAttribute] as? String
        let width = (info["AXFrame"] as? CGRect)?.width ?? 0
        let fields = [title, info[kAXValueAttribute] as? String, info[kAXDescriptionAttribute] as? String]
        let count = fields.compactMap(\.self).first(where: ChatDockBadges.hasCount)
        let summary = "level=\(depth) role=\(role) title=\(title != nil) count=\(count != nil) width=\(width)"
        if diagnostics.updateValue(summary, forKey: "\(id):\(depth)") != summary {
            diagLog.debug("Status item \(id) \(summary)")
        }
        if let count { return count }
        if depth < 3, role == kAXGroupRole || role == kAXButtonRole || role == kAXMenuBarItemRole {
            for child in AXHelpers.children(for: item).prefix(5) where child.pid == pid {
                if let text = readItem(child, for: id, pid: pid, depth: depth + 1) { return text }
            }
        }
        return Self.trustedTitle(title, role: role, width: width, identifier: id)
    }

    /// This WeChat build renders the bare icon at 40 pt, 56–58 pt with a digit.
    /// Only use the single-item width as a fallback when the hosted title goes blank.
    nonisolated static func trustedTitle(_ title: String?, role: String, width: CGFloat, identifier: String) -> String? {
        if let title, ChatDockBadges.hasCount(title) { return title }
        if identifier == "com.tencent.xinWeChat:Item" {
            if (54 ... 110).contains(width) { return "1" }
            if (36 ... 42).contains(width) { return "" }
            return nil
        }
        return role == kAXMenuBarItemRole ? title : nil
    }

    private func discoverItems(for targets: [pid_t: String], agent: pid_t, titles: inout [String: String]) {
        var needed = targets
        let app = AXElement.application(agent)
        app.setMessagingTimeout(AXPrimitives.defaultMessagingTimeout)
        let windows = app.value(kAXWindowsAttribute) as? [AXElement] ?? []
        let bars = [AXHelpers.extrasMenuBar(for: app)].compactMap(\.self) + windows
        let deadline = ContinuousClock.now + .milliseconds(250)
        for bar in bars {
            if needed.isEmpty || ContinuousClock.now >= deadline { break }
            bar.setMessagingTimeout(AXPrimitives.defaultMessagingTimeout)
            for root in AXHelpers.children(for: bar) {
                if needed.isEmpty || ContinuousClock.now >= deadline { break }
                guard let item = Self.hostedItem(root, agent: agent), let pid = item.pid, let id = needed[pid] else { continue }
                items[id] = item
                guard let title = readItem(item, for: id, pid: pid) else { continue }
                titles[id] = title
                needed[pid] = nil
                diagLog.debug("Found hosted status item for \(id), count=\(ChatDockBadges.hasCount(title))")
            }
        }
    }

    /// Only descend through the system's wrappers. No menus or app windows.
    private static func hostedItem(_ root: AXElement, agent: pid_t) -> AXElement? {
        var item = root
        for _ in 0 ..< 5 {
            guard let pid = item.pid else { return nil }
            if pid != agent { return item }
            item.setMessagingTimeout(AXPrimitives.defaultMessagingTimeout)
            guard let child = AXHelpers.children(for: item).first else { return nil }
            item = child
        }
        return nil
    }
}
