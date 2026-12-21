//
//  ChatDockBadges.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import AppKit
import ApplicationServices
import MenuBarModel
import ThawAXCore
import ThawAXProvider

/// Some chat apps stop publishing their extras bar while concealed. Match the
/// running app by URL before asking its Dock tile for a count.
nonisolated enum ChatDockBadges {
    private static let diagLog = DiagLog(category: "ChatDockBadges")

    static func hasCount(_ title: String) -> Bool {
        title.contains { ($0.wholeNumberValue ?? 0) > 0 }
    }

    @concurrent
    static func read(_ bundles: [String: String], diagnose: Bool) async -> [String: String] {
        var targets = [String: String]()
        for (identifier, bundle) in bundles {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
            guard apps.count == 1, let url = apps.first?.bundleURL else { continue }
            targets[url.standardizedFileURL.path] = identifier
        }
        guard !targets.isEmpty,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              let app = AXHelpers.application(for: dock),
              let list = AXHelpers.children(for: app).first(where: { AXHelpers.roleString(for: $0) == kAXListRole })
        else {
            if diagnose { diagLog.debug("Could not locate the running app or Dock list") }
            return [:]
        }
        let deadline = ContinuousClock.now + .milliseconds(400)
        var result = [String: String]()
        for tile in AXHelpers.children(for: list) {
            if Task.isCancelled || ContinuousClock.now >= deadline || targets.isEmpty { break }
            guard let url = tile.value(kAXURLAttribute) as? URL,
                  let identifier = targets.removeValue(forKey: url.standardizedFileURL.path) else { continue }
            result[identifier] = badge(on: tile, diagnose: diagnose)
        }
        if diagnose, !targets.isEmpty { diagLog.debug("No matching Dock tile for \(targets.count) watched app(s)") }
        return result
    }

    /// An absent badge on a known tile means no count. A failed AX request
    /// leaves the previous reveal alone.
    private static func badge(on tile: AXElement, diagnose: Bool) -> String? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(tile.raw, "AXStatusLabel" as CFString, &value)
        switch status {
        case .success:
            return value as? String
        case .noValue:
            return ""
        default:
            if diagnose { diagLog.debug("Dock badge read failed (AX error \(status.rawValue))") }
            return nil
        }
    }
}
