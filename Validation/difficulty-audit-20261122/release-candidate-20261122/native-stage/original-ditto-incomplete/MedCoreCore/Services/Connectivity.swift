import Foundation
import Network

public final class Connectivity: Sendable {
    public static let shared = Connectivity()
    public static let changed = Notification.Name("MedCore.pathChanged")
    private let monitor = NWPathMonitor()
    // NWPathMonitor.currentPath can report unsatisfied before the first callback.
    private let initialPath: Task<Void, Never>
    public func waitForInitialPath() async { await initialPath.value }
    private init() {
        let (updates, firstPath) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        initialPath = Task { for await _ in updates { break } }
        monitor.pathUpdateHandler = { _ in
            firstPath.yield(()); firstPath.finish()
            DispatchQueue.main.async { NotificationCenter.default.post(name: Self.changed, object: nil) }
        }
        monitor.start(queue: DispatchQueue(label:"MedCore.network.path"))
    }
    public var online: Bool { monitor.currentPath.status == .satisfied }
    public var interface: String {
        let path = monitor.currentPath
        guard path.status == .satisfied else { return "离线" }
        if path.usesInterfaceType(.wifi) { return "Wi-Fi" }
        if path.usesInterfaceType(.wiredEthernet) { return "以太网" }
        if path.usesInterfaceType(.cellular) { return "蜂窝网络" }
        return "其他网络"
    }
    public func requireOnline() throws {
        guard online else { throw URLError(.notConnectedToInternet) }
    }
}
