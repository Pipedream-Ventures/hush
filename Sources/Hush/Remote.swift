import Foundation
import Network

/// Serves this Mac's sources to peers on the tailnet, and accepts mute commands.
/// GET /sources · POST /toggle|mute|unmute|kill/<id> · POST /silence · POST /unmute
@MainActor
final class RemoteServer {
    nonisolated static let port: UInt16 = 47474
    private var listener: NWListener?
    private let monitor: AudioMonitor
    private let onStatusBarChange: (Bool) -> Void

    init(monitor: AudioMonitor, onStatusBarChange: @escaping (Bool) -> Void = { _ in }) {
        self.monitor = monitor
        self.onStatusBarChange = onStatusBarChange
        listener = try? NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: Self.port)!)
        listener?.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.accept(connection) }
        }
        listener?.start(queue: .main)
    }

    /// Only localhost and Tailscale addresses (100.64.0.0/10, fd7a:115c:a1e0::/48).
    private func allowed(_ endpoint: NWEndpoint) -> Bool {
        guard case let .hostPort(host, _) = endpoint else { return false }
        let ip = "\(host)".split(separator: "%").first.map(String.init) ?? ""
        if ip == "127.0.0.1" || ip == "::1" || ip.hasPrefix("fd7a:115c:a1e0:") { return true }
        let octets = ip.split(separator: ".").compactMap { Int($0) }
        return octets.count == 4 && octets[0] == 100 && (64...127).contains(octets[1])
    }

    private func accept(_ connection: NWConnection) {
        guard allowed(connection.endpoint) else { connection.cancel(); return }
        connection.start(queue: .main)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            Task { @MainActor in
                guard let self else { return }
                let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                let parts = request.split(separator: "\r\n").first?.split(separator: " ") ?? []
                let (status, body) = parts.count >= 2 ? self.handle(String(parts[0]), String(parts[1])) : (400, Data())
                var head = "HTTP/1.1 \(status) OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n"
                    + "X-Hush-Name: \(Device.local.name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")\r\n"
                    + "X-Hush-Device: \(Device.local.kind.rawValue)\r\nConnection: close\r\n\r\n"
                if status != 200 { head = head.replacingOccurrences(of: " OK", with: " Error") }
                connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }

    private func handle(_ method: String, _ path: String) -> (Int, Data) {
        let segments = path.split(separator: "/").map { $0.removingPercentEncoding ?? String($0) }
        switch (method, segments.first ?? "", segments.dropFirst().first) {
        case ("GET", "sources", _): break
        case ("POST", "toggle", let id?): monitor.toggle(id)
        case ("POST", "mute", let id?): monitor.setMuted(id, true)
        case ("POST", "unmute", let id?): monitor.setMuted(id, false)
        case ("POST", "kill", let id?): monitor.killHelpers(id)
        case ("POST", "silence", _): monitor.silenceAgents()
        case ("POST", "unmute", _): monitor.unmuteAll()
        case ("POST", "statusbar", "on"): onStatusBarChange(true)
        case ("POST", "statusbar", "off"): onStatusBarChange(false)
        default: return (404, Data())
        }
        return (200, (try? JSONEncoder().encode(monitor.sources)) ?? Data())
    }
}

/// Polls one peer Mac's Hush.
@MainActor
final class Peer: ObservableObject, Identifiable {
    let host: String
    @Published private(set) var sources: [Source] = []
    @Published private(set) var reachable = false
    @Published private(set) var name: String?
    @Published private(set) var reportedKind: Device.Kind?
    private var timer: Timer?

    nonisolated var id: String { host }
    /// The peer's own computer name, or its hostname made readable ("macbook-pro" → "MacBook Pro").
    var displayName: String {
        if let name { return name }
        let base = host.split(separator: ".").first.map(String.init) ?? host
        return base.replacingOccurrences(of: "-", with: " ").capitalized
            .replacingOccurrences(of: "Macbook", with: "MacBook").replacingOccurrences(of: "Imac", with: "iMac")
    }
    /// Older Hush versions don't say what they run on, so guess from the hostname.
    var kind: Device.Kind {
        if let reportedKind { return reportedKind }
        let host = host.lowercased()
        if host.contains("macbook") || host.contains("mbp") || host.contains("laptop") { return .laptop }
        if host.contains("studio") { return .studio }
        if host.contains("mini") { return .mini }
        return .desktop
    }

    init(host: String) {
        self.host = host
        Task { await poll() }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { await self?.poll() }
        }
    }

    func poll() async { await send("GET", "sources") }

    func send(_ method: String, _ path: String) async {
        var request = URLRequest(url: URL(string: "http://\(host):\(RemoteServer.port)/\(path)")!, timeoutInterval: 3)
        request.httpMethod = method
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            sources = try JSONDecoder().decode([Source].self, from: data)
            if let http = response as? HTTPURLResponse {
                name = http.value(forHTTPHeaderField: "X-Hush-Name")?.removingPercentEncoding
                reportedKind = http.value(forHTTPHeaderField: "X-Hush-Device").flatMap(Device.Kind.init)
            }
            reachable = true
        } catch {
            reachable = false
        }
    }

    func action(_ verb: String, _ id: String? = nil) {
        let path = id.map { "\(verb)/\($0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? $0)" } ?? verb
        Task { await send("POST", path) }
    }
}
