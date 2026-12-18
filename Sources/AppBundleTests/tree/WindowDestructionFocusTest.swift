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
        let t0 = Date(timeIntervalSince1970: 1000)
        let mon1 = Point(x: 0, y: 0)
        let mon2 = Point(x: 1920, y: 0)

        tracker.record(
            fromWorkspaceName: "5",
            toWorkspaceName: "8",
            fromMonitorTopLeft: mon1,
            toMonitorTopLeft: mon2,
            prevVisibleWorkspaceName: "7",
            now: t0,
        )

        assertEquals(
            tracker.consumeIfMatching(
                fromWorkspaceName: "5",
                toWorkspaceName: "8",
                currentMonitorTopLeft: mon2,
                currentVisibleWorkspaceName: "8",
                now: t0.addingTimeInterval(0.5),
            ),
            "7",
        )
        // Consumed once.
        assertNil(tracker.consumeIfMatching(
            fromWorkspaceName: "5",
            toWorkspaceName: "8",
            currentMonitorTopLeft: mon2,
            currentVisibleWorkspaceName: "8",
            now: t0.addingTimeInterval(0.5),
        ))
    }

    @Test func testClobberedMonitorWorkspaceTrackerIgnoresSameMonitorAndAlreadyVisible() {
        var tracker = ClobberedMonitorWorkspaceTracker()
        let t0 = Date(timeIntervalSince1970: 1000)
        let mon1 = Point(x: 0, y: 0)
        let mon2 = Point(x: 1920, y: 0)

        // Same monitor: should not record.
        tracker.record(
            fromWorkspaceName: "5",
            toWorkspaceName: "8",
            fromMonitorTopLeft: mon1,
            toMonitorTopLeft: mon1,
            prevVisibleWorkspaceName: "7",
            now: t0,
        )
        assertNil(tracker.consumeIfMatching(
            fromWorkspaceName: "5",
            toWorkspaceName: "8",
            currentMonitorTopLeft: mon1,
            currentVisibleWorkspaceName: "8",
            now: t0,
        ))

        // Target workspace was already visible on monitor 2: should not record.
        tracker.record(
            fromWorkspaceName: "5",
            toWorkspaceName: "8",
            fromMonitorTopLeft: mon1,
            toMonitorTopLeft: mon2,
            prevVisibleWorkspaceName: "8",
            now: t0,
        )
        assertNil(tracker.consumeIfMatching(
            fromWorkspaceName: "5",
            toWorkspaceName: "8",
            currentMonitorTopLeft: mon2,
            currentVisibleWorkspaceName: "8",
            now: t0,
        ))
    }

    @Test func testClobberedMonitorWorkspaceTrackerExpiresAndChecksMatchesAndClear() {
        var tracker = ClobberedMonitorWorkspaceTracker()
        let t0 = Date(timeIntervalSince1970: 1000)
        let mon1 = Point(x: 0, y: 0)
        let mon2 = Point(x: 1920, y: 0)

        // Expired entry (>= 1s)
        tracker.record(
            fromWorkspaceName: "5",
            toWorkspaceName: "8",
            fromMonitorTopLeft: mon1,
            toMonitorTopLeft: mon2,
            prevVisibleWorkspaceName: "7",
            now: t0,
        )
        assertNil(tracker.consumeIfMatching(
            fromWorkspaceName: "5",
            toWorkspaceName: "8",
            currentMonitorTopLeft: mon2,
            currentVisibleWorkspaceName: "8",
            now: t0.addingTimeInterval(1.0),
        ))

        // Mismatched workspace
        tracker.record(
            fromWorkspaceName: "5",
            toWorkspaceName: "8",
            fromMonitorTopLeft: mon1,
            toMonitorTopLeft: mon2,
            prevVisibleWorkspaceName: "7",
            now: t0,
        )
        assertNil(tracker.consumeIfMatching(
            fromWorkspaceName: "6",
            toWorkspaceName: "8",
            currentMonitorTopLeft: mon2,
            currentVisibleWorkspaceName: "8",
            now: t0.addingTimeInterval(0.1),
        ))

        // Mismatched visible workspace on target monitor
        tracker.record(
            fromWorkspaceName: "5",
            toWorkspaceName: "8",
            fromMonitorTopLeft: mon1,
            toMonitorTopLeft: mon2,
            prevVisibleWorkspaceName: "7",
            now: t0,
        )
        assertNil(tracker.consumeIfMatching(
            fromWorkspaceName: "5",
            toWorkspaceName: "8",
            currentMonitorTopLeft: mon2,
            currentVisibleWorkspaceName: "9",
            now: t0.addingTimeInterval(0.1),
        ))

        // Cleared explicitly
        tracker.record(
            fromWorkspaceName: "5",
            toWorkspaceName: "8",
            fromMonitorTopLeft: mon1,
            toMonitorTopLeft: mon2,
            prevVisibleWorkspaceName: "7",
            now: t0,
        )
        tracker.clear()
        assertNil(tracker.consumeIfMatching(
            fromWorkspaceName: "5",
            toWorkspaceName: "8",
            currentMonitorTopLeft: mon2,
            currentVisibleWorkspaceName: "8",
            now: t0.addingTimeInterval(0.1),
        ))
    }

    @Test func testRestoreClobberedMonitorWorkspaceRestoresPreviousVisibleWorkspace() {
        let ws5 = Workspace.get(byName: "5")
        let ws7 = Workspace.get(byName: "7")
        let ws8 = Workspace.get(byName: "8")
        assertTrue(ws8.focusWorkspace())
        Workspace.garbageCollectUnusedWorkspaces() // ws7 is empty and may be GC'd before restoration
        assertEquals(mainMonitorInfo.visibleWorkspace.name, "8")

        ClobberedMonitorWorkspaceTracker.shared.record(
            fromWorkspaceName: ws5.name,
            toWorkspaceName: ws8.name,
            fromMonitorTopLeft: Point(x: -1920, y: 0),
            toMonitorTopLeft: mainMonitorInfo.rect.topLeftCorner,
            prevVisibleWorkspaceName: ws7.name,
        )

        assertTrue(restoreClobberedMonitorWorkspaceIfNeeded(fromWorkspace: ws5, toWorkspace: ws8))
        assertEquals(mainMonitorInfo.visibleWorkspace.name, "7")
    }

    @Test func testSetFocusWorkspaceChangeClearsClobberedMonitorWorkspaceTracker() {
        let ws5 = Workspace.get(byName: "5")
        let ws7 = Workspace.get(byName: "7")
        let ws8 = Workspace.get(byName: "8")
        let ws9 = Workspace.get(byName: "9")
        assertTrue(ws8.focusWorkspace())

        ClobberedMonitorWorkspaceTracker.shared.record(
            fromWorkspaceName: ws5.name,
            toWorkspaceName: ws8.name,
            fromMonitorTopLeft: Point(x: -1920, y: 0),
            toMonitorTopLeft: mainMonitorInfo.rect.topLeftCorner,
            prevVisibleWorkspaceName: ws7.name,
        )

        assertTrue(ws9.focusWorkspace())
        assertFalse(restoreClobberedMonitorWorkspaceIfNeeded(fromWorkspace: ws5, toWorkspace: ws8))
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
}
