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
                restoreFocusAfterWindowDestruction(
                    parent: deadWindow.unbindFromParent().parent,
                    deadWindowId: deadWindow.windowId,
                    deadWindowAppPid: deadWindow.app.pid,
                    observedNativeFocused: observedNativeFocused,
                )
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
                restoreFocusAfterWindowDestruction(
                    parent: deadWindow.unbindFromParent().parent,
                    deadWindowId: deadWindow.windowId,
                    deadWindowAppPid: deadWindow.app.pid,
                    observedNativeFocused: observedNativeFocused,
                )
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

    @Test func testSyncFocusFromMacOsEmptyWorkspaceFallbackKeepsFocusOnDeadWindowWorkspace() async throws {
        setUpWorkspacesForTests()
        let workspaceA = Workspace.get(byName: "a")
        let workspaceB = Workspace.get(byName: "b")
        let kittyApp = TestPidApp(pid: 100)
        var nativeFocusedIds: [OpaqueWindowId] = []
        let windowA = TestPidWindow(id: 1, app: kittyApp, parent: workspaceA.rootTilingContainer) {
            nativeFocusedIds.append(1)
        }
        let windowB = TestPidWindow(id: 2, app: kittyApp, parent: workspaceB.rootTilingContainer) {
            nativeFocusedIds.append(2)
        }

        try await syncFocusFromMacOs(windowA)
        try await syncFocusFromMacOs(
            windowB,
            isWindowDead: { $0.windowId == windowA.windowId },
            garbageCollectDeadWindow: { deadWindow, observedNativeFocused in
                restoreFocusAfterWindowDestruction(
                    parent: deadWindow.unbindFromParent().parent,
                    deadWindowId: deadWindow.windowId,
                    deadWindowAppPid: deadWindow.app.pid,
                    observedNativeFocused: observedNativeFocused,
                )
            },
        )

        assertEquals(globalFocus.windowOrNil?.windowId, nil)
        assertEquals(globalFocus.workspace.name, "a")
        assertEquals(nativeFocusedIds, [])

        // Follow-up refresh still seeing windowB does not jump away from empty workspaceA.
        updateFocusCache(windowB)
        assertEquals(globalFocus.windowOrNil?.windowId, nil)
        assertEquals(globalFocus.workspace.name, "a")
    }

    @Test func testSyncFocusFromMacOsReadsIsInitialFocusInFlightAfterDeadWindowProbe() async throws {
        setUpWorkspacesForTests()
        let workspaceA = Workspace.get(byName: "a")
        let workspaceB = Workspace.get(byName: "b")
        let kittyApp = TestPidApp(pid: 100)
        let windowA = TestPidWindow(id: 1, app: kittyApp, parent: workspaceA.rootTilingContainer)
        let windowB = TestPidWindow(id: 2, app: kittyApp, parent: workspaceB.rootTilingContainer)

        try await syncFocusFromMacOs(windowA)
        var inFlight = true
        var events: [String] = []
        try await syncFocusFromMacOs(
            windowB,
            isInitialFocusInFlight: {
                events.append("isInitialFocusInFlight=\(inFlight)")
                return inFlight
            },
            isWindowDead: { _ in
                events.append("isWindowDead")
                inFlight = false
                return false
            },
        )

        assertEquals(events, ["isWindowDead", "isInitialFocusInFlight=false"])
        assertEquals(globalFocus.windowOrNil?.windowId, windowB.windowId)
        assertEquals(globalFocus.workspace.name, "b")
    }

    @Test func testSyncFocusFromMacOsCancellationDuringProbeNeitherGcsNorAdopts() async {
        setUpWorkspacesForTests()
        let workspaceA = Workspace.get(byName: "a")
        let workspaceB = Workspace.get(byName: "b")
        let kittyApp = TestPidApp(pid: 100)
        let windowA = TestPidWindow(id: 1, app: kittyApp, parent: workspaceA.rootTilingContainer)
        let windowB = TestPidWindow(id: 2, app: kittyApp, parent: workspaceB.rootTilingContainer)

        updateFocusCache(windowA)
        var gcCalled = false
        let (probeStarted, probeStartedCont) = AsyncStream.makeStream(of: Void.self)
        let (releaseProbe, releaseProbeCont) = AsyncStream.makeStream(of: Void.self)

        let task = Task.startUnstructured { @MainActor in
            try await syncFocusFromMacOs(
                windowB,
                isWindowDead: { _ in
                    probeStartedCont.yield()
                    probeStartedCont.finish()
                    for await _ in releaseProbe { break }
                    return true
                },
                garbageCollectDeadWindow: { _, _ in gcCalled = true },
            )
        }

        for await _ in probeStarted { break }
        task.cancel()
        releaseProbeCont.yield()
        releaseProbeCont.finish()

        do {
            try await task.value
            failExpectedActual("CancellationError", "no error thrown")
        } catch is CancellationError {
            // expected
        } catch {
            failExpectedActual("CancellationError", error)
        }

        assertFalse(gcCalled)
        assertEquals(globalFocus.windowOrNil?.windowId, windowA.windowId)
        assertEquals(globalFocus.workspace.name, "a")
    }

    @Test func testSyncFocusFromMacOsInteractionWithArmedNativeFocusReboundGuard() async throws {
        setUpWorkspacesForTests()
        let workspaceA = Workspace.get(byName: "a")
        let workspaceB = Workspace.get(byName: "b")
        let kittyApp = TestPidApp(pid: 100)
        let textEditApp = TestPidApp(pid: 200)
        var nativeFocusedIds: [OpaqueWindowId] = []
        let windowD = TestPidWindow(id: 1, app: textEditApp, parent: workspaceA.rootTilingContainer) {
            nativeFocusedIds.append(1)
        }
        let windowA = TestPidWindow(id: 2, app: kittyApp, parent: workspaceA.rootTilingContainer)
        let windowB = TestPidWindow(id: 3, app: kittyApp, parent: workspaceB.rootTilingContainer)

        // 1. Guard armed for windowA, and windowA is DEAD: syncFocusFromMacOs GCs windowA, clears guard, and restores windowD.
        try await syncFocusFromMacOs(windowD)
        try await syncFocusFromMacOs(windowA)
        NativeFocusReboundGuard.shared.arm(
            targetWindowId: windowA.windowId,
            pid: kittyApp.pid,
            knownWindowIds: [windowA.windowId, windowB.windowId],
        )
        try await syncFocusFromMacOs(
            windowB,
            isWindowDead: { $0.windowId == windowA.windowId },
            garbageCollectDeadWindow: { deadWindow, observedNativeFocused in
                NativeFocusReboundGuard.shared.clearIfTarget(deadWindow.windowId)
                restoreFocusAfterWindowDestruction(
                    parent: deadWindow.unbindFromParent().parent,
                    deadWindowId: deadWindow.windowId,
                    deadWindowAppPid: deadWindow.app.pid,
                    observedNativeFocused: observedNativeFocused,
                )
            },
        )
        assertFalse(NativeFocusReboundGuard.shared.isPending(targetWindowId: windowA.windowId, pid: kittyApp.pid))
        assertEquals(globalFocus.windowOrNil?.windowId, windowD.windowId)
        assertEquals(globalFocus.workspace.name, "a")
        assertEquals(nativeFocusedIds, [windowD.windowId])

        // 2. Guard armed for windowA2, and windowA2 is ALIVE (genuine rebound): falls through to updateFocusCache and suppresses windowB.
        setUpWorkspacesForTests()
        let workspaceA2 = Workspace.get(byName: "a")
        let workspaceB2 = Workspace.get(byName: "b")
        let windowA2 = TestPidWindow(id: 10, app: kittyApp, parent: workspaceA2.rootTilingContainer)
        let windowB2 = TestPidWindow(id: 11, app: kittyApp, parent: workspaceB2.rootTilingContainer)
        try await syncFocusFromMacOs(windowA2)
        NativeFocusReboundGuard.shared.arm(
            targetWindowId: windowA2.windowId,
            pid: kittyApp.pid,
            knownWindowIds: [windowA2.windowId, windowB2.windowId],
            maxReassertions: 0,
        )
        var gcCalled = false
        try await syncFocusFromMacOs(
            windowB2,
            isWindowDead: { _ in false },
            garbageCollectDeadWindow: { _, _ in gcCalled = true },
        )
        assertFalse(gcCalled)
        assertEquals(globalFocus.windowOrNil?.windowId, windowA2.windowId)
        assertEquals(globalFocus.workspace.name, "a")
    }

    @Test func testSyncFocusFromMacOsPreGcsSameWorkspaceCloseAndSuppressesDelayedCrossWorkspaceJump() async throws {
        setUpWorkspacesForTests()
        let workspaceA = Workspace.get(byName: "a")
        let workspaceB = Workspace.get(byName: "b")
        let kittyApp = TestPidApp(pid: 100)

        var nativeFocusedIds: [OpaqueWindowId] = []
        var armGuardCount = 0
        let windowB = TestPidWindow(id: 3, app: kittyApp, parent: workspaceB.rootTilingContainer) {
            nativeFocusedIds.append(3)
        }
        let targetWindowId = OpaqueWindowId(1)
        let siblingBId = windowB.windowId
        let windowA2 = TestPidWindow(
            id: targetWindowId,
            app: kittyApp,
            parent: workspaceA.rootTilingContainer,
            onNativeFocus: { nativeFocusedIds.append(1) },
            onArmPostDestructionGuard: {
                armGuardCount += 1
                NativeFocusReboundGuard.shared.arm(
                    targetWindowId: targetWindowId,
                    pid: kittyApp.pid,
                    knownWindowIds: [targetWindowId, siblingBId],
                    reboundWindow: NativeFocusReboundGuard.defaultPostDestructionReboundWindow,
                    initialGracePeriod: .zero,
                    crossWorkspaceOnly: true,
                )
            },
        )
        let windowA = TestPidWindow(id: 2, app: kittyApp, parent: workspaceA.rootTilingContainer) {
            nativeFocusedIds.append(2)
        }

        // 1. Alive same-workspace switch (A -> A2): probes because cross-workspace sibling B exists, sees A alive, adopts A2 without GC.
        try await syncFocusFromMacOs(windowA, isMultiMonitor: true)
        var probeCalled = false
        var gcCalled = false
        try await syncFocusFromMacOs(
            windowA2,
            isMultiMonitor: true,
            isWindowDead: { _ in
                probeCalled = true
                return false
            },
            garbageCollectDeadWindow: { _, _ in gcCalled = true },
        )
        assertTrue(probeCalled)
        assertFalse(gcCalled)
        assertEquals(globalFocus.windowOrNil?.windowId, windowA2.windowId)
        assertEquals(globalFocus.workspace.name, "a")

        // 2. Native close of A triggers 2-phase kitty transition: macOS focuses A2 first, then jumps to B ~280ms later.
        try await syncFocusFromMacOs(windowA, isMultiMonitor: true)
        nativeFocusedIds.removeAll()
        armGuardCount = 0

        try await syncFocusFromMacOs(
            windowA2,
            isMultiMonitor: true,
            isWindowDead: { $0.windowId == windowA.windowId },
            garbageCollectDeadWindow: { deadWindow, observedNativeFocused in
                restoreFocusAfterWindowDestruction(
                    parent: deadWindow.unbindFromParent().parent,
                    deadWindowId: deadWindow.windowId,
                    deadWindowAppPid: deadWindow.app.pid,
                    observedNativeFocused: observedNativeFocused,
                    isMultiMonitor: true,
                )
            },
        )
        assertEquals(globalFocus.windowOrNil?.windowId, windowA2.windowId)
        assertEquals(globalFocus.workspace.name, "a")
        assertEquals(nativeFocusedIds, [])
        assertEquals(armGuardCount, 1)
        assertTrue(NativeFocusReboundGuard.shared.isPending(targetWindowId: windowA2.windowId, pid: kittyApp.pid))

        // Delayed cross-workspace rebound to B is suppressed by the armed passive cross-workspace guard.
        try await syncFocusFromMacOs(
            windowB,
            isMultiMonitor: true,
            isWindowDead: { _ in false },
        )
        assertEquals(globalFocus.windowOrNil?.windowId, windowA2.windowId)
        assertEquals(globalFocus.workspace.name, "a")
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
    private let onArmPostDestructionGuard: @MainActor () -> ()

    @MainActor
    init(
        id: OpaqueWindowId,
        app: TestPidApp,
        parent: NonLeafTreeNodeObject,
        onNativeFocus: @escaping @MainActor () -> () = {},
        onArmPostDestructionGuard: @escaping @MainActor () -> () = {},
    ) {
        self.onNativeFocus = onNativeFocus
        self.onArmPostDestructionGuard = onArmPostDestructionGuard
        super.init(id: id, app, lastFloatingSize: nil, parent: parent, adaptiveWeight: 1, index: INDEX_BIND_LAST)
    }

    @MainActor
    override func nativeFocus() {
        onNativeFocus()
    }

    @MainActor
    override func armPostDestructionReboundGuard() {
        onArmPostDestructionGuard()
    }
}
