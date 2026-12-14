# Feasibility

Results of the first-stage probes and the second stage (recognition and tracking), run on 2026-12-13. Everything below marked **verified** was run on this Mac; anything else is labelled with why it was not.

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

## 5. Capture probe on the Mac: verified by Yiming

What is built: Choose Window… presents `SCContentSharingPicker` (single window or single display, Nextply's own windows excluded). After a choice, an `SCStream` delivers video only (`capturesAudio = false`, no cursor) at most 10 frames per second, queue depth 3; each frame is copied out of the stream's buffer and only the newest one is handed to the UI. The preview accepts a drag to mark the board region. Stop calls `stopCapture()`, releases the stream and the picker, and from then on counts any frame that still arrives. If the system ends the stream (menu bar, closed window), the app shows the error and releases everything. Since stage 2 this lives in the Live tab (section 7).

What was run:

- 2026-12-13, by the agent (with Yiming's approval to take the foreground): the test page opened in Safari, and Choose Window… brought up the system picker (Control Center's `WindowHighlightOverlay` windows appeared). Selecting a window inside the picker could not be automated.
- 2026-12-13, by Yiming, by hand: **verified.** Frames from the Safari window arrive, the board-region crop shows the board, and Stop releases the capture. Yiming then made the two recordings in section 6.
- **Not recorded:** whether macOS showed a Screen Recording permission prompt.

![Capture tab before choosing a window](Images/capture-idle.png)

## 6. Debug-only frame recorder: verified

`FrameRecorder` exists only under `#if DEBUG`. It writes the board region of each frame as PNG into `Fixtures/Recorded/<date-time>/` (gitignored), skips a frame identical to the previous one, names files by frame number and milliseconds since recording began, and writes `session.json` with the source size and board region when recording starts. The Release binary contains no `FrameRecorder` symbols and no `Fixtures/Recorded` path string (checked again on 2026-12-13 with `nm` and `strings`); the Debug build has 192 such symbols, in `Nextply.debug.dylib`.

Yiming's recordings on this Mac, 2026-12-13 (local only, not in git):

| Session | Content | Frames |
|---|---|---|
| `2026-12-13T13-01-45` | The test page in Safari (the stage-1 version), 1,038×1,032 px | 9 over 15 s |
| `2026-12-13T13-06-07` | One complete game against Oscar on duolingo.com/chess, Yiming playing Black, 1,014×1,032 px; it continues past the end of the game into Duolingo's result and quest screens | 1,321 over 7 min |

## 7. Piece recognition and move tracking (stage 2): verified on the recordings and the test page

### What is built

All of it is in NextplyKit except the view.

- **Calibration** (`BoardCalibration`), from one image of the starting position, or of the starting position plus one White move (the normal case when Yiming plays Black, as Oscar moves at once; that move's empty origin and occupied destination are left out). It first finds the actual squares inside the user's region: the user's drag is a few pixels off, so it fits a lattice to the edges between the empty middle squares. It then learns one template per label (empty, and the 12 pieces; pawns and empty squares per square colour, kings and queens from the one square they start on) and the orientation (the side with the brighter pieces is White; it can be set by hand). It fails with an explicit message otherwise ("does not look like the starting position", "cannot find the edges between the squares", and so on).
- **Features**: each cell's background colour is estimated from a ring inside the cell, and each pixel counts by its darkness (1 − luminance) times how far its colour is from that background. Highlights and square colours thus drop out, and so do the parts of Duolingo's white pieces that are pure white, which a plain foreground mask sees only on grey or yellow squares. Raw colour is not compared. Two simpler variants were tried first on the Duolingo recording and rejected with numbers: a foreground mask with colour (white pieces on the yellow highlight cost 0.73 to 1.03, so moves failed to commit) and luminance minus background (the old test page's white glyph pieces came within 0.024 of an empty square). (Since the third game the feature is a pixel's luminance relative to the board's square luminance instead of its darkness, so the dark theme works too; see below.)
- **Per-square evidence** (`BoardObservation`): for every square and each of the 13 labels, a cost, the distance to the closest template divided by the calibration's separation (the distance between its two most similar different-label templates). A cost of 1 means "as different as two different pieces". These are scores with a margin, not probabilities.
- **Tracker** (`MoveTracker`), constrained by legal moves (rules from SwiftChessTools). A board is interpreted only after it has stayed the same for 0.4 s. "Nothing changed" needs every square's best label to be the confirmed one or within 0.35 of it. A move is committed only when exactly one explanation (no move, every legal move, and, if none of those fits, every legal two-ply sequence) fits every square within 0.35 of its best label and with an absolute cost of at most 1.0, and the next-best explanation costs at least 0.5 more. Otherwise the confirmed position stays and the status says why: `synchronised`, `waitingForStableFrame`, `ambiguous`, `lost` or `ended`; "paused" (no capture or no region) is shown by the app. When a move mates, the mated king's square is left out, because Duolingo draws that king shattered. After the end of a game, unexplained boards (result screens) keep the status `ended`. A board showing a new game's starting position (possibly a move or two in, either orientation) restarts tracking. The user can restart from the starting position or set a position by FEN, an explicit resync point (the history then says earlier moves are unknown).
- **Live session** (`LiveSession`): processes one board image at a time off the main actor (newest wins); re-interprets the last image 0.45 s after the last frame (the capture sends no frames while the window is still); and, on the user's turn while synchronised, asks the engine for 1 s and three lines with the start position and the actual move list. It ignores results for earlier positions and stops the search when the position changes or the capture stops.
- **Live tab** (the app): Choose Window…, the capture preview with the region drag and an 8×8 grid, the tracked board (read-only, oriented like the source, suggestion arrow, evaluation bar), the status, the suggestion (SAN, squares, evaluation, depth), the top three lines, the moves seen in SAN, "You play" (default: the side at the bottom), board orientation (detect or set), Recalibrate, Restart from the start, Set the position (FEN, can be filled from the recognised board), and the Debug recorder.

### What Duolingo's board looks like in Yiming's recording

White and light grey squares; white pieces light grey-blue with dark outlines and pure white highlights, black pieces dark grey; soft shadows under the pieces. The last move's destination square is filled yellow. A selected piece is drawn enlarged, with small grey dots on its target squares. A capture shows a ring and a number ("+1" in green for Yiming's captures, "−3" in red for Oscar's) spilling into neighbouring squares for about 0.5 to 1 s. On checkmate the mated king is drawn shattered and a green banner slides over the bottom row, and a few seconds later the page changes to "Match complete!" and the quest screen.

### Results on Yiming's Duolingo recording

`swift test --filter ReplayTests` (Debug), and the same with `-c release` for timings:

- Calibrated on frame 1 (the starting position plus 1. e4), Black at the bottom. The square fit put the board 4.2 px left of and 6.9 px below the region's corner, with 127-pixel squares, matching edges measured by hand in the image.
- **Every move recovered**: 60 plies, 1. e4 e6 2. e5 c5 3. Nf3 Nc6 4. Bc4 Qc7 5. O-O Nxe5 6. Nxe5 Qxe5 7. Qe1 Bd6 8. Qxe5 Bxe5 9. Re1 f6 10. d3 Ne7 11. Be3 Bxb2 12. Nd2 Bxa1 13. Rxa1 b6 14. d4 Nf5 15. dxc5 Nxe3 16. fxe3 Kd8 17. cxb6 axb6 18. Ne4 d5 19. Nd6 dxc4 20. Nf7+ Ke7 21. Nxh8 Bb7 22. Rb1 Rxa2 23. Rxb6 Bd5 24. Rb7+ Bxb7 25. Ng6+ hxg6 26. e4 c3 27. e5 Rxc2 28. exf6+ gxf6 29. g4 Rg2+ 30. Kh1 Rg3#. Final status: ended, checkmate, Black wins; the result screens afterwards left it ended. The final tracked position (`8/1b2k3/4ppp1/8/6P1/2p3r1/7P/7K`) matches the last board frames square by square. No move was committed and later contradicted (a wrong move would have left the tracker unable to explain the following boards).
- Of 47 commits, 34 were one ply and 13 were two plies. All 13 pairs were one of Yiming's captures plus Oscar's reply: the "+1" ring was still animating when Oscar answered, so the capture was never on a still board, and the two-ply search recovered both. Every move by Oscar was committed as soon as the board came to rest after it, alone or together with Yiming's capture before it, so a suggestion on Yiming's turn was never held up.
- **Per-square accuracy on stable frames** (frames the tracker interpreted as still and found synchronised): 834 frames, 53,376 squares, 121 with a best label different from the tracked board, **99.773 %**. All 121 have the signature of the piece Yiming had selected, which Duolingo draws enlarged: each was read as a black knight with the true label costing at least 1.2, and frames 10 and 171 were checked by eye. No other square was wrong on these frames.
- Margins: the worst square of any committed board cost 0.16 to 0.44 (limit 1.0), and the next-best explanation cost 1.73 to 14 more (required 0.5).
- The status showed `lost` 4 times, for 0.1 to 0.4 s each, and recovered by itself; in the two frames checked (93 and 647) Yiming had a piece selected.
- Recognition plus tracking per frame: mean 4.0 ms, max 13.5 ms in an optimised build; mean 15 ms, max 107 ms (with the two-ply search) in a Debug build.
- **Templates were enough**: no classifier was trained.

The 9-frame test-page recording calibrates on frame 7 (the page's loop restarting) and tracks 1. e4 e5; the 6 frames before it are mid-game and are skipped while waiting for the starting position.

### End-to-end on the test page (no foreground needed)

`Fixtures/TestBoard/board.html` now replays a 20-ply game with en passant (3. exf6), a promotion with capture (5. gxh8=Q, with an on-screen picker for 0.9 s), castling on both sides (6... O-O-O, 8. O-O) and a check (9... Qg6+); moves slide for 250 ms, the last move's squares are highlighted, and captures show a ring for 0.5 s. Tests render it offscreen with WebKit (no window, nothing on screen), cut a slightly misplaced board region, and feed the frames through the same pipeline (`swift test --filter TestBoardTests`):

- 10 frames per second, White at the bottom: all 20 plies recovered in order, no wrong square on stable frames, every ply confirmed within 1 s of its animation (and the picker) ending. While the picker is up the status is `lost`; nothing is committed, and the promotion is committed once the queen appears.
- The same with Black at the bottom: all 20 plies.
- Frames only after every second ply: all 10 pairs recovered by the two-ply search.

The first version of the page had an illegal move (7... e5 with Black's bishop on e6); the tracker refused it and reported `lost`, which is how it was found.

### Live session and engine

`LiveSessionTests` drive `LiveSession` in real time with test-page images: a suggestion appears only on the user's turn and only while synchronised; it disappears when the board changes and when the user switches sides; the engine receives the start position and the actual move list; and an engine answer that arrives after the position has changed is never shown. With the real engine (Debug build, engine already running), the first suggestion appeared **13 ms** after the position was confirmed. A position is confirmed 0.4 to 0.45 s after the board comes to rest, so a suggestion is on screen about half a second after Oscar's move ends, which meets acceptance check 3.

### Loose board selections (second recorded game)

Yiming played a second game with the stage-2 build, as White, and won (recording `2026-12-13T15-44-22`, 1,171 frames over 6 minutes, 1,026 × 1,043 pixels). It never calibrated: the selected region was about 8 source pixels looser than in the first game on each side, so it held the board's grey rounded border on three sides and a sliver of Oscar's pink avatar over the top edge, and the first square finder (a lattice fit to row edges summed across the whole width, where piece outlines outweigh the faint square edges) failed its strength check on every frame. Yiming saw no hints.

The square finder now tolerates a loose region: page and border around the board up to about a tenth of the board's size on any side, a region that cuts slightly into the board, and things overlapping the edge. The columns come from the edges between squares in a band across the middle of the region (always inside the empty middle rows), which gives the square size and the columns' phase. For each possible set of eight columns, the rows come from the light–dark alternation along each row, in which identical pieces largely cancel. The set whose weakest row alternates most clearly wins, since a column or row off the board does not alternate. Finally each line is moved onto its edge's centre and the lattice is fitted by least squares. The Live tab draws the squares found as a green grid on the capture preview, next to the dashed box the user drew. If calibration fails, the status says "Not calibrated" in orange, with what to do for each cause (squares not found, not the starting position, not a board).

A move that ends the game is now also accepted when the bottom row of the board reads as empty, because Duolingo's result banner covers it; in this game it hid White's king on e1. Only squares that read as empty are excused, so a promotion on that row is still decided by what is on the square.

Results (`swift test`, Debug):

- `2026-12-13T15-44-22`: calibrated at **frame 1**, White at the bottom; the squares were found within about 1 pixel of the hand measurement (127-pixel squares from x = 5, y = 10). **Every move recovered**: 57 plies, 1. d4 Nf6 2. Nf3 e6 3. c4 Bb4+ 4. Nbd2 O-O 5. Qc2 Bxd2+ 6. Bxd2 Nc6 7. e4 d5 8. e5 Ne4 9. Be3 Nb4 10. Qb1 dxc4 11. Qxe4 Nc2+ 12. Qxc2 c3 13. Qxc3 Bd7 14. Rd1 Ba4 15. b3 Bc6 16. h4 Bxf3 17. gxf3 Qd5 18. h5 Qxf3 19. Rg1 Qxh5 20. Qxc7 Rac8 21. Qxb7 Rb8 22. Qe4 Rb4 23. Be2 Qh2 24. Rh1 Qxh1+ 25. Qxh1 Rfb8 26. d5 exd5 27. Qxd5 R4b5 28. Qd8+ Rxd8 29. Rxd8#. Final status: ended, checkmate, White wins. The final position (`3R2k1/p4ppp/8/1r2P3/8/1P2B3/P3BP2/4K3`) matches the last frame. 49 commits, 8 of them two plies (each one of Yiming's captures plus Oscar's reply). Per-square accuracy on stable frames: 750 frames, 48,000 squares, 281 wrong, **99.415 %**; all 281 are white pieces read with the true label costing at least 1.0, the piece Yiming had selected (checked by eye in frames 6 and 720). The status showed `lost` twice, briefly.
- `2026-12-13T13-06-07` (first game) with the new finder: still all 60 plies and checkmate; per-square accuracy 99.869 % (70 wrong of 53,376, all the selected piece).
- `LooseRegionTests`: frame 1 of the first game padded with a white page, a grey rounded border and a pink disc over the top edge, and the test page padded with its own page and border, each with seven margin layouts (none; a tenth of the board on all sides; on one side; top and bottom; uneven; cutting 1 % into the board). Every edge was found within 0.007 of a square (under 1 pixel) of the truth (hand-measured for the Duolingo frame); the test allows 0.015. The same holds for Yiming's own selection in the second game.

Not done: finding the board in the whole window without a drag. It would need a much wider search over sizes and positions with more page content (avatar, buttons, move list) to tell apart from the board; with a rough box now enough and the grid shown, that was not worth the risk.

### Duolingo's dark theme, and the jumping Live tab (third recorded game)

Yiming played a live game with build `6acff1f` with Duolingo in its dark theme (recording `2026-12-13T16-21-59`, 643 frames over 83 s; `2026-12-13T16-21-40` is an aborted one-frame start). Tracking went Lost at 4... Bb4+ and never recovered, and the Live tab kept jumping up and down.

**Why Lost.** Not the check: Duolingo draws a king in check cracked in both themes, and the cracked king still matched its template (cost 0.30 to 0.35 in the dark theme, 0.42 in the light one, against a limit of 1.0). The cause was Black's bishop on b4, on the dark theme's brown last-move highlight: it cost 1.38, so 4... Bb4+ did not fit and no other explanation did either. The light-theme feature, a pixel's darkness, made pixels that look like the white squares count for almost nothing, which suits white pieces on white squares; in the dark theme the confusable pixels are the black pieces' dark fill, and darkness weighted those most, so whether the fill counted as background (on a dark square) or not (on the brown highlight) changed the bishop's features a lot. Now each pixel counts by its luminance minus the board's own square luminance, learned at calibration: the light squares', the dark squares' or their mean, whichever keeps different pieces' templates furthest apart. On the light theme this picks the white squares (luminance about 1.0), the same as before; on the dark theme the dark squares (0.10). The bishop now costs 0.60 and the move is committed. Pixels outside the captured image, where a selection cuts into the board (here a fifth of the top rank), now count as background instead of black.

**Lost recovery.** The tracker already never changed the confirmed position on an unexplained board and re-examined every new still board, so it recovers by itself once a still board fits a legal continuation (tested). What was missing for this game was recognition. A changing board no longer turns Lost or Ambiguous into "waiting" and back: only a still board changes them. Here the status had alternated several times a second.

**Why the Live tab jumped.** The right-hand panel changed height with the status: the suggestion box and the top-lines box appeared and disappeared whenever the status left Synchronised (every time a piece was picked up or the board changed, and several times a second while Lost and waiting alternated), and the status text varied from one line to four. Everything below them moved. On the tracked board, the evaluation bar appeared only with an analysis, so the board changed size. Now the status area reserves four lines of detail and two of notice, the suggestion box has a fixed height, the top-lines box always shows three rows (dashes when empty), the evaluation bar's place is kept, and the capture status line stays on one line. When the board starts changing right after it was synchronised, the status and the suggestion stay for up to 1 s (the confirmed position is the same; a new move or any other status shows at once), so picking up a piece no longer makes them flicker.

**Cut-off board.** When the squares found extend outside the box by more than a twentieth of a square, the Live tab says that the box cuts off part of the board and to drag it again if pieces at its edge are misread. In this game the top fifth of rank 8 was cut off and recognition stayed exact.

Results (`swift test`, Debug), per-square accuracy on stable frames:

| Session | Result | Accuracy |
|---|---|---|
| `2026-12-13T16-21-59` (dark theme, White) | calibrated at frame 1; all 8 plies, 1. d4 d5 2. Nf3 e6 3. c4 dxc4 4. e3 Bb4+, ending synchronised | 100 % (571 frames, 36,544 squares) |
| `2026-12-13T15-44-22` (light, White) | all 57 plies, checkmate, White wins | 99.415 % (281 wrong of 48,000, all the selected piece) |
| `2026-12-13T13-06-07` (light, Black) | all 60 plies, checkmate, Black wins | 99.869 % (70 wrong of 53,376, all the selected piece) |
| `2026-12-13T13-01-45` (old test page) | 1. e4 e5 | 100 % (1 frame) |
| `2026-12-13T16-21-40` (one frame) | calibrated, synchronised | 100 % (1 frame) |

New tests: `DarkThemeTests` (from the position after 4. e3, the recorded frame after 4... Bb4+ commits exactly that move, and the last frame stays synchronised; it fails with the previous recogniser), the test page in a dark theme with a cracked king in check (`?theme=dark`, all 20 plies, no wrong square), and a tracker test that Lost holds while the board changes and recovers on a later legal still board.

### Dark theme with a loose box, Black at the bottom (live attempt, not recorded)

With build `a4a1969`, Duolingo in the dark theme and Yiming playing Black, the Live tab stayed at "Not calibrated: cannot find the 8×8 squares". A capture of the Safari window at that moment (after 1. e4) is kept locally as `Fixtures/Recorded/window-2026-12-13T16-42-dark/window.png` (not in git). Yiming's box was x 412–1463, y 693–1765 in source pixels, around squares at x 435–1451, y 709–1725; the dark theme's board frame is about as light as the light squares and 25 pixels deep at the bottom.

Cause: the rows were placed by the light–dark alternation along all eight rows, but in the dark theme the pieces (luminance about 200) are far brighter than the squares (48 and 28), so in the piece rows the alternation was dominated by the pieces themselves (king and queen do not cancel, the moved pawn leaves a gap) and White's two rows even came out with the wrong sign; the weakest row scored 0.4 and the board was rejected. Now only the four middle rows, empty at the start, are used: each of their 32 cells is compared with the level halfway between the two kinds of square, and the placement is scored by the medians per row and per column (one odd cell, such as White's first move on its highlight, cannot sway a median; a row or column off the board scores about 0). A placement also has to show the starting layout: the middle rows flat (at most two cells not) and the two pawn rows textured. The rows take the columns' square size and only their origin is refined.

Results: Yiming's box, the exact squares, a tenth of the board loose on every side, a box with more of the avatar, and a box cutting slightly into the board all calibrate, Black at the bottom, with every edge within 1.5 % of a square of the hand measurement, and the tracker reads 1. e4 (`DarkThemeTests`). Replays are unchanged: 60 plies (99.869 %), 57 plies (99.415 %), the dark game's 8 plies (100 %); the loose-region tests stay within 0.008 of a square.

### Interface: Chinese, copyable, a design pass

Yiming found the Live tab crude: all English, nothing could be copied, long sentences in the status area, the Debug recorder always on screen, "Side at the bottom" as jargon, the bottom third empty, and nothing that made the suggestion stand out. Changes:

- The interface follows the system language, with Simplified Chinese and English (base) in a String Catalog. The 119 strings the compiler extracts match the catalog exactly (117 translated; "FEN" and "Nextply" stay as they are) (checked against the build's `.stringsdata`). The tracker's statuses now carry moves instead of English sentences, and the app words them.
- Live tab: on the right, a one-line status with a coloured dot (details in a popover); before the board is found, a four-step setup (choose the window, draw the box, start a game, play) that gives way to the suggestion once tracking. On the user's turn the suggestion card shows the move in large SAN, the piece and squares as it is played on Duolingo (马 g1 → f3; castling and promotion spelt out), the evaluation in words from the user's side (你稍优, 你大劣, 你可在 3 步内将杀) with the number from White's side and the depth below, and the last move seen. Then the top three lines and the move list, which fills the rest of the height, and Settings collapsed at the bottom ("I play: automatic, White, Black"). The left side switches from the capture (with the found grid) to the tracked board 1.5 s after the board is found, unless the user picked a view. The board uses ChessUI's Classic Green theme, the evaluation bar has the board's height, and the Debug recorder sits behind a toolbar button. The status, the suggestion card and the lines keep fixed sizes.
- Text is selectable in both tabs. Copy buttons and Edit menu commands copy the position (FEN, ⇧⌘C), the game (PGN, ⌥⌘C) and the best line (⌃⌘C), in whichever tab is shown. Shortcuts: Choose Window ⌘O, Stop ⌘., Undo ⌘Z, Flip Board ⇧⌘F, New Game ⇧⌘N.
- Screenshots were taken without touching the foreground: separate Debug instances started with `open -g -n` and Debug-only launch arguments (`-NextplyDemoFrames`, `-NextplyDemoRegion`, `-NextplyDemoPlayer`, `-NextplyDemoTab`, `-NextplyDemoAppearance`) that play a window capture as if captured, and window screenshots through Orca's background window capture. The states shown: not set up, framing the board, the user's move with a suggestion, Oscar's move, lost (a capture with both black knights painted out), the Analysis tab, the user's move in English, and the light appearance.

### A steady suggestion, and a selected piece (fourth game, live, not recorded)

Yiming played a live game with build `06a879e`. Tracking held up, but the suggested move sometimes changed just as they were about to play it, and sometimes disappeared after they selected a piece. The game was not recorded; both causes were found on the earlier recordings.

**Why the suggestion changed.** The Live tab showed the engine's first line from its first update on (depth 1, milliseconds after the position was confirmed) and replaced it with every deeper iteration until the engine finished. Measured on the 59 positions on Yiming's turn in the two light-theme games (`13-06-07` and `15-44-22`), with the Live tab's request (1 s, three lines): Arasan usually finished after 1.0 to 3.3 s (median 1.3 to 1.4 s; a few positions with a forced line ended at once; on some positions it overshoots `movetime` far more than the timing table in section 2 shows), and its top move after 1 s was not its final choice in 11 to 16 of the 59. Waiting longer barely deepens the search:

| Build | Median depth at 0.3 / 0.5 / 0.8 / 1.0 s | Move at 0.5 s / 0.8 s outside the final top three | Move at 0.5 s / 0.8 s in the final top three but 0.3 pawn or more below the best |
|---|---|---|---|
| Debug (what Yiming runs) | 9 / 9 / 10 / 10 | 4 / 0 of 59 | 11 / 8 of 59 |
| Release | 13 / 14 / 15 / 15 | 0 / 0 of 59 | 0 / 1 of 59 |

"Final" is the engine's last update of a 1 s search (depth 10 to 12 in Debug, 14 to 19 in Release); lines 2 and 3 can be a depth behind line 1, so the score comparisons are estimates.

**What changed.** `LiveSession` decides the suggestion once per position. It asks the engine for 0.8 s (`go movetime 800`, three lines) and shows "Thinking…" meanwhile. At 0.8 s it takes the engine's best line at that moment (its final choice if it finished sooner; its first line, if it has none yet), then stops the search. The move, the arrow, the evaluation, the depth and the top lines all come from that one update and stay until the position changes. There is no refinement afterwards: by the numbers above a later change would rarely be worth more than a fraction of a pawn, and any change is what Yiming complained about. 0.8 s rather than 0.5 s because in the Debug build a 0.5 s move was outside the final top three in 4 positions; rather than 1 s to keep acceptance check 3. Latency: a position is confirmed 0.4 to 0.45 s after the board comes to rest, so the move appears about 1.2 to 1.25 s after Oscar's move ends. Before, an unstable first move appeared after about 0.45 s and the final one after 1.5 to 3.7 s. Acceptance check 3 (first suggestion within 1 s of a confirmed position) holds: 0.80 to 0.83 s with the real engine in a Debug build (`liveSuggestionWithinOneSecondOfConfirmation`, including runs of the whole suite).

**Why the suggestion disappeared.** Duolingo draws the selected piece enlarged and lifted, with grey dots on its targets; the dots read as empty squares and never mattered. Usually the enlarged piece still fit its label within the tolerance, but a selected queen read as a king, a king as a queen, and a knight on the back row as an empty square, with the true label 0.5 to 2.2 above the best (tolerance 0.35). The board then no longer showed the confirmed position, and 0.4 s into a still selection the tracker reported Lost: the status turned red ("Lost track") and the suggestion vanished until the move was made. In the recordings this happened on 6 of Yiming's 59 moves (game 1: frames 52, 93, 373 and 647; game 2: frames 19 and 144); these are the six brief Lost episodes reported above.

**What changed.** The tracker's test for "nothing has changed" now allows one square holding a piece of the side to move to read as anything: the selected piece. A move always changes a square that held none of the mover's pieces (its destination), so a real move is never excused; two odd squares, or an odd square of the other side, still count as a change. In `LiveSession`, a board that is only changing no longer ends the "synchronised" display after 1 s: the confirmed position keeps its status and suggestion until a still board is interpreted, that is until a move is committed, or Lost or Ambiguous, which show at once. The time-based hold and its timer are gone. (The 1 s hold itself was not the cause: the session re-reads a still board every 0.45 s, which kept the hold fresh.)

Results (`swift test`, Debug):

- Replays: the same moves and the same 106 commits on the same frames in all five recordings. Lost on Yiming's turn: 6 times before, none now. The selection frames now count as stable synchronised frames: game 1, 844 frames, 99.852 % (80 wrong of 54,016); game 2, 762 frames, 99.399 % (293 wrong of 48,768); the 22 additional wrong squares are the selected piece on the frames that were Lost before. The dark-theme game is unchanged (100 %).
- In a replay simulation of what the Live tab shows, the suggestion was never hidden on Yiming's turn before their move was committed, in all three games.
- On the test page, a still frame with White's pawn 50 to 200 ms into its 250 ms slide from e4 to e5 now reads as the unchanged position, like a selected piece; the end of the slide commits the move as before.
- New tests: `aSelectedPieceIsTheSamePosition` (tracker); `theSuggestionIsDecidedOnceAndDoesNotFlip` (an engine whose top move flips every 50 ms for 2 s and then picks a third move: nothing before 0.8 s, then one suggestion that never changes, and the search stopped); `theSuggestionStaysWhileAPieceIsSelected` (frames 139 to 155 of `15-44-22` in real time: the knight on b1 selected for 1.4 s and held 1 s longer, then 4. Nbd2; "your move" and the suggestion stay throughout and go when the move is committed). The selection test fails without the tracker change (Lost from frame 145); the changing-board part of `suggestsOnlyOnTheUsersTurnAndOnlyForTheCurrentPosition` fails with the old 1 s hold. Two older tracker tests used a missing white piece on White's turn as their example of a changed board, which now reads as a selected piece; they use Black's knight and two covered squares instead.
- All 62 tests in 11 suites passed (61 ran; the opt-in timing test skipped), twice. The Debug app builds with no compiler warnings, and the 118 strings the compiler extracts match the catalog exactly ("Best move · thinking" is gone: a decided suggestion always has its move).

### A modern board (second design pass)

Yiming found the board, pieces and arrow too classic. ChessUI's board takes only its built-in themes and piece sets, so Nextply now draws its own board and evaluation bar (`Nextply/Shared/BoardView.swift`, `BoardWithEvaluation.swift`) for both tabs and no longer links ChessUI. One design follows the system's light or dark appearance; there is no theme picker.

- **Pieces**: mpchess by Maxime Chupin, from Lichess, GPLv3 or later (the author's own entry in lila's `COPYING.md`, pull request #12705), as SVG in the asset catalogue: flat, white with a dark outline, solid near-black (`#1f2329` instead of pure black). Other Lichess sets were checked at their source and rejected: chessnut (Apache-2.0) still looks classic; papercut (CC BY 4.0) has soft blurred edges and white pieces that nearly vanish on light squares; totoy (CC BY 4.0) is too stylised to read at a glance; rhosgfx (CC0) is cartoon-coloured; the NC and AGPL sets (most of the rest, including kosal and governor) are out.
- **Board**: cool blue-grey squares, `#E4E8ED`/`#A8B3C1` in the light appearance and `#9AA4B1`/`#6C7889` in the dark one, with corners rounded by 1.6 % of the side, a hairline edge and a soft shadow. Coordinates are small, inside the left and bottom squares, drawn above the pieces. The last move is a soft blue tint (`#6BA3FA` at 38 %; dark `#8CBDFF` at 42 %), a king in check gets a red glow on its square (`#E8453D` at 75 %; dark `#F2544A` at 85 %). Pieces fill 108 % of a square's box (the drawings have their own margins).
- **Arrow**: one green (`#1F9E6B`; dark `#3DC78A`) at 80 % opacity, a round-ended shaft 0.17 of a square wide and a head with softened corners, drawn as one outline so the fill is even; knight moves get an L, the longer leg first.
- **Evaluation bar**: an 8 pt capsule that animates over 0.6 s, with White's score under it (`+0.5`, `#3`, `#-2`).
- **Analysis input**: click a piece and then its target, or drag it; only legal moves are accepted; a selected piece shows its targets as dots (rings on captures); a promotion asks for the piece in a small picker, and clicking elsewhere cancels.

Checks: all 62 tests in 11 suites pass (`swift test`, the timing test skipped); the Debug app builds without compiler warnings. Screenshots were taken from background instances in Chinese at 960×955 (Live on recording `13-06-07` with Yiming as Black, after 1. e4 and in check after 20. Nf7+, both appearances; Analysis after 1. e4 e5). In a background Analysis window, `orca computer` drags played 1. e4, a click on g8 then f6 played 1... Nf6, a7–a8 opened the picker and the knight gave `a8=N`, and a click beside the picker cancelled it. Background clicks reach buttons but not the board (the old ChessUI board ignored them too), so the clicks were sent as zero-length drags.

### UI text polish

Yiming asked for the interface text to be polished and to lose its machine-translated feel, by Gemini 4 Neon at high effort. Gemini (Antigravity CLI, model `gemini-4-neon-high`, effort high, read-only) saw all 118 catalogue strings with where each appears and how much room it has, and proposed 42 changes; after review and one round of feedback 34 strings changed (all 34 in Chinese, 10 of them also in English).

- Chinese: no 「请」 or 「把…复制为」, standard chess terms, and one word per concept: 识别棋子 (learn the pieces), 框住棋盘, 跟踪 and 跟丢, 计算中 (the engine is searching), and the evaluation ladder 你大优 / 你占优 / 你稍优 / 均势 / 你稍劣 / 你处于劣势 / 你大劣. The picker label 「我执」 is now 「我方」.
- English: shorter wording in a few help texts, and "Relearn Pieces" for "Learn Pieces Again".
- Kept as they were: the spoken register of the status line and empty states (没找到棋盘, 读不出棋盘, 看不准是哪一步, 还没选窗口, 还没有着法。), which Gemini wanted to make formal (未找到, 无法读取, 暂无).
- Keys did not change. Where the English changed, the new text is the key's English localisation in the catalogue, so the code still names the old English text (`Button("Learn Pieces Again")` shows "Relearn Pieces").

Checks: the 118 strings the compiler extracts match the catalogue exactly, every string has both languages with the same placeholders, and the built app's `en.lproj` holds the 10 English changes. All 62 tests in 11 suites pass; the Debug app builds without warnings.

### Coordinates outside the board

Yiming found the coordinates easier to read outside the board: inside the edge squares the file letters ran into the pieces on the first rank. The board now keeps a 16 pt margin on every side, with the files below and above and the ranks left and right, each centred on its column or row, at 11 pt in the secondary label colour, turned with the board when Yiming plays Black. The squares, pieces, arrow, drag and promotion picker stay in the inner square; the evaluation bar is as tall as the squares, with the rank labels between it and the board. Both tabs use it. Checked in background screenshots at 960×955 (Black at the bottom) and at the smallest window, 700×560 (the Live tab dark, the Analysis tab light): nothing is clipped and the bar lines up with the squares.

### Lost after 13... Qxe2 (Nextply 1.0.1, live, not recorded)

On 2026-12-13 at about 22:13 the released 1.0.1 showed Lost track in Yiming's game as White against Oscar, Duolingo in the dark theme. Its move list ended at 13. Nd5 Qxe2; Duolingo's board had moved on to 14. Nxf6+ gxf6 15. Bxe2 b6, four plies further. The tracker explains a still board as at most two plies, so from there it could not recover by itself; only Set Position or Restart Game would have.

**What the evidence shows.** The released app records nothing that helps: its only log lines are capture start and stop, at info level, which macOS did not keep, and Release builds have no frame recorder. The move list and the screenshot show that the board after 14... gxf6, two plies on, was never confirmed. Why cannot be read from them. Oscar usually answers Yiming's captures before the board is still (in the two recorded full games, 21 of Yiming's 22 captures that did not mate were confirmed together with Oscar's reply), so 14. Nxf6+ alone was not expected to be confirmed. 13... Qxe2 was itself a capture of Yiming's queen, so 14. Nxf6+ was an in-between check before the planned 15. Bxe2, and the board after 14... gxf6 then had to stay still for 0.4 s before Yiming touched the bishop.

**A cause found in the code, and reproduced.** The tracker accepted a selected piece only in the "nothing has changed" test, not when explaining moves. A selected piece is drawn enlarged, and in the recordings its true label always cost 1.0 or more (tolerance 1.0), so while a piece was selected no move could be committed. If Yiming picked up the bishop before the board after 14... gxf6 had been confirmed, nothing could be confirmed until 15. Bxe2, three plies on; Oscar's reply made four. In `aSelectionBeforeTheLastTwoPliesAreConfirmed`, frames 140 to 157 of game 2 (the knight on b1 selected for 1.4 s after 3... Bb4+, then 4. Nbd2 and 4... O-O) are replayed with the tracker two plies earlier, after 2... e6: the tracker went Lost at frame 144 and stayed Lost to the end, as in Yiming's game. In `aPieceSelectedBeforeTheLastMovesAreConfirmed`, Yiming's game itself on synthetic boards, from 13... Qxe2 with the bishop on b5 unreadable: Lost too.

**What changed.** When explaining a still board as one or two moves, one square may now read as anything, as in the "nothing has changed" test: a square the moves leave as it was, holding a piece of the side to move, while the game goes on. Every square the moves change must still fit, so a move's destination is never excused (`aSquareTheMovesChangeIsNeverTheSelectedPiece`), and two moves that both fit are still reported as ambiguous. In the replay above, 3. c4 Bb4+ is now committed at frame 144, with the knight still selected (the next-best explanation costs 2.85 more; the margin is 0.5), then 4. Nbd2 and 4... O-O.

**Not ruled out.** If Yiming played 15. Bxe2 within about 0.4 s of the board coming to rest, or the board after 14... gxf6 did not read correctly (Duolingo's dark theme has not been recorded with Oscar's king in check, nor with two captures in a row), this change would not have helped. A screen recording of the Duolingo window during such a sequence, or a game played with the Debug recorder on, would tell.

Checks: all 66 tests in 11 suites pass (`swift test`, the timing test skipped). The full replays of all five recordings give exactly the same moves, commits, frames and statuses as before (Release, `swift test -c release --filter ReplayTests/replay`), and recognition and tracking still take 2.5 to 4.6 ms per frame on average. The Release app builds without compiler warnings.

### Continuing from the board, and saved incidents (1.0.2)

Yiming's rule for 1.0.2: a picture of the board at any moment should be enough to give advice for that moment, so Nextply must not stay lost; and when tracking goes wrong, the frames should be kept.

**Continuing from the board.** When a still board fits no move or pair of moves from the confirmed position (and is not a new game, and the game has not ended), the tracker rebuilds the position from the board, if the board can be trusted, and continues from it (`MoveTracker.recovered`). The moves so far go to `earlier`; the Live tab lists them with "…" at the gap, says "Missed some moves: resumed from the board." until the next move is confirmed, and a new search starts, so the suggestion comes back. The board is trusted only when:

- at most one square's colour stands out. Duolingo fills the last move's destination (only that square, in both themes); a selected piece, drawn enlarged over its square's edges, stands out too. On Yiming's recordings, on frames where the tracker was synchronised, the destination stood out from its square colour by 50 to 99 (0 to 255 scale) and other squares by at most 15, except a selected piece (33 to 290); the threshold is 30. The highlight was found on 543 of 804 such frames in the second game, 706 of 890 in the first and 571 of 575 in the dark-theme game; on most of the rest a selected piece also stood out, and on 5 frames, mid-animation, the highlighted square was still empty.
- every square's best label is within the absolute tolerance (1.0), and every square that differs from the confirmed position is also clear of the next label by the relative tolerance (0.35). On the recordings' still frames without a selected piece, every square was within 1.0 on 94 to 98 % of frames (the rest had something over the board, or a selected black pawn that did not stand out). This matters because a selected knight on the back row read as an empty square, clearly enough (cost 0.85 to 0.91, next label 0.54 behind), on 12 frames of the second game: without the first condition that board would have lost the knight.
- the material is plausible (one king each, at most 16 pieces and 8 pawns per side, no more extra pieces than missing pawns) and the position is legal (`PositionValidator`: no pawn on the first or last rank, the side not to move not in check).

The side to move is the opposite of the piece on the highlighted square. When that cannot be seen, it is the user's colour (Settings, or the colour at the bottom), or the other side if only that is legal. Castling rights are those the confirmed position had and whose king and rook still stand at home. Duolingo highlights only a move's destination, so a pawn's two-square move cannot be seen, and there is never an en passant square; if the next move is an en passant capture, it is not explained and the tracker continues from the board after it. The move number assumes the fewest plies that could have been played (each side needs a move for every square where one of its pieces newly stands), which gives move 16 in Yiming's game, as on Duolingo. Three older tracker tests changed accordingly: three plies at once now continue from the board (before: lost), and the two tests where odd squares must not count as a selected piece now read those squares poorly (cost 1.2), because a clean misread of an unexplained board would now be taken as the board.

**Saved incidents.** `IncidentRecorder` keeps the frames the tracker interpreted in the last 10 s, scaled to at most 512 pixels and encoded as PNG off the main actor, next to recognition (identical consecutive frames once; 6 ms and about 90 KB per frame of the second game in a Release build, so at most about 9 MB for 10 s at 10 frames per second). When the tracker goes lost, or continues from the board, it writes `calibration.png` (the image the pieces were learned from), the frames as `frame-<number>-<milliseconds>ms.png` and `incident.json` (event, app version, orientation, the user's colour, the game's segments as FEN and UCI moves, the confirmed position, and the position continued from) into `~/Library/Application Support/Nextply/Incidents/<date-time>/`. At most one incident per 15 s; the last 5 incidents are kept, within 50 MB. Lost and continued events are also logged (unified log, notice level, subsystem `io.github.yiming-m.nextply`, category `tracking`), so the log will help next time. `ReplayTests/replayIncident` replays a copy in `Fixtures/Recorded/`.

**Tests.** On the test page (now highlighting only the destination, like Duolingo, and able to play any game): Yiming's game in the dark theme, one still frame per ply but none for the plies after 13... Qxe2. With 15... b6 seen, the tracker continues from `r1b3k1/p1pp1p1p/1p1b1p2/8/3P4/8/PPP1BPPP/R1B3K1 w - - 0 16`, then confirms 16. Bf4 Bb7. With only 15. Bxe2 seen, it continues from `r1b3k1/pppp1p1p/3b1p2/8/3P4/8/PPP1BPPP/R1B3K1 b - - 0 15`, Black to move from the highlight (the user's colour would have been wrong), then confirms b6 Bf4 Bb7. In the live session on the same frames, a new search starts for the position continued from (with no moves) and the suggestion comes back; the incident is written and replays to the same position. On real Duolingo boards with the tracker started three or more plies back: the dark-theme game continues from `rnbqk1nr/ppp2ppp/4p3/8/1bpP4/4PN2/PP3PPP/RNBQKB1R w KQkq - 0 5`; in the second game it does not continue while the knight on b1 is selected (it stands out), and continues once 4. Nbd2 lands, then confirms 4... O-O. The full replays of the five recordings are unchanged (same moves, commits, frames and statuses), so nothing in them triggered a continuation.

### Not verified

- A live game in the app with 1.0.2: continuing from the board and the saved incidents are verified on the test page, on recorded frames and in tests only.
- A live game in the app with this build: the steady suggestion and the selected piece are verified on the recordings and the test page only. The capture needs the system picker, which only Yiming can operate.
- Duolingo's promotion picker, en passant and castling by Black: none happened in the recorded game. White's castling (5. O-O) was recovered. The promotion logic is tested on the test page and in unit tests.
- Thresholds were tuned on the first Duolingo game; the second game (as White) recovered every move with them unchanged.
- Attaching mid-game: calibration needs the starting position (or White's first move), so Nextply must be tracking before the game starts.
- Resizing the browser window during a game.

## Blockers and open points

- Live play with this build has not been tried (section 7, "Not verified"); it needs Yiming at the system picker.
- Release distribution (Developer ID certificate, notarization, dmg, Homebrew cask) is not set up.
- Window resizing during capture is not handled: the stream keeps the size chosen at the start and scales the window into it, so the normalised board region stays valid only if the window keeps its aspect ratio.
- The engine overshoots `movetime`: with 1 s and three lines it finished after up to 3.3 s on positions from Yiming's games. The Live tab no longer depends on it (it decides at 0.8 s and stops the search); the Analysis tab still shows the engine's lines as they arrive, so its best move can change for up to a few seconds.

## Next recommended step

Yiming plays another game against Oscar with this build and the Debug recorder on, following the README ("Playing against Oscar"), and checks that the suggestion stays put once shown, also while a piece is selected.
