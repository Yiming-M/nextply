# Nextply

A macOS app that reads the Duolingo Chess board from the screen and suggests your next move with a local chess engine. You always make your own moves; Nextply never clicks, types or plays for you.

Status: second stage. Nextply follows both sides' moves on a live Duolingo board and suggests your move on your turn. It recovers every move of both recorded games against Oscar. The one live game so far gave no hints because a slightly loose board selection stopped calibration; that is fixed and checked on the game's recording, but not yet tried live. See `Docs/Feasibility.md` for what was tested, `Docs/Decisions.md` for the owner's decisions and `Docs/Spec-v0.1.md` for the original spec.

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

- `MoveTrackerTests`: the tracker on synthetic observations (castling, en passant, promotions and underpromotion, the promotion picker, check, mate, stalemate, two plies between frames, animations, transient empty squares, ambiguity, loss, new games, resync by FEN).
- `TestBoardTests`: end to end on `Fixtures/TestBoard/board.html`, rendered offscreen by WebKit (nothing appears on screen).
- `LiveSessionTests`: the live pipeline and engine requests, including the time from a confirmed position to the first suggestion.
- `LooseRegionTests` and `DarkThemeTests`: a loose or slightly cut board selection, and a check on Duolingo's dark-theme highlight (the parts that need a recording skip without one).
- `ReplayTests`: replays every session in `Fixtures/Recorded/` and prints what was recognised and tracked; skipped when there are no recordings. Add `-c release` for realistic timings.

Engine timings (printed, not asserted) for `Docs/Feasibility.md`:

```sh
cd Packages/NextplyKit
NEXTPLY_TIMING=1 swift test -c release --filter timing
```

## Using it

- **Live tab**: Choose Window… opens the system window picker; pick the browser window with the board. Drag a box around the whole board on the capture preview; a margin around it (the board's border, a bit of the page) is fine. When the board shows the starting position (or White's first move), Nextply finds the squares inside the box, draws a green 8×8 grid on them in the preview, and learns the pieces and which side is at the bottom. If it cannot, the status says "Not calibrated" and what to do; you play that side unless you change "You play". From then on it follows both sides' moves, shows them in "Moves seen", and on your turn shows the best move (SAN and squares, also as an arrow on the tracked board), the evaluation (from White's side: `+` means White is better) and the top three lines. The status says whether the board is synchronised, changing, ambiguous, lost or the game is over; there is no suggestion unless it is synchronised and your turn. If it stays lost or ambiguous, use Restart from the start, or Set the position (FEN; "Fill from the board" puts the recognised board in the field, and you check the side to move and castling rights). Recalibrate learns the pieces again from the next starting position.
- **Analysis tab**: the board starts at the standard position. Play moves for both sides on the board, or paste a FEN and press Load FEN. Nextply then searches for one second and shows the best move for the side to move, the evaluation and the top three lines. Undo, Flip board and New game are below the board.
- **Frame recorder** (Debug builds only, in the Live tab): with a board region selected, Record Board Frames saves each distinct board image as a PNG into `Fixtures/Recorded/<date-time>/`, plus `session.json`. Git ignores that folder; recorded Duolingo art must never be committed. `ReplayTests` replays these recordings.
- **Test page**: `open -a Safari Fixtures/TestBoard/board.html` plays a short game in a loop (add `?flip=1` for Black at the bottom, `?theme=dark` for a dark theme), to try the Live tab without Duolingo.

## Playing against Oscar

1. If an older Nextply is running, quit it (otherwise `open` brings back the old one). Build and open the Debug app (see "Build and run"); the Debug build is needed only for recording.
2. In Safari or Chrome, open duolingo.com/chess, sign in yourself, and start a game against Oscar, but stay on the screen before the first move if you can. Keep the browser window the same size during the game.
3. In Nextply's Live tab, click Choose Window… and pick the browser window. Drag a box around the whole board on the preview; it need not be exact, a margin around the board is fine, but do not cut off part of the board (the status warns if the box does). Duolingo's light and dark themes both work. A green grid should appear on the squares, and the status should change to "Synchronised" (or, if you play Black, Nextply records Oscar's first move). If the status says "Not calibrated", follow the advice it shows: usually drag the box again, or, if the game had already gone past White's first move, start a new game.
4. Optional but useful: click Record Board Frames, so the game becomes a replay test.
5. Check that "You play" shows your colour, and switch the left side from "Capture" to "Tracked board" if you want the arrow. On your turn the suggestion appears about half a second after Oscar's move ends. You make your own moves on Duolingo; the tracked board should follow both sides.
6. If the status shows Lost or Ambiguous for more than a moment, compare the tracked board with Duolingo's and use Restart from the start (only at the start of a game) or Set the position.
7. After the game, click Stop Recording (if recording) and Stop. Run `cd Packages/NextplyKit && swift test --filter ReplayTests` to replay the recording.

## Privacy

- Capture starts only after you pick a window in the system picker. Video only: no audio, microphone, camera or Photos access is requested.
- Frames stay in memory. Release builds contain no code that writes frames to disk; only Debug builds have the recorder, and it saves only when you press Record.
- No network use at runtime, no accounts, no telemetry.

## Layout

```text
Nextply/                 the macOS app (SwiftUI)
  Live/                  live tab: capture, tracked board, suggestions
  Analysis/              manual analysis: board, FEN, engine suggestions
  Capture/               screen capture and the Debug-only frame recorder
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
