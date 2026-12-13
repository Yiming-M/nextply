# Feasibility (first stage)

Results of the first-stage probes, run on 2026-12-13. Everything below marked **verified** was run on this Mac; anything else is labelled with why it was not.

## Environment

| Item | Value |
|---|---|
| Mac | Mac mini, Apple M6, 12 cores, 32 GB |
| macOS | 27.2.1 (`sw_vers` build 26B131) |
| Xcode | 27.2 (27B52), Swift 6.4.2 |
| XcodeGen | 2.49.1 |
| ArasanEmbedded | 1.8.0, exact pin (revision 7d19d338), Arasan upstream 0b3ed483, network `arasanv11-20261205.nnue` |
| SwiftChessTools | 1.5.0, exact pin (revision 782a52d2) |

Scope changed during this stage (see `Decisions.md`): Nextply is macOS only, so there is no iPadOS target and no iPad build or device test.

## 1. Project skeleton: verified

One XcodeGen-generated project (`project.yml` → `Nextply.xcodeproj`) with a single macOS app target and one local package, `Packages/NextplyKit`. Bundle ID `io.github.yiming-m.nextply`, display name Nextply, deployment target macOS 27, arm64 only.

```sh
xcodegen generate
xcodebuild -project Nextply.xcodeproj -scheme Nextply -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData build
xcodebuild -project Nextply.xcodeproj -scheme Nextply -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData build
```

Results:

- Debug and Release both build with no errors and no Swift compiler warnings.
- `codesign -dv` on the Release app shows `flags=0x10000(runtime)` (Hardened Runtime), team HDAN4H956L, signed with the Apple Development certificate. Developer ID signing and notarization are not set up yet; the development signature still carries `get-task-allow`, which an archive and Developer ID export removes.
- No App Sandbox; the only entitlement is the development `get-task-allow`. `Info.plist` has no camera, microphone or Photos usage strings.
- The Release app bundles the network: 35,217,152 bytes, SHA-256 `8c0299586f84a3366cbc7e1dd302fcc4faa9f3b238cee3aa5651f6e25400c635`, matching ArasanEmbedded's `Docs/Provenance.md`.

## 2. Engine (ArasanEmbedded): verified on this Mac

Integration: `ArasanUCIEngine` (an actor in NextplyKit) drives the embedded engine over UCI behind the small `ChessEngine` protocol. It starts the engine lazily, waits for `uciok` and `readyok` (10 s timeout), runs one search at a time, returns cumulative updates as an `AsyncThrowingStream`, stops the search when the consumer cancels, and shuts the engine down after an engine error or a search that overruns its time by 3 s. Scores are converted to White's point of view; lines with bound scores are skipped; every principal variation and best move is checked for legality against the searched position.

Facts about Arasan observed from its own output (not assumed from UCI convention):

- It offers `MultiPV` (1 to 10), `Hash` (default 32 MB) and `Threads`; ArasanEmbedded keeps one search thread and rejects changes.
- `stop` while idle produces no output; `stop` during a search produces exactly one `bestmove`. So a search sent after the previous `bestmove` cannot receive stale output, and no extra bookkeeping is needed.
- For a position with no legal moves it answers `bestmove 0000`. Nextply does not search such positions; it reports checkmate or stalemate itself.
- `go movetime 1000` finishes between 1.03 and 1.49 s (see timings); Arasan overshoots the time limit, so the 1-second budget is a budget, not a deadline.

Tests (`cd Packages/NextplyKit && swift test`): Swift Testing reports 31 tests in 4 suites passed; 30 ran and the opt-in timing test was skipped. 11 of them use the real engine. The engine tests are a legal best move and a legal multi-move principal variation from the start position; history sent as `position fen … moves …`; three lines with distinct legal first moves; a free queen taken; mate in one scored for White, and the mirrored mate scored for Black; the side being mated sees the opponent's mate; no search for a stalemate; a cancelled 30-second search stops (the whole test, including the next search on a different position, took 0.4 s) and none of its output reaches the next search; shutdown and restart; and shutdown during a search ending it with an error.

Timings on this Mac (`NEXTPLY_TIMING=1 swift test -c release --filter timing`, optimised build). "First line" is the time from the request to the first exact-scored line; "done" is the time to the final `bestmove`.

| Position | Budget, lines | First line | Done | Depth reached |
|---|---|---|---|---|
| Start, cold (engine start and network load included) | 1 s, 3 | 142 ms | 1,444 ms | 16 |
| Start | 1 s, 3 | 0 ms | 1,222 ms | 18 |
| Start | 250 ms, 1 | 0 ms | 296 ms | 16 |
| Italian, move 4 | 1 s, 3 | 0 ms | 1,228 ms | 18 |
| Italian, move 4 | 250 ms, 1 | 0 ms | 289 ms | 18 |
| Kiwipete | 1 s, 3 | 3 ms | 1,493 ms | 16 |
| Kiwipete | 250 ms, 1 | 1 ms | 271 ms | 18 |
| Middlegame | 1 s, 3 | 1 ms | 1,059 ms | 17 |
| Middlegame | 250 ms, 1 | 0 ms | 280 ms | 17 |
| Rook endgame | 1 s, 3 | 0 ms | 1,027 ms | 21 |
| Rook endgame | 250 ms, 1 | 0 ms | 279 ms | 19 |

The same run with an unoptimised Debug build (`swift test`, no `-c release`) reached depth 10 to 15 and took 625 ms to the first line on a cold start. Acceptance check 3 (first suggestion within 1 second of a confirmed position) is met for the engine part: a suggestion is on screen within milliseconds once the engine is running, and within 0.15 s from a cold start in an optimised build. The capture-to-confirmation part does not exist yet.

## 3. Chess rules (SwiftChessTools): verified, adopted

Evaluation: SwiftChessTools 1.5.0 is MIT licensed, has no dependencies beyond Apple frameworks, and builds from source. Its own ChessCore suite passed on this Mac: 229 tests, including 40 perft cases such as the start position to depth 4 (197,281 nodes), Kiwipete to depth 3, en passant and promotion positions (`swift test --filter ChessCoreTests` in a clone of v1.5.0, 90 s). Nextply therefore uses all three of its products: ChessCore (rules, FEN, SAN), ChessUCI (parsing engine output, White-relative scores) and ChessUI (board, arrows, evaluation bar). Nextply wrote no rules code of its own.

Nextply's own rules tests (`ChessRulesTests`, acceptance check 2), all passing: White castles kingside and Black castles queenside (king and rook squares, SAN `O-O` and `O-O-O`); no castling through an attacked square, out of check, or after the king has moved; en passant capture (`exd6`, captured pawn removed) and its expiry after one move; all four promotion choices offered; underpromotion to a knight with check (`a8=N+`) and capturing underpromotion to a rook (`axb1=R+`); check restricting the replies; fool's mate (`Qh4#`, checkmate, Black wins); stalemate (no legal moves, drawn).

## 4. Manual analysis path on the Mac: verified in the running app

The Analysis tab: board (SwiftChessTools ChessUI) where moves can be played for both sides, FEN input with validation, Undo, Flip board, New game. After every change the engine searches for 1 s with three lines. The suggestion shows SAN and squares with an arrow, the evaluation with its perspective spelled out ("+ means White is better"; mates as "Black mates in 1"), an evaluation bar, and the top three lines in SAN with move numbers. Finished games show the result instead of a suggestion.

Checked by driving the Debug app through the accessibility tree (Orca computer use, in the background):

- Start position: best move `d4` (`d2 → d4`), +0.57 at depth 10, three lines, search finished in 1.09 s.
- After playing e2–e4 on the board: "Black to move", best move `c5` (`c7 → c5`), +0.51, lines numbered `1... c5 2. Nf3 …`.
- FEN `3r2k1/5ppp/8/8/8/8/5PPP/6K1 b - - 0 1`: `Rd1#` (`d8 → d1`), "Black mates in 1", bar fully black.
- FEN after fool's mate: "Checkmate: Black wins", no search started.
- FEN `not a fen`: "Expected 6 FEN fields, found 3."
- `lsof -nP -i -a -p <pid>` while analysing: no network sockets.
- Not exercised in the app: promoting a pawn on the board, which uses ChessUI's built-in promotion picker (the rules themselves are covered by the tests in section 3).

![Start position](Images/analysis-start-position.png)

![Black mates in one](Images/analysis-black-mate-in-one.png)

## 5. Capture probe on the Mac: built; picker opens; frames not yet verified

What is built (Capture tab): Choose Window… presents `SCContentSharingPicker` (single window or single display, Nextply's own windows excluded). After a choice, an `SCStream` delivers video only (`capturesAudio = false`, no cursor) at most 10 frames per second, queue depth 3; each frame is copied out of the stream's buffer and only the newest one is handed to the UI. The preview accepts a drag to mark the board region; the cropped board is shown live with an 8×8 grid. Stop calls `stopCapture()`, releases the stream and the picker, and from then on counts any frame that still arrives ("after Stop" in the status line). If the system ends the stream (menu bar, closed window), the tab shows the error and releases everything.

What was run (2026-12-13, with Yiming's approval to take the foreground for this test):

- The test page `Fixtures/TestBoard/board.html` (original, offline, replays a short game every 2 s) was opened in Safari.
- Choose Window… was clicked. Nextply switched to "Choosing a window…", and Control Center showed its `WindowHighlightOverlay` windows: the system picker was up. **Verified.**
- Selecting the Safari window inside the picker could not be automated. Orca refuses to click a window covered by the overlay, a raw mouse-click script was blocked by the agent's permission rules, and Escape could not be delivered to the overlay. Nextply was quit to end the picker; Orca still reported one Control Center overlay window afterwards, and Yiming was asked to press Escape if a picker highlight is still visible.
- **Not verified:** frames arriving, the board-region crop, Stop releasing the stream, and whether a Screen Recording permission prompt appears. Nobody saw the screen, so the prompt question is open. The picker path should not need the Screen Recording permission on macOS 14 and later, but that is not confirmed here.

![Capture tab before choosing a window](Images/capture-idle.png)

Steps for Yiming to finish this probe (about 3 minutes):

1. Build and open the Debug app: see README, "Build and run".
2. `open -a Safari Fixtures/TestBoard/board.html` (from the repository root).
3. In Nextply, open the Capture tab and click Choose Window…. Note whether macOS asks for Screen Recording permission.
4. In the picker, click the Safari window. The status line should read "Capturing · W×H px · about 10 frames/s", and the preview should show the page with the moving board.
5. Drag on the preview from the board's top-left square corner to its bottom-right corner. The right column should show the board with the green grid on the square edges, updating every 2 s.
6. Optional, Debug only: click Record Board Frames, wait for a few moves, click Stop Recording, and check `Fixtures/Recorded/<date-time>/` for `session.json` and one PNG per distinct position.
7. Click Stop. The menu bar's screen-sharing indicator should disappear at once, and the status line should keep "0 after Stop".

## 6. Debug-only frame recorder: built, compiled out of Release (verified); not run

`FrameRecorder` exists only under `#if DEBUG`. It writes the board region of each frame as PNG into `Fixtures/Recorded/<date-time>/` (gitignored), skips a frame identical to the previous one, names files by frame number and milliseconds since recording began, and writes `session.json` with the source size and board region. The Release binary contains no `FrameRecorder` symbols and no `Fixtures/Recorded` path string (checked with `nm` and `strings`), against 192 symbols in the Debug build. It has not saved a real frame yet because the capture could not be completed (section 5).

## Blockers and open points

- The capture probe needs one manual run by Yiming (section 5); automation cannot drive the system picker.
- Release distribution (Developer ID certificate, notarization, dmg, Homebrew cask) is not set up.
- Window resizing during capture is not handled: the stream keeps the size chosen at the start and scales the window into it, so the normalised board region stays valid only if the window keeps its aspect ratio.
- The engine overshoots `movetime` by up to about 0.5 s; budgets should be chosen with that in mind.

## Next recommended step

Once the capture probe works on the test page, record one or two complete Duolingo games against Oscar with the Debug recorder (one as White, one as Black if possible), then build template calibration from the starting position and replay-test move recognition against those recordings.
