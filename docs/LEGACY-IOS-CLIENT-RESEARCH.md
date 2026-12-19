# Legacy iOS Twitch Client Research

**Research date:** 2026-12-19  
**Target device:** iPhone 6 (Apple A8, ARM64), iOS 12.5.8  
**Purpose:** Compare existing clients and extract a safe, testable plan for TWIN. This document is a source audit, not a claim that any candidate has been installed or tested on the target phone.

## Executive conclusion

No reviewed repository proves that a complete third-party Twitch client currently plays a live stream on a physical iPhone 6 running iOS 12.5.8.

The closest *device-targeted test candidate* is **TwitchAdBlock LTS (bundled Twitch 12.8.1)**: its tweak Makefile targets ARM64 and iOS 12.4, and its March 2025 release contains an LTS IPA. However, it is a modified copy of the official Twitch app with hooks into Twitch's internal classes and media requests. It is not a standalone, reusable player engine and should not become TWIN's playback implementation.

The most interesting *network architecture reference* is **Twitcher**, but its declared build targets skip iOS 12 on ARM64, its GitHub repository has no declared license, and its playback implementation obtains Twitch playback tokens through the website's undocumented GraphQL interface. Its source must not be copied into TWIN, and its Twitch-specific playback route must not be ported.

**Recommended TWIN direction:** retain the official Twitch Embed for Twitch content; keep AVPlayer restricted to user-owned, licensed, or otherwise explicitly authorized non-Twitch HLS. Focus the next engineering work on isolating and diagnosing the official Embed in iOS 12 WebKit, rather than trying to recreate Twitch's private playback pipeline.

## Device constraints

- iPhone 6 is an ARM64 device; its target OS here is iOS 12.5.8.
- An ARM64 binary alone does not establish compatibility: the deployment target, linked frameworks, app packaging/signing, and runtime APIs must also support iOS 12.
- CI can verify compilation and simulated JavaScript behavior. It cannot prove that the current Twitch player, current Twitch services, and iOS 12 WebKit will actually deliver picture and audio on the physical phone.
- A candidate is not considered verified until the target phone shows both picture and sound continuously for at least 60 seconds, and pause/resume and orientation behavior have been checked.

## Repository comparison

| Project | What it is | iOS/device findings | Useful research value | Decision for TWIN |
|---|---|---|---|---|
| [TwitchAdBlock](https://github.com/level3tjg/TwitchAdBlock) | Jailbreak tweak / sideload-injected modification of the official Twitch app | Makefile: `iphone:clang:latest:12.4`, `ARCHS = arm64`. Release `v23.4-0.1.5` (2025-03-05) includes `TwitchAdBlock_12.8.1-0.1.5-LTS.ipa`. | Best external candidate for checking whether an older official Twitch build can still run on the device/OS family. | Do not transplant its private Twitch hooks or proxy path into TWIN. Treat the LTS IPA only as a separate optional compatibility benchmark; its 2025 status is not proof of service compatibility in December 2026. |
| [Twitcher](https://github.com/samcejko-archive/twitch-ios6) | Full Objective-C Twitch client with a custom network stack and local media proxy | README declares armv7/iOS 5–10 and arm64/iOS 14–17. iOS 12.5.8/arm64 is not a declared target. GitHub metadata reports no license and the tracked tree has no LICENSE file. | Its generic design demonstrates TLS client, connection reuse, local loopback proxy, HLS playlist normalization, Range forwarding, and player/network separation. | No source-code copying without a license. Do not port the Twitch-specific token/playlist path: its `TWGQL.m` requests `streamPlaybackAccessToken` / `videoPlaybackAccessToken` from Twitch GraphQL and `TWPlayback.m` builds an Usher playlist URL. |
| [Frosty](https://github.com/tommyxchow/frosty) | Active Flutter client with both WebView and native player abstractions | iOS deployment target is 15.0 in both Podfile and Xcode project; it cannot run on iOS 12. The repo is AGPL-3.0. | Good example of a shared player interface with separate WebView/native implementations and testable playback state. | Architecture may be studied, but no direct code integration: incompatible deployment target, AGPL obligations, and native playback relies on Twitch's undocumented playback-token GraphQL response. |
| [Twitchy](https://github.com/rafaelreverberi/Twitchy) | Early SwiftUI client with configurable external streaming sources and AVPlayer | Xcode project sets iOS deployment target to 17.0. README labels it an early development preview; physical device and real Twitch source behavior are not fully verified. MIT license. | Useful source-provider abstraction, ordered fallback, session lifecycle, and AVPlayer ownership patterns. | Cannot run on iPhone 6/iOS 12. Its user-configured source/server model is not a supported Twitch playback endpoint and does not replace the required official Embed. |
| [TwitchPlayer](https://github.com/Chris-Perkins/TwitchPlayer) | Swift WKWebView wrapper around Twitch's official Embed | Podspec says iOS 8.0, but the project has not been updated since 2020-06-14. README says Twitch changed its base-URL requirement in June 2020 and the maintainer could not validate a fix. | Historical reference for the official Embed API inside WKWebView. | TWIN already has a more purpose-built Embed wrapper and lifecycle separation; this old wrapper does not supply a tested iOS 12 fix. |
| [evtukhov/twitch](https://github.com/evtukhov/twitch) | Vue-based legacy web app/bookmarklet | README describes an iOS 6 web app and package browserslist includes iOS >= 6. Repository has no declared license. Stream view feeds a URL to HTML `video`; its API helper posts to Twitch's undocumented GraphQL endpoint. | Historical evidence that a lightweight legacy web shell can be built for old WebKit. | Do not reuse its code or private GraphQL playback path. Its browser target does not prove current Twitch playback works. |

### Primary source checks

**TwitchAdBlock**
- [Makefile](https://github.com/level3tjg/TwitchAdBlock/blob/master/Makefile) sets deployment target 12.4 and ARM64.
- [Build workflow](https://github.com/level3tjg/TwitchAdBlock/blob/master/.github/workflows/build.yml) downloads the 12.8.1 LTS Twitch IPA and injects/builds the tweak.
- [Release v23.4-0.1.5](https://github.com/level3tjg/TwitchAdBlock/releases/tag/v23.4-0.1.5) published 2025-03-05 and includes the LTS IPA.
- [License](https://github.com/level3tjg/TwitchAdBlock/blob/master/LICENSE) is MIT.
- [TwitchAdBlock.plist](https://github.com/level3tjg/TwitchAdBlock/blob/master/TwitchAdBlock.plist) filters the official `tv.twitch` bundle. `Tweak.x` hooks `NSURLSession`, `AVURLAsset`, and Twitch's internal resource-loader/player classes. This confirms it is not a standalone player library.

**Twitcher**
- [README](https://github.com/samcejko-archive/twitch-ios6/blob/main/README.md) and [Makefile](https://github.com/samcejko-archive/twitch-ios6/blob/main/Makefile) declare the two separate device/OS targets.
- [TWMediaProxy](https://github.com/samcejko-archive/twitch-ios6/blob/main/src/Net/TWMediaProxy.h) documents the loopback HTTP proxy and HLS/Range handling.
- [TWTLSSocket](https://github.com/samcejko-archive/twitch-ios6/blob/main/src/Net/TWTLSSocket.h) documents the Mbed TLS transport.
- [TWGQL](https://github.com/samcejko-archive/twitch-ios6/blob/main/src/Twitch/TWGQL.m) and [TWPlayback](https://github.com/samcejko-archive/twitch-ios6/blob/main/src/Twitch/TWPlayback.m) show that its Twitch live/VOD playback depends on GraphQL playback tokens and an Usher playlist URL.
- [GitHub repository metadata](https://api.github.com/repos/samcejko-archive/twitch-ios6) reports `license: null`.

**Frosty**
- [Podfile](https://github.com/tommyxchow/frosty/blob/main/ios/Podfile) and [Xcode project](https://github.com/tommyxchow/frosty/blob/main/ios/Runner.xcodeproj/project.pbxproj) set iOS 15.0.
- [VideoPlayerInterface](https://github.com/tommyxchow/frosty/blob/main/lib/screens/channel/video/video_player_interface.dart) separates the shared player UI contract from player implementations.
- [Playback access token model](https://github.com/tommyxchow/frosty/blob/main/lib/models/playback_access_token.dart) parses Twitch's GraphQL playback token response.
- [License](https://github.com/tommyxchow/frosty/blob/main/LICENSE) is AGPL-3.0.

**Twitchy**
- [Xcode project](https://github.com/rafaelreverberi/Twitchy/blob/main/Twitchy.xcodeproj/project.pbxproj) sets iOS 17.0.
- [Playback architecture](https://github.com/rafaelreverberi/Twitchy/blob/main/Packages/TwitchyKit/Sources/TwitchyPlayback/PlaybackController.swift) and [source manager](https://github.com/rafaelreverberi/Twitchy/blob/main/Packages/TwitchyKit/Sources/TwitchySources/StreamingSources.swift) show provider/session separation and ordered source fallback.
- [Limitations](https://github.com/rafaelreverberi/Twitchy/blob/main/docs/LIMITATIONS.md) explicitly separates fixture verification from real Twitch and physical-device verification.
- [License](https://github.com/rafaelreverberi/Twitchy/blob/main/LICENSE) is MIT.

**TwitchPlayer and the legacy web app**
- [TwitchPlayer podspec](https://github.com/Chris-Perkins/TwitchPlayer/blob/master/TwitchPlayer.podspec) says iOS 8.0 and MIT; [README](https://github.com/Chris-Perkins/TwitchPlayer#readme) documents the 2020 base-URL issue.
- [Legacy web app package](https://github.com/evtukhov/twitch/blob/main/package.json) lists iOS >= 6; [stream view](https://github.com/evtukhov/twitch/blob/main/src/Views/Stream/Show.vue) uses HTML video, and [API helper](https://github.com/evtukhov/twitch/blob/main/src/Utilites/Api.js) posts to `gql.twitch.tv/gql`.

## Twitch playback and compliance boundary

Twitch's current [Developer Services Agreement](https://legal.twitch.com/legal/developer-agreement) requires use of Twitch's embeddable player for Twitch video content unless Twitch gives prior written permission for another player/system. It also prohibits interfering with the embed, including its advertisements.

The current [Embed requirements](https://dev.twitch.tv/docs/embed) require HTTPS and the `parent` parameter. The [Video & Clips documentation](https://dev.twitch.tv/docs/embed/video-and-clips/) states that embedded video windows must be at least 400x300 pixels.

Therefore:
- Do not add a Twitch-specific direct-HLS extractor to TWIN.
- Do not scrape or depend on undocumented Twitch GraphQL playback tokens, private endpoints, signatures, or internal app classes.
- Do not route Twitch video around the official player with AVPlayer or a proxy.
- Keep native AVPlayer only for user-owned, licensed, or explicitly authorized non-Twitch HLS sources. The current source validation in TWIN already blocks Twitch media/CDN hosts.

## Current TWIN state verified during this audit

- `player/index.html` loads Twitch's official Embed SDK, supplies a `parent` hostname, requests 400x300 layout dimensions, and has a direct official-iframe fallback.
- It reports SDK/Embed lifecycle events including READY, PLAY, PLAYING, PAUSE, OFFLINE, ONLINE, and PLAYBACK_BLOCKED.
- Its fallback reports iframe document load separately and explicitly does not treat it as confirmed video playback.
- `scripts/test-twitch-player.js` covers SDK loading/retry/timeouts, the event bridge, parent/autoplay settings, layout, and iframe fallback behavior. These are mocked JavaScript tests, not live Twitch playback tests.
- `TWINPlaybackSource.m` rejects Twitch media/CDN URLs from the authorized-HLS AVPlayer source path.
- The current architecture keeps the legacy Embed opt-in and does not instantiate WebKit in the default native-first Twitch screen.

## Engineering decision and next steps

1. **Keep the production architecture unchanged for this audit.** Do not replace the Embed with a reverse-engineered media pipeline.
2. **Build a minimal Embed compatibility probe** separately from the main player UI. It should use only Twitch's official Embed/iframe, a visible landscape 400x300 player, HTTPS, and the correct `parent`.
3. **Improve diagnostics around actual milestones:** document navigation start/finish/failure; SDK script loaded/failed/timed out; iframe created/loaded/failed; Embed READY; player PLAY/PLAYING/PLAYBACK_BLOCKED; and explicit user tap. Keep “document loaded”, “player ready”, and “video playing” as three distinct states.
4. **Compare SDK Embed and direct official iframe independently.** An iframe `load` event is not evidence that video decoded or audio played.
5. **Add tests for event ordering and timeout/error classification**, then run existing unit tests and the iOS build in GitHub Actions.
6. **Physical acceptance test on iPhone 6:** start via a user tap; verify picture and audio continuously for at least 60 seconds; then pause/resume, rotate to landscape, test fullscreen, and record the diagnostic log.
7. **Use TwitchAdBlock LTS only as an optional external control experiment**, if the owner chooses to test the old official app separately. A pass/fail there would inform whether the old official app can still play on the device, but it would not validate TWIN's Embed and would not authorize copying its hooks.

## Status

- Comparative source audit: **completed for the repositories listed above**.
- TWIN production code changed by this research: **no**.
- TWIN physical-device playback verified: **no**.
- Next implementation target: **isolated official-Embed compatibility probe and richer startup diagnostics**.
