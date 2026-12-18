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
