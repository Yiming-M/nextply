# Decisions

These decisions, made by the owner (Yiming) on 2026-12-13, override `Spec-v0.1.md` wherever they conflict. Everything in the spec not changed here still applies.

## Name

- The app is called **Nextply** ("next ply": the next half-move). Use this name everywhere: app display name, targets, bundle ID `io.github.yiming-m.nextply`, docs. Earlier working names (ChessLens, Beat Oscar) are retired.
- Whether "Nextply" is free on the App Store can only be confirmed when an App Store Connect record is created; web searches on 2026-12-13 found no app or chess project using it.

## Scope

- Self-use first. The goal is for the owner to beat Oscar in Duolingo Chess. No App Store work for now, but avoid choices that would block a later release (prefer permissively licensed dependencies; keep Duolingo art out of the repository).
- Exactly two apps: a **macOS app** and an **iPadOS app**. The iPad app is used side by side (Split View or windowed) with Duolingo. Both capture the chessboard from the current screen.
- No iPhone target, no iPhone Mirroring source, no iPhone Duo work.
- **Duolingo Chess only.** Other chess UIs draw boards and pieces differently and are out of scope. On the Mac the source is the Duolingo website (duolingo.com/chess) in a browser; on the iPad it is the Duolingo app or the website in Safari.
- Keep the project simple: one app project plus at most one or two local packages; no abstraction layers the two apps do not need.

## Implementation choices (left to the implementer, recommendations recorded)

- **Engine:** start with ArasanEmbedded (MIT, in-process SwiftPM package for iOS/iPadOS/macOS on arm64, bundled network), pinned to an exact version, behind a small engine protocol. Caissa 2.0 only if Arasan proves unsuitable; its official releases are x64 Windows binaries only, so it would need porting. Engine strength is not the bottleneck against Oscar.
- **Model training is allowed.** The engine needs none. For piece recognition, start with templates calibrated from the starting position (Duolingo's piece art is fixed); train a small classifier only if templates are not reliable enough.
- **Capture:** ScreenCaptureKit with the system content-sharing picker (`SCContentSharingPicker`) on both platforms. On iPadOS 27, full-display capture with the `screen-capture` background mode (as in Apple's iOS 27 sample) so capture continues while Duolingo is the active app. Video only: no audio, microphone, camera or Photos.
- **Acceptance (M1, Mac)** is reduced to four checks; the rest of spec section 10 is dropped for now:
  1. Three complete games against Oscar with no wrongly recorded move.
  2. Unit tests for castling both ways, en passant, promotions including underpromotion, check, mate and stalemate.
  3. First suggestion within 1 second of a confirmed position.
  4. Stop releases the capture immediately.
- **Replay fixtures:** a Debug-only frame recorder may save frames for replay tests. Recorded Duolingo frames stay out of git (a gitignored local folder). Release builds never persist frames.
