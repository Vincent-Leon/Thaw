//
//  MenuBarItemNormalTitles.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import Foundation

/// The titles items have in their normal state, keyed by MenuBarItemTag.tagIdentifier.
///
/// An item set to show when its icon changes that also has a normal title stays
/// shown while its title differs from it, such as while a chat app puts an
/// unread count in it, and hides again once the title is back to normal. Unlike
/// a hidden item's picture, its title can be read while it is hidden.
@MainActor
enum MenuBarItemNormalTitles {
    /// Saved in place of a title until the app reads the item's current one,
    /// since only the app's own read of the bar is fresh.
    static let pendingRead = "\u{1}pending"

    /// These single-item apps publish an empty AX title with no messages. The item
    /// provider calls it Item-0. A count seen during setup must not become the baseline.
    static func usesUnreadCount(_ identifier: String) -> Bool {
        chatApps[identifier] != nil
    }

    static let chatApps = [
        "com.tencent.xinWeChat:Item": "com.tencent.xinWeChat",
        "com.tencent.WeWorkMac:Item": "com.tencent.WeWorkMac",
    ]

    static func title(for identifier: String) -> String? {
        stored()[identifier]
    }

    static func contains(_ identifier: String) -> Bool {
        stored()[identifier] != nil
    }

    static func identifiers() -> Set<String> {
        Set(stored().keys)
    }

    /// Asks the app to save the item's title as it reads it next.
    static func requestCurrent(for identifier: String) {
        set(pendingRead, for: identifier)
    }

    static func setNormal(_ title: String, for identifier: String) {
        set(usesUnreadCount(identifier) ? "" : normalized(title), for: identifier)
    }

    static func forget(_ identifier: String) {
        var current = stored()
        guard current.removeValue(forKey: identifier) != nil else { return }
        Defaults.set(current.isEmpty ? nil : current, forKey: .menuBarItemNormalTitles)
        MenuBarItemSwitchRevision.shared.bump()
    }

    /// Titles are compared without surrounding spaces, which some apps pad their counts with.
    static func normalized(_ title: String?) -> String {
        (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func set(_ value: String, for identifier: String) {
        var current = stored()
        current[identifier] = value
        Defaults.set(current, forKey: .menuBarItemNormalTitles)
        MenuBarItemSwitchRevision.shared.bump()
    }

    private static func stored() -> [String: String] {
        (Defaults.dictionary(forKey: .menuBarItemNormalTitles) as? [String: String]) ?? [:]
    }
}
