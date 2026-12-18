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
                    _ = nativeFocused.focusWindow()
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
