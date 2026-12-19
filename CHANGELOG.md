# Changelog

## [Unreleased]

### Added
- Added a wrapper version handshake, app/build cache-busting parameter, WebKit capability checks and bounded JavaScript error reporting for the official Twitch Embed page.
- Added explicit diagnostics for unsupported WebKit capabilities and READY-without-PLAYING states.

### Changed
- Treat Twitch playback as active only after the official Embed emits PLAYING; READY and iframe document load are no longer treated as playback success.
- Renamed the iframe load event to PLAYER_FALLBACK_DOCUMENT_LOADED and clarified its non-success meaning.


### Changed
- Switched the Twitch player screen to a native UIKit shell by default; the legacy official Twitch Embed/WebKit path is retained as an opt-in diagnostic setting under Special Accessibility.
- Kept AVFoundation playback restricted to authorized non-Twitch HLS sources; native Twitch video remains unavailable until an approved media playback path exists.
- Added explicit player-mode diagnostics and updated the playback architecture documentation and source validator.
- Replaced the in-app Twitch browser action in native-first mode with the documented Twitch iOS app deep link and an external HTTPS browser fallback; hid playback controls when no playable media source is available.


- Extracted legacy Twitch Embed WebView construction and weak JavaScript message forwarding into dedicated components; the message bridge now has an explicit attach/detach lifecycle.
- Added a dedicated navigation policy for the opt-in legacy Embed, restricting top-level navigation to the hosted wrapper and blocking pop-up windows.
- Improved the compact iPhone 6 native-first Twitch screen by hiding its unused control panel and moving the status message directly below the video surface.
- Corrected the README release and player-architecture status to reflect Beta 9 and the merged native-first player changes.
## [0.2.1-beta10] - 2026-12-19

### Changed
- Extracted the optional Twitch Embed WebKit navigation and UI delegate lifecycle into `TWINTwitchEmbedSession`.
- Kept the player controller focused on playback UI while the session owns navigation identity, initial document-load allowance, popup rejection, delegate attachment and teardown.
- Preserved the active `WKNavigation` across mini-player handoff and restored it when the full player is reopened.

### Fixed
- Updated regression checks to follow the new session-owned WebKit termination callback and popup-navigation boundary.
- Retained native-first UIKit mode without creating a `WKWebView` unless the legacy Twitch Embed option is enabled.

### Release
- Prepared **TWIN v0.2.1 Beta 10** (build 11). The release workflow publishes the unsigned IPA only from a successful main-branch iOS build.
- Physical playback compatibility has not been tested on an iPhone 6 running iOS 12.5.8.

## [0.2.1] - 2026-12-18

### Added
- Added a dedicated accessibility/diagnostics tab, local error-history view and a manual diagnostics check for account, stream API, hosted player page, Twitch Embed endpoint and read-only chat connectivity.
- Documented diagnostic and player error codes; endpoint availability is explicitly distinguished from successful video playback.

### Fixed
- Improved Twitch player startup diagnostics and local error history for WebKit/player failures.

### Release
- Published **TWIN v0.2.1 Beta 2** (`v0.2.1-beta2`), app version 0.2.1, build 5.
- Verified the release IPA from successful iOS build #429: bundle ID `com.rengin.twin`, minimum iOS 12.0, ARM64 executable, 1,149,355 bytes.
- IPA SHA-256: `9733f16ce8e4a6248caee050e9829e05b394c6ae9b3dfb52f0c199c0fa8b1ea8`.
- The IPA is unsigned. Actual Twitch playback and chat compatibility still require physical-device testing on iPhone 6 / iOS 12.5.8.

