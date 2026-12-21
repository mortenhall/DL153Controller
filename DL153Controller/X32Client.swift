import Darwin
import Foundation
import Network

enum X32ClientOutput: Sendable {
    case ready
    case event(X32Event)
    case closed(String?)
}

/// Read-only UDP client for the X32 Core. It can only send `X32Query` packets. Created and
/// started solely by an explicit user action; tests never instantiate it.
actor X32UDPClient {
    private var connection: NWConnection?
    private var tasks: [Task<Void, Never>] = []

    /// Opens the socket, requests the full state once and then keeps the subscriptions alive.
    func start(host: String) -> AsyncStream<X32ClientOutput> {
        stop()
        let (stream, continuation) = AsyncStream<X32ClientOutput>.makeStream(bufferingPolicy: .bufferingNewest(256))
        guard let port = NWEndpoint.Port(rawValue: X32Query.port) else {
            continuation.yield(.closed("Invalid port"))
            continuation.finish()
            return stream
        }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .udp)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                continuation.yield(.ready)
                Task { await self?.begin() }
            case .failed(let error):
                continuation.yield(.closed(error.localizedDescription))
                continuation.finish()
            case .cancelled:
                continuation.yield(.closed(nil))
                continuation.finish()
            default: break
            }
        }
        Self.receive(on: connection, into: continuation)
        continuation.onTermination = { [weak self] _ in Task { await self?.stop() } }
        connection.start(queue: DispatchQueue(label: "x32.udp"))
        return stream
    }

    func stop() {
        tasks.forEach { $0.cancel() }
        tasks = []
        connection?.cancel()
        connection = nil
    }

    private func begin() {
        guard tasks.isEmpty else { return }
        tasks.append(Task { [weak self] in
            for query in X32Query.fullRead {
                guard !Task.isCancelled else { return }
                await self?.send(query)
                try? await Task.sleep(for: .milliseconds(4))
            }
        })
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                await self?.send(.keepAlive)
                await self?.send(.subscribeMeters)
                // The reply to /xinfo doubles as the liveness signal.
                await self?.send(.info)
                try? await Task.sleep(for: .seconds(4))
            }
        })
    }

    private func send(_ query: X32Query) {
        connection?.send(content: query.packet, completion: .contentProcessed { _ in })
    }

    private nonisolated static func receive(on connection: NWConnection,
                                            into continuation: AsyncStream<X32ClientOutput>.Continuation) {
        connection.receiveMessage { data, _, _, error in
            if let data {
                for event in X32Decoder.events(from: data) { continuation.yield(.event(event)) }
            }
            if error == nil {
                receive(on: connection, into: continuation)
            } else {
                continuation.yield(.closed(error?.localizedDescription))
                continuation.finish()
            }
        }
    }
}

/// Finds X32 mixers by broadcasting a read-only /xinfo query. Only runs when the user asks.
enum X32Discovery {
    static func scan(timeout: TimeInterval = 1.5) async -> [X32Info] {
        await Task.detached { blockingScan(timeout: timeout) }.value
    }

    private static func blockingScan(timeout: TimeInterval) -> [X32Info] {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return [] }
        defer { close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 0, tv_usec: 200_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var target = sockaddr_in()
        target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        target.sin_family = sa_family_t(AF_INET)
        target.sin_port = X32Query.port.bigEndian
        target.sin_addr.s_addr = INADDR_BROADCAST.bigEndian
        let packet = [UInt8](X32Query.info.packet)
        let sent = withUnsafePointer(to: &target) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, packet, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard sent == packet.count else { return [] }

        var found: [X32Info] = []
        let deadline = Date().addingTimeInterval(timeout)
        var buffer = [UInt8](repeating: 0, count: 2048)
        while Date() < deadline {
            let count = recv(fd, &buffer, buffer.count, 0)
            guard count > 0 else { continue }
            for case .info(let info) in X32Decoder.events(from: Data(buffer[0..<count])) where !found.contains(info) {
                found.append(info)
            }
        }
        return found
    }
}
