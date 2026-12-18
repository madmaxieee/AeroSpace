import AppKit
import Common

@MainActor
var appForTests: (any AbstractApp)? = nil

@MainActor
func getNativeFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
    if isUnitTest {
        return try await appForTests?.getFocusedWindow(cm)
    } else {
        check(appForTests == nil)
        return try await getNativeFocusedWindow(
            cm,
            getFrontmostPid: { NSWorkspace.shared.frontmostApplication?.processIdentifier },
            getFocusedApp: {
                guard let frontmostApplication = NSWorkspace.shared.frontmostApplication,
                      let app = try await MacApp.getOrRegister(frontmostApplication)
                else { return nil }
                return (frontmostApplication.processIdentifier, app)
            },
        )
    }
}

@MainActor
func getNativeFocusedWindow(
    _ cm: CancellationMode,
    getFrontmostPid: @MainActor () -> pid_t?,
    getFocusedApp: @MainActor () async throws -> (pid: pid_t, app: any AbstractApp)?,
) async throws -> Window? {
    for _ in 0 ..< 3 {
        try checkCancellation(cm)
        guard let (initialPid, app) = try await getFocusedApp() else { return nil }
        try checkCancellation(cm)
        if getFrontmostPid() != initialPid { continue }
        let window = try await app.getFocusedWindow(cm)
        try checkCancellation(cm)
        if getFrontmostPid() == initialPid {
            return window
        }
    }
    return nil
}
