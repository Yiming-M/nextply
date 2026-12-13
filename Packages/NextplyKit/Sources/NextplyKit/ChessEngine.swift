import ChessCore
import ChessUCI

/// A chess engine that analyses one position at a time.
///
/// `analyse` returns a stream of cumulative snapshots for one search. The last
/// snapshot carries the engine's `bestMove`; the stream then finishes. Cancelling
/// the task that iterates the stream stops the search, and nothing from a
/// stopped search is delivered afterwards. Searches run one after another: a new
/// search starts only once the previous one has ended.
public protocol ChessEngine: Sendable {
    func analyse(
        _ position: EnginePosition,
        limit: SearchLimit,
        lineCount: Int
    ) -> AsyncThrowingStream<AnalysisUpdate, any Error>

    /// Stops any search and releases the engine. A later `analyse` starts it again.
    func shutdown() async
}

/// How long one search may run.
public enum SearchLimit: Sendable, Equatable {
    case moveTime(Duration)
    case depth(Int)
}

/// One candidate line from a MultiPV search.
public struct AnalysisLine: Sendable, Equatable {
    /// 1 for the engine's preferred line, 2 for the next, and so on.
    public let rank: Int
    public let depth: Int
    /// Exact score from White's point of view: positive centipawns favour White,
    /// and a mate names the side that delivers it.
    public let score: UCIWhiteScore
    /// Principal variation, starting with this line's first move in the searched position.
    public let moves: [Move]

    public init(rank: Int, depth: Int, score: UCIWhiteScore, moves: [Move]) {
        self.rank = rank
        self.depth = depth
        self.score = score
        self.moves = moves
    }
}

/// A snapshot of one search in progress or finished.
public struct AnalysisUpdate: Sendable, Equatable {
    /// The latest line for each rank, best first.
    public let lines: [AnalysisLine]
    /// The engine's final choice. Set only on the last update of a search.
    public let bestMove: Move?
    /// Time since the search command was sent.
    public let elapsed: Duration

    public init(lines: [AnalysisLine], bestMove: Move?, elapsed: Duration) {
        self.lines = lines
        self.bestMove = bestMove
        self.elapsed = elapsed
    }
}

public enum EngineError: Error, Equatable, Sendable {
    /// The position has no legal moves (checkmate or stalemate), so there is nothing to search.
    case noLegalMoves
    /// The engine did not finish its UCI handshake in time.
    case startupTimedOut
    /// A search did not end (with `bestmove`) in time; the engine was shut down.
    case searchTimedOut
    /// The engine does not offer a UCI option this request needs.
    case unsupportedOption(String)
    /// The engine reported an error; the text is the engine's own.
    case engineReported(String)
    /// The engine was shut down while this search was waiting or running.
    case shutDown
}

/// Why the engine gave no analysis, kept as data so the app can put it in words.
public enum EngineProblem: Sendable {
    /// The game could not be set up for the engine, which only a bug causes; the rules library's reason.
    case positionRejected(String)
    /// The search failed with one of the engine's own errors.
    case engine(EngineError)
    /// The search failed with another error; its description.
    case other(String)

    public init(searchError error: any Error) {
        self = (error as? EngineError).map(Self.engine) ?? .other("\(error)")
    }
}
