import ArasanEmbedded
import ChessCore
import ChessUCI
import Foundation
import Synchronization

/// The Arasan engine, embedded in-process through ArasanEmbedded and driven over UCI.
///
/// Arasan keeps process-wide state, so create one instance per process. The
/// engine starts on the first `analyse` call and after a `shutdown`.
public actor ArasanUCIEngine: ChessEngine {
    static let startupTimeout: Duration = .seconds(10)
    /// Extra time a search may take beyond its own time limit, or after `stop`,
    /// before the engine is treated as hung and shut down.
    static let grace: Duration = .seconds(3)

    private var engine: ArasanEngine?
    private var output: AsyncStream<String>.Continuation?
    /// Increments on every start and shutdown, so lines from an earlier engine session are ignored.
    private var session = 0
    private var startup: Task<Void, any Error>?
    private var teardown: Task<Void, Never>?
    private var sawUCIOK = false
    private var isReady = false
    private var readyWaiter: CheckedContinuation<Void, any Error>?
    private var options: Set<String> = []
    private var multiPV = 1
    private var active: ActiveSearch?
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    private let parser = UCIParser()
    private let network: URL

    /// - Parameter network: The NNUE network Arasan loads; by default the one
    ///   bundled with ArasanEmbedded.
    public init(network: URL = ArasanEngine.defaultNNUEURL) {
        self.network = network
    }

    public nonisolated func analyse(
        _ position: EnginePosition,
        limit: SearchLimit,
        lineCount: Int
    ) -> AsyncThrowingStream<AnalysisUpdate, any Error> {
        precondition(lineCount >= 1, "lineCount must be at least 1")
        // Updates are cumulative snapshots, so a slow consumer only needs the newest one.
        let (stream, continuation) = AsyncThrowingStream<AnalysisUpdate, any Error>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        let request = SearchRequest(position: position, limit: limit, lineCount: lineCount)
        continuation.onTermination = { termination in
            guard case .cancelled = termination else { return }
            request.cancelled.set()
            Task { await self.stopSearch(request.id) }
        }
        Task { await self.begin(request, continuation: continuation) }
        return stream
    }

    public func shutdown() async {
        let engine = self.engine
        self.engine = nil
        session += 1
        output?.finish()
        output = nil
        startup = nil
        sawUCIOK = false
        isReady = false
        options = []
        multiPV = 1
        resolveReady(.failure(EngineError.shutDown))
        if let search = active {
            active = nil
            search.deadline?.cancel()
            search.continuation.finish(throwing: EngineError.shutDown)
        }
        resumeIdleWaiters()
        if let engine {
            // ArasanEngine.stop() blocks through native teardown; keep it off this actor.
            let stopping = Task.detached { engine.stop() }
            teardown = stopping
            await stopping.value
        }
    }

    // MARK: Searching

    private func begin(
        _ request: SearchRequest,
        continuation: AsyncThrowingStream<AnalysisUpdate, any Error>.Continuation
    ) async {
        do {
            let legalMoves = Game(position: request.position.current).legalMoves
            guard !legalMoves.isEmpty else { throw EngineError.noLegalMoves }
            try await startIfNeeded()
            while active != nil {
                await withCheckedContinuation { idleWaiters.append($0) }
            }
            if request.cancelled.isSet {
                continuation.finish()
                return
            }
            guard let engine else { throw EngineError.shutDown }
            if request.lineCount != multiPV {
                guard options.contains("MultiPV") else { throw EngineError.unsupportedOption("MultiPV") }
                engine.sendCommand("setoption name MultiPV value \(request.lineCount)")
                multiPV = request.lineCount
            }
            engine.sendCommand(request.position.uciCommand)
            switch request.limit {
            case .moveTime(let time):
                engine.sendCommand("go movetime \(Self.milliseconds(time))")
            case .depth(let depth):
                engine.sendCommand("go depth \(depth)")
            }
            active = ActiveSearch(
                id: request.id,
                root: request.position.current,
                legalMoves: Set(legalMoves),
                continuation: continuation
            )
            if case .moveTime(let time) = request.limit {
                armDeadline(for: request.id, after: time + Self.grace)
            }
        } catch {
            continuation.finish(throwing: error)
        }
    }

    private func stopSearch(_ id: UUID) {
        guard var search = active, search.id == id, !search.stopRequested else { return }
        search.stopRequested = true
        active = search
        engine?.sendCommand("stop")
        armDeadline(for: search.id, after: Self.grace)
    }

    private func armDeadline(for id: UUID, after duration: Duration) {
        active?.deadline?.cancel()
        active?.deadline = Task {
            do {
                try await Task.sleep(for: duration)
            } catch {
                return
            }
            await self.deadlinePassed(for: id)
        }
    }

    private func deadlinePassed(for id: UUID) async {
        guard let search = active, search.id == id else { return }
        active = nil
        search.continuation.finish(throwing: EngineError.searchTimedOut)
        await shutdown()
    }

    private func finishActive(bestMove: Move?) {
        guard let search = active else { return }
        active = nil
        search.deadline?.cancel()
        if search.stopRequested {
            search.continuation.finish()
        } else if let bestMove, search.legalMoves.contains(bestMove) {
            search.continuation.yield(search.update(bestMove: bestMove))
            search.continuation.finish()
        } else {
            let text = bestMove?.description ?? "none"
            search.continuation.finish(throwing: EngineError.engineReported("bestmove \(text) is not legal here"))
        }
        resumeIdleWaiters()
    }

    private func resumeIdleWaiters() {
        let waiters = idleWaiters
        idleWaiters = []
        for waiter in waiters {
            waiter.resume()
        }
    }

    // MARK: Engine lifecycle

    private func startIfNeeded() async throws {
        let startup: Task<Void, any Error>
        if let existing = self.startup {
            startup = existing
        } else {
            startup = Task { try await self.start() }
            self.startup = startup
        }
        try await startup.value
    }

    private func start() async throws {
        await teardown?.value
        session += 1
        let session = self.session
        let (lines, output) = AsyncStream<String>.makeStream()
        self.output = output
        Task {
            for await line in lines {
                self.receive(line, session: session)
            }
        }
        var link: URL?
        defer {
            if let link { try? FileManager.default.removeItem(at: link) }
        }
        do {
            link = try Self.linkWithoutWhitespace(to: network)
            let engine = ArasanEngine(configuration: .init(nnueURL: link ?? network)) { line in output.yield(line) }
            self.engine = engine
            try engine.start()
            // Arasan loads the network on `isready`, so the link is not needed after `readyok`.
            try await waitUntilReady()
        } catch {
            await shutdown(ifSession: session)
            throw error
        }
    }

    private func waitUntilReady() async throws {
        if isReady { return }
        let timeout = Task {
            do {
                try await Task.sleep(for: Self.startupTimeout)
            } catch {
                return
            }
            self.resolveReady(.failure(EngineError.startupTimedOut))
        }
        defer { timeout.cancel() }
        try await withCheckedThrowingContinuation { readyWaiter = $0 }
    }

    private func resolveReady(_ result: Result<Void, any Error>) {
        guard let waiter = readyWaiter else { return }
        readyWaiter = nil
        waiter.resume(with: result)
    }

    // MARK: Engine output

    private func receive(_ line: String, session: Int) {
        guard session == self.session else { return }
        if line.hasPrefix("info string ArasanEmbedded error") {
            fail(EngineError.engineReported(line))
            return
        }
        switch parser.parse(line) {
        case .uciOK:
            sawUCIOK = true
        case .option(let option):
            options.insert(option.name)
        case .readyOK:
            if sawUCIOK, !isReady {
                isReady = true
                resolveReady(.success(()))
            }
        // A search is sent only after the previous one's bestmove has arrived,
        // and Arasan sends nothing for a stop while idle, so all search output
        // belongs to the active search.
        case .info(let info):
            record(info, line: line)
        case .bestMove(let best):
            finishActive(bestMove: best.move)
        default:
            break
        }
    }

    private func record(_ info: UCIInfoLine, line: String) {
        // Bound scores (lowerbound/upperbound) are interim; the next exact line replaces them.
        guard var search = active, !search.stopRequested, info.scoreBound == .exact,
              let score = info.score, let depth = info.depth, !info.principalVariation.isEmpty
        else { return }
        guard Self.isLegalLine(info.principalVariation, from: search.root) else {
            fail(EngineError.engineReported("principal variation is not legal here: \(line)"))
            return
        }
        let rank = info.multipv ?? 1
        search.lines[rank] = AnalysisLine(
            rank: rank,
            depth: depth,
            score: score.whiteRelative(sideToMove: search.root.state.turn),
            moves: info.principalVariation
        )
        active = search
        search.continuation.yield(search.update(bestMove: nil))
    }

    /// Fails the running search and any pending startup, then shuts the engine
    /// down, because its state is no longer known.
    private func fail(_ error: EngineError) {
        resolveReady(.failure(error))
        if let search = active {
            active = nil
            search.deadline?.cancel()
            search.continuation.finish(throwing: error)
        }
        let session = self.session
        Task { await self.shutdown(ifSession: session) }
    }

    private func shutdown(ifSession session: Int) async {
        guard session == self.session else { return }
        await shutdown()
    }

    // MARK: Helpers

    /// Arasan reads the `NNUE file` option only up to the first whitespace, so it
    /// cannot open a network whose path has a space (the app in a folder such as
    /// "My Apps"). Such a network gets a symbolic link in the temporary
    /// directory, whose path has none; nil when the network's own path will do.
    private static func linkWithoutWhitespace(to network: URL) throws -> URL? {
        guard network.path.contains(where: \.isWhitespace) else { return nil }
        let link = FileManager.default.temporaryDirectory.appending(path: "Nextply-\(UUID().uuidString).nnue")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: network)
        return link
    }

    private static func milliseconds(_ duration: Duration) -> Int64 {
        let (seconds, attoseconds) = duration.components
        return seconds * 1000 + attoseconds / 1_000_000_000_000_000
    }

    private static func isLegalLine(_ moves: [Move], from position: Position) -> Bool {
        let game = Game(position: position)
        for move in moves {
            guard game.legalMoves.contains(move) else { return false }
            game.apply(move: move)
        }
        return true
    }
}

private struct SearchRequest: Sendable {
    let id = UUID()
    let position: EnginePosition
    let limit: SearchLimit
    let lineCount: Int
    /// Set when the consumer stops listening, possibly before the search has started.
    let cancelled = CancellationFlag()
}

private final class CancellationFlag: Sendable {
    private let value = Atomic<Bool>(false)

    func set() {
        value.store(true, ordering: .sequentiallyConsistent)
    }

    var isSet: Bool {
        value.load(ordering: .sequentiallyConsistent)
    }
}

private struct ActiveSearch {
    let id: UUID
    let root: Position
    let legalMoves: Set<Move>
    let continuation: AsyncThrowingStream<AnalysisUpdate, any Error>.Continuation
    let startedAt = ContinuousClock.now
    var lines: [Int: AnalysisLine] = [:]
    var stopRequested = false
    var deadline: Task<Void, Never>?

    func update(bestMove: Move?) -> AnalysisUpdate {
        AnalysisUpdate(
            lines: lines.keys.sorted().compactMap { lines[$0] },
            bestMove: bestMove,
            elapsed: startedAt.duration(to: .now)
        )
    }
}
