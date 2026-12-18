@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct WindowDestructionFocusTest {
    init() { setUpWorkspacesForTests() }

    @Test func testNativeFocusWhenAnotherAppIsFocused() {
        let workspace = Workspace.get(byName: "a")
        assertTrue(mustNativeFocusAfterWindowDestruction(
            focusedAppPid: 2,
            focusedWorkspace: workspace,
            deadWindowAppPid: 1,
            deadWindowWorkspace: workspace,
        ))
    }

    @Test func testNativeFocusWhenNoWindowIsFocused() {
        let workspace = Workspace.get(byName: "a")
        assertTrue(mustNativeFocusAfterWindowDestruction(
            focusedAppPid: nil,
            focusedWorkspace: workspace,
            deadWindowAppPid: 1,
            deadWindowWorkspace: workspace,
        ))
    }

    // https://github.com/nikitabobko/AeroSpace/issues/201
    @Test func testNoNativeFocusWhenSameAppIsFocusedOnDeadWindowWorkspace() {
        let workspace = Workspace.get(byName: "a")
        assertFalse(mustNativeFocusAfterWindowDestruction(
            focusedAppPid: 1,
            focusedWorkspace: workspace,
            deadWindowAppPid: 1,
            deadWindowWorkspace: workspace,
        ))
    }

    // macOS hands the focus to a window of the same app on another workspace, e.g. on another monitor.
    // AeroSpace switches back to the dead window's workspace, so macOS must follow.
    @Test func testNativeFocusWhenSameAppIsFocusedOnAnotherWorkspace() {
        assertTrue(mustNativeFocusAfterWindowDestruction(
            focusedAppPid: 1,
            focusedWorkspace: Workspace.get(byName: "b"),
            deadWindowAppPid: 1,
            deadWindowWorkspace: Workspace.get(byName: "a"),
        ))
    }

    @Test func testClobberedMonitorWorkspaceTrackerRecordsAndConsumesCrossMonitorReveal() {
        var tracker = ClobberedMonitorWorkspaceTracker()
        let t0 = ContinuousClock.now
        let mon1 = Point(x: 0, y: 0)
        let mon2 = Point(x: 1920, y: 0)
        let winA = OpaqueWindowId(1)

        tracker.record(
            fromWorkspaceName: "5",
            fromWindowId: winA,
            toWorkspaceName: "8",
            fromMonitorTopLeft: mon1,
            toMonitorTopLeft: mon2,
            prevVisibleWorkspaceName: "7",
            now: t0,
        )

        assertEquals(
            tracker.consumeIfMatching(
                fromWorkspaceName: "5",
                fromWindowId: winA,
                toWorkspaceName: "8",
                currentMonitorTopLeft: mon2,
                currentVisibleWorkspaceName: "8",
                now: t0 + .milliseconds(500),
            ),
            "7",
        )
        // Consumed once.
        assertNil(tracker.consumeIfMatching(
            fromWorkspaceName: "5",
            fromWindowId: winA,
            toWorkspaceName: "8",
            currentMonitorTopLeft: mon2,
            currentVisibleWorkspaceName: "8",
            now: t0 + .milliseconds(500),
        ))
    }

    @Test func testClobberedMonitorWorkspaceTrackerIgnoresSameMonitorAlreadyVisibleAndEmptySource() {
        var tracker = ClobberedMonitorWorkspaceTracker()
        let t0 = ContinuousClock.now
        let mon1 = Point(x: 0, y: 0)
        let mon2 = Point(x: 1920, y: 0)
        let winA = OpaqueWindowId(1)

        // Same monitor: should not record.
        tracker.record(
            fromWorkspaceName: "5",
            fromWindowId: winA,
            toWorkspaceName: "8",
            fromMonitorTopLeft: mon1,
            toMonitorTopLeft: mon1,
            prevVisibleWorkspaceName: "7",
            now: t0,
        )
        assertNil(tracker.consumeIfMatching(
            fromWorkspaceName: "5",
            fromWindowId: winA,
            toWorkspaceName: "8",
            currentMonitorTopLeft: mon1,
            currentVisibleWorkspaceName: "8",
            now: t0,
        ))

        // Target workspace was already visible on monitor 2: should not record.
        tracker.record(
            fromWorkspaceName: "5",
            fromWindowId: winA,
            toWorkspaceName: "8",
            fromMonitorTopLeft: mon1,
            toMonitorTopLeft: mon2,
            prevVisibleWorkspaceName: "8",
            now: t0,
        )
        assertNil(tracker.consumeIfMatching(
            fromWorkspaceName: "5",
            fromWindowId: winA,
            toWorkspaceName: "8",
            currentMonitorTopLeft: mon2,
            currentVisibleWorkspaceName: "8",
            now: t0,
        ))

        // Empty workspace (fromWindowId == nil): should not record.
        tracker.record(
            fromWorkspaceName: "5",
            fromWindowId: nil,
            toWorkspaceName: "8",
            fromMonitorTopLeft: mon1,
            toMonitorTopLeft: mon2,
            prevVisibleWorkspaceName: "7",
            now: t0,
        )
        assertNil(tracker.consumeIfMatching(
            fromWorkspaceName: "5",
            fromWindowId: winA,
            toWorkspaceName: "8",
            currentMonitorTopLeft: mon2,
            currentVisibleWorkspaceName: "8",
            now: t0,
        ))
    }

    @Test func testClobberedMonitorWorkspaceTrackerExpiresAndChecksMatchesAndClear() {
        var tracker = ClobberedMonitorWorkspaceTracker()
        let t0 = ContinuousClock.now
        let mon1 = Point(x: 0, y: 0)
        let mon2 = Point(x: 1920, y: 0)
        let winA = OpaqueWindowId(1)
        let winOther = OpaqueWindowId(2)

        // Expired entry (>= 1s)
        tracker.record(
            fromWorkspaceName: "5",
            fromWindowId: winA,
            toWorkspaceName: "8",
            fromMonitorTopLeft: mon1,
            toMonitorTopLeft: mon2,
            prevVisibleWorkspaceName: "7",
            now: t0,
        )
        assertNil(tracker.consumeIfMatching(
            fromWorkspaceName: "5",
            fromWindowId: winA,
            toWorkspaceName: "8",
            currentMonitorTopLeft: mon2,
            currentVisibleWorkspaceName: "8",
            now: t0 + ClobberedMonitorWorkspaceTracker.defaultExpiration,
        ))

        // Mismatched workspace
        tracker.record(
            fromWorkspaceName: "5",
            fromWindowId: winA,
            toWorkspaceName: "8",
            fromMonitorTopLeft: mon1,
            toMonitorTopLeft: mon2,
            prevVisibleWorkspaceName: "7",
            now: t0,
        )
        assertNil(tracker.consumeIfMatching(
            fromWorkspaceName: "6",
            fromWindowId: winA,
            toWorkspaceName: "8",
            currentMonitorTopLeft: mon2,
            currentVisibleWorkspaceName: "8",
            now: t0 + .milliseconds(100),
        ))

        // Mismatched source window (unrelated background window closing on ws 5 after deliberate jump)
        tracker.record(
            fromWorkspaceName: "5",
            fromWindowId: winA,
            toWorkspaceName: "8",
            fromMonitorTopLeft: mon1,
            toMonitorTopLeft: mon2,
            prevVisibleWorkspaceName: "7",
            now: t0,
        )
        assertNil(tracker.consumeIfMatching(
            fromWorkspaceName: "5",
            fromWindowId: winOther,
            toWorkspaceName: "8",
            currentMonitorTopLeft: mon2,
            currentVisibleWorkspaceName: "8",
            now: t0 + .milliseconds(100),
        ))

        // Mismatched visible workspace on target monitor
        tracker.record(
            fromWorkspaceName: "5",
            fromWindowId: winA,
            toWorkspaceName: "8",
            fromMonitorTopLeft: mon1,
            toMonitorTopLeft: mon2,
            prevVisibleWorkspaceName: "7",
            now: t0,
        )
        assertNil(tracker.consumeIfMatching(
            fromWorkspaceName: "5",
            fromWindowId: winA,
            toWorkspaceName: "8",
            currentMonitorTopLeft: mon2,
            currentVisibleWorkspaceName: "9",
            now: t0 + .milliseconds(100),
        ))

        // Cleared explicitly
        tracker.record(
            fromWorkspaceName: "5",
            fromWindowId: winA,
            toWorkspaceName: "8",
            fromMonitorTopLeft: mon1,
            toMonitorTopLeft: mon2,
            prevVisibleWorkspaceName: "7",
            now: t0,
        )
        tracker.clear()
        assertNil(tracker.consumeIfMatching(
            fromWorkspaceName: "5",
            fromWindowId: winA,
            toWorkspaceName: "8",
            currentMonitorTopLeft: mon2,
            currentVisibleWorkspaceName: "8",
            now: t0 + .milliseconds(100),
        ))
    }

    @Test func testRestoreClobberedMonitorWorkspaceRestoresPreviousVisibleWorkspace() {
        let ws5 = Workspace.get(byName: "5")
        let ws7 = Workspace.get(byName: "7")
        let ws8 = Workspace.get(byName: "8")
        let winA = OpaqueWindowId(1)
        let winOther = OpaqueWindowId(2)
        assertTrue(ws8.focusWorkspace())
        Workspace.garbageCollectUnusedWorkspaces() // ws7 is empty and may be GC'd before restoration
        assertEquals(mainMonitorInfo.visibleWorkspace.name, "8")

        ClobberedMonitorWorkspaceTracker.shared.record(
            fromWorkspaceName: ws5.name,
            fromWindowId: winA,
            toWorkspaceName: ws8.name,
            fromMonitorTopLeft: Point(x: -1920, y: 0),
            toMonitorTopLeft: mainMonitorInfo.rect.topLeftCorner,
            prevVisibleWorkspaceName: ws7.name,
        )
        assertFalse(restoreClobberedMonitorWorkspaceIfNeeded(fromWorkspace: ws5, fromWindowId: winOther, toWorkspace: ws8))
        assertEquals(mainMonitorInfo.visibleWorkspace.name, "8")

        ClobberedMonitorWorkspaceTracker.shared.record(
            fromWorkspaceName: ws5.name,
            fromWindowId: winA,
            toWorkspaceName: ws8.name,
            fromMonitorTopLeft: Point(x: -1920, y: 0),
            toMonitorTopLeft: mainMonitorInfo.rect.topLeftCorner,
            prevVisibleWorkspaceName: ws7.name,
        )

        assertTrue(restoreClobberedMonitorWorkspaceIfNeeded(fromWorkspace: ws5, fromWindowId: winA, toWorkspace: ws8))
        assertEquals(mainMonitorInfo.visibleWorkspace.name, "7")
    }

    @Test func testSetFocusWorkspaceChangeClearsClobberedMonitorWorkspaceTracker() {
        let ws5 = Workspace.get(byName: "5")
        let ws7 = Workspace.get(byName: "7")
        let ws8 = Workspace.get(byName: "8")
        let ws9 = Workspace.get(byName: "9")
        let winA = OpaqueWindowId(1)
        assertTrue(ws8.focusWorkspace())

        ClobberedMonitorWorkspaceTracker.shared.record(
            fromWorkspaceName: ws5.name,
            fromWindowId: winA,
            toWorkspaceName: ws8.name,
            fromMonitorTopLeft: Point(x: -1920, y: 0),
            toMonitorTopLeft: mainMonitorInfo.rect.topLeftCorner,
            prevVisibleWorkspaceName: ws7.name,
        )

        assertTrue(ws9.focusWorkspace())
        assertFalse(restoreClobberedMonitorWorkspaceIfNeeded(fromWorkspace: ws5, fromWindowId: winA, toWorkspace: ws8))
        assertEquals(mainMonitorInfo.visibleWorkspace.name, "9")
    }

    @Test func testResolveObservedFocusUsesObservedNonPopupWorkspaceAndAppPid() {
        let wsA = Workspace.get(byName: "a")
        let wsB = Workspace.get(byName: "b")
        let fallbackOnWsA = TestWindow.new(id: 1, parent: wsA.rootTilingContainer)
        let siblingOnWsB = TestWindow.new(id: 2, parent: wsB.rootTilingContainer)
        assertTrue(fallbackOnWsA.focusWindow())

        let resolved = resolveObservedFocusBeforeWindowDestruction(
            globalFocus: globalFocus,
            observedNativeFocused: siblingOnWsB,
        )
        assertEquals(resolved.appPid, siblingOnWsB.app.pid)
        assertEquals(resolved.workspace, wsB)
        assertTrue(mustNativeFocusAfterWindowDestruction(
            focusedAppPid: resolved.appPid,
            focusedWorkspace: resolved.workspace,
            deadWindowAppPid: fallbackOnWsA.app.pid,
            deadWindowWorkspace: wsA,
        ))
    }

    @Test func testResolveObservedFocusIgnoresPopupAndNilObservedWindow() {
        let wsA = Workspace.get(byName: "a")
        let fallbackOnWsA = TestWindow.new(id: 1, parent: wsA.rootTilingContainer)
        let popup = TestWindow.new(id: 2, parent: macosPopupWindowsContainer)
        assertTrue(fallbackOnWsA.focusWindow())

        let resolvedFromPopup = resolveObservedFocusBeforeWindowDestruction(
            globalFocus: globalFocus,
            observedNativeFocused: popup,
        )
        assertEquals(resolvedFromPopup.appPid, fallbackOnWsA.app.pid)
        assertEquals(resolvedFromPopup.workspace, wsA)
        assertFalse(mustNativeFocusAfterWindowDestruction(
            focusedAppPid: resolvedFromPopup.appPid,
            focusedWorkspace: resolvedFromPopup.workspace,
            deadWindowAppPid: fallbackOnWsA.app.pid,
            deadWindowWorkspace: wsA,
        ))

        let resolvedFromNil = resolveObservedFocusBeforeWindowDestruction(
            globalFocus: globalFocus,
            observedNativeFocused: nil,
        )
        assertEquals(resolvedFromNil.appPid, fallbackOnWsA.app.pid)
        assertEquals(resolvedFromNil.workspace, wsA)
    }

    @Test func testRestoreFocusAfterWindowDestructionRestoresSameWorkspaceMruAndNativeFocusesSamePid() {
        let wsA = Workspace.get(byName: "a")
        let wsB = Workspace.get(byName: "b")
        let fallback = TestWindow.new(id: 1, parent: wsA.rootTilingContainer)
        let dead = TestWindow.new(id: 2, parent: wsA.rootTilingContainer)
        let siblingOnWsB = TestWindow.new(id: 3, parent: wsB.rootTilingContainer)
        assertTrue(fallback.focusWindow())
        assertTrue(dead.focusWindow())
        TestApp.shared.focusedWindow = nil

        let parent = dead.unbindFromParent().parent
        restoreFocusAfterWindowDestruction(
            parent: parent,
            deadWindowId: dead.windowId,
            deadWindowAppPid: dead.app.pid,
            observedNativeFocused: siblingOnWsB,
        )

        assertEquals(globalFocus.windowOrNil?.windowId, fallback.windowId)
        assertEquals(globalFocus.workspace.name, "a")
        assertEquals(TestApp.shared.focusedWindow?.windowId, fallback.windowId)
    }

    @Test func testRestoreFocusAfterWindowDestructionPrevFocusedWorkspaceRestoresClobberedBeforeSetFocus() async {
        let ws5 = Workspace.get(byName: "5")
        let ws7 = Workspace.get(byName: "7")
        let ws8 = Workspace.get(byName: "8")
        let fallback = TestWindow.new(id: 1, parent: ws5.rootTilingContainer)
        let dead = TestWindow.new(id: 2, parent: ws5.rootTilingContainer)
        let siblingOnWs8 = TestWindow.new(id: 3, parent: ws8.rootTilingContainer)

        assertTrue(fallback.focusWindow())
        assertTrue(dead.focusWindow())
        await checkOnFocusChangedCallbacks_nonCancellable()

        // Simulate monitor showing ws7 before siblingOnWs8 steals focus onto ws8.
        assertTrue(mainMonitorInfo.setVisibleWorkspace(ws7))
        assertTrue(siblingOnWs8.focusWindow())
        ClobberedMonitorWorkspaceTracker.shared.record(
            fromWorkspaceName: ws5.name,
            fromWindowId: dead.windowId,
            toWorkspaceName: ws8.name,
            fromMonitorTopLeft: Point(x: -1920, y: 0),
            toMonitorTopLeft: mainMonitorInfo.rect.topLeftCorner,
            prevVisibleWorkspaceName: ws7.name,
        )
        await checkOnFocusChangedCallbacks_nonCancellable()
        TestApp.shared.focusedWindow = nil

        let parent = dead.unbindFromParent().parent
        restoreFocusAfterWindowDestruction(
            parent: parent,
            deadWindowId: dead.windowId,
            deadWindowAppPid: dead.app.pid,
        )

        assertEquals(globalFocus.windowOrNil?.windowId, fallback.windowId)
        assertEquals(globalFocus.workspace.name, "5")
        assertEquals(TestApp.shared.focusedWindow?.windowId, fallback.windowId)
        // Because restoreClobberedMonitorWorkspaceIfNeeded ran before setFocus(to: deadWindowFocus),
        // the monitor's previous visible workspace before switching to ws5 is ws7, not ws8.
        assertEquals(mainMonitorInfo.toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate().prevVisibleWorkspaceName, ws7.name)
    }

    @Test func testRestoreFocusAfterWindowDestructionIgnoresPopupAndMinimizedAndHandlesEmptyWorkspace() async {
        let wsA = Workspace.get(byName: "a")
        let wsB = Workspace.get(byName: "b")
        let windowB = TestWindow.new(id: 1, parent: wsB.rootTilingContainer)
        let popup = TestWindow.new(id: 2, parent: macosPopupWindowsContainer)
        let minimized = TestWindow.new(id: 3, parent: macosMinimizedWindowsContainer)

        assertTrue(wsA.focusWorkspace())
        await checkOnFocusChangedCallbacks_nonCancellable()
        assertTrue(windowB.focusWindow())
        await checkOnFocusChangedCallbacks_nonCancellable()
        TestApp.shared.focusedWindow = nil

        let popupParent = popup.unbindFromParent().parent
        restoreFocusAfterWindowDestruction(
            parent: popupParent,
            deadWindowId: popup.windowId,
            deadWindowAppPid: popup.app.pid,
        )
        assertEquals(globalFocus.windowOrNil?.windowId, windowB.windowId)
        assertEquals(TestApp.shared.focusedWindow?.windowId, nil)

        let minimizedParent = minimized.unbindFromParent().parent
        restoreFocusAfterWindowDestruction(
            parent: minimizedParent,
            deadWindowId: minimized.windowId,
            deadWindowAppPid: minimized.app.pid,
        )
        assertEquals(globalFocus.windowOrNil?.windowId, windowB.windowId)
        assertEquals(TestApp.shared.focusedWindow?.windowId, nil)

        let lastWindowOnA = TestWindow.new(id: 4, parent: wsA.rootTilingContainer)
        assertTrue(lastWindowOnA.focusWindow())
        let parentA = lastWindowOnA.unbindFromParent().parent
        restoreFocusAfterWindowDestruction(
            parent: parentA,
            deadWindowId: lastWindowOnA.windowId,
            deadWindowAppPid: lastWindowOnA.app.pid,
            observedNativeFocused: windowB,
        )
        assertEquals(globalFocus.windowOrNil?.windowId, nil)
        assertEquals(globalFocus.workspace.name, "a")
        assertEquals(TestApp.shared.focusedWindow?.windowId, nil)
    }
}
