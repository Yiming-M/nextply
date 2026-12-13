# Decisions

These decisions, made by the owner (Yiming) on 2026-12-13, override `Spec-v0.1.md` wherever they conflict. Everything in the spec not changed here still applies.

## Name

- The app is called **Nextply** ("next ply": the next half-move). Use this name everywhere: app display name, targets, bundle ID `io.github.yiming-m.nextply`, docs. Earlier working names (ChessLens, Beat Oscar) are retired.
- Web searches on 2026-12-13 found no app or chess project using the name.

## Scope

- **macOS only, self-use first** (decided 2026-12-13; this replaces the earlier two-app plan and an interim App Store plan). The goal is for the owner to beat Oscar in Duolingo Chess.
  - There is no iPadOS app and no App Store release of anything.
  - Distribution: a Developer ID signed, notarized dmg on the GitHub repository's Releases page, and a Homebrew cask. Hardened Runtime is on so the app can be notarized. App Sandbox is optional and kept only where it costs nothing.
  - Licence: **GPL-3.0** (decided 2026-12-13; full text in `LICENSE`). GPL-compatible dependencies are acceptable; the engine stays ArasanEmbedded as planned. Keep Duolingo art out of the repository.
  - Repository: https://github.com/Yiming-M/nextply, private until the first release (the owner's call).
- The app captures the chessboard from the Mac's screen.
- No iPadOS or iPhone target, no iPhone Mirroring source, no iPhone Duo work.
- **Duolingo Chess only.** Other chess UIs draw boards and pieces differently and are out of scope. The source is the Duolingo website (duolingo.com/chess) in a browser on the Mac.
- Keep the project simple: one app project plus at most one or two local packages; no abstraction layers the app does not need.

## Implementation choices (left to the implementer, recommendations recorded)

- **Engine:** start with ArasanEmbedded (MIT, in-process SwiftPM package for Apple arm64, bundled network), pinned to an exact version, behind a small engine protocol. Caissa 2.0 only if Arasan proves unsuitable; its official releases are x64 Windows binaries only, so it would need porting. Engine strength is not the bottleneck against Oscar.
- **Model training is allowed.** The engine needs none. For piece recognition, start with templates calibrated from the starting position (Duolingo's piece art is fixed); train a small classifier only if templates are not reliable enough.
- **Capture:** ScreenCaptureKit with the system content-sharing picker (`SCContentSharingPicker`). Video only: no audio, microphone, camera or Photos.
- **Acceptance (M1, Mac)** is reduced to four checks; the rest of spec section 10 is dropped for now:
  1. Three complete games against Oscar with no wrongly recorded move.
  2. Unit tests for castling both ways, en passant, promotions including underpromotion, check, mate and stalemate.
  3. First suggestion within 1 second of a confirmed position.
  4. Stop releases the capture immediately.
- **Replay fixtures:** a Debug-only frame recorder may save frames for replay tests. Recorded Duolingo frames stay out of git (a gitignored local folder). Release builds never persist frames.
