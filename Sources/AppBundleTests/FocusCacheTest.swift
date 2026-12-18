@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FocusCacheTest {
    @Test func testUpdateFocusCacheResetsLastKnownWindowWhenNilOutsideInitialFocus() {
        setUpWorkspacesForTests()
        let workspaceA = Workspace.get(byName: "a")
        let workspaceB = Workspace.get(byName: "b")
        let windowA = TestWindow.new(id: 1, parent: workspaceA.rootTilingContainer)

        updateFocusCache(windowA)
        assertEquals(globalFocus.windowOrNil?.windowId, windowA.windowId)

        // Switch to empty workspace B, then click desktop / switch to windowless app (nil)
        _ = workspaceB.focusWorkspace()
        assertEquals(globalFocus.workspace.name, "b")
        updateFocusCache(nil, isInitialFocusInFlight: false)

        // Returning to windowA must re-adopt it and switch back to workspace A
        updateFocusCache(windowA)
        assertEquals(globalFocus.windowOrNil?.windowId, windowA.windowId)
        assertEquals(globalFocus.workspace.name, "a")
    }

    @Test func testUpdateFocusCachePreservesLastKnownWindowWhenNilDuringInitialFocus() {
        setUpWorkspacesForTests()
        let workspaceA = Workspace.get(byName: "a")
        let workspaceB = Workspace.get(byName: "b")
        let windowA = TestWindow.new(id: 1, parent: workspaceA.rootTilingContainer)
        let windowB = TestWindow.new(id: 2, parent: workspaceB.rootTilingContainer)

        updateFocusCache(windowA)
        assertEquals(globalFocus.windowOrNil?.windowId, windowA.windowId)

        // A transient nil while initial nativeFocus() is in flight must not clear lastKnownNativeFocusedWindowId
        updateFocusCache(nil, isInitialFocusInFlight: true)

        _ = windowB.focusWindow()
        assertEquals(globalFocus.windowOrNil?.windowId, windowB.windowId)

        updateFocusCache(windowA)
        assertEquals(globalFocus.windowOrNil?.windowId, windowB.windowId)
    }

    @Test func testSyncFocusFromMacOsGcsDeadSamePidWindowBeforeAdoptingCrossWorkspaceFocus() async throws {
        setUpWorkspacesForTests()
        let workspaceA = Workspace.get(byName: "a")
        let workspaceB = Workspace.get(byName: "b")
        let kittyApp = TestPidApp(pid: 100)
        let textEditApp = TestPidApp(pid: 200)

        var nativeFocusedIds: [OpaqueWindowId] = []
        let windowD = TestPidWindow(id: 1, app: textEditApp, parent: workspaceA.rootTilingContainer) {
            nativeFocusedIds.append(1)
        }
        let windowA = TestPidWindow(id: 2, app: kittyApp, parent: workspaceA.rootTilingContainer) {
            nativeFocusedIds.append(2)
        }
        let windowB = TestPidWindow(id: 3, app: kittyApp, parent: workspaceB.rootTilingContainer) {
            nativeFocusedIds.append(3)
        }

        // Focus D then A so D is the MRU fallback on workspaceA.
        try await syncFocusFromMacOs(windowD)
        try await syncFocusFromMacOs(windowA)
        assertEquals(globalFocus.windowOrNil?.windowId, windowA.windowId)
        assertEquals(globalFocus.workspace.name, "a")

        var probedWindowIds: [OpaqueWindowId] = []
        var gcCalls: [(dead: OpaqueWindowId, observed: OpaqueWindowId)] = []
        try await syncFocusFromMacOs(
            windowB,
            isWindowDead: { window in
                probedWindowIds.append(window.windowId)
                return window.windowId == windowA.windowId
            },
            garbageCollectDeadWindow: { deadWindow, observedNativeFocused in
                gcCalls.append((deadWindow.windowId, observedNativeFocused.windowId))
                deadWindow.unbindFromParent()
                let restoredFocus = workspaceA.toLiveFocus()
                _ = setFocus(to: restoredFocus)
                let observedFocus = resolveObservedFocusBeforeWindowDestruction(
                    globalFocus: globalFocus,
                    observedNativeFocused: observedNativeFocused,
                )
                if mustNativeFocusAfterWindowDestruction(
                    focusedAppPid: observedFocus.appPid,
                    focusedWorkspace: observedFocus.workspace,
                    deadWindowAppPid: deadWindow.app.pid,
                    deadWindowWorkspace: workspaceA,
                ) {
                    restoredFocus.windowOrNil?.nativeFocus()
                }
            },
        )

        assertEquals(probedWindowIds, [windowA.windowId])
        assertEquals(gcCalls.count, 1)
        assertEquals(gcCalls.first?.dead, windowA.windowId)
        assertEquals(gcCalls.first?.observed, windowB.windowId)
        assertEquals(globalFocus.windowOrNil?.windowId, windowD.windowId)
        assertEquals(globalFocus.workspace.name, "a")
        assertEquals(nativeFocusedIds, [windowD.windowId])

        // Follow-up refresh before windowD.nativeFocus() lands still sees windowB, which must not jump to workspaceB.
        updateFocusCache(windowB)
        assertEquals(globalFocus.windowOrNil?.windowId, windowD.windowId)
        assertEquals(globalFocus.workspace.name, "a")

        // Once windowD.nativeFocus() lands, a later deliberate switch to windowB adopts workspaceB normally.
        updateFocusCache(windowD)
        updateFocusCache(windowB)
        assertEquals(globalFocus.windowOrNil?.windowId, windowB.windowId)
        assertEquals(globalFocus.workspace.name, "b")
    }

    @Test func testSyncFocusFromMacOsProbesDeadWindowEvenWhenLastKnownMatchesObservedSibling() async throws {
        setUpWorkspacesForTests()
        let workspaceA = Workspace.get(byName: "a")
        let workspaceB = Workspace.get(byName: "b")
        let kittyApp = TestPidApp(pid: 100)

        var nativeFocusedIds: [OpaqueWindowId] = []
        let windowA2 = TestPidWindow(id: 1, app: kittyApp, parent: workspaceA.rootTilingContainer) {
            nativeFocusedIds.append(1)
        }
        let windowA = TestPidWindow(id: 2, app: kittyApp, parent: workspaceA.rootTilingContainer) {
            nativeFocusedIds.append(2)
        }
        let windowB = TestPidWindow(id: 3, app: kittyApp, parent: workspaceB.rootTilingContainer) {
            nativeFocusedIds.append(3)
        }

        // lastKnownNativeFocusedWindowId starts on windowB, then AeroSpace switches focus to windowA
        // and windowA closes before lastKnownNativeFocusedWindowId updates to windowA.
        updateFocusCache(windowB)
        assertEquals(globalFocus.windowOrNil?.windowId, windowB.windowId)
        assertTrue(windowA2.focusWindow())
        assertTrue(windowA.focusWindow())

        var gcCalled = false
        try await syncFocusFromMacOs(
            windowB,
            isWindowDead: { $0.windowId == windowA.windowId },
            garbageCollectDeadWindow: { deadWindow, observedNativeFocused in
                gcCalled = true
                deadWindow.unbindFromParent()
                let restoredFocus = workspaceA.toLiveFocus()
                _ = setFocus(to: restoredFocus)
                let observedFocus = resolveObservedFocusBeforeWindowDestruction(
                    globalFocus: globalFocus,
                    observedNativeFocused: observedNativeFocused,
                )
                if mustNativeFocusAfterWindowDestruction(
                    focusedAppPid: observedFocus.appPid,
                    focusedWorkspace: observedFocus.workspace,
                    deadWindowAppPid: deadWindow.app.pid,
                    deadWindowWorkspace: workspaceA,
                ) {
                    restoredFocus.windowOrNil?.nativeFocus()
                }
            },
        )

        assertTrue(gcCalled)
        assertEquals(globalFocus.windowOrNil?.windowId, windowA2.windowId)
        assertEquals(globalFocus.workspace.name, "a")
        // Same-PID fallback on workspaceA still receives nativeFocus() because observedNativeFocused was on workspaceB.
        assertEquals(nativeFocusedIds, [windowA2.windowId])
    }

    @Test func testSyncFocusFromMacOsAdoptsAliveSamePidWindowOnAnotherWorkspace() async throws {
        setUpWorkspacesForTests()
        let workspaceA = Workspace.get(byName: "a")
        let workspaceB = Workspace.get(byName: "b")
        let kittyApp = TestPidApp(pid: 100)
        let windowA = TestPidWindow(id: 1, app: kittyApp, parent: workspaceA.rootTilingContainer)
        let windowB = TestPidWindow(id: 2, app: kittyApp, parent: workspaceB.rootTilingContainer)

        try await syncFocusFromMacOs(windowA)
        var probeCalled = false
        var gcCalled = false
        try await syncFocusFromMacOs(
            windowB,
            isWindowDead: { _ in
                probeCalled = true
                return false
            },
            garbageCollectDeadWindow: { _, _ in gcCalled = true },
        )

        assertTrue(probeCalled)
        assertFalse(gcCalled)
        assertEquals(globalFocus.windowOrNil?.windowId, windowB.windowId)
        assertEquals(globalFocus.workspace.name, "b")
    }

    @Test func testSyncFocusFromMacOsDoesNotProbeCrossPidNonTerminatedAppByDefault() async throws {
        setUpWorkspacesForTests()
        let workspaceA = Workspace.get(byName: "a")
        let workspaceB = Workspace.get(byName: "b")
        let appA = TestPidApp(pid: 100)
        let appB = TestPidApp(pid: 200)
        let windowA = TestPidWindow(id: 1, app: appA, parent: workspaceA.rootTilingContainer)
        let windowC = TestPidWindow(id: 2, app: appB, parent: workspaceB.rootTilingContainer)

        try await syncFocusFromMacOs(windowA)
        var probeCalled = false
        var gcCalled = false
        try await syncFocusFromMacOs(
            windowC,
            isWindowDead: { _ in
                probeCalled = true
                return true
            },
            garbageCollectDeadWindow: { _, _ in gcCalled = true },
        )

        assertFalse(probeCalled)
        assertFalse(gcCalled)
        assertEquals(globalFocus.windowOrNil?.windowId, windowC.windowId)
        assertEquals(globalFocus.workspace.name, "b")
    }

    @Test func testSyncFocusFromMacOsGcsWhenShouldProbeTriggersOnCrossPidJump() async throws {
        setUpWorkspacesForTests()
        let workspaceA = Workspace.get(byName: "a")
        let workspaceB = Workspace.get(byName: "b")
        let appA = TestPidApp(pid: 100)
        let appB = TestPidApp(pid: 200)
        let windowA = TestPidWindow(id: 1, app: appA, parent: workspaceA.rootTilingContainer)
        let windowC = TestPidWindow(id: 2, app: appB, parent: workspaceB.rootTilingContainer)

        try await syncFocusFromMacOs(windowA)
        var gcDeadId: OpaqueWindowId? = nil
        try await syncFocusFromMacOs(
            windowC,
            shouldProbeDeadFocusedWindow: { _, _ in true },
            isWindowDead: { $0.windowId == windowA.windowId },
            garbageCollectDeadWindow: { deadWindow, _ in
                gcDeadId = deadWindow.windowId
                deadWindow.unbindFromParent()
                _ = workspaceA.focusWorkspace()
            },
        )

        assertEquals(gcDeadId, windowA.windowId)
        assertEquals(globalFocus.windowOrNil?.windowId, nil)
        assertEquals(globalFocus.workspace.name, "a")
    }

    @Test func testSyncFocusFromMacOsDoesNotProbeSameWorkspaceLockScreenPopupOrFocusShiftDuringAwait() async throws {
        setUpWorkspacesForTests()
        let workspaceA = Workspace.get(byName: "a")
        let workspaceB = Workspace.get(byName: "b")
        let app = TestPidApp(pid: 100)
        let windowA1 = TestPidWindow(id: 1, app: app, parent: workspaceA.rootTilingContainer)
        let windowA2 = TestPidWindow(id: 2, app: app, parent: workspaceA.rootTilingContainer)
        let windowB = TestPidWindow(id: 3, app: app, parent: workspaceB.rootTilingContainer)
        let popup = TestPidWindow(id: 4, app: app, parent: macosPopupWindowsContainer)

        try await syncFocusFromMacOs(windowA1)

        // Same workspace: must not probe
        var probeCalled = false
        try await syncFocusFromMacOs(
            windowA2,
            isWindowDead: { _ in
                probeCalled = true
                return true
            },
        )
        assertFalse(probeCalled)
        assertEquals(globalFocus.windowOrNil?.windowId, windowA2.windowId)

        // Popup: must not probe or adopt
        try await syncFocusFromMacOs(
            popup,
            isWindowDead: { _ in
                probeCalled = true
                return true
            },
        )
        assertFalse(probeCalled)
        assertEquals(globalFocus.windowOrNil?.windowId, windowA2.windowId)

        // Lock screen frontmost: must not probe or GC
        try await syncFocusFromMacOs(
            windowB,
            isLockScreenFrontmost: { true },
            isWindowDead: { _ in
                probeCalled = true
                return true
            },
        )
        assertFalse(probeCalled)
        assertEquals(globalFocus.windowOrNil?.windowId, windowB.windowId)

        // Focus shifted away during async probe: must not GC stale currentFocused
        let windowD = TestPidWindow(id: 5, app: TestPidApp(pid: 200), parent: workspaceA.rootTilingContainer)
        try await syncFocusFromMacOs(windowA1)
        var shiftProbeCalled = false
        var gcCalled = false
        try await syncFocusFromMacOs(
            windowB,
            isWindowDead: { _ in
                shiftProbeCalled = true
                _ = windowD.focusWindow()
                return true
            },
            garbageCollectDeadWindow: { _, _ in gcCalled = true },
        )
        assertTrue(shiftProbeCalled)
        assertFalse(gcCalled)
        assertEquals(globalFocus.windowOrNil?.windowId, windowB.windowId)
        assertEquals(globalFocus.workspace.name, "b")
    }
}

private final class TestPidApp: AbstractApp {
    let pid: Int32
    let rawAppBundleId: String? = "bobko.AeroSpace.test-pid-app"
    let name: String? = "TestPidApp"
    let execPath: String? = nil
    let bundlePath: String? = nil

    init(pid: Int32) {
        self.pid = pid
    }

    @MainActor func getFocusedWindow(_ cm: CancellationMode) -> Window? { nil }
}

private final class TestPidWindow: Window {
    private let onNativeFocus: @MainActor () -> ()

    @MainActor
    init(
        id: OpaqueWindowId,
        app: TestPidApp,
        parent: NonLeafTreeNodeObject,
        onNativeFocus: @escaping @MainActor () -> () = {},
    ) {
        self.onNativeFocus = onNativeFocus
        super.init(id: id, app, lastFloatingSize: nil, parent: parent, adaptiveWeight: 1, index: INDEX_BIND_LAST)
    }

    @MainActor
    override func nativeFocus() {
        onNativeFocus()
    }
}
