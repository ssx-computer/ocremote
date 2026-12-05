import Foundation
import Network

// MARK: - Bonjour 局域网自动发现（浏览 _ocbridge._tcp）

final class BonjourBrowser: ObservableObject {
    @Published var servers: [DiscoveredServer] = []
    @Published var isSearching = false

    private var browser: NWBrowser?

    func start() {
        stop()
        isSearching = true
        servers = []
        let params = NWParameters()
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: "_ocbridge._tcp", domain: nil), using: params)
        self.browser = browser

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            for result in results {
                guard case let .service(name, _, _, _) = result.endpoint else { continue }
                self?.resolve(name: name, endpoint: result.endpoint)
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                DispatchQueue.main.async { self?.isSearching = false }
            }
        }
        browser.start(queue: .global(qos: .userInitiated))
    }

    /// 通过 TCP 握手拿到服务的实际 IP 与端口
    private func resolve(name: String, endpoint: NWEndpoint) {
        let conn = NWConnection(to: endpoint, using: .tcp)
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                defer { conn.cancel() }
                guard let remote = conn.currentPath?.remoteEndpoint,
                      case let .hostPort(host, port) = remote else { return }
                let hostStr = "\(host)".split(separator: "%").first.map(String.init) ?? "\(host)"
                let server = DiscoveredServer(name: name, host: hostStr, port: Int(port.rawValue))
                DispatchQueue.main.async {
                    guard let self else { return }
                    if !self.servers.contains(where: { $0.host == server.host && $0.port == server.port }) {
                        self.servers.append(server)
                    }
                }
            case .failed:
                conn.cancel()
            default:
                break
            }
        }
        conn.start(queue: .global(qos: .userInitiated))
    }

    func stop() {
        browser?.cancel()
        browser = nil
        isSearching = false
    }
}
