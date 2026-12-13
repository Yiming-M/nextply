# Nextply

A macOS app that reads the Duolingo Chess board from the screen and suggests your next move with a local chess engine. You always make your own moves; Nextply never clicks, types or plays for you.

Status: first stage (feasibility). The manual analysis path works; screen capture is a probe; piece recognition and move tracking are not built yet. See `Docs/Feasibility.md` for what was tested, `Docs/Decisions.md` for the owner's decisions and `Docs/Spec-v0.1.md` for the original spec.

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

Engine timings (printed, not asserted) for `Docs/Feasibility.md`:

```sh
cd Packages/NextplyKit
NEXTPLY_TIMING=1 swift test -c release --filter timing
```

## Using it

- **Analysis tab**: the board starts at the standard position. Play moves for both sides on the board, or paste a FEN and press Load FEN. Nextply then searches for one second and shows the best move for the side to move in SAN and as squares (for example `Nf3`, `g1 → f3`), an arrow on the board, the evaluation (always from White's side: `+` means White is better) and the top three lines. Undo, Flip board and New game are below the board.
- **Capture tab** (probe): Choose Window… opens the system window picker; pick the browser window with the board. Drag on the preview around the 8×8 squares; the cropped board then updates live with an 8×8 grid to check alignment. Stop ends the capture. To try it without Duolingo, open the bundled test page: `open -a Safari Fixtures/TestBoard/board.html`.
- **Frame recorder** (Debug builds only): with a board region selected, Record Board Frames saves each distinct board image as a PNG into `Fixtures/Recorded/<date-time>/`, plus `session.json`. Git ignores that folder; recorded Duolingo art must never be committed.

## Privacy

- Capture starts only after you pick a window in the system picker. Video only: no audio, microphone, camera or Photos access is requested.
- Frames stay in memory. Release builds contain no code that writes frames to disk; only Debug builds have the recorder, and it saves only when you press Record.
- No network use at runtime, no accounts, no telemetry.

## Layout

```text
Nextply/                 the macOS app (SwiftUI)
  Analysis/              manual analysis: board, FEN, engine suggestions
  Capture/               capture probe and the Debug-only frame recorder
Packages/NextplyKit/     engine protocol, Arasan integration, text formatting, tests
Fixtures/TestBoard/      an original HTML test board for the capture probe
Fixtures/Recorded/       Debug recordings (gitignored)
Docs/                    decisions, spec, feasibility results
project.yml              XcodeGen spec that generates Nextply.xcodeproj
```

## Troubleshooting

- *The build fails in ArasanEmbedded on x86_64*: the engine supports Apple silicon only; `project.yml` sets `ARCHS = arm64`.
- *Package resolution fails*: the first build needs network access to github.com; later builds use the cache.
- *The capture picker lists no windows*: the picker hides Nextply's own windows on purpose; make sure the browser window is open and not minimised.
