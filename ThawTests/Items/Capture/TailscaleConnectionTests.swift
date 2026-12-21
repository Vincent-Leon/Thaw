//
//  TailscaleConnectionTests.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import MenuBarModel
import SwiftUI
import SystemConfiguration
import Testing
@testable import Thaw

@MainActor
@Suite("Keep a hidden Tailscale icon visible until its VPN reconnects", .scratchDefaults)
struct TailscaleConnectionTests {
    private let id = "io.tailscale.ipn.macsys:Item-0"
    private let vpn = ["Type": "VPN", "SubType": "io.tailscale.ipn.macsys"]

    private func hiddenItem() -> RecordingSectionController {
        MenuBarItemAlertReveals.setEnabled(true, for: id)
        let controller = RecordingSectionController()
        controller.sectionAssignment[id] = .hidden
        return controller
    }

    @Test("Only a VPN with Tailscale's exact provider can report a disconnect")
    func otherServices() {
        var services = [
            "Setup:/Network/Service/other/Interface": ["Type": "VPN", "SubType": "io.tailscale.ipn.macsys.other"],
            "Setup:/Network/Service/wifi/Interface": ["Type": "Ethernet", "SubType": "io.tailscale.ipn.macsys"],
        ]
        #expect(TailscaleConnection.resolve(services) { _ in .disconnected } == .unknown)
        services["Setup:/Network/Service/target/Interface"] = vpn
        let state = TailscaleConnection.resolve(services) { serviceID in
            serviceID == "target" ? .disconnected : .connected
        }
        #expect(state == .disconnected)
    }

    @Test("An active service wins. All services must be down to confirm a disconnect")
    func multipleServices() {
        let services = ["Setup:/Network/Service/one/Interface": vpn, "Setup:/Network/Service/two/Interface": vpn]
        let active = TailscaleConnection.resolve(services) { $0 == "one" ? .disconnected : .connected }
        #expect(active == .connected)
        #expect(TailscaleConnection.resolve(services) { _ in .disconnected } == .disconnected)
        for status in [SCNetworkConnectionStatus.invalid, .connecting, .disconnecting] {
            let pending = TailscaleConnection.resolve(services) { $0 == "one" ? .disconnected : status }
            #expect(pending == .unknown)
        }
    }

    @Test("The tunnel status takes priority over a placeholder title and the icon timer")
    func disconnectAndReconnect() {
        let controller = hiddenItem()
        let watcher = MenuBarItemTitleRevealWatcher()
        let start = ContinuousClock.now
        #expect(MenuBarItemTitleRevealWatcher.watched(triggersOn: true) == [id])
        #expect(MenuBarItemAlertReveals.watched(in: nil, triggersOn: true).isEmpty)
        MenuBarItemNormalTitles.setNormal("Item-0", for: id)
        watcher.process([id: "changed"], tailscale: .connected, sectionController: controller, now: start)
        watcher.process([:], tailscale: .unknown, sectionController: controller, now: start)
        #expect(controller.temporaryReveals.isEmpty)
        watcher.process([id: "Item-0"], tailscale: .disconnected, sectionController: controller, now: start)
        #expect(controller.temporaryReveals == [id])
        watcher.process([:], tailscale: .disconnected, sectionController: controller, now: start + .seconds(90))
        watcher.process([id: "Item-0"], tailscale: .unknown, sectionController: controller, now: start + .seconds(91))
        #expect(controller.temporaryReveals == [id])
        #expect(controller.scheduledConceals.isEmpty && controller.immediateConceals.isEmpty)
        watcher.process([:], tailscale: .connected, sectionController: controller, now: start + .seconds(94))
        #expect(controller.immediateConceals == [id])
        #expect(watcher.shownUntilNormal.isEmpty)
    }

    @Test("A hold survives clicks and a concurrent chat alert")
    func independentHolds() {
        let controller = hiddenItem()
        let watcher = MenuBarItemTitleRevealWatcher()
        let holds = HeldItemReveals(reveal: controller.revealItemTemporarily, conceal: controller.concealTemporarilyRevealedItem)
        watcher.holds = holds
        let chat = "com.tencent.xinWeChat:Item"
        MenuBarItemAlertReveals.setEnabled(true, for: chat)
        MenuBarItemNormalTitles.setNormal("", for: chat)
        watcher.process([chat: " 2"], tailscale: .disconnected, sectionController: controller)
        controller.scheduleTemporaryItemConcealUnlessHeld(id, holds: holds)
        #expect(holds.isHeld(id) && holds.isHeld(chat))
        #expect(controller.scheduledConceals.isEmpty)
        watcher.process([chat: " 2"], tailscale: .connected, sectionController: controller)
        #expect(controller.immediateConceals == [id])
        #expect(!holds.isHeld(id) && holds.isHeld(chat))
    }

    @Test("A visible item stays alone and disabling either switch releases a hold")
    func optOut() {
        let controller = hiddenItem()
        let watcher = MenuBarItemTitleRevealWatcher()
        controller.sectionAssignment[id] = .visible
        watcher.process([:], tailscale: .disconnected, sectionController: controller)
        #expect(controller.temporaryReveals.isEmpty)
        controller.sectionAssignment[id] = .hidden
        watcher.process([:], tailscale: .disconnected, sectionController: controller)
        watcher.process([:], tailscale: .disconnected, sectionController: controller, triggersOn: false)
        #expect(controller.immediateConceals == [id])
        watcher.process([:], tailscale: .disconnected, sectionController: controller)
        MenuBarItemAlertReveals.setEnabled(false, for: id)
        watcher.process([:], tailscale: .disconnected, sectionController: controller)
        #expect(controller.immediateConceals == [id, id])
        #expect(MenuBarItemTitleRevealWatcher.watched(triggersOn: true).isEmpty)
    }

    @Test("Layout explains when the icon stays visible without asking to save a title")
    func layoutExplanation() async {
        let note = "Stays shown while Tailscale is disconnected."
        let render = OffscreenRender(LayoutItemNormalStateControls(identifier: id), size: CGSize(width: 220, height: 100))
        let texts = await render.texts(once: note)
        #expect(texts.contains(note))
        #expect(!texts.contains("Use Current"))
    }
}
