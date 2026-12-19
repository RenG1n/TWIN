# TWIN

## Current build
- Latest published release: **TWIN v0.2.1 Beta 10** — version **0.2.1**, build **11**; tag `v0.2.1-beta10`.
- In the opt-in legacy Twitch Embed mode, TWIN's centered Play/Stop and quality controls are available when the official Twitch Embed SDK reports READY. If the SDK cannot load, the app uses Twitch's direct iframe fallback, hides native controls that cannot control that cross-origin iframe, and shows a retry action. The iframe's onload event confirms only that its document loaded; it does not confirm video playback. Native-first mode remains the default and does not instantiate WebKit.
- Verified app metadata: bundle ID `com.rengin.twin`, iPhone-only, ARM64, minimum iOS **12.0**.
- Beta 10 IPA: **1,203,744 bytes**. The package is unsigned; install it only through a compatible signing or jailbreak-based workflow.
- iOS build **#716** and GitHub Release publication run **#256** both succeeded; the release workflow verified the IPA from the successful main-branch build.
- Earlier Beta releases remain available as archived releases; they are not the current build.
- Twitch video playback, chat and fullscreen still require hands-on verification on an iPhone 6 running iOS 12.5.8; GitHub Actions cannot replace this device test.
- The native-first player refactor is merged in [PR #23](https://github.com/RenG1n/TWIN/pull/23). Twitch Embed remains available only through the opt-in switch in Accessibility settings; the default Twitch screen does not create a WKWebView. [PR #29](https://github.com/RenG1n/TWIN/pull/29) extracts the optional Embed navigation and UI-delegate lifecycle into `TWINTwitchEmbedSession` and preserves `WKNavigation` identity across mini-player handoff. [PR #24](https://github.com/RenG1n/TWIN/pull/24) improves the compact iPhone 6 status layout, and [PR #25](https://github.com/RenG1n/TWIN/pull/25) removes the unused control strip, and [PR #26](https://github.com/RenG1n/TWIN/pull/26) fixes initialization order for the player status constraint. This does **not** make Twitch video play in AVPlayer: the public Helix API does not expose a supported direct media URL.
- The beta build includes QR-based Twitch Device Code login and the official Twitch embedded video player. The Home feed supports live preview thumbnails, viewer counts, channel avatars and local favorites. The custom player includes play/pause, stop, a VOD-only seek timeline, Twitch-provided quality selection, a TWIN immersive layout and a mini-player. The Twitch iframe is explicitly granted fullscreen permission (including the legacy WebKit attribute) so its own fullscreen control can request iOS WebKit’s native media presentation where supported. VoiceOver labels cover the player, chat, mini-player and tab controls; the VOD timeline exposes the current position and duration, while live playback announces that seeking is unavailable. Non-interactive embedded mini-player controls are hidden from VoiceOver to avoid dead-end elements. Chat connection attempts now have a 20-second timeout, so a stalled Twitch handshake does not leave the chat in a permanent connecting state; stale timeout callbacks cannot close a newer or already joined session. Helix API requests now use a dedicated ephemeral session with a 20-second inactivity timeout, a 45-second total resource limit, no persistent URL cache and at most four concurrent connections per host. IRC chat setup now fails closed if either TLS stream refuses the peer-name and certificate-chain validation settings; the connection is closed before Twitch credentials are sent. OAuth authorization-code exchange, user lookup, token validation/refresh and QR device-code polling use a separate ephemeral session with the same bounded timeouts, disabled URL caching/cookies and at most two concurrent connections per host. Actual playback, fullscreen and chat still require validation on an iPhone 6 running iOS 12.5.8. OAuth validation rejects non-object JSON before field access and stores only validated string scopes. Authorization-code login, QR Device Code Flow and token refresh share a guarded Keychain token-pair writer that restores the prior pair or clears inconsistent entries if a write fails. QR and PKCE login attempts share a generation guard: a new attempt cancels the previous session, stale authorization/poll/profile responses cannot update the active account, and sign-out invalidates pending login callbacks.


Native Twitch companion client prototype for **iPhone 6 / iOS 12.5.8**.


## Project links

- [GitHub repository](https://github.com/RenG1n/TWIN)
- [TWIN v0.2.1 Beta 10 — latest published IPA](https://github.com/RenG1n/TWIN/releases/tag/v0.2.1-beta10) — build 11 from the successful main-branch build #716.
- [TWIN v0.2.1 Beta 6 — archived published IPA](https://github.com/RenG1n/TWIN/releases/tag/v0.2.1-beta6) — retained unchanged.
- [TWIN v0.2.1 Beta 2 — archived release](https://github.com/RenG1n/TWIN/releases/tag/v0.2.1-beta2).
- [Verified iOS build #463](https://github.com/RenG1n/TWIN/actions/runs/50463114769) — successful source validation, Xcode Release build, alternate-icon verification, unsigned IPA packaging and artifact upload.
- [GitHub Release publication run #87](https://github.com/RenG1n/TWIN/actions/runs/50463235198) — verified and published the exact IPA from build #463.
- [iOS build workflow](https://github.com/RenG1n/TWIN/actions/workflows/ios-build.yml)
- [Published releases](https://github.com/RenG1n/TWIN/releases)
- [Initial v0.1.1 release](https://github.com/RenG1n/TWIN/releases/tag/v0.1.1)
- [TWIN v0.2.0 beta release](https://github.com/RenG1n/TWIN/releases/tag/v0.2.0) — published unsigned beta from an earlier main-branch build.

## Twitch player hosting (one-time setup)

The embedded player wrapper is hosted at `https://reng1n.github.io/TWIN/`. GitHub Pages must be enabled once in the repository settings by an owner with admin access:

1. Open [Repository Pages settings](https://github.com/RenG1n/TWIN/settings/pages).
2. Under **Build and deployment**, set **Source** to **GitHub Actions**.
3. Save the setting. The `Deploy TWIN Twitch player page` workflow will publish the `player/` directory on the next push that changes `player/**` or the workflow file.
4. Confirm that `https://reng1n.github.io/TWIN/` opens without the GitHub Pages 404 page.

The deployment workflow deliberately does not attempt to enable Pages through the Actions token: GitHub can reject that operation with `Resource not accessible by integration`. The app's diagnostics checks the hosted page's HTTP availability, but an HTTP success does not prove that Twitch video playback works on the physical iPhone.

## Player architecture and Twitch compliance\n\nSee [docs/PLAYER-ARCHITECTURE.md](docs/PLAYER-ARCHITECTURE.md). Twitch's Developer Services Agreement requires use of its official embed for Twitch video content and prohibits another player without prior written permission. AVPlayer is therefore reserved for local, user-owned, or separately licensed media unless Twitch grants written approval for Twitch content.\n\n## Target
- Objective-C + UIKit (no Swift runtime requirement).
- Deployment target: iOS 12.0.
- Device architecture: ARM64.
- Lightweight layout: native controls, no heavy blur or always-running animation.
- Guest mode supports opening a channel by Twitch login and keeping a local favorites list; no Twitch password is collected or stored.

## Current development stage
**Current development stage — native client, QR sign-in and Twitch video embed**
- Native tab navigation: Home, Following, Search, Profile, Settings.
- Dark graphite / Twitch-purple visual theme.
- Twitch sign-in using both PKCE and Device Code Flow (QR code + short code for devices where Twitch login pages are difficult to use), Keychain token storage, validation and rotating refresh-token flow.
- Helix search for channels/categories, top live streams, followed live streams, and the complete followed-channel list (including offline channels, with cursor pagination; requires a configured Twitch Client ID and a valid Twitch user access token; followed channels additionally require `user:read:follows`).
- Home live-feed cards use Twitch stream thumbnails and Helix user profile images, with viewer count and live status overlays. The `Отслеживать` action currently saves a channel to TWIN's local favorites; it does not change the follow relationship on Twitch.
- Guest channel opening by login, local favorites stored in NSUserDefaults, and an on-demand player screen that embeds Twitch's official JavaScript player API in WKWebView. TWIN supplies a separate native control strip below the rectangular embed with play/pause, stop, a VOD timeline, quality selection from the options Twitch reports, and an immersive TWIN layout. Play/Stop commands are protected by a generation-aware 12-second timeout, so an unresponsive WebKit/Twitch callback cannot leave the native control permanently disabled; a late callback from an older command cannot overwrite a newer command's state. Pending commands are invalidated when the player screen is left or WebKit's content process terminates, and controls are re-enabled before retry. The strip stays outside the Twitch iframe and does not cover its native controls or advertisements. The TWIN fullscreen button expands the app layout only; for the iOS system media fullscreen presentation, use the fullscreen control inside the Twitch video. TWIN explicitly enables Twitch Embed's documented `allowfullscreen: true` option and preserves the generated iframe's `allowfullscreen`, `webkitallowfullscreen` and `fullscreen` permissions after Twitch creates it. Live streams are not seekable through Twitch's documented API; the timeline is enabled for VOD only. A dedicated native AVPlayer/HLS source is not available from the public Helix API. The embedded player's video itself remains subject to iOS 12 WebKit media behavior and must be validated on a physical iPhone 6. Twitch's documented embed API exposes play/pause, quality and VOD seeking, but does not document a control-hiding flag or a native iOS fullscreen handoff. TWIN therefore provides a native control strip below the embed and an app-level fullscreen layout. Twitch's native player controls remain visible and interactive; TWIN does not cover or replace them. The Twitch embed's own fullscreen control can invoke the platform media fullscreen UI where WKWebView/iOS 12 supports it. The hosted Twitch player retains its intrinsic 400×300 CSS embed box and scales only its visual presentation to fit the WKWebView viewport on the iPhone 6 portrait screen. It shows a rotate-to-landscape hint when the available viewport is narrower than Twitch's documented minimum, because landscape provides a more comfortable viewing size. The app-level fullscreen layout sizes the video and the 58pt native control strip together, recomputes both dimensions on orientation changes, and keeps the controls inside the screen. Actual Twitch rendering still requires physical-device verification. WKWebView allows the embed's JS play() call because playback starts only after the user taps TWIN's Play button; the Twitch embed itself is initialized with autoplay disabled. Rotate iPhone 6 to landscape for Twitch's documented minimum embedded player dimensions.
- Home stream cards show the real Twitch preview thumbnail in 16:9, viewer count at the lower-left, a live badge at the upper-right, broadcaster avatar, title, category, and a local TWIN favorite action. Home and Following support pull-to-refresh. The Home loading card is removed before results are inserted. Thumbnail cache is bounded to 8 MiB. ImageIO downsamples stream previews to a maximum of 640 pixels and avatars to 128 pixels before creating UIImages; the cache is purged on iOS memory warnings. Requests use bounded network timeouts, validate the final HTTPS response and image MIME type, and cancel obsolete thumbnail tasks when an image view is reused; per-request identifiers reject late callbacks. Preview thumbnails and avatars are loaded from HTTPS and display a fallback label if the image is unavailable. Tapping the card opens the stream; the separate **В избранное** action saves the channel to TWIN's local favorites.
- GitHub Actions build for an unsigned iOS app package.

### iPhone 6 player layout and Twitch startup diagnostics

- The normal player now recalculates its visible video width from both the available screen width and the vertical space left for the control strip, status and action row. This avoids a tall landscape video pushing the controls below the iPhone 6 screen. Twitch stays 4:3; native HLS stays 16:9. The dedicated fullscreen layout remains independent.

- The hosted player computes a fit scale from the actual WKWebView viewport instead of forcing scale 1, preventing the 400×300 player box from being clipped at the left and right edges on a 375pt portrait display. The embed's internal CSS box remains 400×300; the wrapper scales its visual presentation only. The TWIN fullscreen layout uses Twitch's 4:3 geometry, while native HLS remains 16:9.


- The full player hides the bottom tab bar while pushed, restoring it when the player is closed or minimized.
- The visible video surface follows the 4:3 shape of Twitch's required 400×300 embed viewport; the embedded document keeps its internal 400×300 CSS dimensions and scales only its presentation to the available screen.
- The retry action is positioned below the chat/VOD row instead of being left with an ambiguous bottom-only constraint.
- Twitch Embed script loading uses up to three attempts with a 20-second timeout per attempt and a short backoff. After the SDK loads, the wrapper waits up to 30 seconds for the actual Player READY event. If the SDK creates a player but never sends READY, or player construction throws, TWIN tears down the old embed wrapper and automatically tries Twitch's documented direct iframe fallback. The fallback itself has a separate 30-second load timeout; its onload event confirms only that the iframe document loaded, not that video playback started. If the JavaScript SDK cannot load after three attempts, the page also uses the direct iframe. In fallback mode, playback is controlled inside the Twitch iframe; TWIN's SDK-dependent play/pause, quality selection and VOD seeking controls are disabled. The native controller's 100-second timeout does not overwrite fallback diagnostics.
- These are layout and failure-reporting fixes, not proof that Twitch playback works on iOS 12.5.8. The new Beta 5 IPA must still be tested on the physical iPhone 6. Twitch documents a 400×300 minimum embed viewport and requires the parent domain; see [Twitch embed requirements](https://dev.twitch.tv/docs/embed/) and [video embed dimensions](https://dev.twitch.tv/docs/embed/video-and-clips/).

This is a beta build. Device playback compatibility on iOS 12 still needs hands-on validation. The in-app mini-player can keep the same WKWebView alive above the tab bar while switching between tabs, and restore it without reloading the Twitch stream. The shared player screen now has a native AVPlayerLayer mode for explicitly authorized HLS sources, while Twitch channels and VODs remain on the official Twitch Embed player. The native HLS mode is not used to extract or play Twitch media URLs. Notifications and in-app live search without API credentials are not implemented yet. The player quality menu only lists the quality variants reported by Twitch's embedded player; it does not invent fixed resolutions. Live seeking is unavailable through Twitch's documented seek method. The stream-card **В избранное** button is deliberately a local TWIN favorite, not a Twitch follow: Twitch's legacy create/delete follow API endpoints were decommissioned, and the current public API only exposes read access to followed channels through the documented follow-list endpoint. The player now includes a first VOD browser backed by Twitch Helix: it looks up a channel, fetches up to 20 archived broadcasts, and opens a selected recording in the existing lightweight web player. The VOD picker now shows view count, duration, and publication date, validates video IDs before navigation, and supports popover presentation where needed. WKWebView navigation is restricted: only the initial local wrapper may load in the main frame, later main-frame navigation is limited to the localhost wrapper, HTTPS is permitted for Twitch embed subframes, and popups are blocked. API-backed discovery requires a configured Twitch Client ID; guest channel opening remains available. Actual stream playback depends on Twitch's official video player and network compatibility. The native player screen distinguishes WKWebView navigation completion from Twitch Player READY: a weak WKScriptMessageHandler bridge reports READY, PLAY, PLAYING, PAUSE, ENDED, OFFLINE, ONLINE, PLAYBACK_BLOCKED, and page/player errors to UIKit. TWIN shows an actionable timeout after 30 seconds if the embed never becomes ready, resets the timeout on retry, prevents overlapping Play/Stop commands, and removes the script-message handler during teardown to avoid a WebKit retain cycle. The iOS 12 device must still be used to confirm that Twitch's iframe starts playback successfully after a user action. Optional Twitch IRC chat supports reading and sending messages. It is off by default, connects only when opened, and keeps at most 25 messages in memory. Outgoing lines are buffered so partial socket writes do not truncate messages; the app adds a local echo only after the complete IRC line is written. It parses documented NOTICE rejection codes, reconnects automatically when Twitch sends the IRC `RECONNECT` command, and uses USERSTATE as a post-send status signal (not a message-body delivery receipt). The chat composer enforces a 500-character limit, opens detected links, prevents duplicate in-flight sends, and preserves a new draft typed while a previous message is being sent. A local rate guard allows at most one message per second per channel and 20 messages per 30 seconds per signed-in account on this device. It keeps separate histories when accounts are switched and cannot account for messages sent through other Twitch clients or devices. The socket stops when chat closes. Reading requires `chat:read`; sending requires `chat:edit`. OAuth requests `chat:read` and `chat:edit` only when chat is enabled in Settings; with chat disabled, those extra permissions are not requested. Granted scopes are recorded during token validation, and the composer is disabled when `chat:edit` is missing. Guest playback depends on Twitch's official video player and must be tested on iOS 12 hardware.

## System media controls for native HLS

The native HLS engine uses Apple's MediaPlayer remote-command center and Now Playing metadata for the lock screen, Control Center and supported headset controls. The current HLS title, live/VOD status, elapsed playback time and finite duration are published while the session is active. Play, pause, toggle, stop and VOD position changes are routed to the same AVPlayer instance. Live sources do not expose a seek command.

TWIN records prior remote-command enabled states and prior Now Playing metadata, removes its command targets and time observer when the native HLS session stops, and restores the previous system state. UIBackgroundModes includes audio so a native HLS session can continue audio playback while the app is backgrounded; this does not change Twitch playback, which remains on Twitch's official Embed.

## TWIN Engine playback core

The native AVFoundation engine is a separate playback backend. An immutable `TWINPlaybackSource` classifies each request as a Twitch channel, Twitch VOD, or explicitly authorized non-Twitch HLS. The source factory validates Twitch logins and numeric VOD IDs, requires credential-free HTTPS for HLS, and rejects Twitch media/CDN hosts. The macOS CI compiles and executes 14 Foundation-backed Objective-C behavior checks for these routing rules. `TWINEngine.loadSource:` accepts only the authorized-HLS source type; the lower-level `loadHLSURL:` entry point retains independent HTTPS, credential and Twitch-host guards. Current engine capabilities include lifecycle states, HLS item preparation, user-intent-aware stall recovery, playback-failure reporting, audio-session activation, interruption and route-change handling, live-stream detection, bitrate caps, background audio, lock-screen controls, and mini-player handoff. The test screen exposes quality caps as maximum bitrates; these are not guaranteed fixed resolutions because AVPlayer selects among the renditions provided by the source.

Live HLS playlists may have no finite duration. TWIN therefore shows a LIVE indicator and disables the VOD timeline when the asset duration is indefinite. The engine can seek only within finite duration or ranges reported as seekable by AVPlayer.

The Twitch integration continues to use the official Twitch Embed player. The native engine does not fetch or derive private Twitch playback URLs. A Twitch-native AVPlayer backend cannot be enabled without explicit written authorization from Twitch.

## Native TWIN Engine test (HLS)

The Special Features tab includes a separate **TWIN Engine · тест HLS** screen. It is a development test surface for the native AVFoundation engine and does not replace or intercept the Twitch player.

1. Open **Спец. возможности → Открыть тестовый плеер**.
2. Paste an HTTPS HLS playlist URL supplied by a source you own or are authorized to play.
3. Tap **Загрузить поток**, then use Play/Pause, Stop, the seek slider and fullscreen view.
4. Check the playback state and the local error history in Settings if the stream fails.

The test screen rejects non-HTTPS URLs and URLs containing embedded usernames/passwords. The shared HLS player transfers the existing TWINEngine session into the root mini-player when minimized, and adopts that same engine instance when expanded; this keeps the current playback position and avoids restarting the stream. It can open the same source in the shared TWIN player shell: the controller chooses AVPlayerLayer for authorized HLS, while Twitch channels and VODs continue to use Twitch's official Embed surface. The source must provide a playable HLS playlist and permit AVPlayer playback. A Twitch channel page, Twitch Embed URL, or private Twitch playback URL is not an HLS test source. Twitch playback continues to use Twitch's official embedded player; this engine test does not retrieve or construct Twitch media URLs. The public Twitch Helix stream metadata endpoint does not expose a supported direct media playlist.

Native-engine diagnostics use TWIN-E001 for an invalid input URL, TWIN-E002 for an AVPlayer preparation/playback failure, TWIN-E003 when a retry cannot be started because no HLS source URL is available, TWIN-E004 when playback remains stalled for 30 seconds and two automatic reconnect attempts fail, and TWIN-E005 when a Twitch media/CDN URL is rejected by the native engine. Known Twitch domains (twitch.tv, ttvnw.net and twitchcdn.net, including their subdomains) are blocked at the AVPlayer engine boundary: Twitch video must use the official Embed player, while AVPlayer remains available for authorized non-Twitch HLS sources. The native engine accepts HTTPS only and rejects cleartext HTTP before creating an AVPlayer item. Only the error code, a generic description and timestamp are written to local error history; the entered playlist URL is not stored. If AVPlayer reports a failed item, the test screen offers **Повторить подключение**: the engine recreates the player item from the last accepted URL and preserves the selected bitrate cap. The engine first relies on AVPlayer's adaptive buffering. A 30-second stall, AVPlayer item-preparation failure or playback failure triggers up to two automatic reload attempts for the same authorized HLS source, preserving the selected bitrate cap. The automatic retry budget is reset only after 60 seconds of uninterrupted playback; a brief recovery followed by another stall does not restart the retry allowance indefinitely. The engine tracks explicit playback intent separately from AVPlayer's asynchronous time-control state. Late Playing events after a user pause are ignored, and Waiting events cannot start a stall timer before playback was requested. Automatic recovery and audio-interruption handling preserve whether the user had actually started playback; a source that failed before the first Play tap remains paused. If both attempts fail, TWIN reports the underlying playback error (TWIN-E004 for a prolonged stall) and offers a manual retry; the app never loops indefinitely. The timeout is cancelled as soon as playback resumes, pauses, ends, or the source changes.

## Build with Xcode
Open `TWIN.xcodeproj`, select the `TWIN` scheme, choose an iOS device destination and build.

Command-line build:
```sh
xcodebuild -project TWIN.xcodeproj -scheme TWIN -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

## GitHub Actions
Pushes to `main` run the iOS build workflow. The workflow uploads:
- `TWIN-unsigned.ipa` — an unsigned package for testing on a suitably provisioned/jailbroken device. The CI verifies the ZIP structure, embedded app Info.plist, executable, Assets.car, version, and both app-icon registrations before upload.
- `TWIN.app` — the built application bundle.

A successful push to `main` runs the iOS build workflow. When the build succeeds, the separate GitHub Release workflow downloads the artifact from that exact run and verifies the IPA structure and app version. Beta 6 (`v0.2.1-beta6`) is pinned to the exact source commit used for build #483; later builds from different commits do not replace its verified IPA. Beta 5 (`v0.2.1-beta5`) is retained unchanged. CI artifacts expire after 14 days; published release assets remain attached to the GitHub Release.

An unsigned IPA is **not** installable on an ordinary non-jailbroken iPhone. A signed installation requires a valid Apple signing certificate and provisioning profile.

## Twitch integration
The app uses Twitch's documented Helix endpoints, PKCE-enhanced Authorization Code Grant fallback, and Device Code Grant Flow for a public native client. The Profile tab offers QR sign-in: scan the activation QR code with another device, approve access on Twitch, and TWIN polls until authorization completes. Guest mode does not require a Client ID. To enable Helix search, followed streams, QR sign-in, and PKCE fallback, enter the Twitch public Client ID in Settings or set it in `TWIN/Info.plist`; register `com.rengin.twin://oauth` as the Redirect URL for PKCE fallback. The Settings card displays and copies the exact Redirect URI. A client secret must never be embedded in the app.


## Useful Twitch links

These are the official pages needed to configure and troubleshoot TWIN:

| Purpose | Link |
|---|---|
| Create/manage the TWIN_IOS12 app and copy its Client ID | [Twitch Developer Console — Applications](https://dev.twitch.tv/console/apps) |
| Register a new Twitch developer application | [Twitch Developer Console](https://dev.twitch.tv/console) |
| OAuth overview and supported authorization flows | [Twitch OAuth documentation](https://dev.twitch.tv/docs/authentication/) |
| Device Code Flow (QR / activation-code login) | [Twitch Device Code Grant](https://dev.twitch.tv/docs/authentication/getting-tokens-oauth/#device-code-grant-flow) |
| Helix API reference for channel/category search and streams | [Twitch API Reference](https://dev.twitch.tv/docs/api/reference/) |
| Followed channels and required permission | [Get Followed Channels](https://dev.twitch.tv/docs/api/reference/#get-followed-channels) |
| Twitch IRC chat protocol | [Twitch Chat & IRC](https://dev.twitch.tv/docs/chat/irc/) |
| Twitch embedded video player parameters | [Embedded Video & Clips](https://dev.twitch.tv/docs/embed/video-and-clips/) |

### Client ID setup
1. Open [Twitch Developer Console — Applications](https://dev.twitch.tv/console/apps).
2. Sign in to the Twitch developer account and select **TWIN_IOS12 → Manage**.
3. Copy **Client ID** (the public identifier). The project currently configures the supplied public Client ID in `TWIN/Info.plist`.
4. Register the redirect URL `com.rengin.twin://oauth` for the PKCE browser-login fallback.
5. Set the application type to **Public** for Device Code Flow. TWIN must not contain a Client Secret; never add one to source code, Info.plist, GitHub Actions logs, or the IPA.

The QR login displays Twitch's verification URL and user code on the iPhone. Scan the QR code with another device, open the official Twitch page, and approve access. The app polls Twitch until authorization succeeds or the code expires. The QR flow requires a Twitch application configured as **Public** and a Client ID. Twitch embed playback uses the official `player.twitch.tv` URL with the required `parent` host. TWIN keeps the embedded Twitch player at its required 400 × 300 CSS viewport and scales its visual presentation to fit the available iPhone screen, so controls and labels remain within the device width. TWIN's own fullscreen layout is separate from the operating system's native AVPlayer screen. WebKit's native fullscreen behavior depends on the actual video element and iOS 12 embed behavior, so the exact system-player handoff still requires confirmation on physical hardware.

## Privacy and security
- No password collection.
- OAuth tokens are stored in the iOS Keychain.
- API scopes will be limited to features the user enables.
- Chat is opt-in and off by default; it uses Twitch IRC over TLS. Sending is limited to authenticated users with the `chat:edit` permission.


## App icon choices
The original **AppIconStar** and **AppIconFrame** artwork are preserved as variants 1 and 2. The new purple star is added separately as **AppIconPurpleStar** (variant 3), sourced from `assets/TWINIconStar-2x.png`; it no longer replaces either existing icon. All three are selectable in Settings using iOS's native alternate-icon API. The new purple star is an opaque 120 × 120 PNG for iPhone 6 @2x, preventing transparent edge seams. The build script generates asset-catalog entries and previews, plus a 1024 × 1024 marketing variant when macOS `sips` is available. Run `python3 scripts/prepare-app-icons.py` before building locally; GitHub Actions runs it automatically.


The profile screen now retrieves the signed-in Twitch account's display name, bio, and profile avatar from Helix when a Client ID and valid session are available. The Following screen now loads all followed channels separately from live streams, shows offline channels too, displays the follow date, and pages through lists of up to 100 channels per request. Followed-channel cards show a Twitch live preview thumbnail and a dedicated red LIVE badge when the channel is streaming; offline cards remain available without a preview. A manual refresh updates both the followed-channel list and live streams. The Home and Following stream refresh buttons share a guarded refresh action. Tab screens now detect account, permission, Client ID, favorite-list, and chat-setting changes when they reappear, rebuilding only when needed and invalidating stale network callbacks first. The Twitch settings card displays and copies the exact OAuth Redirect URI. A repository validation script checks deployment settings, OAuth/chat invariants, Objective-C selector references, Xcode source membership, and IPA packaging before CI builds.

## Latest verified development build

- CI run [#430](https://github.com/RenG1n/TWIN/actions/runs/50357624047) completed successfully on December 18, 2026, using an Apple Silicon macOS runner. Source validation, Xcode Release compilation, app-icon checks, unsigned IPA packaging, and artifact upload all passed; the build log contained no compiler warnings or errors.
- Build commit: `9dc766c28aaabc815ffde7b3e7db787984095ccb` on `main`.
- The app bundle produced by build #430 is byte-for-byte identical to the app bundle inside the published Beta 2 IPA from build #429. The #430 CI ZIP is a new archive, not a replacement for the published release asset.
- The generated IPA is unsigned and has no embedded provisioning profile. It is not installable on a standard iPhone until it is signed with a suitable Apple certificate and provisioning profile, or installed through a compatible jailbroken-device workflow.
- A successful CI build verifies compilation and packaging, not actual Twitch playback, chat connectivity, or memory behavior on physical iPhone 6 hardware running iOS 12.5.8.

## Diagnostics and error history

The **Special Features** tab (Russian UI: «Спец. возможности», accessibility label: «Специальные возможности») contains **Check for errors**. It runs a staged check with a progress bar and does not display or autoplay the Twitch player:

1. Validates the stored Twitch OAuth token with Twitch's `/oauth2/validate` endpoint and checks that its Client ID matches the configured Client ID.
2. Requests the current top live streams through Helix and selects one random live channel for diagnostics.
3. Requests the hosted TWIN player page from GitHub Pages and checks that it returns a non-empty successful response.
4. Sends an HTTPS request to `player.twitch.tv` using the hosted GitHub Pages parent domain. This verifies endpoint reachability only; it does **not** prove that an actual video can decode or play on the device.
5. If the OAuth token includes `chat:read`, opens a read-only TLS/IRC connection and joins the selected channel. No chat messages are sent. If `chat:read` is missing, the chat test is reported as skipped/failed with a permission code.

The Settings screen contains **Error history**. The app stores the latest 100 diagnostic and player errors locally on the device. Entries contain a code, a short message and a timestamp; access tokens and Client Secrets are never stored in the error history. The history can be cleared from Settings.

### Error codes

| Code | Meaning | What to check |
|---|---|---|
| `TWIN-D001` | Twitch Client ID is not configured. | Add the public Client ID in Settings → Twitch connection. |
| `TWIN-D002` | No saved Twitch access token was found. | Sign in again from the Profile tab. |
| `TWIN-D003` | Twitch OAuth token validation failed or could not reach Twitch. | Check internet/DNS, sign in again, and confirm the token has not expired or been revoked. |
| `TWIN-D004` | The token belongs to a different Twitch Client ID. | Use the Client ID for the same Twitch developer application that issued the token, then authorize again. |
| `TWIN-D005` | The token does not include `chat:read`. | Enable chat in Settings and re-authorize TWIN to grant the chat read scope. |
| `TWIN-D006` | Helix could not return a usable list of live streams. | Check Client ID, token validity, network access and Twitch API availability. |
| `TWIN-D007` | The HTTPS request to the Twitch Embed endpoint failed. | Check access to `player.twitch.tv`, DNS, filtering and network restrictions. |
| `TWIN-D008` | Chat diagnostics could not start or IRC reported a connection/authentication failure. | Check the account login, `chat:read` permission, network and TLS filtering. |
| `TWIN-D009` | Twitch IRC did not confirm joining the test channel before the timeout. | Check network stability, Twitch IRC reachability and `chat:read`; retry later. |
| `TWIN-D010` | The TWIN player page on GitHub Pages is unavailable or returned an empty response. | Enable GitHub Pages with Source set to GitHub Actions, then check `https://reng1n.github.io/TWIN/`. |
| `TWIN-C000` | Fallback code for a chat error without a more specific code. | Check the accompanying error message and connection status. |
| `TWIN-C001` | The Twitch IRC connection failed or was closed unexpectedly. | Check internet/DNS, TLS filtering, Twitch IRC availability and the message recorded with this code. |
| `TWIN-C002` | The chat connection was started without all required account/channel credentials or chat permission. | Sign in to Twitch, configure a valid channel and confirm the token has `chat:read`. |
| `TWIN-P000` | Fallback code for a player error without a more specific code. | Check the accompanying error message and player state. |
| `TWIN-P001` | A JavaScript error occurred in the hosted player page. | Check the saved message, GitHub Pages availability and WebKit/Twitch Embed compatibility. |
| `TWIN-P002` | Twitch Embed failed to initialize or reported a player error. | Check Twitch availability, `player.twitch.tv`, the channel status, embed restrictions and iOS WebKit compatibility. |
| `TWIN-P003` | The WebKit navigation to the hosted Twitch player page failed before it loaded. | Check network/DNS, GitHub Pages availability and the saved network error. |
| `TWIN-P004` | The WebKit player page failed during navigation. | Retry the player and check connection stability, page availability and iOS WebKit compatibility. |
| `TWIN-P005` | The WebKit content process for the player terminated. | Close other apps, retry playback and check available memory; iPhone 6 has limited RAM. |
| `TWIN-P006` | Twitch blocked a programmatic playback attempt. | Tap Play inside the Twitch embed; autoplay policies may require a direct user gesture. |
| `TWIN-P007` | The direct Twitch iframe fallback failed to load or timed out. | Check access to `player.twitch.tv`, DNS, network filtering and channel/embed restrictions, then retry or open Twitch in Safari. |

A successful diagnostic run confirms the checks listed above only. It cannot guarantee that Twitch will render and play video on every iOS 12 device or network; the final playback check must still be performed on the iPhone.



### Legacy Embed diagnostics (iOS 12)

The hosted wrapper now reports its own `WRAPPER_VERSION`, the device user-agent, missing browser capabilities and up to five JavaScript errors per page load. TWIN adds an app/build cache-busting query parameter when it requests the hosted wrapper. These signals make it possible to distinguish a stale GitHub Pages document, an unsupported WebKit feature and an Embed startup failure.

Twitch Embed `READY` means only that the player initialized. TWIN marks playback as active only after Twitch emits `PLAYING`. A direct iframe `onload` is reported as `PLAYER_FALLBACK_DOCUMENT_LOADED` and is not evidence that video or audio started.

New player diagnostics:
- `TWIN-P010`: JavaScript error reported by the hosted wrapper.
- `TWIN-P011`: one or more required browser capabilities are missing.
- `TWIN-P012`: Embed sent `READY` but no `PLAYING` event arrived after the initial wait.

These checks improve observability; they do not prove that the stream renders or that audio is audible on an iPhone 6. Physical-device testing remains required.
