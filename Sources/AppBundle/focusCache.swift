import AppKit
import Common

@MainActor private var lastKnownNativeFocusedWindowId: OpaqueWindowId? = nil

@MainActor func resetFocusCacheForTests() {
    check(isUnitTest)
    lastKnownNativeFocusedWindowId = nil
}

func applyFocusCacheObservation(
    decision: NativeFocusObservationDecision,
    adopt: () -> (),
    reassert: (OpaqueWindowId) -> (),
) {
    switch decision {
        case .adoptNormally:
            adopt()
        case .suppressAndReassert(let targetWindowId):
            reassert(targetWindowId)
        case .suppressOnly:
            break
    }
}

/// The data should flow (from nativeFocused to focused) and
///                      (from nativeFocused to lastKnownNativeFocusedWindowId)
/// Alternative names: takeFocusFromMacOs, syncFocusFromMacOs
@MainActor func updateFocusCache(
    _ nativeFocused: Window?,
    isInitialFocusInFlight: Bool = MacApp.isInitialFocusJobInFlight,
) {
    if nativeFocused?.parent is MacosPopupWindowsContainer {
        return
    }
    let decision = NativeFocusReboundGuard.shared.observeNativeFocus(
        nativeFocusedWindowId: nativeFocused?.windowId,
        nativeFocusedPid: nativeFocused?.app.pid,
        lastKnownNativeFocusedWindowId: lastKnownNativeFocusedWindowId,
        globalFocusedWindowId: globalFocus.windowOrNil?.windowId,
        isTargetWindowAliveAndVisible: NativeFocusReboundGuard.isTargetWindowAliveAndVisible,
        isMouseButtonDown: NativeFocusReboundGuard.isAnyMouseButtonDown,
        isInitialFocusInFlight: isInitialFocusInFlight,
    )
    applyFocusCacheObservation(
        decision: decision,
        adopt: {
            if let nativeFocused {
                if nativeFocused.windowId != lastKnownNativeFocusedWindowId {
                    let oldFocus = globalFocus
                    let targetWorkspace = nativeFocused.visualWorkspace
                    let targetMonitor = targetWorkspace?.workspaceMonitorInfo
                    let prevVisibleOnTargetMonitor = targetMonitor?.visibleWorkspace
                    _ = nativeFocused.focusWindow()
                    if let targetWorkspace,
                       let targetMonitor,
                       let prevVisibleOnTargetMonitor,
                       targetMonitor.visibleWorkspace == targetWorkspace
                    {
                        ClobberedMonitorWorkspaceTracker.shared.record(
                            fromWorkspaceName: oldFocus.workspace.name,
                            fromWindowId: oldFocus.windowOrNil?.windowId,
                            toWorkspaceName: targetWorkspace.name,
                            fromMonitorTopLeft: oldFocus.workspace.workspaceMonitorInfo.rect.topLeftCorner,
                            toMonitorTopLeft: targetMonitor.rect.topLeftCorner,
                            prevVisibleWorkspaceName: prevVisibleOnTargetMonitor.name,
                        )
                    }
                    lastKnownNativeFocusedWindowId = nativeFocused.windowId
                }
                (nativeFocused.app as? MacApp)?.lastFocusedNativeWindowOpaqueId = nativeFocused.windowId
            } else if !isInitialFocusInFlight {
                // Only clear lastKnownNativeFocusedWindowId on a real nil (e.g. desktop / windowless app),
                // not during a transient gap while initial nativeFocus() is in flight.
                lastKnownNativeFocusedWindowId = nil
            }
        },
        reassert: { targetWindowId in
            Window.get(byId: targetWindowId)?.macAppUnsafe.reassertWindowFocus(targetWindowId)
        },
    )
}

@MainActor func syncFocusFromMacOs(
    _ nativeFocused: Window?,
    isInitialFocusInFlight: @MainActor () -> Bool = { MacApp.isInitialFocusJobInFlight },
    isLockScreenFrontmost: @MainActor () -> Bool = {
        !isUnitTest && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == lockScreenAppBundleId
    },
    shouldProbeDeadFocusedWindow: @MainActor (Window, Window) -> Bool = { currentFocused, nativeFocused in
        nativeFocused.app.pid == currentFocused.app.pid ||
            (currentFocused as? MacWindow)?.macApp.nsApp.isTerminated == true
    },
    isWindowDead: @MainActor (Window) async throws -> Bool = { window in
        guard let macWindow = window as? MacWindow else { return false }
        return try await macWindow.macApp.isWindowDead(macWindow.windowId, .cancellable)
    },
    garbageCollectDeadWindow: @MainActor (Window, Window) -> () = { deadWindow, observedNativeFocused in
        deadWindow.lifeStatus = .dead
        (deadWindow as? MacWindow)?.garbageCollect(
            skipClosedWindowsCache: false,
            observedNativeFocused: observedNativeFocused,
        )
    },
) async throws {
    if let nativeFocused,
       !(nativeFocused.parent is MacosPopupWindowsContainer),
       let nativeFocusedWorkspace = nativeFocused.visualWorkspace,
       let currentFocused = globalFocus.windowOrNil,
       nativeFocused.windowId != currentFocused.windowId,
       nativeFocusedWorkspace != globalFocus.workspace,
       !isLockScreenFrontmost(),
       shouldProbeDeadFocusedWindow(currentFocused, nativeFocused)
    {
        let dead = try await isWindowDead(currentFocused)
        try checkCancellation(.cancellable)
        if dead,
           !isLockScreenFrontmost(),
           globalFocus.windowOrNil?.windowId == currentFocused.windowId,
           let nativeFocusedWorkspaceAfter = nativeFocused.visualWorkspace,
           nativeFocusedWorkspaceAfter != globalFocus.workspace,
           !(nativeFocused.parent is MacosPopupWindowsContainer)
        {
            // Record macOS's fallback focus without adopting it into globalFocus so
            // subsequent refresh sessions (before deadWindowFocus.nativeFocus() completes)
            // don't jump to `nativeFocused`'s workspace. Also update
            // `lastFocusedNativeWindowOpaqueId` so single-monitor `shouldUseFastNativeFocus`
            // does not take the fast `activateApp()` path when the restored fallback window
            // shares the dead window's PID.
            lastKnownNativeFocusedWindowId = nativeFocused.windowId
            (nativeFocused.app as? MacApp)?.lastFocusedNativeWindowOpaqueId = nativeFocused.windowId
            garbageCollectDeadWindow(currentFocused, nativeFocused)
            return
        }
    }
    updateFocusCache(nativeFocused, isInitialFocusInFlight: isInitialFocusInFlight())
}
