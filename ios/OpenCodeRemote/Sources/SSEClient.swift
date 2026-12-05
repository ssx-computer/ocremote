import Foundation

// MARK: - SSE 客户端（URLSession.bytes 流式读取，自动重连）

final class SSEClient {
    var onEvent: ((SSEEvent) -> Void)?
    var onConnected: (() -> Void)?
    var onDisconnected: (() -> Void)?

    private let url: URL
    private var task: Task<Void, Never>?
    private(set) var isRunning = false

    init(url: URL) { self.url = url }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        task = Task { [weak self] in
            var backoff: UInt64 = 1
            while let self, !Task.isCancelled {
                do {
                    var req = URLRequest(url: self.url)
                    req.timeoutInterval = 60 * 60
                    let (bytes, response) = try await URLSession.shared.bytes(for: req)
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                        throw APIError.server(status: (response as? HTTPURLResponse)?.statusCode ?? 0, message: "SSE 鉴权失败")
                    }
                    backoff = 1
                    self.onConnected?()
                    // 逐行读取 SSE
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        guard line.hasPrefix("data: ") else { continue } // 跳过 ": heartbeat" 等注释
                        let json = String(line.dropFirst(6))
                        if let event = try? JSONDecoder().decode(SSEEvent.self, from: Data(json.utf8)) {
                            self.onEvent?(event)
                        }
                    }
                    // 流正常结束（服务器关闭）→ 走重连
                    self.onDisconnected?()
                } catch {
                    self.onDisconnected?()
                }
                if Task.isCancelled { break }
                try? await Task.sleep(nanoseconds: backoff * 1_000_000_000)
                backoff = min(backoff * 2, 10) // 指数退避，最多 10s
            }
            self?.isRunning = false
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        isRunning = false
    }
}
