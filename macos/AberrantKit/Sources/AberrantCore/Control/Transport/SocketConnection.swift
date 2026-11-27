import Darwin
import Dispatch
import Foundation

// The server's serial queue owns all mutable connection state.
final class SocketConnection: @unchecked Sendable {
    private enum Phase {
        case reading
        case handling(JSONRPC.ID, Task<Void, Never>)
        case writing(Data, closeAfter: Bool)
        case closed

        var reads: Bool { if case .reading = self { true } else { false } }
        var writes: Bool { if case .writing = self { true } else { false } }
    }

    private let fd: Int32
    private let queue: DispatchQueue
    private let reader: DispatchSourceRead
    private let writer: DispatchSourceWrite
    private let timer: DispatchSourceTimer
    private let handler: ControlSocketServer.Handler
    private let onClose: () -> Void
    private var phase = Phase.reading
    private var deadline = DispatchTime.distantFuture
    private var input = Data()
    private var line = Data()

    init(fd: Int32, queue: DispatchQueue, handler: @escaping ControlSocketServer.Handler, onClose: @escaping () -> Void) {
        self.fd = fd
        self.queue = queue
        self.handler = handler
        self.onClose = onClose
        reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        writer = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
        timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        reader.setEventHandler { [weak self] in self?.read() }
        writer.setEventHandler { [weak self] in self?.write() }
        timer.setEventHandler { [weak self] in self?.expireDeadline() }
        let sources = DispatchGroup()
        for source in [reader as DispatchSourceProtocol, writer as DispatchSourceProtocol] {
            sources.enter()
            source.setCancelHandler { sources.leave() }
        }
        sources.notify(queue: queue) { _ = Darwin.close(fd) }
    }

    func start() {
        writer.suspend()
        writer.activate()
        reader.activate()
        timer.activate()
    }

    func close() {
        if case .closed = phase { return }
        if case .handling(_, let task) = phase { task.cancel() }
        timer.cancel()
        reader.cancel()
        writer.cancel()
        if !phase.reads { reader.resume() }
        if !phase.writes { writer.resume() }
        phase = .closed
        onClose()
    }

    private func read() {
        guard phase.reads else { return }
        var chunk = Data(count: 64 * 1024)
        let count = chunk.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
        if count > 0 {
            input = chunk.prefix(count)
            consumeInput()
        } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
            close()
        }
    }

    private func consumeInput() {
        let newline = input.firstIndex(of: 0x0A)
        let prefix = input.prefix(upTo: newline ?? input.endIndex)
        guard line.count + prefix.count <= ControlProtocol.maximumRequestBytes else {
            reply(.error(.init(code: .tooLarge)), id: .null, closeAfter: true)
            return
        }
        line.append(contentsOf: prefix)
        if let newline {
            input = input.suffix(from: input.index(after: newline))
            let frame = line
            line = Data()
            route(frame)
        } else {
            input = Data()
            if !line.isEmpty { armDeadline(ControlProtocol.partialLineTimeout) }
        }
    }

    private func route(_ frame: Data) {
        guard !frame.contains(0), String(data: frame, encoding: .utf8) != nil else {
            reply(.error(.init(code: .parseError)), id: .null)
            return
        }
        guard let request = try? JSONDecoder().decode(JSONRPC.Request.self, from: frame) else {
            let json = try? JSONSerialization.jsonObject(with: frame, options: .fragmentsAllowed)
            reply(.error(.init(code: json == nil ? .parseError : .invalidRequest)), id: .null)
            return
        }
        let task = Task { [weak self, handler, queue] in
            guard !Task.isCancelled else { return }
            let outcome = await handler(request)
            queue.async { [weak self] in
                guard let self, case .handling = self.phase else { return }
                if DispatchTime.now() >= self.deadline {
                    self.expireDeadline()
                } else {
                    self.reply(outcome, id: request.id)
                }
            }
        }
        transition(to: .handling(request.id, task))
    }

    private func reply(_ outcome: JSONRPC.Response.Outcome, id: JSONRPC.ID, closeAfter: Bool = false) {
        let encoder = JSONEncoder()
        let response = JSONRPC.Response(id: id, outcome: outcome)
        let fallback = JSONRPC.Response(id: id, outcome: .error(.init(code: .internalError)))
        guard var bytes = (try? encoder.encode(response)) ?? (try? encoder.encode(fallback)) else {
            close()
            return
        }
        bytes.append(0x0A)
        transition(to: .writing(bytes, closeAfter: closeAfter))
    }

    private func write() {
        guard case .writing(let bytes, let closeAfter) = phase else { return }
        let count = bytes.withUnsafeBytes { send(fd, $0.baseAddress, $0.count, 0) }
        if count == bytes.count {
            if closeAfter {
                close()
            } else {
                transition(to: .reading)
                if !input.isEmpty { consumeInput() }
            }
        } else if count > 0 {
            phase = .writing(bytes.dropFirst(count), closeAfter: closeAfter)
        } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
            close()
        }
    }

    private func transition(to next: Phase) {
        if phase.reads != next.reads {
            if next.reads { reader.resume() } else { reader.suspend() }
        }
        if phase.writes != next.writes {
            if next.writes { writer.resume() } else { writer.suspend() }
        }
        phase = next
        if next.reads {
            deadline = .distantFuture
            timer.schedule(deadline: deadline)
        } else {
            armDeadline(ControlProtocol.requestTimeout)
        }
    }

    private func armDeadline(_ duration: Duration) {
        let (seconds, attoseconds) = duration.components
        deadline = .now() + (Double(seconds) + Double(attoseconds) / 1e18)
        timer.schedule(deadline: deadline, leeway: .nanoseconds(0))
    }

    private func expireDeadline() {
        guard DispatchTime.now() >= deadline else { return }
        switch phase {
        case .handling(let id, let task):
            task.cancel()
            // A cancelled handler may still be changing the connection's router state.
            reply(.error(.init(code: .deadlineExceeded)), id: id, closeAfter: true)
        case .reading, .writing:
            close()
        case .closed:
            break
        }
    }
}
