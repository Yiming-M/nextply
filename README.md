# Nextply

Nextply is a Mac app that watches the Duolingo Chess board in your browser and suggests your next move, using a chess engine that runs on your Mac. You make every move yourself: Nextply never clicks, types or plays for you.

Nextply is an unofficial project. It is not affiliated with, endorsed by or sponsored by Duolingo. Duolingo is a trademark of Duolingo, Inc.

## What it does

- **Live** (实战): pick the browser window with Duolingo Chess and draw a box around the board. Nextply recognises the pieces, follows both sides' moves, and on your turn shows the best move, how the game stands, and the top three lines.
- **Analysis** (分析): set up any position by playing moves or pasting a FEN, and see the best move, how the position stands and the top three lines.
- English and Simplified Chinese, following the language of your Mac.

It is made for games against Oscar, Duolingo's computer opponent.

## Install

You need a Mac with Apple silicon and macOS 27 or later.

With [Homebrew](https://brew.sh):

```sh
brew install --cask yiming-m/nextply/nextply
```

Or download `Nextply-<version>.dmg` from the [latest release](https://github.com/Yiming-M/nextply/releases/latest), open it and drag Nextply to Applications. The app is signed with a Developer ID and notarised by Apple.

To remove it, run `brew uninstall --cask nextply`, or move Nextply from Applications to the Bin.

## Playing against Oscar

1. In Safari or Chrome, open duolingo.com/chess, sign in, and start a game against Oscar. Keep the browser window the same size during the game. Duolingo's light and dark themes both work.
2. Open Nextply. In the Live tab, click **Choose Window…** (⌘O) and pick the browser window in the system picker.
3. On the picture of the window, drag a box around the whole board. A margin around it is fine, but don't cut off part of the board.
4. At the start of the game (or right after White's first move), Nextply learns the pieces, draws a green grid over the squares, and switches to its own copy of the board. The status dot turns green, with "Your move" or "Oscar's move" beside it.
5. Nextply assumes you play the side at the bottom of the board. If you don't, open **Settings** and change "I play" from Automatic to your colour.
6. On your turn, Nextply thinks for about a second and then shows the best move, with an arrow on its board. The move stays the same for that position, even while you have a piece selected. Play it, or anything else, on Duolingo; Nextply follows both sides.
7. If Nextply misses some moves (both sides moved before the board was still), it rebuilds the position from the board once the board is still and reads clearly, says so under the status, and carries on; the move list shows "…" where moves were not seen. If the status says "Lost track" or "Not sure which move" for more than a moment, compare Nextply's board with Duolingo's, then in **Settings** use **Restart Game** (at the start of a game), or **Use the Board** and **Set Position** (correct the FEN first if needed).
8. Click **Stop** (⌘.) to stop watching the window.

You can copy the position, the game or the best line with the copy buttons (in the Live tab, the one for the position is in Settings) or from the Edit menu: **Copy Position (FEN)** (⇧⌘C), **Copy Game (PGN)** (⌥⌘C) and **Copy Best Line** (⌃⌘C).

## Privacy

- Nextply sees only the window (or display) you pick in the system picker, and only as video: no audio, microphone, camera or Photos.
- The captured frames stay in memory. Only when Nextply loses track or has to rebuild the position from the board, it saves the board images of the last 10 seconds (the board region only, scaled down) with a short description of the game, in `~/Library/Application Support/Nextply/Incidents/` on your Mac, to help find out what went wrong. It keeps the last 5 such incidents, at most 50 MB, and you can delete the folder at any time.
- It makes no network connections, has no accounts and sends no telemetry.

## Licence

Nextply is free software under the GNU General Public License, version 3 (`LICENSE`). It includes the Arasan chess engine (through ArasanEmbedded), SwiftChessTools and the mpchess piece set; their licences and notices are in `THIRD_PARTY_NOTICES.md`. Both files also ship inside the app, in `Nextply.app/Contents/Resources`.

## Building from source

### Requirements

- A Mac with Apple silicon (the engine is arm64 only), macOS 27 or later.
- Xcode 27.2 (Swift 6.4).
- XcodeGen 2.49 or later, only if you change `project.yml` (`brew install xcodegen`).
- Network access the first time you build, so Swift Package Manager can fetch the two pinned packages. The app itself never uses the network.

### Build and run

Open `Nextply.xcodeproj` in Xcode and run the `Nextply` scheme, or from the repository root:

```sh
xcodebuild -project Nextply.xcodeproj -scheme Nextply -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData build
open .build/DerivedData/Build/Products/Debug/Nextply.app
```

For a Release build use `-configuration Release`; the app is then at `.build/DerivedData/Build/Products/Release/Nextply.app`.

Signing uses automatic signing with the team in `project.yml` (`DEVELOPMENT_TEAM`). To build with another Apple ID, change that value and run `xcodegen generate`. Hardened Runtime is on and App Sandbox is off (see `project.yml` for why). The app icon is an Icon Composer document, `Nextply/AppIcon.icon`.

### Test

The tests live in the local package and run the real embedded engine:

```sh
cd Packages/NextplyKit
swift test
```

They include:

- `MoveTrackerTests`: the tracker on synthetic observations (castling, en passant, promotions and underpromotion, the promotion picker, check, mate, stalemate, two plies between frames, animations, transient empty squares, a selected piece (also one picked up before the last moves were confirmed), ambiguity, loss, continuing from the board after missed moves (side to move, castling rights, move numbers, boards that are impossible or unclear), new games, resync by FEN).
- `IncidentRecorderTests`: which frames an incident keeps, one incident at a time, and the clean-up of old incidents.
- `TestBoardTests`: end to end on `Fixtures/TestBoard/board.html`, rendered offscreen by WebKit (nothing appears on screen), including Yiming's game that 1.0.1 lost after 13... Qxe2, continued from the board after three or four missed plies.
- `LiveSessionTests`: the live pipeline and engine requests, including the time from a confirmed position to the first suggestion, the suggestion and a saved incident after missed moves, and no "Lost track" while a promotion is being chosen; and `SteadySuggestionTests`: the suggestion is decided once per position under an engine whose best move flips at every depth, and stays while a piece is selected (on frames of the second recorded game; skipped without it).
- `LooseRegionTests` and `DarkThemeTests`: a loose or slightly cut board selection, and a check on Duolingo's dark-theme highlight (the parts that need a recording skip without one).
- `ReplayTests`: replays every session in `Fixtures/Recorded/` and prints what was recognised and tracked; replays a selected knight from the second game with the tracker two plies behind, and boards of the second and third games with the tracker three or more plies behind; and replays every incident copied into `Fixtures/Recorded/`. Skipped when there are no recordings. Add `-c release` for realistic timings.

Engine timings (printed, not asserted) for `Docs/Feasibility.md`:

```sh
cd Packages/NextplyKit
NEXTPLY_TIMING=1 swift test -c release --filter timing
```

### Debug-only tools

- **Frame recorder**: the record button in the Live tab's toolbar. With a board region selected, Record Board Frames saves each distinct board image as a PNG into `Fixtures/Recorded/<date-time>/`, plus `session.json`, for `ReplayTests`. Git ignores that folder; recorded Duolingo art must never be committed. Release builds contain no recorder.
- **Test page**: `open -a Safari Fixtures/TestBoard/board.html` plays a short game in a loop (add `?flip=1` for Black at the bottom, `?theme=dark` for a dark theme, `?moves=e2e4,e7e5,…` for another game), to try the Live tab without Duolingo.

Every build (Release too) also saves incidents, described under Privacy. To replay one, copy its folder from `~/Library/Application Support/Nextply/Incidents/` into `Fixtures/Recorded/` and run `swift test --filter ReplayTests/replayIncident`: it learns the pieces from `calibration.png`, starts from the position in `incident.json` and feeds the `frame-…` images in order. Like recordings, incidents contain Duolingo's art and must never be committed.

`Docs/Decisions.md` has the owner's decisions, `Docs/Feasibility.md` what was tested and how, and `Docs/Spec-v0.1.md` the original spec.

### Layout

```text
Nextply/                 the macOS app (SwiftUI)
  Live/                  live tab: guided setup, tracked board, suggestions
  Analysis/              manual analysis: board, FEN, engine suggestions
  Capture/               screen capture and the Debug-only frame recorder
  Shared/                chess wording, copying, the board with its evaluation bar
  AppIcon.icon           the app icon (Icon Composer)
  Assets.xcassets        piece artwork (mpchess, GPL-3.0-or-later; see THIRD_PARTY_NOTICES.md)
  Localizable.xcstrings  the UI's strings: English and Simplified Chinese
Packages/NextplyKit/     board recognition, move tracker, live session, engine protocol,
                         Arasan integration, text formatting, tests
Fixtures/TestBoard/      an original HTML test board that replays a game
Fixtures/Recorded/       Debug recordings (gitignored)
Docs/                    decisions, spec, feasibility results
project.yml              XcodeGen spec that generates Nextply.xcodeproj
```

### Troubleshooting

- *The build fails in ArasanEmbedded on x86_64*: the engine supports Apple silicon only; `project.yml` sets `ARCHS = arm64`.
- *Package resolution fails*: the first build needs network access to github.com; later builds use the cache.
- *The capture picker lists no windows*: the picker hides Nextply's own windows on purpose; make sure the browser window is open and not minimised.
