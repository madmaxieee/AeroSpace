@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct RunLightSessionTest {
    @Test func testRunLightSessionSerializesConcurrentCalls() async throws {
        setUpWorkspacesForTests()
        var events: [String] = []
        let (firstStarted, firstStartedCont) = AsyncStream.makeStream(of: Void.self)
        let (allowFirstFinish, allowFirstFinishCont) = AsyncStream.makeStream(of: Void.self)

        let first = Task.startUnstructured { @MainActor in
            try await runLightSession(.focusFollowsMouse, .forceRun) {
                events.append("first-start")
                firstStartedCont.yield()
                firstStartedCont.finish()
                for await _ in allowFirstFinish { break }
                events.append("first-end")
            }
        }

        for await _ in firstStarted { break }

        let second = Task.startUnstructured { @MainActor in
            try await runLightSession(.focusFollowsMouse, .forceRun) {
                events.append("second-start")
                events.append("second-end")
            }
        }

        await Task.yield()
        assertEquals(events, ["first-start"])

        allowFirstFinishCont.yield()
        allowFirstFinishCont.finish()

        try await first.value
        try await second.value
        // Without serialization, second-start would interleave before first-end.
        assertEquals(events, ["first-start", "first-end", "second-start", "second-end"])
    }
}
