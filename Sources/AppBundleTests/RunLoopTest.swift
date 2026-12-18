@testable import AppBundle
import Common
import Foundation
import Testing

@Suite(.serializedGlobally)
struct RunLoopTest {
    @Test func testRunInLoopThrowsWhenCancelledDuringBody() async throws {
        let thread = await withCheckedContinuation { cont in
            final class ThreadHolder: @unchecked Sendable {
                var thread: Thread?
            }
            let holder = ThreadHolder()
            let thread = Thread {
                RunLoop.current.add(NSMachPort(), forMode: .default)
                cont.resume(returning: holder.thread!)
                CFRunLoopRun()
            }
            holder.thread = thread
            thread.start()
        }
        defer {
            thread.runInLoopAsync(job: RunLoopJob(.nonCancellable)) { _ in
                CFRunLoopStop(CFRunLoopGetCurrent())
            }
        }

        do {
            _ = try await thread.runInLoop(.cancellable) { job in
                job.cancel()
                return 42
            }
            failExpectedActual("CancellationError", "42")
        } catch is CancellationError {
            // expected
        }
    }
}
