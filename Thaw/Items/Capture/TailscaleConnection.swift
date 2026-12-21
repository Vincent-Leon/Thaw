//
//  TailscaleConnection.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import Foundation
import SystemConfiguration

/// The menu bar title can stay empty across a disconnect. Read the status
/// of the VPN owned by the app that installed this item.
nonisolated enum TailscaleConnection: String, Sendable {
    case connected
    case disconnected
    case unknown

    private static let bundleID = "io.tailscale.ipn.macsys"
    static let itemIdentifier = "\(bundleID):Item-0"

    @concurrent
    static func read() async -> Self {
        let pattern = SCDynamicStoreKeyCreateNetworkServiceEntity(nil, kSCDynamicStoreDomainSetup, kSCCompAnyRegex, kSCEntNetInterface)
        guard let store = SCDynamicStoreCreate(nil, "Thaw Tailscale status" as CFString, nil, nil),
              let interfaces = SCDynamicStoreCopyMultiple(store, nil, [pattern] as CFArray) as? [String: [String: Any]]
        else { return .unknown }

        return resolve(interfaces) { serviceID in
            guard let connection = SCNetworkConnectionCreateWithServiceID(nil, serviceID as CFString, nil, nil) else { return .invalid }
            return SCNetworkConnectionGetStatus(connection)
        }
    }

    /// An active tunnel wins over old profiles. A missing service or a
    /// transition leaves the icon where it is until the status settles.
    static func resolve(_ interfaces: [String: [String: Any]], status: (String) -> SCNetworkConnectionStatus) -> Self {
        var matches = 0
        var disconnected = 0
        for (key, interface) in interfaces {
            guard interface[kSCPropNetInterfaceType as String] as? String == "VPN",
                  interface[kSCPropNetInterfaceSubType as String] as? String == bundleID else { continue }
            // Setup:/Network/Service/<service ID>/Interface
            let parts = key.split(separator: "/")
            guard parts.count == 5 else { continue }
            matches += 1
            switch status(String(parts[3])) {
            case .connected: return .connected
            case .disconnected: disconnected += 1
            default: break
            }
        }
        return matches > 0 && disconnected == matches ? .disconnected : .unknown
    }
}
