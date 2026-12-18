@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct NativeFocusTest {
    @Test func testPreCancelledPublicFocusRunsNoActions() {
        let job = RunLoopJob(.cancellable)
        job.cancel()
        var actions: [String] = []

        assertCancellation {
            try performPublicNativeFocus(
                job: job,
                setMain: { actions.append("setMain") },
                setFocused: { actions.append("setFocused") },
                raise: { actions.append("raise") },
                activate: { actions.append("activate") },
            )
        }

        assertEquals(actions, [])
    }

    @Test func testPublicFocusCancellationDuringSetMainSkipsRaiseAndActivate() {
        let job = RunLoopJob(.cancellable)
        var actions: [String] = []

        assertCancellation {
            try performPublicNativeFocus(
                job: job,
                setMain: {
                    actions.append("setMain")
                    job.cancel()
                },
                setFocused: { actions.append("setFocused") },
                raise: { actions.append("raise") },
                activate: { actions.append("activate") },
            )
        }

        assertEquals(actions, ["setMain"])
    }

    @Test func testPublicFocusCancellationDuringSetFocusedSkipsRaiseAndActivate() {
        let job = RunLoopJob(.cancellable)
        var actions: [String] = []

        assertCancellation {
            try performPublicNativeFocus(
                job: job,
                setMain: { actions.append("setMain") },
                setFocused: {
                    actions.append("setFocused")
                    job.cancel()
                },
                raise: { actions.append("raise") },
                activate: { actions.append("activate") },
            )
        }

        assertEquals(actions, ["setMain", "setFocused"])
    }

    @Test func testPublicFocusCancellationDuringRaiseSkipsActivate() {
        let job = RunLoopJob(.cancellable)
        var actions: [String] = []

        assertCancellation {
            try performPublicNativeFocus(
                job: job,
                setMain: { actions.append("setMain") },
                setFocused: { actions.append("setFocused") },
                raise: {
                    actions.append("raise")
                    job.cancel()
                },
                activate: { actions.append("activate") },
            )
        }

        assertEquals(actions, ["setMain", "setFocused", "raise"])
    }

    @Test func testUncancelledPublicFocusRunsActionsInOrder() throws {
        let job = RunLoopJob(.cancellable)
        var actions: [String] = []

        try performPublicNativeFocus(
            job: job,
            setMain: { actions.append("setMain") },
            setFocused: { actions.append("setFocused") },
            raise: { actions.append("raise") },
            activate: { actions.append("activate") },
        )

        assertEquals(actions, ["setMain", "setFocused", "raise", "activate"])
    }

    @Test func testSupersededPublicFocusStopsAndReplacementCompletes() throws {
        let firstJob = RunLoopJob(.cancellable)
        let secondJob = RunLoopJob(.cancellable)
        var actions: [String] = []

        assertCancellation {
            try performPublicNativeFocus(
                job: firstJob,
                setMain: {
                    actions.append("first.setMain")
                    firstJob.cancel()
                },
                setFocused: { actions.append("first.setFocused") },
                raise: { actions.append("first.raise") },
                activate: { actions.append("first.activate") },
            )
        }

        try performPublicNativeFocus(
            job: secondJob,
            setMain: { actions.append("second.setMain") },
            setFocused: { actions.append("second.setFocused") },
            raise: { actions.append("second.raise") },
            activate: { actions.append("second.activate") },
        )

        assertEquals(actions, ["first.setMain", "second.setMain", "second.setFocused", "second.raise", "second.activate"])
    }

    @Test func testNonCancellablePublicFocusRunsActionsAfterCancel() throws {
        let job = RunLoopJob(.nonCancellable)
        job.cancel()
        var actions: [String] = []

        try performPublicNativeFocus(
            job: job,
            setMain: { actions.append("setMain") },
            setFocused: { actions.append("setFocused") },
            raise: { actions.append("raise") },
            activate: { actions.append("activate") },
        )

        assertFalse(job.isCancelled)
        assertEquals(actions, ["setMain", "setFocused", "raise", "activate"])
    }

    @Test func testFastNativeFocusOnSingleMonitorUnchanged() {
        for screensHaveSeparateSpaces in [false, true] {
            assertTrue(shouldUseFastNativeFocus(
                screensHaveSeparateSpaces: screensHaveSeparateSpaces,
                isMultiMonitor: false,
                windowsCount: 1,
                isLastFocusedWindow: false,
            ))
            assertTrue(shouldUseFastNativeFocus(
                screensHaveSeparateSpaces: screensHaveSeparateSpaces,
                isMultiMonitor: false,
                windowsCount: 2,
                isLastFocusedWindow: true,
            ))
            assertFalse(shouldUseFastNativeFocus(
                screensHaveSeparateSpaces: screensHaveSeparateSpaces,
                isMultiMonitor: false,
                windowsCount: 2,
                isLastFocusedWindow: false,
            ))
            assertFalse(shouldUseFastNativeFocus(
                screensHaveSeparateSpaces: screensHaveSeparateSpaces,
                isMultiMonitor: false,
                windowsCount: 0,
                isLastFocusedWindow: false,
            ))
        }
    }

    @Test func testFastNativeFocusOnMultiMonitorWithSeparateSpacesOffRequiresSingleWindow() {
        assertTrue(shouldUseFastNativeFocus(
            screensHaveSeparateSpaces: false,
            isMultiMonitor: true,
            windowsCount: 1,
            isLastFocusedWindow: false,
        ))
        assertTrue(shouldUseFastNativeFocus(
            screensHaveSeparateSpaces: false,
            isMultiMonitor: true,
            windowsCount: 1,
            isLastFocusedWindow: true,
        ))
        assertFalse(shouldUseFastNativeFocus(
            screensHaveSeparateSpaces: false,
            isMultiMonitor: true,
            windowsCount: 2,
            isLastFocusedWindow: true,
        ))
        assertFalse(shouldUseFastNativeFocus(
            screensHaveSeparateSpaces: false,
            isMultiMonitor: true,
            windowsCount: 2,
            isLastFocusedWindow: false,
        ))
        assertFalse(shouldUseFastNativeFocus(
            screensHaveSeparateSpaces: false,
            isMultiMonitor: true,
            windowsCount: 0,
            isLastFocusedWindow: true,
        ))
    }

    @Test func testFastNativeFocusDisabledOnMultiMonitorWithSeparateSpacesOn() {
        for windowsCount in [0, 1, 2] {
            for isLastFocusedWindow in [false, true] {
                assertFalse(shouldUseFastNativeFocus(
                    screensHaveSeparateSpaces: true,
                    isMultiMonitor: true,
                    windowsCount: windowsCount,
                    isLastFocusedWindow: isLastFocusedWindow,
                ))
            }
        }
    }

    @Test func testGetNativeFocusedWindowRetriesWhenFrontmostAppChanges() async throws {
        setUpWorkspacesForTests()
        let workspace = Workspace.get(byName: "a")
        let chromeWindow = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let textEditWindow = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)

        final class MockApp: AbstractApp {
            let pid: Int32
            let rawAppBundleId: String? = nil
            let name: String? = nil
            let execPath: String? = nil
            let bundlePath: String? = nil
            let onGetFocusedWindow: @MainActor () async throws -> Window?

            init(pid: Int32, onGetFocusedWindow: @escaping @MainActor () async throws -> Window?) {
                self.pid = pid
                self.onGetFocusedWindow = onGetFocusedWindow
            }

            @MainActor func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
                try await onGetFocusedWindow()
            }
        }

        var frontmostPid: Int32? = 100
        let chromeApp = MockApp(pid: 100) {
            await Task.yield()
            // Simulate SETFRONT switching macOS to TextEdit while Chrome's AxAppThread was busy
            frontmostPid = 200
            return chromeWindow
        }
        let textEditApp = MockApp(pid: 200) {
            textEditWindow
        }

        let result = try await getNativeFocusedWindow(
            .cancellable,
            getFrontmostPid: { frontmostPid },
            getFocusedApp: {
                switch frontmostPid {
                    case 100: (100, chromeApp)
                    case 200: (200, textEditApp)
                    default: nil
                }
            },
        )
        assertEquals(result?.windowId, textEditWindow.windowId)
    }

    @Test func testGetNativeFocusedWindowReturnsNilWhenNoFrontmostApp() async throws {
        let result = try await getNativeFocusedWindow(
            .cancellable,
            getFrontmostPid: { nil },
            getFocusedApp: { nil },
        )
        assertEquals(result?.windowId, nil)
    }

    @Test func testGetNativeFocusedWindowCapsRetriesWhenFrontmostAppKeepsChanging() async throws {
        setUpWorkspacesForTests()
        let workspace = Workspace.get(byName: "a")
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)

        final class MockApp: AbstractApp {
            let pid: Int32
            let rawAppBundleId: String? = nil
            let name: String? = nil
            let execPath: String? = nil
            let bundlePath: String? = nil
            let onGetFocusedWindow: @MainActor () async throws -> Window?

            init(pid: Int32, onGetFocusedWindow: @escaping @MainActor () async throws -> Window?) {
                self.pid = pid
                self.onGetFocusedWindow = onGetFocusedWindow
            }

            @MainActor func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
                try await onGetFocusedWindow()
            }
        }

        var frontmostPid: Int32 = 100
        var attempts = 0
        let result = try await getNativeFocusedWindow(
            .cancellable,
            getFrontmostPid: { frontmostPid },
            getFocusedApp: {
                let currentPid = frontmostPid
                let app = MockApp(pid: currentPid) {
                    attempts += 1
                    frontmostPid += 1
                    return window
                }
                return (currentPid, app)
            },
        )
        assertEquals(attempts, 3)
        assertEquals(result?.windowId, nil)
    }

    private func assertCancellation(
        sourceLocation: SourceLocation = #_sourceLocation,
        _ body: () throws -> (),
    ) {
        do {
            try body()
            failExpectedActual("CancellationError", "no error thrown", sourceLocation: sourceLocation)
        } catch is CancellationError {
            // expected
        } catch {
            failExpectedActual("CancellationError", error, sourceLocation: sourceLocation)
        }
    }
}
