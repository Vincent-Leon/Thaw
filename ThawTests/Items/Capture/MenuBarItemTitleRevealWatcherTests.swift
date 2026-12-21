//
//  MenuBarItemTitleRevealWatcherTests.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import CoreGraphics
import MenuBarModel
import Testing
@testable import Thaw

@MainActor
@Suite("Normal titles are stored by tag identifier", .scratchDefaults)
struct MenuBarItemNormalTitlesTests {
    @Test("Saving, asking for the current title, and forgetting")
    func saveAndForget() {
        #expect(!MenuBarItemNormalTitles.contains("a:A"))

        MenuBarItemNormalTitles.requestCurrent(for: "a:A")
        #expect(MenuBarItemNormalTitles.title(for: "a:A") == MenuBarItemNormalTitles.pendingRead)

        MenuBarItemNormalTitles.setNormal("  Item-0 ", for: "a:A")
        #expect(MenuBarItemNormalTitles.title(for: "a:A") == "Item-0")
        #expect(MenuBarItemNormalTitles.identifiers() == ["a:A"])

        MenuBarItemNormalTitles.forget("a:A")
        #expect(!MenuBarItemNormalTitles.contains("a:A"))
        #expect(Defaults.dictionary(forKey: .menuBarItemNormalTitles) == nil)
    }
}

@MainActor
@Suite("A hidden item stays shown while its title differs from its normal title", .scratchDefaults)
struct MenuBarItemTitleRevealWatcherTests {
    private let chat = "com.example.chat:Item"
    private let start = ContinuousClock.now

    private func setUp(section: MenuBarSectionName = .hidden, normal: String = "Item-0") -> RecordingSectionController {
        MenuBarItemAlertReveals.setEnabled(true, for: chat)
        MenuBarItemNormalTitles.setNormal(normal, for: chat)
        let controller = RecordingSectionController()
        controller.sectionAssignment = [chat: section]
        return controller
    }

    @Test("A targeted read accepts the chat title while another owner still has an old frame")
    func independentTitleRead() async {
        let tag = MenuBarItemTag(namespace: .string("com.example.chat"), title: "Item")
        let chatItem = ItemsFixture.item("Item-0", tag: tag, ownerPID: 10)
        let other = ItemsFixture.item("Clock", ownerPID: 20)
        let titles = await MenuBarItemTitleRevealWatcher.readTitles(for: [chat], among: [chatItem, other], running: { _ in [] }) { owners, requireAll in
            #expect(owners == [10])
            var scan = MenuBarScanState<MenuBarItem>()
            let first = scan.begin(owners: [10, 20], priorityOwners: [])
            for item in [chatItem, other] {
                scan.didAttempt(owner: item.ownerPID, generation: first.generation)
                scan.record([item], owner: item.ownerPID, generation: first.generation)
            }
            let targeted = scan.begin(owners: [10, 20], priorityOwners: owners, scope: .requestedOwners)
            scan.didAttempt(owner: 10, generation: targeted.generation)
            scan.record([ItemsFixture.item(" 2", tag: tag, ownerPID: 10)], owner: 10, generation: targeted.generation)
            let complete = scan.hasFreshItemOwners(generation: targeted.generation)
            #expect(!complete)
            return requireAll && !complete ? nil : scan.freshObservations(generation: targeted.generation)
        }
        #expect(titles == [chat: " 2"])
    }

    @Test("The running chat app is polled even when its hidden tile is missing or has PID zero")
    func missingChatOwner() async {
        let id = "com.tencent.xinWeChat:Item"
        let hidden = ItemsFixture.item("Item-0", bundle: "com.tencent.xinWeChat", ownerPID: 0, sourcePID: nil)
        let live = ItemsFixture.item(" 2", bundle: "com.tencent.xinWeChat", ownerPID: 12)
        for items in [[hidden], []] {
            let result = await MenuBarItemTitleRevealWatcher.readTitles(for: [id], among: items, running: { bundle in
                #expect(bundle == "com.tencent.xinWeChat")
                return [12]
            }) { owners, _ in
                #expect(owners == [12])
                return [live]
            }
            #expect(result[id] == " 2")
        }
    }

    @Test("Only the two chat items without titles need a Dock read")
    func fallbackScope() {
        let weChat = "com.tencent.xinWeChat:Item"
        let weCom = "com.tencent.WeWorkMac:Item"
        let missing = MenuBarItemTitleRevealWatcher.missingChatApps(watched: [chat, weChat, weCom], titles: [weCom: "Item-0"])
        #expect(missing == [weChat: "com.tencent.xinWeChat"])
        #expect(MenuBarItemTitleRevealWatcher.missingChatApps(watched: [weChat], titles: [weChat: " 1"]).isEmpty)
    }

    @Test("Only a positive unread count reveals a chat item")
    func chatTitles() {
        for title in ["Item-0", "0", " ", "微信", "WeCom"] {
            #expect(!ChatDockBadges.hasCount(title))
        }
        for title in [" 2", "99+", "10 unread", "未读 5"] {
            #expect(ChatDockBadges.hasCount(title))
        }
    }

    @Test("The empty title of a hosted wrapper must not release an unread item")
    func blankProxy() {
        let id = "com.tencent.xinWeChat:Item"
        let controller = RecordingSectionController()
        controller.sectionAssignment[id] = .hidden
        MenuBarItemNormalTitles.setNormal("", for: id)
        MenuBarItemAlertReveals.setEnabled(true, for: id)
        let watcher = MenuBarItemTitleRevealWatcher()
        watcher.process([id: " 2"], sectionController: controller)
        for width in [0, 48, 56, 58] {
            let title = ChatMenuBarTitles.trustedTitle("", role: "AXGroup", width: CGFloat(width), identifier: id)
            watcher.process([id: title].compactMapValues { $0 }, sectionController: controller)
            #expect(controller.immediateConceals.isEmpty)
        }
        let clear = ChatMenuBarTitles.trustedTitle("", role: "AXMenuBarItem", width: 40, identifier: id)
        watcher.process([id: clear].compactMapValues { $0 }, sectionController: controller)
        #expect(controller.immediateConceals == [id])
        #expect(ChatMenuBarTitles.trustedTitle("", role: "AXGroup", width: 58, identifier: chat) == nil)
    }

    @Test("An unavailable read or a nil title leaves a request pending")
    func unavailableTitle() async {
        let tag = MenuBarItemTag(namespace: .string("com.example.chat"), title: "Item")
        let item = ItemsFixture.item(" 1", tag: tag, titled: false)
        let controller = setUp()
        MenuBarItemNormalTitles.requestCurrent(for: chat)
        let watcher = MenuBarItemTitleRevealWatcher()
        let none = await MenuBarItemTitleRevealWatcher.readTitles(for: [chat], among: [item], running: { _ in [] }) { _, _ in nil }
        let missing = await MenuBarItemTitleRevealWatcher.readTitles(for: [chat], among: [item], running: { _ in [] }) { _, _ in [item] }
        #expect(none.isEmpty && missing.isEmpty)
        watcher.process(missing, sectionController: controller)
        #expect(MenuBarItemNormalTitles.title(for: chat) == MenuBarItemNormalTitles.pendingRead)
    }

    @Test("A count present during setup cannot become the normal state", arguments: ["com.tencent.xinWeChat:Item", "com.tencent.WeWorkMac:Item"])
    func chatCount(_ id: String) {
        let controller = RecordingSectionController()
        controller.sectionAssignment[id] = .hidden
        MenuBarItemAlertReveals.setEnabled(true, for: id)
        MenuBarItemNormalTitles.requestCurrent(for: id)
        let watcher = MenuBarItemTitleRevealWatcher()
        watcher.process([id: " 2"], sectionController: controller)
        #expect(MenuBarItemNormalTitles.title(for: id) == "")
        #expect(controller.temporaryReveals == [id])
        watcher.process([id: " 99+"], sectionController: controller)
        #expect(controller.immediateConceals.isEmpty)
        watcher.process([id: "Item-0"], sectionController: controller)
        #expect(controller.immediateConceals == [id])
        watcher.process([id: ""], sectionController: controller)
        #expect(watcher.shownUntilNormal.isEmpty)
    }

    @Test("A title hold survives a click and respects another holder when released")
    func sharedHolds() {
        let controller = setUp()
        let watcher = MenuBarItemTitleRevealWatcher()
        let holds = HeldItemReveals(reveal: controller.revealItemTemporarily, conceal: controller.concealTemporarilyRevealedItem)
        watcher.holds = holds
        watcher.process([chat: " 1"], sectionController: controller)
        controller.scheduleTemporaryItemConcealUnlessHeld(chat, holds: holds)
        controller.concealTemporarilyRevealedItemUnlessHeld(chat, holds: holds)
        #expect(controller.scheduledConceals.isEmpty && controller.immediateConceals.isEmpty)
        holds.hold(chat, for: "other")
        watcher.process([chat: "Item-0"], sectionController: controller)
        #expect(holds.isHeld(chat))
        #expect(controller.immediateConceals.isEmpty)
        holds.release(chat, for: "other")
        #expect(controller.immediateConceals == [chat])
    }

    @Test("A count shows the item with no conceal scheduled, and the normal title hides it again")
    func showsUntilNormal() {
        let controller = setUp()
        let watcher = MenuBarItemTitleRevealWatcher()

        watcher.process([chat: "Item-0"], sectionController: controller, now: start)
        #expect(controller.temporaryReveals.isEmpty)

        watcher.process([chat: " 1"], sectionController: controller, now: start)
        #expect(controller.temporaryReveals == [chat])
        #expect(controller.scheduledConceals.isEmpty)
        #expect(watcher.shownUntilNormal == [chat])

        // A higher count a minute later doesn't ask again, and nothing hides it.
        watcher.process([chat: " 2"], sectionController: controller, now: start + .seconds(60))
        #expect(controller.temporaryReveals.count == 1)
        #expect(controller.immediateConceals.isEmpty)

        watcher.process([chat: "Item-0"], sectionController: controller, now: start + .seconds(61))
        #expect(controller.immediateConceals == [chat])
        #expect(watcher.shownUntilNormal.isEmpty)
    }

    @Test("Spaces around a title don't count as a difference")
    func spacesIgnored() {
        let controller = setUp(normal: "")
        let watcher = MenuBarItemTitleRevealWatcher()
        watcher.process([chat: "  "], sectionController: controller, now: start)
        #expect(controller.temporaryReveals.isEmpty)
    }

    @Test("A pending request saves the title read next, and decides nothing that time")
    func pendingRequestSavesTitle() {
        let controller = setUp()
        MenuBarItemNormalTitles.requestCurrent(for: chat)
        let watcher = MenuBarItemTitleRevealWatcher()

        watcher.process([chat: " Item-0 "], sectionController: controller, now: start)
        #expect(MenuBarItemNormalTitles.title(for: chat) == "Item-0")
        #expect(controller.temporaryReveals.isEmpty)

        watcher.process([chat: " 3"], sectionController: controller, now: start)
        #expect(controller.temporaryReveals == [chat])
    }

    @Test("An item hidden again while its title still differs is shown again, but not on every read")
    func reshowsAfterRetryDelay() {
        let controller = setUp()
        let watcher = MenuBarItemTitleRevealWatcher()
        watcher.process([chat: " 1"], sectionController: controller, now: start)

        controller.effectivelyConcealedIdentifiers = [chat]
        watcher.process([chat: " 1"], sectionController: controller, now: start + .seconds(3))
        #expect(controller.temporaryReveals.count == 1)
        watcher.process([chat: " 1"], sectionController: controller, now: start + MenuBarItemTitleRevealWatcher.revealRetry)
        #expect(controller.temporaryReveals.count == 2)
    }

    @Test("A visible, not opted-in or unread item is left alone")
    func onlyWatchedHiddenItems() {
        let controller = setUp(section: .visible)
        let watcher = MenuBarItemTitleRevealWatcher()
        watcher.process([chat: " 1", "com.example.other:Item": " 1"], sectionController: controller, now: start)
        #expect(controller.temporaryReveals.isEmpty)
    }

    @Test("Use the authored section when a parked app no longer has a live assignment")
    func missingSection() {
        let controller = setUp()
        controller.sectionAssignment = [:]
        controller.authoredSections[chat] = .visible
        let watcher = MenuBarItemTitleRevealWatcher()
        watcher.process([chat: " 1"], sectionController: controller)
        #expect(controller.temporaryReveals.isEmpty)
        controller.authoredSections[chat] = .hidden
        watcher.process([chat: " 1"], sectionController: controller)
        #expect(controller.temporaryReveals == [chat])
        watcher.process([chat: "Item-0"], sectionController: controller)
        #expect(controller.immediateConceals == [chat])
    }

    @Test("An item missing from a read keeps its state")
    func missingItemKeepsState() {
        let controller = setUp()
        let watcher = MenuBarItemTitleRevealWatcher()
        watcher.process([chat: " 1"], sectionController: controller, now: start)
        watcher.process([:], sectionController: controller, now: start + .seconds(3))
        #expect(controller.immediateConceals.isEmpty)
        #expect(watcher.shownUntilNormal == [chat])
    }

    @Test("Forgetting the normal title or turning Triggers off hides an item shown for it")
    func releasesWhenTurnedOff() {
        let controller = setUp()
        let watcher = MenuBarItemTitleRevealWatcher()
        watcher.process([chat: " 1"], sectionController: controller, now: start)

        MenuBarItemNormalTitles.forget(chat)
        watcher.process([chat: " 1"], sectionController: controller, now: start)
        #expect(controller.immediateConceals == [chat])

        MenuBarItemNormalTitles.setNormal("Item-0", for: chat)
        watcher.process([chat: " 1"], sectionController: controller, now: start + .seconds(30))
        watcher.process([chat: " 1"], sectionController: controller, triggersOn: false, now: start + .seconds(31))
        #expect(controller.immediateConceals == [chat, chat])
    }
}
