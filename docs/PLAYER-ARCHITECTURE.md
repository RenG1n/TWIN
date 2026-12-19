# TWIN playback architecture and Twitch compliance

Updated: 2026-12-19

## Decision

TWIN must use Twitch's official embeddable player for Twitch live streams and VODs unless Twitch first grants explicit written permission to use another player.

The Twitch Developer Services Agreement says that an app must adopt and integrate Twitch's embeddable player for all Twitch video content and may not use another player or system to display Twitch video content without Twitch's prior written permission. It also prohibits obscuring or interfering with the embed, including its advertisements.

Official references:
- [Twitch Developer Services Agreement — Embeddable Experiences](https://legal.twitch.com/legal/developer-agreement)
- [Twitch Embedding requirements](https://dev.twitch.tv/docs/embed)
- [Twitch Video & Clips embed documentation](https://dev.twitch.tv/docs/embed/video-and-clips)
- [Twitch Get Streams API](https://dev.twitch.tv/docs/api/reference/streams)
- [Twitch Get Videos API](https://dev.twitch.tv/docs/api/reference/videos)

## What the public Helix API provides

The public Get Streams and Get Videos endpoints provide discovery and metadata used by TWIN: stream/channel identifiers, titles, categories, viewer counts, thumbnail URLs, VOD IDs, durations, view counts and public Twitch URLs.

These endpoints are not documented as providing a supported direct HLS playback URL for a third-party AVPlayer. TWIN must not scrape private player endpoints, reverse-engineer undocumented GraphQL calls, or extract playback tokens as a substitute for an approved integration.

## Approved playback path for Twitch content

When enabled by the user, the legacy compatibility mode uses:
1. Twitch's official JavaScript Embed API.
2. Twitch's official direct iframe embed as a fallback if the SDK cannot load.
3. The required `parent` parameter, HTTPS, minimum embed dimensions, ads and other embed requirements.

The legacy Embed mode is now opt-in and disabled by default. The native-first player shell does not load Twitch Embed or create a WKWebView. It currently shows a clear unavailable-source message for Twitch video because the public Helix API does not provide a supported direct HLS URL for AVPlayer. The visible Twitch action first attempts Twitch's documented iOS app deep link and falls back to the official HTTPS channel/VOD page in the external browser. The setting is exposed in «Специальные возможности» as «Устаревший Twitch Embed» so the previous path can be re-enabled for diagnosis without rebuilding the app.

Twitch documents a minimum embedded player size of 400×300 pixels. When the legacy Embed is enabled, TWIN should guide the user to landscape rather than shrink the embed below that minimum.

## Legacy iOS compatibility boundary

Twitch's current [supported browsers guidance](https://help.twitch.tv/s/article/supported-browsers) officially lists current browser releases and warns that other browsers may work without a guarantee that every feature will operate correctly. It does not list the legacy Safari/WebKit bundled with iOS 12.5.8 as a supported browser. This does not prove that the official Embed player cannot work on iPhone 6, but it means TWIN cannot claim official compatibility with that legacy WebKit version.

Twitch also requires embedded video windows to be at least 400×300 pixels. TWIN keeps the embed's CSS layout box at 400×300 and scales only its visual presentation to fit the narrow screen; the user must still be able to access Twitch's own controls and fullscreen flow.

GitHub Actions verifies source contracts, the hosted wrapper's JavaScript behavior, and the iOS build. It cannot verify that Twitch's live service, current Embed SDK, or media codecs work inside the physical iPhone 6 / iOS 12.5.8 WebKit runtime. The final acceptance test must therefore be performed on that device and confirm both picture and audio for at least 60 seconds. A timeout or fallback iframe load is not counted as successful playback.

If the current Twitch Embed SDK is incompatible with iOS 12, TWIN must show a clear compatibility/network diagnostic and retain the supported Embed path. It must not bypass Twitch's player requirement by extracting private HLS URLs or sending Twitch media to AVPlayer.

## Where AVPlayer is allowed

A separate native AVPlayer engine may be developed for:
- user-owned local media;
- user-provided media URLs for which the user has the necessary playback and distribution rights;
- a stream source supplied under a separate licence or written permission that explicitly permits playback in a third-party player.

It must not be used to replace Twitch's official player for Twitch content without prior written Twitch permission.

## Current source routing

`TWINPlaybackSource` is the immutable source model used by the shared player and native HLS test surface. It distinguishes Twitch channels, Twitch VODs, and explicitly authorized non-Twitch HLS sources. Its factory normalizes and validates channel logins and numeric VOD IDs, requires credential-free HTTPS for HLS, and rejects Twitch media/CDN hostnames.

`TWINEngine` is the AVFoundation backend. Its typed `loadSource:` entry point accepts only the authorized-HLS source kind; `loadHLSURL:` remains a lower-level compatibility entry point with its own HTTPS, credential and Twitch-host checks. Both checks are intentional defense in depth. Playback intent is tracked separately from AVPlayer's asynchronous time-control state so a late Playing/Waiting callback cannot undo a user pause or start a stall-recovery timer without an active play request.

`TWINPlayerViewController` owns the native UIKit player shell and lifecycle. Twitch channel/VOD sources default to the native shell and do not instantiate or load WKWebView. The optional legacy path is constructed by `TWINLegacyTwitchEmbedFactory`; `TWINLegacyTwitchEmbedBridge` owns the weak JavaScript message proxy, validates message shape and load-generation tokens before forwarding events, and manages its attach/detach lifecycle. `TWINLegacyTwitchEmbedNavigationPolicy` evaluates navigation actions independently from the player controller. `TWINTwitchEmbedSession` owns the optional Embed's `WKNavigationDelegate` / `WKUIDelegate` lifecycle, active navigation identity, initial-load allowance and stale-navigation filtering, then reports lifecycle events to `TWINPlayerViewController` through a narrow delegate protocol. The controller continues to own player UI, playback-generation invalidation and Embed event interpretation. These components are used only when `TWINLegacyTwitchEmbedEnabled` is explicitly enabled. Authorized HLS sources continue through the AVFoundation engine. The native Twitch video source remains an unresolved integration requirement; this change does not claim that Twitch playback works without its official Embed.

## Remaining separation work

The Embed construction, JavaScript message-handler lifecycle, and WebKit navigation-delegate lifecycle are isolated. `TWINTwitchEmbedSession` intentionally does not own player UI or JavaScript playback commands; the controller remains responsible for translating session callbacks into UI state and invalidating player command/seek generations on navigation failures. Mini-player handoff detaches the old session delegates and recreates the session when the same WebView is adopted by the full player. The separation must preserve hosted-page fallback behavior, navigation restrictions and iOS 12 compatibility. It must not move Twitch video to AVPlayer.

## Acceptance tests

For Twitch Embed on iPhone 6 / iOS 12.5.8:
- HTTPS hosted wrapper returns successfully.
- Twitch embed receives the correct `parent` domain.
- Official player reaches its ready state.
- User can start playback with an explicit tap.
- Picture and audio play for at least 60 seconds.
- Pause/resume, rotation and fullscreen behave correctly where the device supports them.
- Fallback iframe is tested separately; iframe document load alone is not counted as playback success.

For an optional native AVPlayer engine:
- test only with a permitted HLS or local source;
- verify H.264/AAC compatibility, buffering, seek behavior, interruptions, memory use and background/foreground transitions on the actual iPhone 6;
- keep the feature isolated from Twitch streams unless written permission is obtained.


## iOS 12 Embed observability

The hosted wrapper uses an explicit `WRAPPER_VERSION` and reports it to the native bridge on startup. The app adds its short version and build number as the `v` query item to reduce stale GitHub Pages cache reuse. The wrapper reports the user-agent and the availability of the browser APIs it checks before loading Twitch's SDK. Runtime JavaScript errors and unhandled promise rejections are forwarded with bounded text and a maximum of five reports per document.

The wrapper distinguishes the following milestones:
- `WRAPPER_VERSION`: the deployed wrapper version was loaded.
- `PLAYER_UNSUPPORTED`: one or more checked browser APIs are missing; SDK startup is skipped.
- `READY`: Twitch initialized its player. This is not playback.
- `PLAYING`: Twitch reported active playback; only this event marks Twitch playback as active in TWIN.
- `PLAYER_READY_NO_PLAYING`: the player initialized but did not report playback after the initial wait.
- `PLAYER_FALLBACK_DOCUMENT_LOADED`: the direct iframe document loaded. This does not confirm video or audio.

The wrapper's browser capability list is a diagnostic gate, not a claim that the listed APIs are Twitch's complete internal requirements. If the Embed SDK reports additional runtime errors, those errors must guide any further compatibility checks. A successful wrapper load, iframe load, HTTP 200 or player READY event is never treated as proof of picture and sound.

New player error codes:
- `TWIN-P010`: JavaScript error from the hosted wrapper.
- `TWIN-P011`: required browser capability unavailable.
- `TWIN-P012`: READY received without subsequent PLAYING.

A physical iPhone 6 test is still needed to verify picture, sound, fullscreen behavior and at least 60 seconds of stable playback.
