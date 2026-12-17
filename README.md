# TWIN

Native Twitch companion client prototype for **iPhone 6 / iOS 12.5.8**.

## Target
- Objective-C + UIKit (no Swift runtime requirement).
- Deployment target: iOS 12.0.
- Device architecture: ARM64.
- Lightweight layout: native controls, no heavy blur or always-running animation.
- Guest browsing and official Twitch OAuth are planned; no Twitch password is collected or stored.

## Current development stage
**Stage 1 — application shell**
- Native tab navigation: Home, Following, Search, Profile, Settings.
- Dark graphite / Twitch-purple visual theme.
- Initial player-layout preview.
- GitHub Actions build for an unsigned iOS app package.

This stage is a UI and build foundation. It does not yet authenticate with Twitch or play real streams. Demo UI is labelled accordingly.

## Build with Xcode
Open `TWIN.xcodeproj`, select the `TWIN` scheme, choose an iOS device destination and build.

Command-line build:
```sh
xcodebuild -project TWIN.xcodeproj -scheme TWIN -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

## GitHub Actions
Pushes to `main` run the iOS build workflow. The workflow uploads:
- `TWIN-unsigned.ipa` — an unsigned package for testing on a suitably provisioned/jailbroken device.
- `TWIN.app` — the built application bundle.

An unsigned IPA is **not** installable on an ordinary non-jailbroken iPhone. A signed installation requires a valid Apple signing certificate and provisioning profile.

## Twitch integration
The app will use Twitch's documented APIs and the PKCE-enhanced Authorization Code Grant flow for a native client. A Twitch developer application and its public Client ID / registered redirect URI are required before real account features can be enabled. A client secret must never be embedded in the app.

## Privacy and security
- No password collection.
- OAuth tokens will be stored in the iOS Keychain.
- API scopes will be limited to features the user enables.
- Chat will be opt-in and off by default.
