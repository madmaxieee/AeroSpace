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
}
