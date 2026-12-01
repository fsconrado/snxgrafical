import Foundation
import AppKit
import Network

final class SystemEventObserver: @unchecked Sendable {
    private var wakeObserver: NSObjectProtocol?
    private var pathMonitor: NWPathMonitor?
    private let queue = DispatchQueue(label: "com.snxmac.systemevents")
    private var lastPathStatus: NWPath.Status?

    func start(onNetworkOrWakeEvent: @escaping @Sendable (String) -> Void) {
        stop()

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { _ in
            DispatchQueue.global().asyncAfter(deadline: .now() + 2.0) {
                onNetworkOrWakeEvent("Mac acordou da suspensão (wake)")
            }
        }

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let previous = self.lastPathStatus
            self.lastPathStatus = path.status
            if previous != nil && path.status == .satisfied {
                DispatchQueue.global().asyncAfter(deadline: .now() + 2.0) {
                    onNetworkOrWakeEvent("Mudança de interface de rede detectada")
                }
            }
        }
        monitor.start(queue: queue)
        pathMonitor = monitor
    }

    func stop() {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    deinit {
        stop()
    }
}
