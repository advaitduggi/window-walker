import Network
import Foundation

/// Tells you when the Mac loses or regains its internet connection. `NWPathMonitor` is event-driven (it fires when the
/// network path changes), costs nothing in between, and needs no permission.
final class OfflineWatcher {
    var onChange: ((_ offline: Bool) -> Void)?
    private(set) var offline = false
    private(set) var connection = ""   // "Wi-Fi" / "Ethernet" / "Cellular" from the last path update, for the panel
    private var monitor: NWPathMonitor?

    func start() {
        guard monitor == nil else { return }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            let off = path.status != .satisfied
            let kind = path.usesInterfaceType(.wifi) ? "Wi-Fi" : path.usesInterfaceType(.wiredEthernet) ? "Ethernet" : path.usesInterfaceType(.cellular) ? "Cellular" : ""
            DispatchQueue.main.async { self?.connection = kind; self?.set(off) }
        }
        m.start(queue: DispatchQueue(label: "local.windowwalker.network"))
        monitor = m
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
        offline = false
    }

    /// (Also the self-test's way in.)
    func set(_ off: Bool) {
        guard off != offline else { return }
        offline = off
        onChange?(off)
    }
}
