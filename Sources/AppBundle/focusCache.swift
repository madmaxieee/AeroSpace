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
        isObservedWindowOnSameWorkspaceAsTarget: nativeFocused?.visualWorkspace == globalFocus.workspace,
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
                            fromAppPid: oldFocus.windowOrNil?.app.pid,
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
            (Window.get(byId: targetWindowId)?.app as? MacApp)?.reassertWindowFocus(targetWindowId)
        },
    )
}

@MainActor func hasSamePidWindowOnAnotherWorkspace(pid: pid_t, excludingWorkspace workspace: Workspace) -> Bool {
    Workspace.all.contains { otherWorkspace in
        otherWorkspace != workspace && otherWorkspace.allLeafWindowsRecursive.contains { $0.app.pid == pid }
    }
}

@MainActor private func isDeadFocusedWindowProbeEligible(
    currentFocused: Window,
    currentWorkspace: Workspace,
    nativeFocused: Window,
    nativeFocusedWorkspace: Workspace,
    isMultiMonitor: Bool,
    shouldProbeDeadFocusedWindow: @MainActor (Window, Window) -> Bool,
) -> Bool {
    guard nativeFocused.windowId != currentFocused.windowId else { return false }
    if nativeFocusedWorkspace != currentWorkspace {
        return shouldProbeDeadFocusedWindow(currentFocused, nativeFocused)
    }
    // On multi-monitor setups, some apps (e.g. kitty) briefly focus a same-workspace sibling
    // when a window closes and then asynchronously jump to a window on another monitor ~280ms
    // later. Pre-GCing the dead window immediately arms the passive cross-workspace rebound guard
    // before that delayed jump fires.
    return isMultiMonitor &&
        nativeFocused.app.pid == currentFocused.app.pid &&
        hasSamePidWindowOnAnotherWorkspace(pid: currentFocused.app.pid, excludingWorkspace: currentWorkspace)
}

@MainActor func syncFocusFromMacOs(
    _ nativeFocused: Window?,
    isInitialFocusInFlight: @MainActor () -> Bool = { MacApp.isInitialFocusJobInFlight },
    isMultiMonitor: Bool = globalUnsortedMonitorInfos.count > 1,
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
       isDeadFocusedWindowProbeEligible(
           currentFocused: currentFocused,
           currentWorkspace: globalFocus.workspace,
           nativeFocused: nativeFocused,
           nativeFocusedWorkspace: nativeFocusedWorkspace,
           isMultiMonitor: isMultiMonitor,
           shouldProbeDeadFocusedWindow: shouldProbeDeadFocusedWindow,
       ),
       !isLockScreenFrontmost()
    {
        let dead = try await isWindowDead(currentFocused)
        try checkCancellation(.cancellable)
        if dead,
           !isLockScreenFrontmost(),
           globalFocus.windowOrNil?.windowId == currentFocused.windowId,
           let nativeFocusedWorkspaceAfter = nativeFocused.visualWorkspace,
           !(nativeFocused.parent is MacosPopupWindowsContainer),
           isDeadFocusedWindowProbeEligible(
               currentFocused: currentFocused,
               currentWorkspace: globalFocus.workspace,
               nativeFocused: nativeFocused,
               nativeFocusedWorkspace: nativeFocusedWorkspaceAfter,
               isMultiMonitor: isMultiMonitor,
               shouldProbeDeadFocusedWindow: shouldProbeDeadFocusedWindow,
           )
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
