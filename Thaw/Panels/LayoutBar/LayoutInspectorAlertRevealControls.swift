//
//  LayoutInspectorAlertRevealControls.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import SwiftUI
import ThawUI

/// The item inspector's "Show when its icon changes" switch, and with it on,
/// the item's normal state: with one saved, the item stays shown while its title differs from it.
struct LayoutInspectorAlertRevealControls: View {
    let item: MenuBarItem

    /// The saved choices have no observable projection, and the inspector's container
    /// freezes view updates while it is up, so keep local copies and write through.
    @State private var revealsOnIconChange: Bool

    init(item: MenuBarItem) {
        self.item = item
        _revealsOnIconChange = State(initialValue: MenuBarItemAlertReveals.contains(item.tag.tagIdentifier))
    }

    var body: some View {
        Toggle("Show when its icon changes", isOn: $revealsOnIconChange)
            .font(ThawType.body)
            .onChange(of: revealsOnIconChange) { _, isOn in
                MenuBarItemAlertReveals.setEnabled(isOn, for: item.tag.tagIdentifier)
            }
        if revealsOnIconChange {
            LayoutItemNormalStateControls(identifier: item.tag.tagIdentifier)
                .padding(.leading, ThawSpacing.inset)
        }
    }
}

/// The settings process and the running app share preferences. A request
/// can be pending until the app gets a fresh title, even with this view open.
struct LayoutItemNormalStateControls: View {
    let identifier: String
    @State private var title: String?

    init(identifier: String) {
        self.identifier = identifier
        _title = State(initialValue: MenuBarItemNormalTitles.title(for: identifier))
    }

    var body: some View {
        Group {
            if identifier == TailscaleConnection.itemIdentifier {
                Text("Stays shown while Tailscale is disconnected.")
                    .font(ThawType.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if MenuBarItemNormalTitles.usesUnreadCount(identifier) {
                Toggle("Keep shown while unread", isOn: Binding(
                    get: { title != nil },
                    set: { enabled in
                        if enabled {
                            MenuBarItemNormalTitles.setNormal("", for: identifier)
                        } else {
                            MenuBarItemNormalTitles.forget(identifier)
                        }
                        reload()
                    }
                ))
            } else {
                normalState
            }
        }
        .font(ThawType.body)
        .onChange(of: identifier) { reload() }
        .onChange(of: MenuBarItemSwitchRevision.shared.value) { reload() }
        .task(id: title) {
            guard identifier != TailscaleConnection.itemIdentifier else { return }
            while title == MenuBarItemNormalTitles.pendingRead {
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return
                }
                reload()
            }
        }
    }

    private func reload() {
        title = MenuBarItemNormalTitles.title(for: identifier)
    }

    private var normalState: some View {
        VStack(alignment: .leading, spacing: ThawSpacing.tight) {
            HStack(spacing: ThawSpacing.base) {
                Text("Normal state")
                Spacer(minLength: ThawSpacing.base)
                Button("Use Current") {
                    MenuBarItemNormalTitles.requestCurrent(for: identifier)
                    reload()
                }
                .disabled(title == MenuBarItemNormalTitles.pendingRead)
                Button("Forget") {
                    MenuBarItemNormalTitles.forget(identifier)
                    reload()
                }
                .disabled(title == nil)
            }
            .controlSize(.small)
            Group {
                if title == MenuBarItemNormalTitles.pendingRead {
                    Text("Waiting for the app’s menu bar title…")
                } else if title != nil {
                    Text("Saved. The item stays shown while its title differs.")
                } else {
                    Text("Choose Use Current to save the item’s normal title.")
                }
            }
            .font(ThawType.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
