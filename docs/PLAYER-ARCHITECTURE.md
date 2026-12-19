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

1. Keep the official Twitch player as the only renderer for Twitch video.
2. Prefer the official JavaScript Embed API when it works.
3. Keep the official direct iframe embed as a fallback if the JavaScript SDK cannot load.
4. Respect Twitch's `parent` parameter, SSL, minimum embed dimensions, ads and other embed requirements.
5. Report clearly when the device's legacy WKWebView cannot run the current Twitch embed. Do not claim that a successful page/iframe load proves that video playback works.

The current TWIN implementation follows this approach: hosted wrapper, SDK retries, direct iframe fallback, and native UIKit controls outside the Twitch embed. Twitch documents a minimum embedded player size of 400×300 pixels. On narrow iPhone 6 layouts, TWIN should guide the user to landscape rather than shrink the embed below that minimum.

## Where AVPlayer is allowed

A separate native AVPlayer engine may be developed for:
- user-owned local media;
- user-provided media URLs for which the user has the necessary playback and distribution rights;
- a stream source supplied under a separate licence or written permission that explicitly permits playback in a third-party player.

It must not be used to replace Twitch's official player for Twitch content without prior written Twitch permission.

## Future architecture

Keep player responsibilities separated so a future lawful native source does not destabilize the existing Twitch integration:

- `TWINPlayerViewController`: screen, controls, orientation and lifecycle.
- `TWINTwitchEmbedEngine`: official Twitch Embed/iframe integration and its readiness/playback events.
- `TWINNativeMediaEngine`: optional AVPlayer backend for permitted non-Twitch media only, or Twitch content only after written permission and approved technical access are obtained.
- `TWINPlaybackSource`: explicit source classification (Twitch embed, licensed HLS, local file). The app must never silently route a Twitch source to the native engine.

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
