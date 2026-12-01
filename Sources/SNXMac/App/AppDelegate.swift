import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: VPNStore?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store, store.disconnectOnQuit, store.connectionState.isConnectedOrDegraded else {
            return .terminateNow
        }

        Task { @MainActor in
            await store.disconnect()
            NSApplication.shared.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
