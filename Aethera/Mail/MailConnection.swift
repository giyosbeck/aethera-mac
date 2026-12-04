import Foundation
import Network

/// A TLS line connection (Network.framework) shared by IMAP and SMTP. Nothing is logged: the traffic carries the
/// owner's mail and his app password.
actor MailConnection {
    enum Failure: Error, Equatable { case connect, closed, timeout, server(String) }

    private let connection: NWConnection
    private var buffer = Data()

    init(host: String, port: UInt16) {
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 993, using: .tls)
    }

    func open(timeout: Double = 10) async throws {
        let c = connection
        let ok: Bool? = await withCheckedContinuation { (done: CheckedContinuation<Bool?, Never>) in
            let once = ResumeOnce<Bool>(done)
            c.stateUpdateHandler = { state in
                switch state {
                case .ready: once.resume(true)
                case .failed, .cancelled: once.resume(false)
                default: break
                }
            }
            c.start(queue: .global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { once.resume(nil) }
        }
        guard ok == true else { close(); throw ok == nil ? Failure.timeout : Failure.connect }
    }

    func close() { connection.cancel() }

    func send(_ text: String) async throws { try await send(Data(text.utf8)) }

    func send(_ data: Data) async throws {
        let c = connection
        let error: NWError? = await withCheckedContinuation { done in
            c.send(content: data, completion: .contentProcessed { done.resume(returning: $0) })
        }
        if error != nil { throw Failure.closed }
    }

    /// Reads until `done(buffer)` returns how many bytes form a complete reply; returns those bytes.
    func read(timeout: Double = 20, until done: (Data) -> Int?) async throws -> Data {
        let deadline = Date.now.addingTimeInterval(timeout)
        while true {
            if let n = done(buffer) {
                let reply = buffer.prefix(n)
                buffer.removeFirst(n)
                return Data(reply)
            }
            guard Date.now < deadline else { throw Failure.timeout }
            buffer.append(try await receive())
        }
    }

    private func receive() async throws -> Data {
        let c = connection
        let chunk: Data? = await withCheckedContinuation { done in
            c.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, complete, error in
                done.resume(returning: error != nil ? nil : (data ?? (complete ? nil : Data())))
            }
        }
        guard let chunk else { throw Failure.closed }
        return chunk
    }
}
