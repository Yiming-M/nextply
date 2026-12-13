# Nextply

A macOS app that reads the Duolingo Chess board from the screen and suggests your next move with a local chess engine. You always make your own moves; Nextply never clicks, types or plays for you.

Status: second stage. Nextply follows both sides' moves on a live Duolingo board and suggests your move on your turn. It recovers every move of the recorded games against Oscar. In Yiming's latest live game tracking held up; the suggestion sometimes changed while they were about to move and sometimes vanished when they selected a piece. Both are fixed and checked on the recordings, but not yet tried live. See `Docs/Feasibility.md` for what was tested, `Docs/Decisions.md` for the owner's decisions and `Docs/Spec-v0.1.md` for the original spec.

Licence: GPL-3.0 (`LICENSE`). Bundled third-party code and data: `THIRD_PARTY_NOTICES.md`.

## Requirements

- A Mac with Apple silicon (the engine is arm64 only), macOS 27 or later.
- Xcode 27.2 (Swift 6.4).
- XcodeGen 2.49 or later, only if you change `project.yml` (`brew install xcodegen`).
- Network access the first time you build, so Swift Package Manager can fetch the two pinned packages. The app itself never uses the network.

## Build and run

Open `Nextply.xcodeproj` in Xcode and run the `Nextply` scheme, or from the repository root:

```sh
xcodebuild -project Nextply.xcodeproj -scheme Nextply -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData build
open .build/DerivedData/Build/Products/Debug/Nextply.app
```

For a Release build use `-configuration Release`; the app is then at `.build/DerivedData/Build/Products/Release/Nextply.app`.

Signing uses automatic signing with the team in `project.yml` (`DEVELOPMENT_TEAM`). To build with another Apple ID, change that value and run `xcodegen generate`. Hardened Runtime is on and App Sandbox is off (see `project.yml` for why). Developer ID signing, notarization and the dmg are not set up yet.

## Test

The tests live in the local package and run the real embedded engine:

```sh
cd Packages/NextplyKit
swift test
```

They include:

- `MoveTrackerTests`: the tracker on synthetic observations (castling, en passant, promotions and underpromotion, the promotion picker, check, mate, stalemate, two plies between frames, animations, transient empty squares, a selected piece, ambiguity, loss, new games, resync by FEN).
- `TestBoardTests`: end to end on `Fixtures/TestBoard/board.html`, rendered offscreen by WebKit (nothing appears on screen).
- `LiveSessionTests`: the live pipeline and engine requests, including the time from a confirmed position to the first suggestion; and `SteadySuggestionTests`: the suggestion is decided once per position under an engine whose best move flips at every depth, and stays while a piece is selected (on frames of the second recorded game; skipped without it).
- `LooseRegionTests` and `DarkThemeTests`: a loose or slightly cut board selection, and a check on Duolingo's dark-theme highlight (the parts that need a recording skip without one).
- `ReplayTests`: replays every session in `Fixtures/Recorded/` and prints what was recognised and tracked; skipped when there are no recordings. Add `-c release` for realistic timings.

Engine timings (printed, not asserted) for `Docs/Feasibility.md`:

```sh
cd Packages/NextplyKit
NEXTPLY_TIMING=1 swift test -c release --filter timing
```

## Using it

The app follows the system language: Simplified Chinese where the Mac is set to Chinese, English otherwise (strings in `Nextply/Localizable.xcstrings`). Chess notation (SAN, FEN, square names) is the same in both.

- **Live tab** (实战): the right-hand side first shows four steps. Choose Window… (⌘O) opens the system window picker; pick the browser window with Duolingo. Drag a box around the whole board on the picture; a margin around it is fine, but do not cut off part of the board. At the starting position (or right after White's first move) Nextply finds the squares, draws a green grid on them and learns the pieces; a moment later the left side switches to the tracked board (the Board/Capture switch above it changes the view back). From then on the right-hand side shows a one-line status with a coloured dot (details behind the ⓘ button), the best move on your turn (large SAN, the piece and squares as you would play them, such as 马 g1 → f3, and the evaluation in words from your side; "Thinking…" for 0.8 s first, then the move stays until the position changes, also while you have a piece selected), the top three lines and the moves so far. All of this text can be selected and copied; the copy buttons, and Edit ▸ Copy Position (FEN) ⇧⌘C, Copy Game (PGN) ⌥⌘C and Copy Best Line ⌃⌘C, copy the current position, the game and the best line. Settings (at the bottom) holds which side you play (automatic: the side at the bottom), the board orientation, Learn Pieces Again, Restart Game and Set Position (FEN; "Use the Board" fills in the recognised board, and you check whose move it is and the castling rights). Stop (⌘.) ends watching the window.
- **Analysis tab** (分析): the board starts at the standard position. Play moves for both sides on the board, or paste a FEN and press Load FEN. Nextply then searches for one second and shows the best move for the side to move, the evaluation and the top three lines; the same copy buttons and menu commands work here. Undo (⌘Z), Flip Board (⇧⌘F) and New Game (⇧⌘N) are below the board.
- **Frame recorder** (Debug builds only): the record button in the Live tab's toolbar. With a board region selected, Record Board Frames saves each distinct board image as a PNG into `Fixtures/Recorded/<date-time>/`, plus `session.json`. Git ignores that folder; recorded Duolingo art must never be committed. `ReplayTests` replays these recordings.
- **Test page**: `open -a Safari Fixtures/TestBoard/board.html` plays a short game in a loop (add `?flip=1` for Black at the bottom, `?theme=dark` for a dark theme), to try the Live tab without Duolingo.

## Playing against Oscar

1. If an older Nextply is running, quit it (otherwise `open` brings back the old one). Build and open the Debug app (see "Build and run"); the Debug build is needed only for recording.
2. In Safari or Chrome, open duolingo.com/chess, sign in yourself, and start a game against Oscar, but stay on the screen before the first move if you can. Keep the browser window the same size during the game. Duolingo's light and dark themes both work.
3. In Nextply's Live tab, follow the steps on the right: Choose Window… and pick the browser window, then drag a box around the whole board on the picture (a margin is fine). A green grid appears on the squares and the status line turns green ("轮到你" / "Your move", or "轮到 Oscar" / "Oscar's move"); the left side then shows the tracked board. If the status says the board was not found, follow its advice: usually draw the box again, or, if the game had already gone past White's first move, start a new game.
4. Optional but useful: the record button in the toolbar, then Record Board Frames, so the game becomes a replay test.
5. Check in Settings that "I play" is your colour (automatic is right unless the board is turned). On your turn "Thinking…" shows for a moment, and about 1.2 s after Oscar's move ends the best move appears, with an arrow on the tracked board. It does not change for that position, and it stays while you have a piece selected. You make your own moves on Duolingo; the tracked board follows both sides.
6. If the status shows "Lost track" or "Not sure which move" for more than a moment, compare the tracked board with Duolingo's and use Restart Game (only at the start of a game) or Set Position in Settings.
7. After the game, stop recording (if recording) and click Stop. Run `cd Packages/NextplyKit && swift test --filter ReplayTests` to replay the recording.

## Privacy

- Capture starts only after you pick a window in the system picker. Video only: no audio, microphone, camera or Photos access is requested.
- Frames stay in memory. Release builds contain no code that writes frames to disk; only Debug builds have the recorder, and it saves only when you press Record.
- No network use at runtime, no accounts, no telemetry.

## Layout

```text
Nextply/                 the macOS app (SwiftUI)
  Live/                  live tab: guided setup, tracked board, suggestions
  Analysis/              manual analysis: board, FEN, engine suggestions
  Capture/               screen capture and the Debug-only frame recorder
  Shared/                chess wording, copying, the board with its evaluation bar
  Assets.xcassets        piece artwork (mpchess, GPL-3.0-or-later; see THIRD_PARTY_NOTICES.md)
  Localizable.xcstrings  the UI's strings: English and Simplified Chinese
Packages/NextplyKit/     board recognition, move tracker, live session, engine protocol,
                         Arasan integration, text formatting, tests
Fixtures/TestBoard/      an original HTML test board that replays a game
Fixtures/Recorded/       Debug recordings (gitignored)
Docs/                    decisions, spec, feasibility results
project.yml              XcodeGen spec that generates Nextply.xcodeproj
```

## Troubleshooting

- *The build fails in ArasanEmbedded on x86_64*: the engine supports Apple silicon only; `project.yml` sets `ARCHS = arm64`.
- *Package resolution fails*: the first build needs network access to github.com; later builds use the cache.
- *The capture picker lists no windows*: the picker hides Nextply's own windows on purpose; make sure the browser window is open and not minimised.
