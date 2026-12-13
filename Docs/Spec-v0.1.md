# ChessLens — Project Specification & Implementation Brief

- **Version:** 0.1
- **Date:** 2026-12-12
- **Status:** Approved technical direction; implementation and device feasibility validation pending
- **Audience:** Coding agent / software engineer
- **Working name:** ChessLens (availability and trademark not yet checked)

## 1. Project objective

Build a native, offline, read-only visual chess analysis assistant for macOS, iPadOS and iOS. The user plays chess in a separate app or website (initially Duolingo Chess against Oscar), while ChessLens observes the user-authorised screen capture, reconstructs the live chess position and move history, and uses a local chess engine to recommend the best next move and potential continuation lines.

The user always performs their own moves in the source application. ChessLens must never control another application, send moves to it, simulate clicks or touches, or automatically play on the user's behalf. The product is intended for AI-opponent practice, permitted analysis and learning, not assistance in games against human opponents where engine assistance is prohibited.

The intended final distribution is the App Store / Mac App Store. Design with sandboxing, privacy, permissive dependencies and maintainability in mind from day one, but do not implement payments or submission infrastructure in the MVP.

### Success scenario

1. The user opens Duolingo Chess and starts a game against Oscar.
2. The user opens ChessLens alongside it and authorises screen capture.
3. ChessLens locates the chessboard (manual selection is acceptable initially) and identifies the player's colour and starting state, asking the user if ambiguous.
4. ChessLens continuously tracks both sides' moves and displays a synchronised internal board.
5. When it is the player's turn, the app displays a best-move arrow, move notation, evaluation and candidate continuations computed locally.
6. The player chooses and executes their own move in Duolingo; ChessLens updates automatically, including after Oscar's reply.
7. The user can pause or stop capture at any point, without disrupting the original game.

## 2. Scope and non-goals

### Required platforms and capture scenarios

| Platform | Source | Priority | Initial implementation |
|---|---|---|---|
| macOS | Duolingo website in Safari/Chrome | P0 | ScreenCaptureKit window or display capture |
| macOS | iPhone Mirroring showing native Duolingo | P0 feasibility, P1 integration | ScreenCaptureKit, subject to actual capture availability |
| iPadOS | Duolingo native app or website beside ChessLens | P0 feasibility, P1 integration | System-authorised full-display capture, crop source board |
| iOS | Side-by-side layout on iPhone Duo, where supported | P1 | Reuse iOS target, verify multitasking and capture on actual device |

P0 is the MVP gate; P1 is a supported-product milestone. Do not claim support for a capture source merely because it compiles. Verify actual frames and sustained operation on the relevant OS/device. Ordinary iPhone models may not support the desired two-app layout; provide standalone position analysis if practical, but do not attempt to circumvent OS multitasking restrictions.

### Explicitly out of scope

- Web app, Electron, browser extensions, Duolingo private API, React/DOM introspection, network interception or account integration.
- Auto-play, synthetic input, Accessibility-based control, overlays drawn inside other apps, automation of Duolingo progress, or assistance in prohibited human-versus-human play.
- Training or fine-tuning a chess decision model, reinforcement learning, remote inference, cloud backend, subscriptions, user accounts, advertising or telemetry.
- Supporting all chessboard themes, puzzle modes, chess variants or physical boards in the first release. Standard 8×8 chess only; prioritise complete games from the normal starting position.

## 3. Product and UI requirements

Use native SwiftUI and a shared feature implementation, adapting layout to window size rather than forking the product per device. Use system controls, light/dark appearances, Dynamic Type where applicable and VoiceOver labels. The application must work when it occupies a narrow portion of the screen.

### Main analysis workspace

- Capture toolbar: Start/Stop/Pause, source selection, board-region selection/reselection, clear live capture and tracking status.
- Internal board: render the last confirmed position, with coordinates and orientation matching the source where possible; allow a manual flip. Show the last observed move and recommended move using distinguishable colours/arrows.
- Best move: SAN plus explicit origin/destination squares (e.g., `Nf3`, `g1 → f3`), especially useful for beginners. Clearly distinguish analysis from observed moves.
- Evaluation: centipawn or mate score, evaluation bar with an explicit perspective; no fabricated precision or win probabilities.
- Candidate moves: top three when the engine supports them, with evaluation and principal variation (PV). Show a single best move promptly while deeper analysis runs.
- History: both players' observed moves in SAN, associated ply numbers and colour; highlight latest observed move. Indicate unknown history rather than inventing moves.
- Recovery: visibly indicate ambiguous position, board not found, capture interrupted or engine unavailable. Provide manual correction of board position, player colour, side to move and other necessary state. Suppress stale or uncertain recommendations.
- Standalone analysis: manual position setup and FEN import; PGN import/export for verified game histories. This also provides a self-contained demo for App Review without a third-party login.

On wide macOS windows, place board and analysis side-by-side. On narrow iPad/iPhone windows, use a vertically stacked, compact layout with next move immediately visible. No in-source-app overlay. What-if analysis and PGN replay are follow-up features: if implemented, isolate hypothetical branches from the live state and label them clearly.

## 4. Architecture

```mermaid
flowchart TD
    A[User-authorised Screen Capture] --> B[Board Region and Grid]
    B --> C[Square Recognition / Frame Difference]
    C --> D[Temporal State Tracker + Legal Move Constraints]
    D --> E[Confirmed Game State + Move History]
    E --> F[Analysis Controller]
    F --> G[Embedded Caissa NNUE + Search]
    G --> F
    E --> H[SwiftUI Workspace]
    F --> H
```

Keep capture, visual recognition, chess logic, tracking, engine and UI separate. No dependency on the source application's internal implementation. Use Swift concurrency with bounded queues, backpressure and latest-frame processing. UI changes occur on the main actor; image processing and engine searches do not block it.

Suggested repository organisation (adapt to existing repository conventions):

```text
ChessLens/
  App/                        # SwiftUI app entry points and composition
  Packages/
    CaptureCore/              # Shared capture interface, platform adapters
    BoardVision/              # ROI, grid, visual recognition, profiles
    ChessDomain/              # Game state, legal rules, notation, history
    StateTracking/            # Temporal inference, reconciliation, recovery
    EngineCore/               # Engine protocol, native wrapper, UCI parser
    AnalysisCore/             # Search scheduling, evaluation and PV
    ChessUI/                  # Shared board and analysis views
  ThirdParty/                 # Pinned native dependencies and weight provenance
  Tests/                      # Unit, integration, replay and regression tests
  Fixtures/                   # Synthetic/licensed, non-private test captures
  Docs/                       # Architecture, validation, privacy, decisions
  README.md
  THIRD_PARTY_NOTICES.md
```

Use a small number of modules where convenient; do not create empty packages or abstractions merely to mirror this example.

### Data contracts

Use typed, immutable snapshots and monotonically increasing position revisions. The following is illustrative pseudocode, not a mandatory exact API:

```swift
protocol CaptureSource {
    func start() async throws
    func stop() async
    // Bounded async stream or equivalent, with timestamp and source geometry.
}

struct BoardObservation {
    let timestamp: TimeInterval
    let squares: [SquareEvidence] // 64 entries in canonical board coordinates
    let orientation: BoardOrientation?
    let geometry: BoardGeometry
}

struct GameSnapshot {
    let revision: UInt64
    let position: ChessPosition
    let initialPosition: ChessPosition?
    let observedMoves: [ChessMove]
    let playerColor: ChessColor?
    let historyCompleteness: HistoryCompleteness
    let trackingStatus: TrackingStatus
}

protocol ChessEngine {
    func analyse(_ position: EnginePosition, limits: SearchLimits) async throws -> AnalysisResult
    func stop() async
}
```

Separate board observations (piece placement only) from complete chess state. `ChessPosition` must represent or explicitly flag unknown side-to-move, castling rights, en-passant rights and move counters. An engine-ready position must have these resolved or use a clearly labelled user-approved assumption; do not represent guessed information as observed. FEN alone cannot encode the repetition history; retain starting position and actual ordered moves, and pass them to the engine when available.

## 5. Screen capture

Use Apple's public ScreenCaptureKit APIs only. For iOS/iPadOS, use the system content-sharing picker with full-display capture; the official sample requires iOS 27+. For macOS, prefer a user-selected window or display and exclude the ChessLens window where the public API permits. Always stop processing if capture is revoked or the source becomes unavailable.

- Initial OS deployment target: macOS 27 / iPadOS 27 / iOS 27; avoid a legacy ReplayKit implementation unless explicitly requested. Use a compatible Xcode/Swift toolchain installed on the development host.
- Capture only after explicit user action. Use video frames, not audio or microphone. Do not request camera, microphone or Photos permissions for the live feature. Verify the exact entitlement, background mode and picker requirements against the current SDK; do not copy unrelated permissions from Apple's recording sample.
- Crop to the user-selected board region immediately, discard unrelated frame content, and avoid storing or uploading screen images. Avoid self-capture feedback: keep ROI separate from ChessLens's own rendered board; suspend when the selected source becomes obscured or ambiguous.
- Suggested starting rate: 10 FPS capture, adjustable according to actual move animations, missed transitions, power and platform capabilities. Use actual frame timestamps, discard stale frames and cap buffers.
- Handle Retina scale, pixel-buffer orientation, colour space, window resize, changes to display resolution, split-view resize, device rotation and foreground/background state.
- Show a persistent capture indicator and a one-action Stop button. On stopping, release the stream, queued frames and engine work. App lifecycle and system capture stop must be handled cleanly.
- iPhone Mirroring and cross-app capture are feasibility gates: a black/blank/protected window is a limitation, not a reason to bypass platform controls. Document supported sources and provide manual input fallback if unavailable.

## 6. Computer vision: board localisation and piece recognition

### 6.1 MVP localisation

Allow the user to select the outer 8×8 chessboard (excluding coordinate labels) from a capture preview. Normalise the selected ROI to a square image, subdivide into 64 equal cells, and map to canonical a1–h8 coordinates. Permit orientation selection and recalibration. Store only non-sensitive configuration if useful; invalidate ROI on geometry changes or failed checks.

For automatic localisation later, evaluate alternating-square patterns, grid geometry, boundaries, colour/edge evidence and board-size constraints. Verify that the candidate is the source board, not ChessLens's internal board. Do not prioritise fully automatic detection over reliable tracking in the initial prototype.

### 6.2 MVP piece recognition

Each square has 13 possible labels: empty, six white piece types, six black piece types. Start without neural-network training. Use normalized template/feature similarity and frame difference, taking backgrounds, scaling, move highlights and selection indicators into account. Consider luminance/gradient or masked foreground features to reduce sensitivity to background changes. Use Core Image/Accelerate or simple native image processing; no Python runtime in the app.

Acquire template samples from the user's own standard starting position during calibration, where pieces have known identities, or use appropriately licensed assets. Handle different source rendering profiles (web vs native), orientation and light/dark boards independently if needed. Treat uncalibrated or ambiguous themes as unsupported until verified. Do not bundle proprietary Duolingo art without permission. Similarity scores are not calibrated probabilities unless calibration is performed; use confidence thresholds/margins validated against replay fixtures.

When recognition confidence is low or an animation/drag is in progress, do not commit a move. Wait for a stable observation. A transient empty square, selection glow, drag preview, promotion menu or animated piece should not mutate the game.

### 6.3 Future visual model (only if evidence warrants)

Investigate commercially compatible existing recognition models before training one. If templates are insufficient across themes, use a small 13-class CNN (e.g., MobileNetV3-Small or custom tiny CNN), deployed with Core ML. Train/evaluate using licensed or synthetic rendered chessboard samples, with variation in scale, compression, backgrounds, highlights and styles. Split evaluation by theme/source/session to avoid leakage. No foundation model or VLM is needed by default. Compare full-board accuracy, move accuracy, latency, memory and energy against the template baseline before adopting it.

## 7. Temporal chess state tracker

This is the critical reliability component. Do not feed independent screenshot classifications directly into the engine. Maintain a verified internal game state and use legal move generation to constrain interpretation of subsequent observations.

Given confirmed state `S_t`, enumerate legal moves `m` and their resulting boards `B(T(S_t,m))`. Score each candidate using the visual evidence of all 64 cells (or a combination of changed-square evidence and global consistency). A possible scoring function is:

```text
score(m) = sum_i log P_i(B_i(T(S_t,m)))
```

Use calibrated probabilities only when available; template scores may require a different normalized distance or similarity metric. Compare with the no-move hypothesis as well. Accept a candidate only after stability, an absolute confidence criterion and a margin over alternatives. The best-ranked legal move is not necessarily a valid observation. Tune thresholds with annotated replay data rather than guessing production values.

### Tracking behaviour

1. Initialise from the normal starting position when confirmed. Establish source board orientation and player colour independently; a flipped board does not change whose turn it is.
2. Generate legal next states, compare observations and commit only a uniquely supported transition. Append its move to the actual history and increment revision.
3. If the user move and Oscar reply occur between captured stable frames, attempt bounded two-ply reconciliation. Commit both moves only if the sequence is sufficiently supported and unambiguous. Otherwise request resynchronisation; do not silently choose an arbitrary sequence.
4. Treat no change, animations, obscured board, pop-ups and capture gaps as non-events or uncertainty. Detect new games, restarts and unexpected board jumps; require confirmation when appropriate.
5. Support castling, en passant, promotions including underpromotion, captures, checks, mate, stalemate, draw/repetition and halfmove counters. Avoid writing a new rules library if a suitable validated permissively licensed one is available.
6. Maintain a distinction between `synchronised`, `waitingForStableFrame`, `ambiguous`, `lost`, `paused` and `ended` (names illustrative). Do not keep displaying an apparently current suggestion when tracking is lost.
7. Mid-game attach: piece placement may be recoverable but prior moves, castling rights, en-passant and counters cannot always be inferred. Ask for side-to-move and relevant state or accept user-supplied FEN/PGN. Mark history partial, and never invent the opponent's or user's past moves.

The user may correct the internal board or restart tracking. Corrections create an explicit resync boundary; history before/after must not be joined as a verified full game unless actually validated.

## 8. Chess engine: pretrained Caissa 2.0

Use official Caissa 2.0 engine code and its matching pretrained NNUE network. No retraining, reinforcement learning, distillation, fine-tuning or model conversion is required. Caissa combines integer-quantized neural evaluation with efficient Alpha-Beta/PVS-style search and ARM NEON support. Run on the CPU, not Core ML or a remote server.

- Pin the exact release/commit, matching network file and checksums. Bundle the network with the app; ensure runtime paths work in the sandbox. Do not download weights on first launch or depend on network access at runtime.
- Use C++ with Swift/C++ interop or a thin Objective-C++/C ABI wrapper. Validate in-process embedding and ARM64 compilation on macOS and actual iOS/iPadOS hardware. Do not spawn a subprocess on mobile. Avoid process-global exit calls, unsafe stdio redirection or CLI assumptions in the app integration.
- Prefer an engine-independent UCI abstraction; support handshake, readiness, options, `position`, `go`, `stop`, `info` and `bestmove` semantics. Verify actual supported options from engine output; do not assume a feature solely from UCI convention.
- Prefer `position startpos moves ...` or `position fen <initial-fen> moves ...` where verified history exists, not just the latest FEN. Keep score perspective explicit and parse centipawn vs mate, bounds, depth, MultiPV and legal PV moves.
- Use asynchronous searches with cancellation, serialized engine lifecycle, request IDs and revision checks. Ignore any output belonging to a previous position or cancelled search. Handle engine error, timeout, terminal states and resource pressure.
- Use one engine instance initially; avoid continuous pondering. Start analysis after a confirmed state change, stop on capture pause/stop or when the position becomes uncertain. Prioritise the user's turn; optionally show evaluation for both turns without recommending a move for the wrong side.

Initial experimental parameters (not benchmark results):

| Mode | Threads | Hash | MultiPV | Search budget |
|---|---:|---:|---:|---:|
| Fast | 1 | 16 MiB | 1 | 250 ms |
| Balanced (default) | 2 | 32 MiB | 3 | 1 s |
| Deep | 4 | 128 MiB | 3 | 5 s |

On a new confirmed player-turn position, aim to show a legal first suggestion promptly and refine it within the selected budget. A separate short pass followed by MultiPV is acceptable if measured to improve responsiveness. MultiPV lines are engine-estimated continuations assuming strong play by both sides, not a prediction of Oscar's actual next move. A timed search is a budget, not a fixed depth or guaranteed strength.

### Fallback and reference

- Arasan with ArasanEmbedded is the preferred fallback if Caissa requires significant mobile porting effort. It has an existing in-process Swift package, with permissively licensed bundled engine/network according to its documentation.
- SwiftChessTools is a candidate MIT-licensed library for chess rules, notation and board UI. Validate its rules, version, dependencies and asset notices before use.
- Stockfish may be used as a separate development benchmark if desired, but do not link or distribute it in the commercial app target by default (GPL obligations). Do not silently switch the production engine; document the rationale, validation and effect on licensing.

## 9. Implementation milestones

### M0 — Feasibility and risk retirement

Before building a polished UI, run independent minimal probes:

- **Capture:** macOS browser window; macOS iPhone Mirroring window; iPadOS native Duolingo alongside app; iPhone Duo if hardware and layout are available. Use official permission UI. Record pass/fail, OS/device, whether actual chessboard frames are visible, behaviour on resize/stop, and any API limitation. If hardware is unavailable, mark *not tested*; do not claim success from simulator/build-only tests.
- **Engine:** compile pinned Caissa and weights for macOS ARM64 and iOS/iPadOS; load model in an in-process test host, check UCI, return legal best moves and PV on known positions, stop/restart safely. Benchmark on an actual mobile device. If blocked, try ArasanEmbedded without entangling the capture work.
- **Rules/vision:** capture or construct a short replay of a standard game (with permission), calibrate templates from initial state, recover both sides' moves and compare against manually annotated truth.

Deliver `Docs/Feasibility.md` with commands, versions, results, blockers and the next recommended step. Continue independent implementation work where possible even if a device is unavailable; do not bypass failed platform restrictions.

### M1 — macOS working MVP

Implement source picker, manual ROI, board calibration, 13-class recognition, confirmed state tracking, engine integration, compact board with arrow/evaluation/top-three/PV/history, pause/stop, error recovery, manual position setup and FEN import. Test real browser games against Oscar. Keep the app usable without any third-party account via manual/demo positions.

### M2 — Mobile and additional sources

Port capture adapter and responsive layout to iPadOS, verify alongside Duolingo and validate performance/power. Integrate iPhone Mirroring only if capture probe passed. Adapt iOS target to supported iPhone Duo multitasking layout; test actual device if available. Reuse all engine, vision and tracking code. Add PGN import/export for verified histories.

### M3 — Reliability and release readiness

Improve localisation, source/profile calibration, recovery, accessibility, tests, privacy disclosures and third-party licence notices. Evaluate what-if analysis and replay as optional additions. Prepare a self-contained review/demo workflow and truthful store description. Check naming availability and applicable third-party terms; do not submit the app or set up paid features without the project owner's instruction.

## 10. Testing and acceptance criteria

Targets below are proposed engineering gates, not measured results. Record devices, OS, build, test fixture, sample size and timing definitions. Use automated tests plus real-device manual smoke tests.

| Area | MVP acceptance / target |
|---|---|
| Capture | Browser game frames continuously available; start/stop and permission refusal handled; no unexpected audio capture or disk recordings |
| Recognition | Report per-square and exact-board accuracy on held-out frames; target ≥99% exact-board recognition on stable in-scope frames after calibration |
| Tracking | Target ≥99% exact move-sequence recovery over annotated in-scope replay transitions; no silently wrong committed state in acceptance fixtures; ambiguous cases visibly flagged and recoverable |
| Special moves | Deterministic tests for both castling directions, en passant, all promotions, checks, mate, stalemate, restart, captures and repetition/history |
| Missed frames | Test skipped user+opponent move pairs, ambiguous two-ply paths, animation and occlusion; do not invent history |
| Engine | Valid legal moves/PV, matching scores and position revision, correct handling of terminal positions, cancellation and timeout; offline loading |
| Responsiveness | Suggested target: first legal hint within 1 s of a confirmed position; report p50/p95 capture-to-confirm and confirm-to-first-hint separately. Balanced search budget starts at 1 s |
| Resource use | Measure CPU, peak RSS, thermal state, battery/power where available; report 15–30 min play session behaviour and adapt settings if needed |
| End-to-end | At least 10 complete annotated standard games across validated sources, including human-selected non-optimal moves and recovery events; report coverage, failures and Oscar outcomes separately |
| Privacy | No screen recordings or raw frame persistence by default, no network dependency at runtime, no credentials, no input simulation |
| Release build | App sandbox/build settings, dependency licences and asset provenance verified; test manual analysis without Duolingo |

Avoid claiming a perfect tracker or guaranteed victory over Oscar. A win is a useful demo outcome, not a substitute for correct state tracking and legal engine output. Include synthetic fixtures for rare chess states so the end-to-end game count is not the only test coverage.

## 11. Privacy, distribution and third-party compliance

- Explicit user consent before capture; visible active-capture indicator and immediate stop control. Follow Apple App Review Guidelines, including 2.5.14 and applicable third-party content/service rules (including 5.2.2 where relevant).
- Capture/analysis is local and transient. No accounts, credentials, analytics, screenshots sent to a server, or default image/recording persistence. Do not put raw screen frames into crash logs. Persist only user-requested chess data and non-sensitive settings. Test fixtures from real captures must be permissioned and free of unrelated personal content; prefer synthetic fixtures in the repository.
- No private APIs, injected code, unsupported entitlements or interaction with another app's controls. Never circumvent protected content or capture restrictions.
- Use original or appropriately licensed UI assets and generic product branding; Duolingo and Oscar are initial compatibility examples, not affiliated products. Verify applicable terms/permissions before public distribution. Screen capture reduces private-interface dependence but does not guarantee third-party authorisation or App Store approval. Limit live recommendations to permitted practice/AI-opponent contexts, with clear user-facing fair-play guidance. No assumption that the app can automatically distinguish all human opponents from AI opponents.
- Preserve MIT and other required notices for all dependencies, NNUE weights, assets and bundled native code. Audit transitive dependencies and provenance. Do not copy GPL code from reference projects into a closed-source release target.
- Do not create subscriptions, paid tiers, App Store records, deploy releases or publish code without explicit owner instruction. The working name and pricing are deferred.

## 12. Coding agent execution instructions

1. Inspect the existing repository/workspace, installed Xcode/SDK and target device availability; avoid destructive changes. If empty, initialise a minimal native SwiftUI multi-platform project. Use available Apple-silicon Mac tooling for builds; if mobile devices/signing are unavailable, explicitly record which validation is blocked.
2. Read the upstream references below. Pin dependency versions and network identity, record licences, and prefer reuse of suitable permissively licensed components. Do not copy incompatible code or copyrighted visual assets.
3. Perform M0 probes first (independent probes may run in parallel). Report evidence rather than asserting compatibility from a README. Begin M1 incrementally with an isolated manual-board/engine path, then connect capture and tracking.
4. Keep code simple and production-oriented: typed models, unit tests, explicit errors, asynchronous cancellation, bounded resources and no fake analysis results in the actual application. Mock engines/frames are permitted only in previews and tests and must be labelled.
5. Maintain a README with exact build/run/test steps, supported devices/sources, limitations, privacy behaviour and troubleshooting. Add `Docs/Feasibility.md`, architecture notes, benchmark/test results and a third-party notices file. Keep test assets and local build secrets out of version control as appropriate.
6. Make reasonable implementation decisions within this specification without asking the owner about every minor detail. Record material deviations (engine substitution, unsupported capture source, dependency licensing, changes to public scope). Do not assume or request access to user accounts or submit anything externally.
7. Return a concise implementation report with working features, actual tests and commands, measured results, known limitations, untested cases, and the next concrete development tasks. Do not claim an App Store-ready product before release and review gates are evaluated.

## 13. Upstream references

Checked 2026-12-12; verify exact SDK and dependency versions at implementation time.

- Apple ScreenCaptureKit: https://developer.apple.com/documentation/screencapturekit
- Apple iOS 27 capture sample: https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios
- Apple App Review Guidelines: https://developer.apple.com/app-store/review/guidelines/
- Caissa engine: https://github.com/Witek902/Caissa
- Caissa releases: https://github.com/Witek902/Caissa/releases
- Caissa official pretrained networks and MIT licence: https://github.com/Witek902/Caissa-Nets
- SwiftChessTools: https://github.com/Trickfest/SwiftChessTools
- ArasanEmbedded: https://github.com/Trickfest/ArasanEmbedded
- SwiftChessDemo (reference only; avoid its default GPL-linked distribution configuration): https://github.com/Trickfest/SwiftChessDemo
- Stockfish (optional development-only benchmark): https://github.com/official-stockfish/Stockfish
- Knightlingo (reference for visual feasibility only; GPL, do not copy code into a closed-source product): https://github.com/swarnimbandekar/knightlingo

## 14. Decisions and open questions

**Confirmed:** native Apple apps; screen capture + computer vision only for live external state; read-only hints; pretrained local chess engine (Caissa preferred); no web app, private API, auto-play or cloud inference; App Store as intended distribution.

**Provisional defaults, owner can change:** ChessLens working name; OS 27 deployment baseline; macOS-first delivery; closed-source-compatible dependency policy; manual ROI and zero-training template baseline first; top-three PV and 1-second balanced budget; no monetisation in MVP.

**Evidence still required:** actual iPhone Mirroring and iPadOS/iOS split-screen capture; Caissa 2.0 in-process build on actual mobile hardware; recognition robustness across Duolingo rendering profiles; mobile performance and battery/thermal behaviour; market demand, name availability and applicable distribution permissions. None of these is established by this document alone.

**Start implementation now with M0.** No further product decisions are required to begin the feasibility probes and macOS prototype.
