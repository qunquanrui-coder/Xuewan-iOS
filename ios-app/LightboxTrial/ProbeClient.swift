import Dispatch
import Foundation
import Network

enum ProbeClient {
    static func run(_ endpoint: LocalEndpoint) async throws -> ADBHandshake.Reply {
        guard let address = IPv4Address(endpoint.host), let port = NWEndpoint.Port(rawValue: endpoint.port) else {
            throw ProbeError.invalidEndpoint
        }
        let params = NWParameters.tcp
        if !endpoint.host.hasPrefix("127.") {
            params.prohibitedInterfaceTypes = [.cellular]
        }
        let exchange = Exchange(connection: NWConnection(host: .ipv4(address), port: port, using: params))
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { exchange.start($0) }
        } onCancel: {
            exchange.cancel()
        }
    }

    enum ProbeError: LocalizedError {
        case invalidEndpoint, timedOut, incompleteReply

        var errorDescription: String? {
            switch self {
            case .invalidEndpoint: return "地址或端口无效。"
            case .timedOut: return "5 秒内未收到完整响应，请检查目标地址和局域网权限。"
            case .incompleteReply: return "对端在发送完整握手响应前关闭了连接。"
            }
        }
    }

    // NWConnection callbacks and all mutable exchange state use this exchange's serial queue.
    private final class Exchange: @unchecked Sendable {
        typealias Continuation = CheckedContinuation<ADBHandshake.Reply, Error>

        private let connection: NWConnection
        private let queue = DispatchQueue(label: "app.xuewan.trial.adb")
        private var continuation: Continuation?
        private var didCancel = false
        private var sentRequest = false

        init(connection: NWConnection) {
            self.connection = connection
        }

        func start(_ result: Continuation) {
            queue.async {
                self.continuation = result
                guard !self.didCancel else {
                    self.finish(.failure(CancellationError()))
                    return
                }
                self.connection.stateUpdateHandler = { [weak self] state in
                    switch state {
                    case .ready: self?.sendRequest()
                    case .failed(let error): self?.finish(.failure(error))
                    case .cancelled: self?.finish(.failure(CancellationError()))
                    default: break
                    }
                }
                self.connection.start(queue: self.queue)
                self.queue.asyncAfter(deadline: .now() + 5) { [weak self] in
                    self?.finish(.failure(ProbeError.timedOut))
                }
            }
        }

        func cancel() {
            queue.async {
                self.didCancel = true
                self.finish(.failure(CancellationError()))
            }
        }

        private func sendRequest() {
            guard continuation != nil, !sentRequest else { return }
            sentRequest = true
            connection.send(content: ADBHandshake.request, completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                if let error {
                    self.finish(.failure(error))
                    return
                }
                self.read(ADBHandshake.headerSize) { data in
                    let header = try ADBHandshake.Header(data)
                    self.read(header.payloadLength) { payload in
                        let reply = try ADBHandshake.classify(header, payload: payload)
                        self.finish(.success(reply))
                    }
                }
            })
        }

        private func read(_ count: Int, collected: Data = Data(), then: @escaping (Data) throws -> Void) {
            guard continuation != nil else { return }
            let remaining = count - collected.count
            if remaining == 0 {
                do { try then(collected) } catch { finish(.failure(error)) }
                return
            }
            connection.receive(minimumIncompleteLength: remaining, maximumLength: remaining) { [weak self] chunk, _, done, error in
                guard let self, self.continuation != nil else { return }
                if let error {
                    self.finish(.failure(error))
                    return
                }
                var data = collected
                if let chunk { data.append(chunk) }
                guard data.count == count || (!done && chunk?.isEmpty == false) else {
                    self.finish(.failure(ProbeError.incompleteReply))
                    return
                }
                self.read(count, collected: data, then: then)
            }
        }

        private func finish(_ result: Result<ADBHandshake.Reply, Error>) {
            guard let continuation else { return }
            self.continuation = nil
            connection.stateUpdateHandler = nil
            connection.cancel()
            continuation.resume(with: result)
        }
    }
}
