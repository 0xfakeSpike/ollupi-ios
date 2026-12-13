import Foundation

/// A reconnecting shell around ``GatewayClient``.
///
/// The session owns the lifecycle: it builds a fresh transport per attempt
/// (transports are one-shot), runs the handshake, forwards the client's
/// events through ``events``, and reconnects with exponential backoff when
/// the link goes down — unless the server closed with code 4000 (replaced),
/// which means another client took over and the session stops for good.
public actor GatewaySession {
    // MARK: - State

    public enum State: Sendable, Equatable {
        case disconnected
        case failed(String)
        case connecting
        case connected(serverName: String, serverVersion: String, contractMismatch: Bool)
        case reconnecting(attempt: Int)
    }

    private var state: State = .disconnected
    private let stateContinuation: AsyncStream<State>.Continuation
    /// Every state transition, including the first `.connecting`.
    public nonisolated let states: AsyncStream<State>

    // MARK: - Events

    private let eventContinuation: AsyncStream<GatewayEvent>.Continuation
    /// Forwards the live client's events; survives reconnects.
    public nonisolated let events: AsyncStream<GatewayEvent>

    // MARK: - Internals

    private let makeTransport: @Sendable () throws -> GatewayTransport
    private var runTask: Task<Void, Never>?
    private var forwardTask: Task<Void, Never>?
    private var client: GatewayClient?
    private var stopRequested = false

    public init(makeTransport: @escaping @Sendable () throws -> GatewayTransport) {
        var stateContinuation: AsyncStream<State>.Continuation!
        self.states = AsyncStream { stateContinuation = $0 }
        self.stateContinuation = stateContinuation
        var eventContinuation: AsyncStream<GatewayEvent>.Continuation!
        self.events = AsyncStream { eventContinuation = $0 }
        self.eventContinuation = eventContinuation
        self.makeTransport = makeTransport
    }

    // MARK: - Lifecycle

    /// Starts the connect/reconnect loop. Idempotent.
    public func start() {
        guard runTask == nil else { return }
        stopRequested = false
        runTask = Task { await self.run() }
    }

    /// Stops the loop, closes the client, and finishes both streams.
    /// Idempotent.
    public func stop() async {
        stopRequested = true
        let running = runTask
        runTask = nil
        running?.cancel()
        stopForwarding()
        if let client {
            self.client = nil
            await client.close()
        }
        eventContinuation.finish()
        setState(.disconnected)
        stateContinuation.finish()
    }

    /// The client of the current attempt, if connected.
    public func currentClient() -> GatewayClient? {
        client
    }

    // MARK: - Reconnect loop

    private func run() async {
        var attempt = 0
        var connectedOnce = false
        while !stopRequested {
            setState(.connecting)
            do {
                let transport = try makeTransport()
                let client = GatewayClient()
                self.client = client
                try await client.connect(transport: transport)
                connectedOnce = true
                attempt = 0
                if let info = await client.serverInfoView() {
                    setState(.connected(
                        serverName: info.name,
                        serverVersion: info.version,
                        contractMismatch: info.contractMismatch
                    ))
                }
                startForwarding(from: client)
                let closeReason = await client.waitUntilClosed()
                stopForwarding()
                self.client = nil
                await client.close() // no-op after handleLinkDown; cleans connect failures
                if case .closed(let code, _) = closeReason ?? .transportClosed, code == .replaced {
                    setState(.failed("Another client took over this connection."))
                    return
                }
            } catch {
                let message = error.localizedDescription
                stopForwarding()
                if let client {
                    self.client = nil
                    await client.close()
                }
                if !stopRequested && (!connectedOnce || attempt >= 4) {
                    setState(.failed(message))
                    return
                }
            }
            guard !stopRequested else { break }
            attempt += 1
            setState(.reconnecting(attempt: attempt))
            await sleepBackoff(attempt: attempt)
        }
        setState(.disconnected)
    }

    private func startForwarding(from client: GatewayClient) {
        forwardTask = Task { [eventContinuation] in
            for await event in client.events {
                eventContinuation.yield(event)
            }
        }
    }

    private func stopForwarding() {
        forwardTask?.cancel()
        forwardTask = nil
    }

    private func setState(_ newState: State) {
        guard newState != state else { return }
        state = newState
        stateContinuation.yield(newState)
    }

    /// Exponential backoff (0.5s doubling, capped at 30s) with jitter.
    private func sleepBackoff(attempt: Int) async {
        let base = min(0.5 * pow(2.0, Double(attempt - 1)), 30.0)
        let jitter = Double.random(in: 0...(base * 0.25))
        try? await Task.sleep(nanoseconds: UInt64((base + jitter) * 1_000_000_000))
    }
}
