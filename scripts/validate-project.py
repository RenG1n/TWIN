#!/usr/bin/env python3
"""Fast source-level checks for TWIN before invoking Xcode."""
from pathlib import Path
import plistlib
import re

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "TWIN"
INFO_PATH = APP / "Info.plist"
PROJECT_PATH = ROOT / "TWIN.xcodeproj" / "project.pbxproj"

def require(condition: bool, message: str) -> None:
    if not condition:
        raise SystemExit(f"FAIL: {message}")

with INFO_PATH.open("rb") as stream:
    info = plistlib.load(stream)

require(info.get("CFBundleDisplayName") == "TWIN", "app display name must be TWIN")
require(info.get("CFBundleIdentifier") == "$(PRODUCT_BUNDLE_IDENTIFIER)", "bundle identifier must remain build-configured")
require(info.get("TWINOAuthRedirectURI") == "com.rengin.twin://oauth", "OAuth redirect URI changed unexpectedly")
require(bool(info.get("TwitchClientID")), "public Twitch Client ID must be configured for this build")

url_schemes = {
    scheme
    for item in info.get("CFBundleURLTypes", [])
    for scheme in item.get("CFBundleURLSchemes", [])
}
require("com.rengin.twin" in url_schemes, "OAuth URL scheme is not registered")

project = PROJECT_PATH.read_text(encoding="utf-8")
require("IPHONEOS_DEPLOYMENT_TARGET = 12.0" in project, "minimum iOS deployment target must stay at 12.0")
require("PRODUCT_BUNDLE_IDENTIFIER = com.rengin.twin" in project, "bundle identifier must stay com.rengin.twin")

objc_files = sorted(APP.rglob("*.m"))
require(bool(objc_files), "no Objective-C implementation files found")
sources = {path: path.read_text(encoding="utf-8") for path in objc_files}
playback_source = sources.get(APP / "Services" / "TWINPlaybackSource.m", "")
bridge = sources.get(APP / "UI" / "TWINLegacyTwitchEmbedBridge.m", "")
legacy_embed_factory = sources.get(APP / "UI" / "TWINLegacyTwitchEmbedFactory.m", "")
legacy_embed_navigation = sources.get(APP / "UI" / "TWINLegacyTwitchEmbedNavigationPolicy.m", "")
player_header = (APP / "UI" / "TWINPlayerViewController.h").read_text(encoding="utf-8")

# Confirm every Objective-C implementation is part of the actual Xcode compile phase.
build_file_refs = dict(re.findall(
    r"([A-F0-9]+) = {isa = PBXBuildFile; fileRef = ([A-F0-9]+);", project
))
file_ref_paths = dict(re.findall(
    r'([A-F0-9]+) = {isa = PBXFileReference;.*?path = "?([^";]+)"?;',
    project
))
source_phase = re.search(r"isa = PBXSourcesBuildPhase;.*?files = \((.*?)\);", project, re.S)
require(source_phase is not None, "Xcode project has no Sources build phase")
source_build_ids = set(re.findall(r"[A-F0-9]{24}", source_phase.group(1)))
compiled_file_refs = {build_file_refs[item] for item in source_build_ids if item in build_file_refs}
compiled_source_names = {file_ref_paths[item] for item in compiled_file_refs if item in file_ref_paths}
missing_sources = sorted(path.name for path in objc_files if path.name not in compiled_source_names)
require(not missing_sources, "Objective-C files missing from Xcode Sources phase: " + ", ".join(missing_sources))

# Never embed a Twitch confidential client secret in a public native app.
secret_pattern = re.compile(r"client[_-]?secret\s*[:=]", re.IGNORECASE)
secret_sources = [str(path.relative_to(ROOT)) for path, content in sources.items() if secret_pattern.search(content)]
require(not secret_sources, "possible embedded Twitch client secret in: " + ", ".join(secret_sources))

# Catch misspelled or forgotten action selectors before they crash at runtime.
method_pattern = re.compile(r"(?m)^\s*[-+]\s*\([^)]*\)\s*([A-Za-z_][A-Za-z0-9_]*)")
methods = {match.group(1) for source in sources.values() for match in method_pattern.finditer(source)}
selectors = {match.group(1) for source in sources.values() for match in re.finditer(r"@selector\(\s*([A-Za-z_][A-Za-z0-9_]*)", source)}
inherited_selectors = {"removeFromSuperview"}
missing = sorted(selectors - methods - inherited_selectors)
require(not missing, "unresolved Objective-C action selectors: " + ", ".join(missing))

app_delegate = sources.get(APP / "AppDelegate.m", "")
screen = sources.get(APP / "UI" / "TWINScreenViewController.m", "")
chat_view = sources.get(APP / "UI" / "TWINChatViewController.m", "")
chat_manager = sources.get(APP / "Services" / "TWINChatManager.m", "")
oauth = sources.get(APP / "Services" / "TWINOAuthManager.m", "")
keychain = sources.get(APP / "Services" / "TWINKeychainStore.m", "")
api_client = sources.get(APP / "Services" / "TWINTwitchAPIClient.m", "")
require("- (NSURLSession *)networkSession;" in api_client and "NSURLSessionConfiguration ephemeralSessionConfiguration" in api_client, "Helix API must use TWIN's dedicated ephemeral URL session")
require("- (NSURLSession *)networkSession {" in oauth and "NSURLSessionConfiguration ephemeralSessionConfiguration" in oauth, "OAuth must use a dedicated ephemeral URL session")
require("timeoutIntervalForResource = 45.0" in oauth and "timeoutIntervalForRequest = 20.0" in oauth, "OAuth requests must have bounded inactivity and total resource timeouts")
require("configuration.URLCache = nil" in oauth and "configuration.HTTPMaximumConnectionsPerHost = 2" in oauth and "configuration.HTTPShouldSetCookies = NO" in oauth, "OAuth session must disable URL caching/cookies and cap parallel requests")
require("[NSURLSession sharedSession]" not in oauth and "[[self networkSession] dataTaskWithRequest:" in oauth, "OAuth/device-code requests must not bypass the bounded session")
require("[NSTimer scheduledTimerWithTimeInterval:3600.0" in app_delegate and "repeats:YES" in app_delegate and "block:^(NSTimer *timer)" in app_delegate and "target:[TWINOAuthManager sharedManager]" not in app_delegate, "hourly OAuth validation timer must use a correctly typed timer callback without retaining the app delegate through its target")
require("static NSString *TWINOAuthStringValue(id value)" in oauth and "isKindOfClass:[NSString class]" in oauth, "OAuth must type-check server-provided string fields before calling string methods")
require('TWINOAuthStringValue(payload[@"access_token"])' in oauth and 'TWINOAuthStringValue(devicePayload[@"device_code"])' in oauth and 'TWINOAuthStringValue(devicePayload[@"verification_uri"])' in oauth, "OAuth token and device-code fields must reject unexpected JSON value types")
oauth_implementation = oauth.split("@implementation TWINOAuthManager", 1)[1]
authorization_exchange = oauth_implementation.split("- (void)exchangeAuthorizationCode:", 1)[1].split("- (void)fetchCurrentUserWithAccessToken:", 1)[0]
current_user_lookup = oauth_implementation.split("- (void)fetchCurrentUserWithAccessToken:", 1)[1].split("- (void)validateStoredSessionIfNeeded", 1)[0]
device_code_request = oauth_implementation.split("- (void)authorizeWithDeviceCode:", 1)[1].split("- (void)pollDeviceCode:", 1)[0]
device_code_poll = oauth_implementation.split("- (void)pollDeviceCode:", 1)[1].split("- (void)cancelDeviceAuthorization", 1)[0]
require("if (![response isKindOfClass:[NSHTTPURLResponse class]])" in authorization_exchange and "invalid token response" in authorization_exchange, "PKCE code exchange must reject unexpected response types before reading HTTP status")
require("if (error || ![response isKindOfClass:[NSHTTPURLResponse class]])" in current_user_lookup and "if (completion) completion();" in current_user_lookup, "current-user lookup must safely complete when URLSession returns an error or non-HTTP response")
require("error || ![response isKindOfClass:[NSHTTPURLResponse class]]" in device_code_request and "invalid device-code response" in device_code_request, "Device Code Flow initiation must validate the response before reading HTTP status")
require("if (error)" in device_code_poll and "if (![response isKindOfClass:[NSHTTPURLResponse class]])" in device_code_poll and "invalid device-token response" in device_code_poll, "Device Code polling must retry transport errors and reject unexpected response types safely")
require("static BOOL TWINIsTrustedDeviceVerificationURL(NSString *value)" in oauth and 'components.scheme caseInsensitiveCompare:@"https"' in oauth and 'components.host caseInsensitiveCompare:@"www.twitch.tv"' in oauth and 'components.path isEqualToString:@"/activate"' in oauth and "TWINIsTrustedDeviceVerificationURL(verificationURL)" in oauth, "Device Code Flow must only expose the official HTTPS Twitch activation URL")
require("@property (nonatomic, assign) NSUInteger interactiveAttemptGeneration;" in oauth, "interactive OAuth flows must have a shared attempt generation")
require("- (void)fetchCurrentUserWithAccessToken:(NSString *)accessToken" in oauth and "attempt:(NSUInteger)attempt" in oauth, "current-user lookup must declare and carry its originating authorization attempt")
sign_out_method = oauth.split("- (void)signOut", 1)[1].split("- (void)finishInteractiveAttempt", 1)[0]
require("self.interactiveAttemptGeneration++" in sign_out_method and "sessionToCancel cancel" in sign_out_method and "pendingCompletion = nil" in sign_out_method, "sign-out must invalidate and cancel any in-flight interactive authorization")
require("beginInteractiveAuthorizationWithCompletion" in oauth and "previousSession cancel" in oauth, "starting a new OAuth flow must cancel the prior session")
require("isCurrentInteractiveAttempt:attempt" in oauth and "finishInteractiveAttempt:attempt" in oauth, "PKCE callbacks and completion must be tied to the active attempt")
authorization_callback = oauth.split("@implementation TWINOAuthManager", 1)[1].split("- (void)handleAuthorizationCallback:", 1)[1].split("- (void)exchangeAuthorizationCode:", 1)[0]
require("components.scheme.length > 0" in authorization_callback and "components.host.length > 0" in authorization_callback and "components.port == nil" in authorization_callback and "components.fragment.length == 0" in authorization_callback, "PKCE callback must match a fully formed registered redirect URL without extra authority or fragment components")
require("seenParameterNames" in authorization_callback and "hasDuplicateParameter" in authorization_callback, "PKCE callback must reject duplicate query parameters instead of accepting ambiguous OAuth state/code values")
require('parameters[@"error"].length > 0 || code.length == 0' in authorization_callback, "PKCE callback must reject an OAuth error even if a code parameter is also present")
current_user_method = current_user_lookup
require("isCurrentInteractiveAttempt:attempt" in current_user_method and "fetchCurrentUserWithAccessToken:accessToken attempt:attempt" in oauth, "stale OAuth user lookups must not overwrite the current Twitch identity")
require("isCurrentDeviceFlowGeneration:generation attempt:attempt" in oauth, "Device Code Flow responses and poll timers must reject stale attempts")
require("generation:generation attempt:attempt" in oauth, "Device Code Flow retries must preserve the originating attempt identifier")
require("attempt != strongSelf.interactiveAttemptGeneration || !strongSelf.pendingCompletion" in oauth and "attempt != self.interactiveAttemptGeneration || !self.pendingCompletion" in oauth, "OAuth token persistence must reject responses after a newer flow starts")
require('NSDictionary *devicePayload = [payload isKindOfClass:[NSDictionary class]] ? payload : nil;' in oauth and 'devicePayload[@"expires_in"]' in oauth and 'devicePayload[@"interval"]' in oauth, "Device Code Flow must reject non-object JSON before keyed subscripting")
validation_method = oauth.split("- (void)validateStoredSessionIfNeeded", 1)[1].split("- (void)refreshStoredSession", 1)[0]
require("NSDictionary *validationPayload = [parsedPayload isKindOfClass:[NSDictionary class]] ? (NSDictionary *)parsedPayload : nil;" in validation_method, "OAuth session validation must reject non-dictionary JSON before keyed subscripting")
require('validationPayload[@"user_id"]' in validation_method and 'validationPayload[@"login"]' in validation_method and 'payload[@"user_id"]' not in validation_method, "OAuth validation must read identity fields only from a checked dictionary")
require("NSMutableArray<NSString *> *grantedScopes" in validation_method and "isKindOfClass:[NSString class]" in validation_method, "OAuth granted scopes must be filtered to non-empty strings before storage")
require("if (![response isKindOfClass:[NSHTTPURLResponse class]])" in validation_method and "strongSelf.validationInProgress = NO;" in validation_method, "OAuth validation must reject a non-HTTP response and release its in-progress guard")
refresh_method = oauth.split("- (void)refreshStoredSession", 1)[1].split("- (NSData *)formURLEncodedBodyWithFields", 1)[0]
require("if (![response isKindOfClass:[NSHTTPURLResponse class]])" in refresh_method and "strongSelf.refreshInProgress = NO;" in refresh_method, "OAuth refresh must reject a non-HTTP response and release its in-progress guard")
oauth_implementation = oauth.split("@implementation TWINOAuthManager", 1)[1]
authorization_exchange = oauth_implementation.split("- (void)exchangeAuthorizationCode:", 1)[1].split("- (void)fetchCurrentUserWithAccessToken:", 1)[0]
device_poll = oauth_implementation.split("- (void)pollDeviceCode:", 1)[1].split("- (void)cancelDeviceAuthorization", 1)[0]
require("strongSelf.sessionGeneration++;" in authorization_exchange and "strongSelf.validationInProgress = NO;" in authorization_exchange and "strongSelf.refreshInProgress = NO;" in authorization_exchange, "PKCE token replacement must invalidate old validation and refresh requests")
require("self.sessionGeneration++;" in device_poll and "self.validationInProgress = NO;" in device_poll and "self.refreshInProgress = NO;" in device_poll, "Device Code token replacement must invalidate old validation and refresh requests")
token_pair_helper = oauth.split("static BOOL TWINStoreOAuthTokenPair", 1)[1].split("@interface", 1)[0]
require(oauth.count("TWINStoreOAuthTokenPair(") >= 4, "authorization-code, Device Code Flow and refresh paths must use the shared token-pair writer")
require("previousAccessToken" in token_pair_helper and "previousRefreshToken" in token_pair_helper, "token-pair writes must preserve the previous Keychain pair")
require("restoredAccess" in token_pair_helper and "restoredRefresh" in token_pair_helper and "Never leave an unknown mixed pair" in token_pair_helper, "failed token-pair writes must roll back or clear an inconsistent pair")

require("timeoutIntervalForResource = 45.0" in api_client and "timeoutIntervalForRequest = 20.0" in api_client, "Helix API requests must have bounded inactivity and total resource timeouts")
require("configuration.URLCache = nil" in api_client and "configuration.HTTPMaximumConnectionsPerHost = 4" in api_client, "Helix session must avoid persistent response cache and cap parallel requests")
require("[NSURLSession sharedSession]" not in api_client and "[self networkSession] dataTaskWithRequest:" in api_client, "Helix endpoints must not bypass the bounded TWIN network session")
player = sources.get(APP / "UI" / "TWINPlayerViewController.m", "")
player_page = (ROOT / "player" / "index.html").read_text(encoding="utf-8")
readme = (ROOT / "README.md").read_text(encoding="utf-8")
require("case TWINScreenTypeAccessibility: [self buildDiagnosticsScreen]; break;" in screen, "Special Features tab must route to the diagnostics screen")
require(r"\n        case TWINScreenTypeAccessibility" not in screen, "screen switch must not contain a literal escaped newline")
require("runHostedPlayerPageCheckForGeneration" in screen and "https://reng1n.github.io/TWIN/" in screen, "diagnostics must verify that the hosted TWIN player page is published")
require("runEmbedEndpointCheckForGeneration" in screen and "https://player.twitch.tv/" in screen, "diagnostics must verify Twitch Embed endpoint reachability")
require("getTopStreamsWithCompletion" in screen and "arc4random_uniform" in screen, "diagnostics must select a random live Twitch channel")
require("startWithChannel:self.diagnosticChannelLogin" in screen and "chat:read" in screen, "diagnostics must perform a read-only Twitch IRC join check")
require("TWIN-D010" in screen and "TWIN-D010" in readme, "GitHub Pages diagnostic error code must be documented")
require("TWIN-P003" in player and "TWIN-P004" in player and "TWIN-P005" in player, "WebKit player navigation and termination failures must be recorded")
require("TWIN-P005" in readme and "TWIN-P004" in readme and "TWIN-P003" in readme, "WebKit player error codes must be documented")
require("TWIN-P006" in player and "TWIN-P006" in readme, "blocked Twitch playback must be recorded and documented")
require("TWIN-P007" in player and "TWIN-P007" in readme, "direct Twitch iframe fallback failures must be recorded and documented")
require("TWINRecordChatError" in chat_manager and "TWIN-C001" in chat_manager and "TWIN-C002" in chat_manager, "Twitch chat failures must be recorded in local history")
require("TWIN-C001" in readme and "TWIN-C002" in readme, "Twitch chat error codes must be documented")
require("TWINErrorHistory" in screen and "TWINErrorHistory" in player and "## Diagnostics and error history" in readme, "player and diagnostic errors must share the documented local error history")
root_controller = sources.get(APP / "UI" / "TWINRootTabBarController.m", "")
api_header = (APP / "Services" / "TWINTwitchAPIClient.h").read_text(encoding="utf-8")

require("refreshVisibleStreams" in screen, "stream refresh action is missing")
require("configureWithClientID:clientID accessToken:token" in screen and "getTopStreamsWithCompletion" in screen, "Home must configure Helix credentials before loading live streams")
require("thumbnail_url" in screen and "640" in screen and "360" in screen, "live feed must request Twitch preview thumbnails")
require("UIRefreshControl" in screen and "refreshVisibleStreams" in screen, "Home and Following feeds must support pull-to-refresh")
require("token.length == 0" in screen and "endRefreshing" in screen, "pull-to-refresh must stop safely when the user is not signed in")
require("UIGestureRecognizerDelegate" in screen and "shouldReceiveTouch:" in screen, "stream cards must not steal taps from their nested controls")
require("previewPlaceholder" in screen and "Превью недоступно" in screen, "stream preview cards must show a fallback when a thumbnail cannot load")
require("imageCache.totalCostLimit = 8 * 1024 * 1024" in screen and "imageCache.countLimit = 48" in screen, "preview image cache must be bounded for low-memory iPhones")
require("CGImageSourceCreateThumbnailAtIndex" in screen and "kCGImageSourceThumbnailMaxPixelSize" in screen, "feed images must be downsampled before display")
require("handleFeedMemoryWarning:" in screen and "removeAllObjects" in screen, "feed image cache must clear on iOS memory warnings")
require("ImageIO.framework" in project, "ImageIO must be linked for bounded thumbnail decoding")
require("static NSURLSession *TWINImageLoadingSession(void)" in screen and "timeoutIntervalForRequest = 15.0" in screen and "timeoutIntervalForResource = 25.0" in screen, "feed and profile image requests must use a bounded timeout session")
require("TWINDownsampleImage(data, 128)" in screen and "TWINDownsampleImage(data, maximumPixelSize)" in screen, "profile avatars and feed thumbnails must both use bounded ImageIO downsampling")
require("UIImage *avatar = TWINDownsampleImage(data, 128)" in screen, "profile avatar must not decode a full-sized source image")
require("httpResponse.MIMEType.lowercaseString" in screen and 'hasPrefix:@"image/"' in screen and "response.URL.scheme.lowercaseString" in screen, "remote images must validate MIME type and HTTPS after redirects")
require("#import <objc/runtime.h>" in screen and "TWINCancelImageTaskForView(imageView)" in screen, "reused feed image views must cancel their previous network request")
require("TWINFeedImageTaskAssociationKey" in screen and "TWINFeedImageRequestAssociationKey" in screen, "feed image request cancellation state must be stored per image view")
require("NSUUID.UUID.UUIDString" in screen and "currentIdentifier isEqualToString:requestIdentifier" in screen, "late image callbacks must not overwrite a newer image request")
require("objc_setAssociatedObject(imageView, &TWINFeedImageTaskAssociationKey, task" in screen, "feed image views must retain the active cancellable task")
device_code_controller = screen.split("@implementation TWINDeviceCodeViewController", 1)[1].split("@end", 1)[0]
require("handleFeedMemoryWarning" not in device_code_controller, "QR login controller must not register an unimplemented feed memory-warning selector")
main_screen_controller = screen.split("@implementation TWINScreenViewController", 1)[1]
main_screen_view_did_load = main_screen_controller.split("- (void)viewDidLoad", 1)[1].split("\n}", 1)[0]
require("addObserver:self selector:@selector(handleFeedMemoryWarning:)" in main_screen_view_did_load, "feed memory warning observer must be registered by its owning screen controller")
require("Загружаем эфиры…" in screen and "feedRefreshControl endRefreshing" in screen, "Home feed must expose and dismiss loading state")
require("removeArrangedSubview:loadingCard" in screen and "removeObjectIdenticalTo:loadingCard" in screen, "Home loading placeholder must be removed after Twitch responds")
require('setTitle:@"В избранное"' in screen, "stream card action must clearly indicate that it saves a local TWIN favorite")

require("getUsersForIDs" in api_client and 'stringByAppendingString:@"/users"' in api_client, "live feed must fetch Twitch channel avatars")
require("profile_image_url" in screen and "viewer_count" in screen and "В эфире" in screen, "live cards must show avatar, viewer count and live status")
require("toggleFavoriteFromStream" in screen and 'setTitle:@"В избранное"' in screen, "live feed local favorite action must be wired")
require("Повторить загрузку" in screen, "live feed must provide a retry action when Twitch API fails")
search_method = api_client.split("- (void)performSearchAtPath", 1)[-1]
require("isKindOfClass:[NSHTTPURLResponse class]" in search_method[:3000], "Twitch search must validate the HTTP response type")
require("viewWillAppear:(BOOL)animated" in screen and "currentScreenStateSignature" in screen, "tabs must refresh when account state changes")
require("[self rebuildCurrentScreen];" in screen and "signOutFromTwitch" in screen, "sign-out must rebuild the active screen and invalidate requests")
require("self.streamRequestGeneration += 1;" in screen and "self.searchRequestGeneration += 1;" in screen, "screen rebuild must invalidate stale network callbacks")
require(screen.count("self.streamRequestInProgress = YES;") == 2 and screen.count("strongSelf.streamRequestInProgress = NO;") == 2, "Home and Following refreshes must both guard overlapping requests")
require("copyTwitchRedirectURI" in screen and "UIPasteboard generalPasteboard" in screen, "OAuth redirect URI copy action is missing")
require('CFBundleShortVersionString' in screen, "settings version label must be read from the app bundle")
require("signedIn && hasClientID" in screen, "settings must distinguish a saved token from a configured Twitch API")
require("messages.count > 25" in chat_view and "removeObjectsInRange" in chat_view, "chat history must remain capped at 25 messages")
require("newLength > 500" in chat_view, "chat composer must enforce the 500-character limit")
require("@property (nonatomic, assign) BOOL chatIsConnected;" in chat_view and "@property (nonatomic, assign) BOOL canSendChatMessages;" in chat_view, "chat send availability must track both connection state and granted edit scope")
require("self.sendButton.enabled = NO;" in chat_view and "self.chatIsConnected = YES;" in chat_view and "self.chatIsConnected = NO;" in chat_view, "chat composer must enable sending only after Twitch confirms the channel join")
require("!self.canSendChatMessages || !self.chatIsConnected || !self.messageInput.enabled" in chat_view, "chat send action must reject taps while disconnected or missing the edit scope")
require("strongSelf.canSendChatMessages && strongSelf.chatIsConnected" in chat_view, "message completion must not re-enable sending after a disconnect or revoked permission")
require("connectionFailures" in chat_view and "Подключение к чату Twitch" in chat_view, "IRC reconnecting and connection-loss statuses must disable send until the channel rejoins")
require("UIDataDetectorTypeLink" in chat_view, "chat links are not enabled")
require("TWINChatEnabled" in screen and "defaultValue:NO" in screen, "chat must remain opt-in")
require("публичный API не предоставляет прямой медиапоток" in screen and "старый Embed отключён по умолчанию" in screen and "TWINLegacyTwitchEmbedEnabled" in screen, "settings must clearly describe native-first playback, the Twitch direct-media limitation and the opt-in legacy Embed setting")
require("chat:read" in screen and "chat:edit" in screen and "showDeviceCodeLogin" in screen, "enabling chat for an existing Twitch session must request the missing chat scopes again")
require("irc.chat.twitch.tv" in chat_manager and "kCFStreamSSLPeerName" in chat_manager, "chat must use TLS to Twitch IRC")
tls_setup = chat_manager.split("NSDictionary *sslSettings", 1)[1].split("CFStreamEventType events", 1)[0]
require("BOOL readTLSConfigured = CFReadStreamSetProperty" in tls_setup and "BOOL writeTLSConfigured = CFWriteStreamSetProperty" in tls_setup, "both IRC streams must confirm TLS configuration")
require("if (!readTLSConfigured || !writeTLSConfigured)" in tls_setup and "[self closeStreams]" in tls_setup and "Соединение закрыто." in tls_setup, "IRC must fail closed when certificate validation settings cannot be applied")
require("TWINChatStreamContextRetain" in chat_manager and "TWINChatStreamContextRelease" in chat_manager and "TWINChatStreamContextRetain, TWINChatStreamContextRelease" in chat_manager, "IRC CFStream client context must keep the Objective-C manager alive until both callbacks are detached")
close_streams = chat_manager.split("- (void)closeStreams", 1)[1]
require("CFReadStreamSetClient(self.readStream, 0, NULL, NULL);" in close_streams and "CFWriteStreamSetClient(self.writeStream, 0, NULL, NULL);" in close_streams, "IRC teardown must detach both Core Foundation callbacks to release their retained manager contexts")
require("CFReadStreamSetDispatchQueue(self.readStream, NULL);" in close_streams and "CFWriteStreamSetDispatchQueue(self.writeStream, NULL);" in close_streams, "IRC teardown must remove both stream dispatch queues before releasing the streams")
require("BOOL readClientConfigured = CFReadStreamSetClient" in chat_manager and "BOOL writeClientConfigured = CFWriteStreamSetClient" in chat_manager, "IRC read and write stream callbacks must confirm successful registration")
require("CFReadStreamSetDispatchQueue(self.readStream, self.ioQueue);" in chat_manager and "CFWriteStreamSetDispatchQueue(self.writeStream, self.ioQueue);" in chat_manager, "IRC streams must be assigned to the serial I/O queue before opening")
require("if (!readClientConfigured || !writeClientConfigured)" in chat_manager and "Не удалось настроить защищённое соединение" in chat_manager, "IRC must close both streams immediately if callback registration fails")
require("BOOL didOpenReadStream = CFReadStreamOpen" in chat_manager and "BOOL didOpenWriteStream = CFWriteStreamOpen" in chat_manager, "IRC stream opens must check both Core Foundation return values")
require("if (!didOpenReadStream || !didOpenWriteStream)" in chat_manager and "Не удалось открыть защищённое соединение" in chat_manager, "IRC must close partially opened streams immediately")
require("RECONNECT" in chat_manager and "ircCommandFromLine" in chat_manager, "IRC server reconnect handling is missing")
require("if (stream != self.readStream || self.streamGeneration != self.connectionGeneration) return;" in chat_manager and "Do not query the old stream again after that transition" in chat_manager, "IRC read loop must stop immediately when processing a frame closes, replaces or supersedes its stream")
require("CFReadStreamRef sourceStream = self.readStream;" in chat_manager and "if (sourceStream != self.readStream || sourceGeneration != self.connectionGeneration ||" in chat_manager and "sourceGeneration != self.streamGeneration) {" in chat_manager and "consumed = length;" in chat_manager, "IRC parser must discard trailing buffered frames after ERROR or RECONNECT closes or supersedes the source stream")
require("@property (atomic, assign) NSUInteger connectionGeneration;" in chat_manager and "@property (nonatomic, assign) NSUInteger streamGeneration;" in chat_manager, "IRC connections must track the generation that owns the active stream pair")
require("self.streamGeneration = connectionGeneration;" in chat_manager and "streamGeneration != self.connectionGeneration" in chat_manager, "old IRC stream callbacks must be ignored immediately when a newer connection generation is requested")
require("self.streamGeneration = 0;" in chat_manager, "closing IRC streams must invalidate their active stream generation")
require("self.streamGeneration != self.connectionGeneration)" in chat_manager, "IRC messages must not be queued through a stream pair from a superseded generation")
require("NSUInteger sourceGeneration = self.streamGeneration;" in chat_manager and "sourceGeneration != self.connectionGeneration" in chat_manager, "IRC buffered parsing must stop inside a packet if a newer connection generation is requested")
require("self.streamGeneration == self.connectionGeneration &&" in chat_manager and "CFWriteStreamCanAcceptBytes(self.writeStream)" in chat_manager, "IRC write flushing must stop mid-queue as soon as the active stream generation is superseded")
require("self.streamGeneration == self.connectionGeneration &&\n               CFReadStreamHasBytesAvailable" in chat_manager, "IRC read loops must stop requesting bytes from a superseded stream generation")
require("self.streamGeneration = 0;" in chat_manager and "Не удалось создать защищённое соединение" in chat_manager, "failed stream pair creation must clear the stream-generation marker")
require("NSUInteger messageGeneration = self.connectionGeneration;" in chat_manager and "self.connectionGeneration != messageGeneration" in chat_manager, "chat messages queued by an old socket must not be delivered after reconnect or stop")
require("NSUInteger statusGeneration = self.connectionGeneration;" in chat_manager and "self.connectionGeneration != statusGeneration" in chat_manager, "chat statuses queued by an old connection must not overwrite the current connection state")
require("if (self.connectionGeneration != connectionGeneration) return;" in chat_manager, "a queued IRC start operation must be skipped when a newer start or stop supersedes it")
require("if (self.connectionGeneration != stopGeneration) return;" in chat_manager, "a queued IRC stop must not tear down a newer connection attempt")
require("@synchronized (self) {" in chat_manager and "self.connectionGeneration += 1;" in chat_manager, "connection failures and server reconnects must invalidate queued callbacks immediately")
require("[self scheduleConnectionTimeoutForGeneration:connectionGeneration];" in chat_manager and "20.0 * NSEC_PER_SEC" in chat_manager, "chat connection and IRC authentication must have a bounded timeout")
require("self.connectionGeneration != generation || self.stopping || self.joinedChannel" in chat_manager, "stale chat timeouts must not close a newer or already joined session")
chat_status_handler = chat_view.split("- (void)chatManager:(TWINChatManager *)manager didUpdateStatus:", 1)[1].split("- (void)closeChat", 1)[0]
reconnect_fragments = chat_status_handler.split("recoverableFailures = @[", 1)[1].split("];", 1)[0]
require('@"не ответил за 20 секунд"' in chat_view, "chat connection timeout must expose the manual reconnect action")
require('localizedCaseInsensitiveContainsString:@"отклонил вход"' in chat_status_handler and "Twitch не принял текущую авторизацию" in chat_status_handler and "self.reconnectButton.hidden = YES;" in chat_status_handler, "rejected IRC authentication must direct the user to sign in again instead of retrying the same invalid token")
require('"отклонил вход"' not in reconnect_fragments, "rejected authentication must not expose the ordinary reconnect action")
require("self.connectionGeneration += 1;" in chat_manager, "starting and stopping chat must invalidate stale connection timeouts")
require("consumePendingOutgoingEchoFromSender:" in chat_manager and "message:(NSString *)message" in chat_manager and "[self consumePendingOutgoingEchoFromSender:sender message:message]) return;" in chat_manager, "Twitch self-echo must be deduplicated against TWIN's local chat echo")
require("pendingOutgoingChatEchoes" in chat_manager and "timestamp" in chat_manager and "now - timestamp > 10.0" in chat_manager, "self-echo deduplication must be bounded by a short time window")
require("[pending[@" + '"message"' + "] isEqualToString:message]" in chat_manager and "caseInsensitiveCompare:self.username" in chat_manager, "only exact messages from the active account may be deduplicated")
require("while (self.pendingOutgoingChatEchoes.count > 20)" in chat_manager, "pending self-echo tracking must remain bounded")
require('self.chatButton.accessibilityLabel = @"Открыть чат Twitch"' in player and 'self.vodButton.accessibilityLabel = @"Записи канала"' in player, "player secondary controls need VoiceOver labels")
require('self.retryButton.accessibilityLabel = @"Повторить загрузку плеера"' in player and "externalButton" not in player and "openInSafari" not in player, "player must use its in-app retry action without a Safari escape button")
require('self.timelineSlider.accessibilityLabel = @"Позиция записи"' in player and "timelineSlider.accessibilityValue" in player, "VOD timeline must expose its position to VoiceOver")
require('self.playButton.accessibilityLabel = self.isPlaying ? @"Остановить трансляцию" : @"Воспроизвести"' in player, "single centered Play button must become Stop while playback is active")
require('self.playButton.accessibilityLabel = @"Воспроизвести"' in player, "player recovery and stop states must restore the Play accessibility label")
require('self.messageInput.accessibilityLabel = @"Текст сообщения"' in chat_view and 'self.sendButton.accessibilityLabel = @"Отправить сообщение"' in chat_view, "chat composer needs VoiceOver labels")
require('self.reconnectButton.accessibilityLabel = @"Переподключиться к чату"' in chat_view and 'close.accessibilityLabel = @"Закрыть чат"' in chat_view, "chat navigation controls need VoiceOver labels")
require('expand.accessibilityLabel = @"Развернуть мини-плеер"' in root_controller and 'close.accessibilityLabel = @"Закрыть мини-плеер"' in root_controller, "mini-player actions need VoiceOver labels")
require("webView.accessibilityElementsHidden = YES" in root_controller, "non-interactive mini-player WebView must not expose inaccessible embedded controls")
require("navigation.tabBarItem.accessibilityLabel = titles[index]" in root_controller, "tab navigation labels must be spoken without decorative glyphs")
require("TWINCreateTabIcon" in root_controller and "image:tabIcon selectedImage:tabIcon" in root_controller, "all six tab bar items must have custom template icons")
pages_workflow = (ROOT / ".github" / "workflows" / "deploy-player.yml").read_text(encoding="utf-8")
require("actions/configure-pages@v5" in pages_workflow and "actions/deploy-pages@v4" in pages_workflow, "Twitch player Pages deployment workflow is incomplete")
require("enablement: true" not in pages_workflow, "Pages workflow must not attempt a forbidden automatic Pages enablement")
require("Twitch player hosting (one-time setup)" in readme and "settings/pages" in readme and "GitHub Actions" in readme, "README must explain the one-time GitHub Pages setup")
require("appendLocalMessage:message" in chat_view, "chat UI must keep its single local echo after successful writes")
require("code_challenge_method" in oauth and "S256" in oauth and 'parameters[@"state"]' in oauth, "OAuth PKCE/state validation is incomplete")
require("https://id.twitch.tv/oauth2/device" in oauth and "urn:ietf:params:oauth:grant-type:device_code" in oauth, "Twitch Device Code Flow endpoints are missing")
require("formURLEncodedBodyWithFields" in oauth and '"scopes": scopes' in oauth, "Device Code Flow requests must use URL-encoded fields and the plural scopes parameter")
require("authorizeWithDeviceCode" in oauth and "pollDeviceCode" in oauth, "Device Code Flow polling is missing")
require("CIQRCodeGenerator" in screen and "showDeviceCodeLogin" in screen, "QR-based Twitch sign-in UI is missing")
require("CoreImage.framework" in project, "Core Image must be linked for QR generation")
require("parent:[window.location.hostname]" in player_page and "https://reng1n.github.io/TWIN/" in player, "Twitch embed must declare the hosted HTTPS page hostname as its parent origin")
require("timelineTouchBegan:" in player and "timelineTouchCancelled:" in player and "window.twinPlayer.seek" in player and "self.isSeeking = NO;" in player, "VOD seek must preserve drag state until Twitch confirms the seek and recover on cancellation")
require("NSUInteger seekGeneration = self.playerLoadGeneration;" in player and "self.playerLoadGeneration != seekGeneration" in player, "late VOD seek callbacks must not update a different active player")
require("width:400,height:300" in player_page and "width:400px;height:300px" in player_page, "Twitch embed must keep its documented internal 400x300 viewport")
require("function fitPlayer()" in player_page and "window.addEventListener('resize',fitPlayer)" in player_page, "hosted Twitch embed size must update on device orientation changes")
require("var scale=Math.min(1,width/400,height/300);" in player_page and "width:400px;height:300px" in player_page and "box.style.transform='translate(-50%,-50%) scale('+scale+')';" in player_page, "Twitch embed must retain its internal 400x300 CSS dimensions while fitting its visual presentation to a narrow iPhone viewport")
require("LAYOUT_SMALL" in player_page and "LAYOUT_OK" in player_page and "Открой полноэкранный режим, чтобы увеличить видео Twitch." in player, "narrow iPhone viewports must clearly recommend landscape orientation for the Twitch embed minimum")
require("viewDidLayoutSubviews" in player and "self.view.bounds.size" in player and "viewportSize.width < 400.0" in player, "UIKit must detect the physical narrow viewport even when WKWebView reports a wider CSS viewport")

require("configuration.allowsInlineMediaPlayback = YES" in legacy_embed_factory, "legacy Twitch Embed must support inline rectangular playback when explicitly enabled")
require("new Twitch.Player" in player_page and "Twitch.Player[name]" in player_page and "['READY','PLAY','PLAYING','PAUSE','ENDED','OFFLINE','ONLINE','PLAYBACK_BLOCKED','SEEK']" in player_page, "official Twitch Embed JavaScript API and playback events must initialize in hosted page")
require("allowfullscreen:true" in player_page and "frame.setAttribute('allowfullscreen','')" in player_page, "Twitch Embed must explicitly enable fullscreen and preserve the iframe permission")
require("function ensureNativeFullscreenPermission()" in player_page and "frame.setAttribute('allowfullscreen','')" in player_page and "frame.setAttribute('webkitallowfullscreen','')" in player_page, "hosted Twitch iframe must explicitly permit fullscreen presentation on iOS WebKit")
require("new MutationObserver" in player_page and "fullscreenObserver.observe(document.getElementById('twin-player')" in player_page, "hosted player must apply fullscreen permission when Twitch inserts its iframe asynchronously")
require('self.fullscreenButton.accessibilityLabel = @"Развернуть интерфейс TWIN"' in player and 'self.fullscreenButton.accessibilityHint = @"Разворачивает видео на весь экран. На iOS 12 для поворота устройства используй системный автоповорот."' in player, "fullscreen action must expose its landscape behavior and iOS 12 rotation limitation")
require("getQualities()" in player and "setQuality(" in player, "custom player must expose Twitch-provided quality options")
require("getCurrentTime()" in player and "getDuration()" in player and "seek(" in player, "VOD playback must expose time, duration and seeking")
require("normalizedVideoID" in player and 'queryItemWithName:@"video" value:normalizedVideoID' in player, "Twitch VOD hosted player URL must receive the validated Helix numeric video ID")
require("TWINPlaybackSourceNormalizeVideoID" in playback_source and "TWINPlaybackSourceErrorInvalidVideoID" in playback_source and "twitchVideoWithID:self.videoID" in player, "VOD embed must validate and normalize numeric video IDs through the typed source factory before constructing the player URL")
require("if (!self.isVOD || self.playbackDuration <= 0.0) return;" in player, "live streams must not expose unsupported VOD seeking")
require("togglePlayback" in player and "stopPlayback" in player and "showQualitySettings" in player, "custom player controls are incomplete")
require("WKScriptMessageHandler" in player and "addScriptMessageHandler:handler name:@\"twinPlayer\"" in bridge, "Twitch player events must be bridged through the isolated Embed component")
require("TWINLegacyTwitchEmbedBridge" in player and "attachToWebView:self.webView delegate:self" in player and "detachFromWebView" in player, "optional Embed JavaScript bridge must be delegated to its isolated lifecycle manager")
require("TWINLegacyWeakScriptMessageHandler" in bridge and "weak) id<WKScriptMessageHandler> delegate" in bridge and "removeScriptMessageHandlerForName:@\"twinPlayer\"" in bridge, "Embed script forwarding must use a weak delegate and remove its message handler on teardown")
require("PLAYBACK_BLOCKED" in player and "OFFLINE" in player and "PLAYING" in player, "Twitch playback events must produce actionable UI states")
require("schedulePlayerReadyTimeoutForGeneration" in player and "Twitch не ответил за 100 секунд" in player, "player must expose a bounded readiness timeout")
require("fresh generation token" in player and "[self loadChannelWhenAvailable];" in player and "[self.webView reload];" not in player, "player retry must rebuild its hosted URL so JavaScript and native generation guards stay synchronized")
session = sources.get(APP / "UI" / "TWINTwitchEmbedSession.m", "")
session_header = (APP / "UI" / "TWINTwitchEmbedSession.h").read_text(encoding="utf-8")
require("TWINTwitchEmbedSession" in player and "TWINTwitchEmbedSessionDelegate" in player and "isCurrentNavigation:navigation webView:webView" in player, "player must delegate legacy Embed navigation lifecycle to the session component")
require("[self.embedSession loadRequest:" in player and "https://reng1n.github.io/TWIN/" in player and "self.activeNavigation = self.embedSession.activeNavigation" in player, "the hosted Twitch document must load through the session and retain its WKNavigation identity")
require("self.webView.userInteractionEnabled = YES" in player and "self.webView.accessibilityElementsHidden = NO" in player, "expanding mini-player must restore WebView interaction and accessibility")
require("navigation:self.activeNavigation" in player and "self.miniPlayerNavigation" in root_controller, "mini-player transfer must preserve the active WKNavigation identity")
require("navigation:(WKNavigation *)navigation" in root_controller, "mini-player controller must retain the document navigation identity while compacted")
popup_navigation = session.split("- (WKWebView *)webView:(WKWebView *)webView createWebViewWithConfiguration", 1)[1].split("- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction", 1)[0]
main_navigation_policy = legacy_embed_navigation
require("(void)configuration;" in popup_navigation and "(void)navigationAction;" in popup_navigation and "loadRequest:navigationAction.request" not in popup_navigation and "return nil;" in popup_navigation, "Twitch popups must not replace the active video document")
require("targetFrame.isMainFrame" in main_navigation_policy and 'destinationURL.host.lowercaseString isEqualToString:@"reng1n.github.io"' in main_navigation_policy, "only the hosted HTTPS player page may navigate the WebView main frame; Twitch remains an HTTPS subframe")
require("allowingInitialHTMLNavigation" in session and "loadRequest:" in session and "action.navigationType == WKNavigationTypeOther" in main_navigation_policy and "consumedInitialHTMLLoad" in session, "the initial hosted player navigation must be tracked by the session navigation policy")
require("isSyntheticInitialLoad" in main_navigation_policy and "scheme.length == 0" in main_navigation_policy and "if (consumedInitialHTMLLoad) self.allowingInitialHTMLNavigation = NO;" in session, "only the first synthetic main-frame navigation may bypass the hosted HTTPS main-frame restriction")
require("self.miniPlayerGeneration = generation;" in root_controller and "self.miniPlayerVideoID = [videoID copy];" in root_controller, "mini-player must preserve both the native page generation and active VOD ID")
require("self.playerLoadGeneration = generation;" in player and "self.videoID = [videoID copy];" in player, "expanded mini-player must restore generation and VOD identity before reinstalling the event bridge")
require("self.playerReady = YES" in player and "self.playerReady = NO" in player, "player readiness state must be tracked separately from page navigation")
require("playbackCommandInProgress" in player, "player controls must prevent overlapping playback commands")
require("schedulePlaybackCommandTimeout" in player and "12.0 * NSEC_PER_SEC" in player and "playbackCommandGeneration != commandGeneration" in player, "stalled Twitch Play/Stop JavaScript commands must release the disabled control with a generation-safe timeout")
player_view_will_disappear = player.split("- (void)viewWillDisappear:", 1)[1].split("- (void)installPlayerScriptBridge", 1)[0]
require("self.playbackCommandGeneration += 1;" in player_view_will_disappear and "self.playbackCommandInProgress = NO;" in player_view_will_disappear and "self.playButton.enabled = YES;" in player_view_will_disappear, "leaving the player screen must invalidate pending WebKit commands and release the Play/Stop control lock")
webkit_termination = player.split("- (void)twitchEmbedSessionWebContentProcessDidTerminate:", 1)[1].split("- (void)adoptWebView:", 1)[0]
require("self.playbackCommandGeneration += 1;" in webkit_termination and "self.playbackCommandInProgress = NO;" in webkit_termination and "self.playButton.enabled = YES;" in webkit_termination, "WebKit process termination must invalidate pending commands and re-enable playback controls")
session_webkit_termination = session.split("- (void)webViewWebContentProcessDidTerminate:", 1)[1].split("\n@end", 1)[0]
require("if (webView != self.webView) return;" in session_webkit_termination and "self.activeNavigation = nil;" in session_webkit_termination and "self.allowingInitialHTMLNavigation = NO;" in session_webkit_termination and "[self.delegate twitchEmbedSessionWebContentProcessDidTerminate:self];" in session_webkit_termination, "Embed session must validate WebView identity, invalidate its navigation, and forward WebKit termination")
retry_loading = player.split("- (void)retryLoading", 1)[1].split("- (BOOL)isCurrentNavigation", 1)[0]
require("self.playbackCommandGeneration += 1;" in retry_loading and "self.playButton.enabled = YES;" in retry_loading, "player retry must invalidate stale playback commands and re-enable the native control")
require("- (BOOL)isCurrentPlayerGeneration:(NSUInteger)generation webView:(WKWebView *)webView" in player, "player JavaScript callbacks must have a shared generation and WebView identity guard")
require("isCurrentPlayerGeneration:stateGeneration webView:weakWebView" in player, "playback-state polling must ignore results from an older Twitch document")
require("Не удалось восстановить видеоплеер Twitch. Нажми «Повторить загрузку»." in player and "WebKit content process may have exited while the player was" in player, "player polling must expose a retry path if WebKit terminated while the mini-player was active")
require("isCurrentPlayerGeneration:playerGeneration webView:weakWebView" in player and "self.playbackCommandGeneration != commandGeneration" in player, "Play/Stop completions must not update a replacement stream or overwrite a newer command")
require('Не удалось остановить видео:' in player and '[self refreshPlaybackState];' in player.split('Не удалось остановить видео:', 1)[1].split('self.isPlaying = NO;', 1)[0], "failed Twitch Stop commands must reconcile the UI with the actual player state");
require("isCurrentPlayerGeneration:qualityGeneration webView:qualityWebView" in player, "quality-change actions and completions must not target an older Twitch document")
require("self.playButton.enabled = YES;" in player and "stopButton" not in player, "one shared Play/Stop button must recover after interrupted commands")
require('queryItemWithName:@"generation"' in player and "currentGeneration:self.playerLoadGeneration" in player and "rawGeneration" in bridge and "unsignedIntegerValue] != currentGeneration" in bridge, "hosted player URL and isolated bridge must retain the page generation guard")
require("readEventFromScriptMessage:message" in player and "currentGeneration:self.playerLoadGeneration" in player, "stale Twitch player events must be rejected before they can mutate the active player UI");
require("removePlayerScriptBridge" in player and "viewDidDisappear" in player, "player event handlers must be removed during teardown")

require("mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone" in legacy_embed_factory and "autoplay:false" in player_page, "legacy Embed must preserve its explicit Play control without automatic playback")
require("#twin-player iframe{position:absolute;top:0;left:0;right:0;bottom:0" in player_page, "hosted Twitch embed wrapper must use iOS 12-compatible full-surface iframe positioning")
require("https://reng1n.github.io/TWIN/" in player, "native player must use the HTTPS-hosted embed document")
require("controls:false" not in player, "do not pass undocumented Twitch embed options")
require("new Twitch.Player" in player_page and "parent:[window.location.hostname]" in player_page and "window.webkit.messageHandlers.twinPlayer.postMessage" in player_page, "hosted Twitch player must use its real HTTPS hostname as parent and bridge events back to native TWIN")
require("var width=Math.max(1,window.innerWidth||document.documentElement.clientWidth||400);" in player_page and "var height=Math.max(1,window.innerHeight||document.documentElement.clientHeight||300);" in player_page and "var scale=Math.min(1,width/400,height/300);" in player_page, "Twitch embed presentation must adapt to portrait and landscape WKWebView bounds without changing its intrinsic 400x300 CSS box")
require("function loadDirectIframeFallback(reason)" in player_page and "'https://player.twitch.tv/?'+query.join('&')" in player_page, "Twitch player must provide the documented direct iframe fallback when the JavaScript SDK fails")
require("PLAYER_FALLBACK_DOCUMENT_LOADED" in player and "PLAYER_FALLBACK_TIMEOUT" in player and "Документ Twitch iframe загружен, воспроизведение не подтверждено" in player, "native UI must distinguish iframe document load from confirmed video playback")
require("WRAPPER_VERSION" in player_page and "wrapperVersion:WRAPPER_VERSION" in player_page and 'queryItemWithName:@"v"' in player, "hosted wrapper must expose a version and native requests must include an app/build cache-busting parameter")
require("PLAYER_UNSUPPORTED" in player_page and "browserCapabilities" in player_page and "window.addEventListener('error'" in player_page and "window.addEventListener('unhandledrejection'" in player_page, "legacy WebKit must report missing browser capabilities and bounded JavaScript errors before SDK startup")
require("PLAYER_READY_NO_PLAYING" in player_page and "playbackStarted" in player_page and "PLAYING" in player_page and "self.isPlaying = YES;" in player, "Embed READY must not be treated as confirmed playback; only PLAYING can mark video active")
require("TWIN-P010" in player and "TWIN-P011" in player and "TWIN-P012" in player, "new wrapper diagnostics must map JavaScript errors, unsupported capabilities and READY-without-PLAYING to player error codes")
require("PLAYER_FALLBACK_DOCUMENT_LOADED" in player_page and "PLAYER_FALLBACK_READY" not in player_page, "iframe onload must be labelled as document load, not playback readiness")

require("self.playButton.hidden = fallback;" in player and "self.settingsButton.hidden = fallback;" in player and "self.timelineSlider.hidden = fallback || !self.isVOD;" in player and "twinFallbackSetPlayback" not in player_page, "fallback mode must hide unsupported native controls and keep the Twitch iframe's own controls available")
require("return self.isFullscreen ? UIInterfaceOrientationMaskLandscape" in player and "[UIViewController attemptRotationToDeviceOrientation]" in player and "UIInterfaceOrientationLandscapeLeft" in info.get("UISupportedInterfaceOrientations", []) and "UIInterfaceOrientationLandscapeRight" in info.get("UISupportedInterfaceOrientations", []), "fullscreen must request landscape while the app declares both landscape orientations")
require('[livePill.topAnchor constraintEqualToAnchor:preview.topAnchor' in screen, "live badge must appear in the top-right overlay position")

require("controlPanelInternalConstraints" in player and "fullscreenControlConstraints" in player, "fullscreen layout must preserve all custom player controls")
require("constraintEqualToAnchor:self.view.widthAnchor constant:-20.0" in player and "self.videoSurfaceWidthConstraint.priority = UILayoutPriorityRequired" in player and "availableVideoHeight = MAX(1.0, viewSize.height - videoTop - reservedBottomHeight);" in player and "CGFloat aspectRatio = self.usesNativeHLS ? (16.0 / 9.0) : (4.0 / 3.0);" in player and "width:400px;height:300px" in player_page, "normal player must fit both available axes while preserving Twitch 4:3 and native HLS 16:9 presentation")
require("self.statusLabel.numberOfLines = 3;" in player and "self.statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;" in player and "CGRectGetWidth(self.statusLabel.bounds)" in player and "statusHeight = MIN(48.0, MAX(18.0, statusSize.height));" in player, "long player status messages must be measured at their actual width and capped so they cannot push controls off-screen")
require("36.0 + 8.0 + 36.0 + 8.0 +" in player and "CGFloat reservedBottomHeight" in player, "normal player layout must reserve space for the retry button below the action row")
require("fullscreenPlayerSizeForContainerSize" in player and "fullscreenWebViewWidthConstraint.constant" in player and "fullscreenWebViewHeightConstraint.constant" in player and "availableHeight * (4.0 / 3.0)" in player and "width * (3.0 / 4.0)" in player, "fullscreen Twitch player must preserve its 4:3 embed geometry and recompute dimensions on rotation")
require('self.fullscreenButton.accessibilityLabel = self.isFullscreen' in player and '@"Свернуть интерфейс TWIN"' in player and '@"Развернуть интерфейс TWIN"' in player, "fullscreen control VoiceOver label must reflect whether the TWIN layout is expanded")
require("constraintEqualToAnchor:self.fullscreenSurface.centerYAnchor constant:-29.0" in player and "[self.controlPanel.heightAnchor constraintEqualToConstant:58.0]" in player and "[self.controlPanel.topAnchor constraintEqualToAnchor:self.playbackView.bottomAnchor constant:0.0]" in player and "self.controlPanel.bottomAnchor constraintEqualToAnchor:self.fullscreenSurface.bottomAnchor" not in player, "fullscreen controls must remain visible below the video when device rotation is locked")
require("https://reng1n.github.io/TWIN/" in player, "Twitch embed must use the hosted HTTPS origin rather than a local WKWebView document")
require("[self.view addSubview:self.controlPanel]" in player and "[self.videoSurface addSubview:self.controlPanel]" not in player, "TWIN controls must not cover or obscure the Twitch embed")
require("self.controlPanel.topAnchor constraintEqualToAnchor:self.videoSurface.bottomAnchor" in player, "custom controls must be placed below the Twitch video")
require("self.controlPanel.topAnchor constraintEqualToAnchor:self.playbackView.bottomAnchor" in player, "fullscreen controls must remain below the shared playback surface")
require("[self.view addSubview:self.controlPanel]" in player and "[self.videoSurface addSubview:self.controlPanel]" not in player, "player controls must remain sibling views rather than overlays")
require("SecItemAdd" in keychain and "kSecClassGenericPassword" in keychain, "OAuth tokens must remain in the Keychain")
require("TWINAutoQuality" not in screen and "TWINMemorySaver" not in screen, "do not expose settings switches that are not wired to real behavior")
require("getFollowedChannelsAfterCursor" in api_header and "/channels/followed" in api_client, "offline followed-channels API integration is missing")
require("NSUInteger batchSize = 30;" in screen and "self.visibleFollowedStreamCount + batchSize" in screen, "Following live stream cards must be rendered in small batches to protect low-memory iPhones")
require("strongSelf.followedLiveStreamItems = [items copy];" in screen and "appendNextFollowedStreamBatch" in screen, "Following must retain all fetched live streams while rendering them incrementally")
require("showMoreFollowedStreams" in screen and '@"Показать ещё (%lu)"' in screen, "Following must let the user reveal later live-stream cards on demand")
require("self.followedLiveStreamItems = @[];" in screen and "self.visibleFollowedStreamCount = 0;" in screen, "refreshing the live stream list must clear prior pagination state")
rebuild_method = screen.split("- (void)rebuildCurrentScreen", 1)[1].split("- (void)searchBarSearchButtonClicked:", 1)[0]
require("self.followedLiveStreamItems = @[];" in rebuild_method and "self.loadMoreFollowedStreamsButton = nil;" in rebuild_method, "rebuilding the screen after account or Client ID changes must release the previous followed-stream model and pagination button")
followed_streams_method = api_client.split("- (void)getFollowedStreamsWithCompletion:", 1)[1].split("- (void)requestFollowedStreamsForUserID:", 1)[0]
followed_streams_pager = api_client.split("- (void)requestFollowedStreamsForUserID:", 1)[1].split("- (void)getFollowedChannelsAfterCursor:", 1)[0]
require('queryItemWithName:@"first" value:@"100"' in followed_streams_pager and 'queryItemWithName:@"after" value:cursor' in followed_streams_pager, "followed live streams must use the documented 100-item cursor pagination")
require('pagination[@"cursor"]' in followed_streams_pager and "requestFollowedStreamsForUserID:userID" in followed_streams_pager, "followed live streams must fetch subsequent pages before completing")
require("seenCursors" in followed_streams_pager and "containsObject:nextCursor" in followed_streams_pager, "followed live stream pagination must stop on repeated cursors")
require("pageNumber >= 20" in followed_streams_pager and "[uniqueItems copy]" in followed_streams_pager, "followed live stream aggregation must stay within Twitch's documented 2,000-broadcaster limit")
require("indexByBroadcasterIdentity" in followed_streams_pager and "user:" in followed_streams_pager and "login:" in followed_streams_pager, "live streams repeated by Twitch cursor pagination must be deduplicated by broadcaster identity")
require("uniqueItems[existingIndex.unsignedIntegerValue] = item;" in followed_streams_pager, "a later duplicate live-stream response must refresh the existing broadcaster entry without adding a second card")
require("NSString *clientID = @\"\";" in followed_streams_method and "NSString *accessToken = @\"\";" in followed_streams_method and "credentialGeneration = self.credentialGeneration;" in followed_streams_method, "all followed live stream pages must use one atomic API credential generation snapshot")
require("@property (atomic, assign) NSUInteger credentialGeneration;" in api_client and "if (changed) self.credentialGeneration += 1;" in api_client, "changing Client ID or access token must invalidate in-flight followed-stream pagination")
require("credentialsStillCurrent = strongSelf.credentialGeneration == credentialGeneration" in followed_streams_pager and "currentUserID isEqualToString:userID" in followed_streams_pager, "followed-stream pagination must stop immediately after credentials or Twitch account identity changes")
require("credentialGeneration:credentialGeneration" in followed_streams_method and "credentialGeneration:credentialGeneration" in followed_streams_pager, "the same credential generation must propagate through every followed-stream page")
videos_method = api_client.split("- (void)getVideosForChannelLogin:", 1)[1].split("- (void)getCurrentUserProfileWithCompletion:", 1)[0]
require("credentialGeneration = self.credentialGeneration;" in videos_method and "hasCurrentCredentialsForClientID:clientID accessToken:accessToken generation:credentialGeneration" in videos_method, "channel video requests must capture and validate one Twitch credential generation")
require(videos_method.count("hasCurrentCredentialsForClientID:clientID accessToken:accessToken generation:credentialGeneration") >= 2, "both stages of channel video loading must reject responses from a superseded Twitch session")
require('[userRequest setValue:clientID forHTTPHeaderField:@"Client-Id"]' in videos_method and '[videosRequest setValue:clientID forHTTPHeaderField:@"Client-Id"]' in videos_method and 'forHTTPHeaderField:@"Authorization"]' in videos_method, "both channel video API requests must use their captured credentials")
require('value:@"100"' in api_client and 'queryItemWithName:@"after"' in api_client, "followed-channels cursor pagination is missing")

profile_method = api_client.split("- (void)getCurrentUserProfileWithCompletion:", 1)[1].split("- (void)performSearchAtPath:", 1)[0]
require("captureCredentialsWithClientID:&clientID accessToken:&accessToken generation:&credentialGeneration" in profile_method, "profile requests must capture one atomic Client ID/access-token snapshot")
require("hasCurrentCredentialsForClientID:clientID accessToken:accessToken generation:credentialGeneration" in profile_method, "profile responses must be rejected when the Twitch credential generation changes")
require("currentUserID isEqualToString:userID" in profile_method and "currentLogin caseInsensitiveCompare:login" in profile_method, "profile responses must be rejected when the active Twitch account identity changes")
require('[request setValue:clientID forHTTPHeaderField:@"Client-Id"]' in profile_method and 'forHTTPHeaderField:@"Authorization"]' in profile_method, "profile API requests must use their captured credentials")
followed_channels_method = api_client.split("- (void)getFollowedChannelsAfterCursor:", 1)[1].split("- (void)getTopStreamsWithCompletion:", 1)[0]
require("captureCredentialsWithClientID:&clientID accessToken:&accessToken generation:&credentialGeneration" in followed_channels_method, "each followed-channel page must capture one atomic Client ID/access-token snapshot")
require("hasCurrentCredentialsForClientID:clientID accessToken:accessToken generation:credentialGeneration" in followed_channels_method and "currentUserID isEqualToString:userID" in followed_channels_method, "followed-channel pages must reject responses after either credentials or the Twitch account changes")
require('[request setValue:clientID forHTTPHeaderField:@"Client-Id"]' in followed_channels_method and 'forHTTPHeaderField:@"Authorization"]' in followed_channels_method, "followed-channel requests must use their captured credentials")
require("captureCredentialsWithClientID:" in api_client and "@synchronized (self)" in api_client, "Twitch credential snapshots must be read atomically with their generation")
require("loadFollowedChannels" in screen and "loadMoreFollowedChannels" in screen, "Following screen must show and paginate all followed channels")
require("broadcaster_login" in screen and "broadcaster_name" in screen, "followed channel cards must use Twitch broadcaster fields")
require("updateFollowedChannelLiveBadges" in screen and "● В ЭФИРЕ" in screen and "liveFollowedChannelLogins" in screen, "followed channels must show which followed creators are currently live")
require("loadedFollowedChannelLogins" in screen and "containsObject:normalizedLogin" in screen, "followed channels must be deduplicated across pages")
require("seenFollowedChannelCursors" in screen and "containsObject:nextCursor" in screen, "pagination must remember cursors to avoid loops")
require("followedChannelTransientViews" in screen, "pagination retry UI must clean up after retry")
require("hasAnotherPage" in screen and "seenFollowedChannelCursors" in screen, "pagination must guard against repeated cursors")

require((ROOT / "scripts" / "verify-ipa.py").is_file(), "IPA verification script is missing")
icon_generator = (ROOT / "scripts" / "prepare-app-icons.py").read_text(encoding="utf-8")
require('"ios-marketing"' in icon_generator and '"1024x1024"' in icon_generator, "icon generator must support 1024px marketing icons")
require("sips" in icon_generator and "validate_png(marketing_path.read_bytes(), (1024, 1024))" in icon_generator, "marketing icon generation must verify image dimensions")
require("CUSTOM_STAR_ICON" in icon_generator and "decoded[\"TWINIconPurpleStar-2x.png\"] = purple_star_data" in icon_generator, "icon generator must add the new purple star as a third icon without replacing the original Star")
custom_icon_path = ROOT / "assets" / "TWINIconStar-2x.png"
require(custom_icon_path.is_file(), "new third TWIN purple-star icon asset is missing")
custom_icon_data = custom_icon_path.read_bytes()
require(len(custom_icon_data) >= 26 and custom_icon_data[:8] == bytes((137, 80, 78, 71, 13, 10, 26, 10)), "new third TWIN icon must be a valid PNG")
require(custom_icon_data[16:24] == bytes((0, 0, 0, 120, 0, 0, 0, 120)), "new third TWIN icon must be 120x120 pixels for iPhone 6 @2x")
require(custom_icon_data[25] in (2, 3) and b"tRNS" not in custom_icon_data, "new third TWIN icon must be opaque and contain no transparency to prevent dark edge seams")

require("- (void)cancelFeedImageTasksInView:(UIView *)view" in screen and "TWINCancelImageTaskForView((UIImageView *)view);" in screen and "[self cancelFeedImageTasksInView:subview];" in screen, "removing feed cards must recursively cancel outstanding image tasks")
require("[self cancelFeedImageTasksInView:view];" in screen and "clearFollowedChannelStack" in screen and "removeLiveStreamViews" in screen, "Home and Following refreshes must cancel preview/avatar requests before removing cards")
require("for (UIView *view in self.contentStack.arrangedSubviews.copy)" in screen and "[self cancelFeedImageTasksInView:view];" in screen, "rebuilding the screen after account changes must cancel outstanding thumbnail requests")
require("verify-ipa.py" in (ROOT / ".github" / "workflows" / "ios-build.yml").read_text(encoding="utf-8"), "normal build must verify the packaged IPA")
require('assert "AppIconPurpleStar" in alternate' in (ROOT / ".github" / "workflows" / "ios-build.yml").read_text(encoding="utf-8"), "normal build must verify the third alternate icon")
require('"AppIconPurpleStar" in alternates' in (ROOT / "scripts" / "verify-ipa.py").read_text(encoding="utf-8"), "IPA verification must require the third alternate icon")
require("actions/checkout@v7.0.1" in (ROOT / ".github" / "workflows" / "ios-build.yml").read_text(encoding="utf-8"), "build workflow must use the current Node 24-compatible checkout action")
require("actions/upload-artifact@v7.0.2" in (ROOT / ".github" / "workflows" / "ios-build.yml").read_text(encoding="utf-8"), "build workflow must use the current Node 24-compatible artifact action")

engine_header = (APP / "Services" / "TWINEngine.h").read_text(encoding="utf-8")
engine_source = (APP / "Services" / "TWINEngine.m").read_text(encoding="utf-8")
engine_demo = (APP / "UI" / "TWINEngineDemoViewController.m").read_text(encoding="utf-8")
require("TWINEngineIsTwitchMediaHost" in engine_source and '@[@"twitch.tv", @"ttvnw.net", @"twitchcdn.net"]' in engine_source, "native AVPlayer engine must reject Twitch media/CDN domains and their subdomains")
require('[scheme isEqualToString:@"https"]' in engine_source and '[scheme isEqualToString:@"http"]' not in engine_source, "native HLS engine must reject cleartext HTTP and accept HTTPS only")
require('[normalizedHost hasSuffix:suffix]' in engine_source and '[@"." stringByAppendingString:domain]' in engine_source, "Twitch media host blocking must use a dot-boundary suffix check, not a loose substring match")
require('[scheme isEqualToString:@"https"]' in playback_source and 'URL.user.length == 0 && URL.password.length == 0' in playback_source and "configureForPlaybackSource:" in player_header, "shared native HLS player must accept only a source model that independently enforces HTTPS and rejects credential-bearing URLs")
require("TWINEngineErrorDomain code:8" in engine_source and "TWIN-E005" in player and "TWIN-E005" in engine_demo and "TWIN-E005" in readme, "rejected Twitch native-playback sources must produce the documented TWIN-E005 diagnostic")
require("AVAudioSessionCategoryPlayback" in engine_source and "AVAudioSessionModeMoviePlayback" in engine_source, "native engine must activate a playback audio session for video sound")
require("AVAudioSessionInterruptionNotification" in engine_source and "AVAudioSessionInterruptionOptionShouldResume" in engine_source, "native engine must handle audio interruptions and resume only when iOS permits")
require("strongSelf.audioSessionActivated = NO;" in engine_source.split("AVAudioSessionInterruptionTypeBegan", 1)[1].split("AVAudioSessionInterruptionTypeEnded", 1)[0] and "if (!self.audioSessionActivated && ![self activateAudioSessionWithError:&audioError])" in engine_source, "native engine must reactivate AVAudioSession after an interruption before resuming playback")
require("strongSelf.resumeAfterInterruption = shouldResume;" in engine_source and "BOOL shouldResume = strongSelf.resumeAfterInterruption &&" in engine_source and "strongSelf.resumeAfterInterruption = NO;" in engine_source and "self.resumeAfterInterruption = NO;" in engine_source.split("- (void)pause", 1)[1].split("- (void)stop", 1)[0], "an explicit user pause must cancel automatic audio-interruption resume intent")
require("AVAudioSessionRouteChangeReasonOldDeviceUnavailable" in engine_source, "native engine must pause safely when the active audio output is removed")
require("AVPlayerItemPlaybackStalledNotification" in engine_source and "TWINEngineStateBuffering" in engine_source, "native engine must report stalls as buffering rather than successful playback")
require("- (BOOL)isLive" in engine_source and "CMTIME_IS_INDEFINITE" in engine_source, "native engine must identify live HLS streams with no finite duration")
require("preferredPeakBitRate" in engine_header and "setPreferredPeakBitRate:" in engine_header and "preferredPeakBitRate = bitRate" in engine_source, "native engine must support a real AVPlayerItem peak-bitrate cap")
require("- (BOOL)retryCurrentStream:" in engine_header and "return [self loadHLSURL:URL error:error];" in engine_source, "native engine must support a user-triggered retry using the last accepted HLS source")
require("@property (nonatomic, assign) NSUInteger playbackIntentGeneration;" in engine_source and "self.playbackIntentGeneration += 1;" in engine_source and "strongSelf.playbackIntentGeneration != intentGeneration" in engine_source, "restarting an ended video must not override a newer pause, stop or playback command")
require("AVPlayer *targetPlayer = self.player;" in engine_source and "AVPlayerItem *targetItem = self.item;" in engine_source and "callbackSelf.player == targetPlayer && callbackSelf.item == targetItem" in engine_source, "asynchronous seek completions must be ignored after the player item has been replaced")
require("@property (nonatomic, assign) NSUInteger stateNotificationGeneration;" in engine_source and "isCurrentStateNotificationGeneration:(NSUInteger)generation" in engine_source and "self.stateNotificationGeneration == generation && _state == expectedState" in engine_source, "queued AVPlayer state notifications must be discarded when a newer state supersedes them");
require("NSUInteger failureGeneration = 0;" in engine_source and "expectedState:TWINEngineStateFailed" in engine_source and "self.delegate twinEngine:self didFailWithError:error" in engine_source, "queued AVPlayer failure callbacks must be discarded when a retry or newer state supersedes the failure")
require("dispatch_async(dispatch_get_main_queue()," in engine_source and "completion(finished && isCurrentItem);" in engine_source, "seek completion callbacks must return on the main queue and report stale items as unsuccessful")
player_header = (APP / "UI" / "TWINPlayerViewController.h").read_text(encoding="utf-8")
require("configureForAuthorizedHLSURL:" in player_header and "usesNativeHLS" in player, "shared player must accept an explicitly authorized HLS source")
require("TWINEngineVideoView" in player and "self.playbackView = self.nativeVideoView;" in player, "shared player must render authorized HLS through AVPlayerLayer")
require("self.playbackView.topAnchor" in player and "[self.fullscreenSurface addSubview:self.playbackView]" in player, "fullscreen layout must host Twitch WebKit or the native AVPlayer view")
require("TWINEngine *seekEngine = self.nativeEngine;" in player and "[seekEngine seekToTime:target" in player and "strongSelf.nativeEngine != seekEngine" in player and "[self.nativeEngine setPreferredPeakBitRate:" in player, "shared HLS player must route timeline and bitrate controls to the native engine with stale-engine guards")
native_timeline_helper = player.split("- (void)updateNativeTimelineControlsForState:", 1)[1].split("- (void)twinEngine:", 1)[0]
require("state != TWINEngineStatePreparing" in native_timeline_helper and "state != TWINEngineStateIdle" in native_timeline_helper and "state != TWINEngineStateFailed" in native_timeline_helper and "!engine.isLive" in native_timeline_helper and "isfinite(duration)" in native_timeline_helper and "duration > 0.0" in native_timeline_helper and "self.timelineSlider.hidden = !hasSeekableTimeline;" in native_timeline_helper, "native HLS seek controls must stay hidden until a finite VOD duration is known")
require(player.count("[self updateNativeTimelineControlsForState:") == 3 and 'self.timeLabel.text = @"LIVE";' in native_timeline_helper and 'self.timeLabel.text = @"--:-- / --:--";' in native_timeline_helper, "native timeline UI must share consistent LIVE, preparing and VOD states across load, delegate and refresh paths")
require("Открыть в общем плеере TWIN" in engine_demo and "authorizedHLSWithURL:" in engine_demo and "configureForPlaybackSource:" in engine_demo, "HLS tester must open the common player shell through the typed source model")
root_header = (APP / "UI" / "TWINRootTabBarController.h").read_text(encoding="utf-8")
root = (APP / "UI" / "TWINRootTabBarController.m").read_text(encoding="utf-8")
require("showMiniPlayerWithEngine:" in root_header and "showMiniPlayerWithEngine:" in root, "root tab controller must accept an AVPlayer-backed TWINEngine mini-player")
require("adoptNativeEngine:" in player_header and "adoptNativeEngine:" in player, "shared player must restore an existing native engine without reloading its source")
require("self.miniPlayerEngine = engine;" in root and "[self.miniPlayerEngine stop];" in root, "native mini-player must retain and dispose the same TWINEngine session")

mini_player_show = root.split("- (void)showMiniPlayerWithWebView:", 1)[1].split("- (void)showMiniPlayerWithEngine:", 1)[0]
mini_player_root = root.split("- (void)showMiniPlayerWithMediaView:", 1)[1].split("- (void)openMiniPlayer", 1)[0]
mini_player_restore = root.split("- (void)openMiniPlayer", 1)[1].split("- (void)closeMiniPlayer", 1)[0]
mini_player_close = root.split("- (void)closeMiniPlayer", 1)[1]
require("showMiniPlayerWithMediaView:webView" in mini_player_show and "webView:webView" in mini_player_show and "navigation:navigation" in mini_player_show and "generation:generation" in mini_player_show, "Twitch mini-player handoff must preserve the same WebView navigation and player generation")
require("webView.userInteractionEnabled = NO;" in mini_player_root and "webView.accessibilityElementsHidden = YES;" in mini_player_root, "the background mini-player must disable WebView input and accessibility while it is collapsed")
require("if (self.miniPlayerEngine && self.miniPlayerEngine != engine)" in mini_player_root and "self.miniPlayerEngine.delegate = nil;" in mini_player_root and "[self.miniPlayerEngine stop];" in mini_player_root, "replacing a mini-player must stop and detach the previous native engine session")
require("if (self.miniPlayerWebView && self.miniPlayerWebView != webView)" in mini_player_root and "[self.miniPlayerWebView stopLoading];" in mini_player_root and "[self.miniPlayerWebView removeFromSuperview];" in mini_player_root, "replacing a Twitch mini-player must stop and detach its previous WebView")
require("player.channelLogin = self.miniPlayerChannelLogin;" in mini_player_restore and "[player adoptWebView:self.miniPlayerWebView navigation:self.miniPlayerNavigation" in mini_player_restore and "generation:self.miniPlayerGeneration" in mini_player_restore and "videoID:self.miniPlayerVideoID" in mini_player_restore, "expanding a Twitch mini-player must restore its original channel, VOD, navigation and generation")
require("[player adoptNativeEngine:self.miniPlayerEngine title:self.miniPlayerChannelName];" in mini_player_restore and "[navigation pushViewController:player animated:YES];" in mini_player_restore, "expanding a native mini-player must transfer the existing engine session into the full player")
require("self.webView.userInteractionEnabled = YES;" in player and "self.webView.accessibilityElementsHidden = NO;" in player and "[self installPlayerScriptBridge];" in player, "restoring Twitch WebView must re-enable interaction, accessibility and the JavaScript bridge")
require("[self.miniPlayerWebView stopLoading];" in mini_player_close and "[self.miniPlayerEngine stop];" in mini_player_close and "[self.miniPlayerContainer removeFromSuperview];" in mini_player_close, "closing the mini-player must stop media and remove its container")
require("self.miniPlayerWebView = nil;" in mini_player_close and "self.miniPlayerEngine = nil;" in mini_player_close and "self.miniPlayerNavigation = nil;" in mini_player_close and "self.miniPlayerGeneration = 0;" in mini_player_close, "closing the mini-player must clear all retained playback ownership and navigation state")
require("self.miniPlayerButton.hidden = NO;" in player and "self.chatButton.hidden = self.usesNativeHLS;" in player, "leaving fullscreen must restore the HLS mini-player button without restoring Twitch-only controls")
require("- (void)setRetryButtonHidden:(BOOL)hidden" in player and "self.retryButtonWasHidden = hidden;" in player and "[self setRetryButtonHidden:NO];" in player, "retry-button visibility changes during fullscreen must be restored when returning to the normal player")
retry_visibility_helper = player.split("- (void)setRetryButtonHidden:(BOOL)hidden", 1)[1].split("- (void)toggleFullscreen", 1)[0]
require("self.retryButton.hidden = YES;" in retry_visibility_helper and "[self setRetryButtonHidden:YES]" not in retry_visibility_helper and "self.retryButton.hidden = hidden;" in retry_visibility_helper, "fullscreen retry visibility helper must hide the underlying button without recursively calling itself");
require("self.retryButtonWasHidden = self.retryButton.hidden;" in player and "self.fullscreen = YES;" in player and "self.safariButton.hidden = YES;" in player and "self.retryButton.hidden = YES;" in player, "entering fullscreen must snapshot retry visibility before hiding the underlying retry button");
require("self.loadingIndicator.hidden = !self.loadingIndicator.isAnimating;" in player and "loadingIndicatorWasHidden" not in player, "the loading indicator must restore its current animation state after fullscreen instead of a stale entry snapshot")
native_minimize = player.split("- (void)minimizePlayer", 1)[1].split("- (void)goBack", 1)[0]
require("[root showMiniPlayerWithEngine:self.nativeEngine" in native_minimize and "self.nativeEngine.delegate = nil;" in native_minimize and "self.nativeEngine = nil;" in native_minimize and "[self.navigationController popViewControllerAnimated:YES];" in native_minimize, "minimizing native HLS must transfer ownership and detach the old controller before popping it")
require(native_minimize.index("[root showMiniPlayerWithEngine:self.nativeEngine") < native_minimize.index("self.nativeEngine.delegate = nil;") < native_minimize.index("self.nativeEngine = nil;") < native_minimize.index("[self.navigationController popViewControllerAnimated:YES];"), "native mini-player handoff order must retain the engine before the old controller releases it")
require("- (void)goBack" in player and "[self.navigationController popViewControllerAnimated:YES];" in player, "shared player must retain its navigation back action after HLS mini-player integration")
require("[self twinEngine:self.nativeEngine didChangeState:self.nativeEngine.state]" in player, "restoring an HLS mini-player must refresh controls from the existing engine state")
require("[NSLayoutConstraint activateConstraints:self.playButtonConstraints];" in player, "leaving fullscreen must restore the shared Play button constraints")
require("self.miniPlayerNativeVideoView.player = nil;" in root and "[self.miniPlayerNativeVideoView removeFromSuperview]" in root, "replacing or closing an HLS mini-player must detach its previous AVPlayerLayer")


require("TWINEngineBufferingTimeout = 30.0" in engine_source and "scheduleBufferingTimeoutForItem:" in engine_source and "cancelBufferingTimeout" in engine_source, "native engine must time out a prolonged stall and cancel stale buffering timers after recovery")
require("TWINEngineMaximumAutomaticRecoveryAttempts = 2" in engine_source, "native HLS automatic recovery must have a strict two-attempt limit")
require("attemptAutomaticRecoveryForItem:" in engine_source and "[strongSelf attemptAutomaticRecoveryForItem:item error:timeoutError]" in engine_source, "a 30-second stall must trigger the bounded automatic recovery path")
require("[strongSelf attemptAutomaticRecoveryForItem:newItem error:failure]" in engine_source and "[self attemptAutomaticRecoveryForItem:observedItem error:failure]" in engine_source, "AVPlayer playback and preparation failures must use the same bounded recovery path")
require("isSameSource" in engine_source and "recoveryAttempts" in engine_source and "shouldResumeAfterRecovery" in engine_source, "same-source recovery must preserve its retry budget and previous playback intent across item replacement")
require("BOOL shouldResume = self.resumeAfterAutomaticRecovery;" in engine_source and "if (shouldResume) {" in engine_source and "BOOL shouldResume = self.playbackRequested;" in engine_source and "self.playbackRequested = shouldResumeAfterRecovery;" in engine_source, "automatic recovery must preserve explicit user playback intent across item replacement")
engine_waiting = engine_source.split("case AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate:", 1)[1].split("case AVPlayerTimeControlStatusPaused:", 1)[0]
engine_playing = engine_source.split("case AVPlayerTimeControlStatusPlaying:", 1)[1].split("case AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate:", 1)[0]
engine_play_method = engine_source.split("- (void)play {", 1)[1].split("- (void)pause {", 1)[0]
engine_pause_method = engine_source.split("- (void)pause {", 1)[1].split("- (void)stop {", 1)[0]
engine_stop_method = engine_source.split("- (void)stop {", 1)[1].split("- (void)seekToTime:", 1)[0]
require("@property (nonatomic, assign, readwrite, getter=isPlaybackRequested) BOOL playbackRequested;" in engine_source and "self.playbackRequested = YES;" in engine_play_method and "self.playbackRequested = NO;" in engine_pause_method and "self.playbackRequested = NO;" in engine_stop_method, "native engine must track explicit playback intent and clear it on user pause/stop")
require("if (!self.playbackRequested)" in engine_waiting and "[self cancelBufferingTimeout];" in engine_waiting, "AVPlayer Waiting updates must not start a buffering timeout before playback has been requested")
stalled_notification = engine_source.split("id stalled = [center addObserverForName:AVPlayerItemPlaybackStalledNotification", 1)[1].split("AVAudioSession *audioSession", 1)[0]
buffering_timeout = engine_source.split("- (void)scheduleBufferingTimeoutForItem:", 1)[1].split("- (void)attemptAutomaticRecoveryForItem:", 1)[0]
require("!strongSelf.playbackRequested" in stalled_notification, "a late PlaybackStalled notification after Pause must not schedule recovery")
require("!self.playbackRequested" in buffering_timeout and "!strongSelf.playbackRequested" in buffering_timeout, "buffering timeout must require active playback intent both when scheduled and when it fires")
require("if (!self.playbackRequested)" in engine_playing and "[observedPlayer pause];" in engine_playing, "late AVPlayer Playing updates must not override a newer explicit pause")
require("strongSelf.playbackRequested = NO;" in engine_source.split("AVPlayerItemDidPlayToEndTimeNotification", 1)[1].split("AVPlayerItemFailedToPlayToEndTimeNotification", 1)[0], "reaching the end of a VOD must clear the engine playback intent")
require("BOOL shouldResume = strongSelf.playbackRequested;" in engine_source, "audio interruptions must preserve whether playback was actually requested rather than infer it from a delayed state")
require("self.recoveryResumeTime = shouldResume && !isLiveSource" in engine_source and "NSTimeInterval resumeTime = self.recoveryResumeTime;" in engine_source and "[self seekToTime:resumeTime completion:" in engine_source and "self.recoveryResumeTime = 0.0;" in engine_source, "automatic HLS recovery must restore the VOD playback position without seeking live streams")
recovery_playing = engine_source.split("case AVPlayerTimeControlStatusPlaying:", 1)[1].split("case AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate:", 1)[0]
require("scheduleRecoveryBudgetResetForItem:self.item" in recovery_playing and "automaticRecoveryAttempts = 0;" not in recovery_playing, "brief playback recovery must not immediately reset the automatic retry budget")
require("60.0 * NSEC_PER_SEC" in engine_source and "strongSelf.recoveryStabilityGeneration != generation" in engine_source and "strongSelf.state != TWINEngineStatePlaying" in engine_source and "strongSelf.automaticRecoveryAttempts = 0;" in engine_source, "automatic HLS retry budget must reset only after 60 seconds of uninterrupted playback")
require("cancelRecoveryBudgetReset" in engine_source.split("case AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate:", 1)[1].split("case AVPlayerTimeControlStatusPaused:", 1)[0] and "cancelRecoveryBudgetReset" in engine_source.split("case AVPlayerTimeControlStatusPaused:", 1)[1].split("}", 1)[0] and "[self cancelRecoveryBudgetReset];" in engine_source.split("- (void)stop", 1)[1].split("- (void)load", 1)[0], "buffering, pause and stop must invalidate a pending stable-playback budget reset")
require("self.resumeAfterAutomaticRecovery = NO;" in engine_source.split("- (void)pause", 1)[1].split("- (void)stop", 1)[0], "a user pause must cancel pending automatic resume");
require("[self cancelBufferingTimeout];" in engine_source.split("- (void)pause", 1)[1].split("- (void)stop", 1)[0], "a user pause must synchronously cancel the stalled-stream reconnect timer")
require("[self stop];" in engine_source.split("- (void)failWithError:", 1)[1].split("- (void)dealloc", 1)[0], "a terminal playback failure must release AVPlayer, periodic observers, audio session and remote command targets before manual retry")
require("self.sourceURL = [URL copy];" in engine_source and "[self stop];" in engine_source.split("- (void)failWithError:", 1)[1].split("- (void)dealloc", 1)[0], "terminal cleanup must preserve the last accepted source URL for manual retry")


require("UIActivityIndicatorView" in engine_demo and "self.loadingIndicator startAnimating" in engine_demo and "self.loadingIndicator stopAnimating" in engine_demo, "engine test screen must show and stop its video loading indicator with engine state")
require("TWIN-E004" in engine_demo and "error.code == 7" in engine_demo and "TWIN-E004" in readme, "30-second buffering timeout must have a distinct documented error code")
require("Поток не восстановился после 30 секунд буферизации" in engine_source and "TWINEngineErrorDomain code:7" in engine_source, "a prolonged network stall must become a concrete retryable playback error")
require("requestedPeakBitRate" in engine_source and "newItem.preferredPeakBitRate = requestedPeakBitRate;" in engine_source, "reloading an HLS source must preserve the user's selected bitrate cap")
require("Повторить подключение" in engine_demo and "retryCurrentStream:" in engine_demo and "TWINEngineStateFailed" in engine_demo, "engine test UI must expose a retry action after a playback failure")
require("Ограничение битрейта" in engine_demo and "setPreferredPeakBitRate:" in engine_demo, "native engine test screen must expose bitrate limits")
require("if (self.engine.isLive)" in engine_demo and 'self.currentTimeLabel.text = @"LIVE";' in engine_demo, "live streams must not show a fake 0:00 duration or enable VOD seeking")

playback_source_header = (APP / "Services" / "TWINPlaybackSource.h").read_text(encoding="utf-8")
playback_source = (APP / "Services" / "TWINPlaybackSource.m").read_text(encoding="utf-8")
engine_header = (APP / "Services" / "TWINEngine.h").read_text(encoding="utf-8")
player_header = (APP / "UI" / "TWINPlayerViewController.h").read_text(encoding="utf-8")
demo_source = (APP / "UI" / "TWINEngineDemoViewController.m").read_text(encoding="utf-8")
test_source = (ROOT / "scripts" / "test-playback-source.m").read_text(encoding="utf-8")
test_runner = (ROOT / "scripts" / "test-playback-source.py").read_text(encoding="utf-8")
require("Test typed playback source factories" in (ROOT / ".github" / "workflows" / "ios-build.yml").read_text(encoding="utf-8") and "TWINPlaybackSource.m" in test_runner and "subprocess.run([str(binary)]" in test_runner, "macOS build must compile and execute the Objective-C playback source behavioral tests")
require("TWINPlaybackSourceErrorInvalidChannelLogin" in test_source and "TWINPlaybackSourceErrorInvalidVideoID" in test_source and "TWINPlaybackSourceErrorInvalidHLSURL" in test_source and "TWINPlaybackSourceErrorTwitchMediaNotAllowed" in test_source, "playback source behavioral tests must cover invalid channel/VOD/URL and Twitch CDN cases")
require('https://twitch.tv/live/index.m3u8' in test_source and 'https://usher.ttvnw.net/api/channel/hls/test.m3u8' in test_source and 'https://edge.twitchcdn.net/video/index.m3u8' in test_source, "playback source tests must cover the Twitch root domain and each blocked media/CDN domain family")
require("TWINPlaybackSourceTypeTwitchChannel" in playback_source_header and "TWINPlaybackSourceTypeTwitchVOD" in playback_source_header and "TWINPlaybackSourceTypeAuthorizedHLS" in playback_source_header, "playback sources must distinguish Twitch channels, Twitch VODs and authorized HLS")
require("twitchChannelWithLogin:" in playback_source and "twitchVideoWithID:" in playback_source and "authorizedHLSWithURL:" in playback_source, "playback source factory must construct every supported source type")
require("TWINPlaybackSourceNormalizeChannelLogin" in playback_source and "TWINPlaybackSourceNormalizeVideoID" in playback_source and "TWINPlaybackSourceIsTwitchMediaHost" in playback_source, "playback source factory must normalize Twitch identities and reject Twitch media/CDN hosts")
require("URL.user.length == 0" in playback_source and "URL.password.length == 0" in playback_source and '[scheme isEqualToString:@"https"]' in playback_source, "authorized HLS source factory must require HTTPS and reject embedded credentials")
require("loadSource:(TWINPlaybackSource *)source" in engine_header and "source.nativeMediaSource" in engine_source and "return [self loadHLSURL:source.URL error:error];" in engine_source, "AVPlayer engine must accept only a typed authorized HLS source")
require("sourceURL" in engine_header and "@property (nonatomic, copy, readwrite, nullable) NSURL *sourceURL;" in engine_source, "native engine must preserve its last accepted source for safe mini-player recovery")
require("configureForPlaybackSource:" in player_header and "self.playbackSource = source;" in player, "shared player must configure from an explicit playback source model")
require("twitchVideoWithID:self.videoID" in player and "twitchChannelWithLogin:self.channelLogin" in player, "Twitch channel and VOD navigation must use typed source validation before embed loading")
require("[self.engine loadSource:source error:&error]" in demo_source and "[player configureForPlaybackSource:source error:&error]" in demo_source, "native HLS test and unified player must use the typed source router")
engine_remote = (APP / "Services" / "TWINEngine.m").read_text(encoding="utf-8")
engine_remote_header = (APP / "Services" / "TWINEngine.h").read_text(encoding="utf-8")
require("MediaPlayer.framework" in project and "A50000000000000000000010" in project, "MediaPlayer framework must be linked to the TWIN target")
require("MPNowPlayingInfoCenter" in engine_remote and "MPMediaItemPropertyTitle" in engine_remote and "MPNowPlayingInfoPropertyElapsedPlaybackTime" in engine_remote, "native HLS must publish lock-screen Now Playing metadata")
require("playCommand" in engine_remote and "pauseCommand" in engine_remote and "togglePlayPauseCommand" in engine_remote and "stopCommand" in engine_remote, "native HLS must support system play, pause, toggle and stop commands")
toggle_command = engine_source.split("togglePlayPauseCommand handler:", 1)[1].split("stopCommand handler:", 1)[0]
require("if (strongSelf.playbackRequested)" in toggle_command and "[strongSelf pause];" in toggle_command and "[strongSelf play];" in toggle_command, "lock-screen Toggle must use the authoritative playback intent rather than stale AVPlayer state")
player_toggle = player.split("- (void)togglePlayback {", 1)[1].split("- (void)stopPlayback {", 1)[0]
require("self.nativeEngine.playbackRequested" in player_toggle and "self.isPlaying = self.nativeEngine.playbackRequested;" in player and "self.isPlaying = engine.playbackRequested;" in player, "native player controls and state updates must use the authoritative playback intent rather than delayed AVPlayer state")
player_toggle = player.split("- (void)togglePlayback {", 1)[1].split("- (void)stopPlayback {", 1)[0]
require("@property (nonatomic, assign, readonly, getter=isPlaybackRequested) BOOL playbackRequested;" in engine_remote_header and "self.nativeEngine.playbackRequested" in player_toggle and "[self stopPlayback];" in player_toggle and "[self.nativeEngine play];" in player_toggle, "native player Play/Stop control must use the public authoritative playback intent")
require("changePlaybackPositionCommand" in engine_remote and "positionEvent.positionTime" in engine_remote and "strongSelf.isLive" in engine_remote, "native HLS must expose VOD seeking remotely while excluding live streams")
require("addPeriodicTimeObserverForInterval" in engine_remote and "removeTimeObserver" in engine_remote, "Now Playing elapsed time observer must be created and removed with the player lifecycle")
require("removeTarget:" in engine_remote and "wasEnabled" in engine_remote and "previousNowPlayingInfo" in engine_remote, "remote commands and previous Now Playing state must be restored when TWIN stops")
require("setNowPlayingTitle:" in engine_remote_header and "setNowPlayingTitle:self.channelName" in player, "shared HLS player must set a user-facing Now Playing title")
require("audio" in info.get("UIBackgroundModes", []), "TWIN must declare background audio for native HLS playback")
release_workflow = (ROOT / ".github" / "workflows" / "release.yml").read_text(encoding="utf-8")
version = info.get("CFBundleShortVersionString", "")
require(version == "0.2.1", "marketing version must be TWIN 0.2.1")
require(info.get("CFBundleVersion", "") == "11", "build number must be 11 for TWIN v0.2.1 Beta 10")
require("workflow_run:" in release_workflow and "TWIN iOS Build" in release_workflow, "release must be triggered by completion of the iOS build workflow")
require("if: github.event.workflow_run.conclusion == 'success'" in release_workflow and "Publishing is intentionally disabled" not in release_workflow, "automatic IPA publication must run only after a successful native TWIN build")
require("branches:\n      - main" in release_workflow, "release workflow must only accept main-branch builds")
require("RELEASE_TAG: v0.2.1-beta10" in release_workflow and '--title "TWIN v0.2.1 Beta 10"' in release_workflow and "gh release create" in release_workflow, "Beta 10 must publish to its own new release tag")
require("TARGET_SHA: ${{ github.event.workflow_run.head_sha }}" in release_workflow, "release must target the exact source commit that was built")
require("BUILD_RUN_ID: ${{ github.event.workflow_run.id }}" in release_workflow, "release must download the artifact from the triggering iOS build")
require("runs-on: ubuntu-latest" in release_workflow, "release publication should not wait for another macOS runner")
require("verify-ipa.py" in release_workflow and "CFBundleShortVersionString" in release_workflow and "CFBundleVersion" in release_workflow, "release must verify IPA structure and exact app version")
require('"0.2.1"' in release_workflow and '"11"' in release_workflow, "release must pin expected app version 0.2.1 build 11")
require("gh run download" in release_workflow and "TWIN_IPA_PATH" in release_workflow, "release must download and verify the macOS IPA artifact")
require("v0.2.1-beta5" not in release_workflow and 'gh release view "$RELEASE_TAG"' in release_workflow and 'TAG_SHA="$(git rev-list -n 1 "$RELEASE_TAG")"' in release_workflow and 'if [ "$TAG_SHA" != "$TARGET_SHA" ]; then' in release_workflow and "Preserving the published asset." in release_workflow, "release workflow must preserve an existing asset when a different commit triggers a later build")
require("TWIN v0.2.1 Beta 10" in release_workflow and "TWIN v0.2.1 Beta 9" not in release_workflow and "if: github.event.workflow_run.conclusion == 'success'" in release_workflow, "release metadata must publish the new Beta 10 identity only after a successful build")



player_lifecycle = player.split("- (void)viewWillDisappear:", 1)[1].split("- (void)installPlayerScriptBridge", 1)[0]
require("[self.playbackTimer invalidate];" in player_lifecycle and "self.playbackTimer = nil;" in player_lifecycle, "player polling timer must stop whenever the player leaves the visible screen")

load_channel_lifecycle = player.split("- (void)loadChannelWhenAvailable", 1)[1].split("- (BOOL)isActivePlayerScreen", 1)[0]
require("self.isSeeking = NO;" in load_channel_lifecycle, "loading a different Twitch channel or VOD must clear the previous seek interaction state")
require("self.isSeeking = NO;" in player_lifecycle, "leaving the player screen during a seek must release the timeline interaction state")
require("self.isSeeking = NO;" in webkit_termination, "WebKit process termination must clear a pending seek before the player is retried")
navigation_failures = player.split("- (void)twitchEmbedSession:(TWINTwitchEmbedSession *)session didFailProvisionalNavigationWithError:", 1)[1].split("- (void)twitchEmbedSessionWebContentProcessDidTerminate:", 1)[0]
require(navigation_failures.count("self.isSeeking = NO;") == 2, "both provisional and committed navigation failures must clear stale seek state")

timeline_begin = player.split("- (void)timelineTouchBegan:", 1)[1].split("- (void)timelineValueChanged:", 1)[0]
timeline_seek = player.split("- (void)timelineTouchEnded:", 1)[1].split("- (void)timelineTouchCancelled:", 1)[0]
timeline_cancel = player.split("- (void)timelineTouchCancelled:", 1)[1].split("- (void)showQualitySettings", 1)[0]
retry_player = player.split("- (void)retryLoading", 1)[1].split("- (BOOL)isCurrentNavigation", 1)[0]
require("@property (nonatomic, assign) NSUInteger timelineSeekGeneration;" in player and "self.timelineSeekGeneration += 1;" in timeline_begin, "each new timeline drag must invalidate callbacks from an earlier seek")
require("strongSelf.timelineSeekGeneration != seekRequestGeneration" in timeline_seek and "strongSelf.nativeEngine != seekEngine" in timeline_seek, "native seek callbacks must be ignored after a newer seek or engine replacement")
require("self.timelineSeekGeneration != seekRequestGeneration" in timeline_seek and "self.playerLoadGeneration != seekGeneration" in timeline_seek, "Twitch seek callbacks must be ignored after a newer seek or a channel/VOD reload")
require("self.timelineSeekGeneration += 1;" in timeline_cancel and "self.isSeeking = NO;" in timeline_cancel, "cancelling a timeline drag must invalidate its pending seek callback and release the slider")
require("self.timelineSeekGeneration += 1;" in retry_player and "self.isSeeking = NO;" in retry_player, "retrying playback must invalidate any outstanding seek completion")
require("self.timelineSeekGeneration += 1;" in load_channel_lifecycle and "self.timelineSeekGeneration += 1;" in player_lifecycle and "self.timelineSeekGeneration += 1;" in webkit_termination, "player reload, disappearance and WebKit termination must invalidate pending seeks")
require(navigation_failures.count("self.timelineSeekGeneration += 1;") == 2, "both WebKit navigation failure paths must invalidate pending seeks")
require(navigation_failures.count("self.playbackCommandGeneration += 1;") == 2 and navigation_failures.count("self.playbackCommandInProgress = NO;") == 2 and navigation_failures.count("self.playButton.enabled = YES;") == 2, "both WebKit navigation failure paths must release pending Play/Stop commands and unlock controls")
command_events = player.split("- (void)userContentController:", 1)[1].split("- (BOOL)isCurrentPlayerGeneration:", 1)[0]
weak_handler = bridge.split("@implementation TWINLegacyWeakScriptMessageHandler", 1)[1].split("@end", 1)[0]
player_implementation = player.split("@implementation TWINPlayerViewController", 1)[1]
pending_command_helper = player_implementation.split("- (void)userContentController:", 1)[0]
require("- (void)invalidatePendingPlaybackCommand" not in weak_handler and "- (void)invalidatePendingPlaybackCommand" in pending_command_helper and "self.playbackCommandGeneration += 1;" in pending_command_helper and "self.playbackCommandInProgress = NO;" in pending_command_helper and "self.playButton.enabled = YES;" in pending_command_helper, "pending playback command helper must be defined inside TWINPlayerViewController, not the weak WebKit bridge")
require(command_events.count("[self invalidatePendingPlaybackCommand];") >= 8 and '[event isEqualToString:@"PLAYING"]' in command_events, "acknowledged playback, offline, fallback and fatal error events must clear pending Play/Stop commands")
require("self.playbackCommandGeneration += 1;" in player_lifecycle and "self.playbackCommandInProgress = NO;" in player_lifecycle and "self.playButton.enabled = YES;" in player_lifecycle, "leaving the player must unlock controls and invalidate any pending JavaScript command callback")
player_pop_cleanup = player.split("- (void)viewDidDisappear:", 1)[1].split("- (void)dealloc", 1)[0]
require("self.vodRequestGeneration += 1;" in player_pop_cleanup and "[self.webView stopLoading];" in player_pop_cleanup and "[self removePlayerScriptBridge];" in player_pop_cleanup, "popping the player must invalidate pending VOD requests and release WebKit loading and message-bridge resources")
require("if (self.usesNativeHLS)" in player_pop_cleanup and "[self.nativeEngine stop];" in player_pop_cleanup, "normal native player dismissal must stop its owned engine, while a transferred nil engine remains untouched")
webkit_termination = player.split("- (void)twitchEmbedSessionWebContentProcessDidTerminate:", 1)[1].split("- (void)adoptWebView:", 1)[0]
require("self.playerLoadGeneration++;" in webkit_termination and "self.playbackCommandGeneration += 1;" in webkit_termination and "self.playbackCommandInProgress = NO;" in webkit_termination, "WebKit process termination must invalidate both player loads and pending playback commands before retry")


forbidden_twitch_hosts = ("gql" + "." + "twitch.tv", "usher" + "." + "ttvnw.net")
for source_path in APP.rglob("*"):
    if source_path.is_file() and source_path.suffix in {".m", ".h", ".mm", ".swift"}:
        source_text = source_path.read_text(encoding="utf-8", errors="ignore")
        for forbidden_host in forbidden_twitch_hosts:
            require(forbidden_host not in source_text, f"private Twitch playback host must not appear in app source: {source_path.relative_to(ROOT)}")

print(f"PASS: validated Info.plist, iOS 12 target, {len(objc_files)} Objective-C files, {len(selectors)} selector references, OAuth/chat invariants, and native fullscreen Twitch player configuration.")

require("@property (nonatomic, assign) NSUInteger playbackStateRequestGeneration;" in player and "NSUInteger stateRequestGeneration = ++self.playbackStateRequestGeneration;" in player and "self.playbackStateRequestGeneration != stateRequestGeneration" in player, "out-of-order asynchronous Twitch state polls must not overwrite newer playback UI state")

require("self.playButton.centerXAnchor constraintEqualToAnchor:self.videoSurface.centerXAnchor" in player and "self.playButton.centerYAnchor constraintEqualToAnchor:self.videoSurface.centerYAnchor" in player and "self.fullscreenButton.trailingAnchor constraintEqualToAnchor:self.videoSurface.trailingAnchor" in player and "self.fullscreenButton.bottomAnchor constraintEqualToAnchor:self.videoSurface.bottomAnchor" in player, "Play/Stop must be centered and fullscreen must sit at the video bottom-right")
require("openOfficialTwitchInSafari" in player and 'appComponents.scheme = @"twitch";' in player and 'appComponents.host = @"stream";' in player and 'appComponents.host = @"video";' in player and "canOpenURL:probeURL" in player and "openURL:webURL options:@{}" in player, "native-first player must hand off to the official Twitch app using documented deep links and fall back to the HTTPS website outside TWIN")
require("LSApplicationQueriesSchemes" in info and "twitch" in info.get("LSApplicationQueriesSchemes", []), "Info.plist must declare the Twitch scheme for iOS app-presence checks")
require("self.safariButton.hidden = YES;" in player and "self.safariButton.hidden = self.usesNativeHLS;" in player, "Safari fallback button must stay hidden in fullscreen and restore only for Twitch playback")
require("followedChannelPreviewViews" in screen and "followedStreamsByLogin" in screen and "loadFeedImageFromURL:url intoImageView:preview" in screen, "Following cards must show live Twitch preview thumbnails")
require("followedChannelLiveLabels" in screen and "● В ЭФИРЕ" in screen, "Following cards must expose a dedicated live badge")
require("script.onerror=function()" in player_page and "script.onload=function()" in player_page and "SCRIPT_ATTEMPT_TIMEOUT=20000" in player_page and "MAX_SCRIPT_ATTEMPTS=3" in player_page, "hosted Twitch embed script loading must report network failures and use a bounded timeout")
require("window.twinReadyTimer=setTimeout" in player_page and "Twitch iframe создан, но не прислал READY" in player_page and "clearTimeout(window.twinReadyTimer)" in player_page, "hosted Twitch player initialization must report a bounded READY timeout")
require("var fallbackStarted=false;" in player_page and "if(fallbackStarted)return;" in player_page, "Twitch direct iframe fallback must start at most once")
require("loadDirectIframeFallback(reason);" in player_page and "за 30 секунд; вероятна несовместимость SDK или WKWebView" in player_page, "a Twitch Embed SDK that never sends READY must switch to the documented direct iframe fallback")
require("loadDirectIframeFallback('ошибка создания Twitch Player:" in player_page and "window.twinEmbedObserver.disconnect()" in player_page, "SDK initialization errors must clean up the old embed observer before fallback")
require("self.fallbackMode || !self.isViewLoaded" in player, "the generic 100-second readiness timer must not overwrite direct iframe fallback diagnostics");

require('self.hidesBottomBarWhenPushed = YES;' in player and 'constraintEqualToAnchor:self.view.centerXAnchor' in player, "full player must reclaim the tab-bar viewport and keep retry controls centered")

require('TWINLegacyTwitchEmbedEnabled' in screen and 'key:@"TWINLegacyTwitchEmbedEnabled" defaultValue:NO' in screen, "legacy Twitch Embed must be disabled by default and exposed in Special Accessibility settings")
require('NSArray<NSString *> *keys = @[@"TWINChatEnabled", @"TWINLegacyTwitchEmbedEnabled"];' in screen, "accessibility setting switch must persist the legacy Embed toggle")
require('if (self.usesNativeHLS || !self.usesLegacyTwitchEmbed) return;' in player, "native-first player layout must not apply WebKit Embed sizing rules when legacy mode is off")
require('else if (self.usesLegacyTwitchEmbed)' in player and 'nativePlaceholder' in player, "the default Twitch player must use a native UIKit placeholder instead of instantiating WKWebView")
require('self.usesLegacyTwitchEmbed = [[NSUserDefaults standardUserDefaults] boolForKey:@"TWINLegacyTwitchEmbedEnabled"];' in player, "player must read the persisted legacy Embed preference before building its UI")
require('TWIN-P008' in player and 'Попробовать встроенный плеер Twitch' in player and 'enableLegacyTwitchEmbedForCurrentSession' in player and 'Открыть официальный Twitch' in player and 'self.statusLabel.accessibilityLabel' in player, "native-first mode must offer an explicit official Embed attempt and an external Twitch handoff")
require('if (!self.usesNativeHLS && !self.usesLegacyTwitchEmbed) return;' in player, "native-first mode must not send playback commands to an absent WebKit player")
require('self.settingsButton.hidden = YES;' in player and 'self.timelineSlider.hidden = YES;' in player and 'self.timeLabel.hidden = YES;' in player, "native-first Twitch placeholder must hide playback controls that have no underlying media source")
require('self.controlPanel.hidden = YES;' in player and 'self.statusLabel.topAnchor constraintEqualToAnchor:self.videoSurface.bottomAnchor constant:12.0' in player, "native-first Twitch placeholder must collapse the unused playback-control strip and move its status directly below the video surface")
require(player.index('self.statusTopConstraint = [self.statusLabel.topAnchor constraintEqualToAnchor:self.controlPanel.bottomAnchor constant:10.0];') < player.index("        self.statusTopConstraint,"), "player status Auto Layout constraint must be initialized before it is included in the activation array")
require('TWINLegacyTwitchEmbedFactory newEmbedViewWithFrame:' in player, "legacy WebKit construction must be delegated to its isolated factory")
require('TWINLegacyTwitchEmbedFactory' in project and 'TWINLegacyTwitchEmbedFactory.m' in project, "isolated legacy Embed factory must be registered in the Xcode project")
require('TWINLegacyTwitchEmbedBridge' in project and 'TWINLegacyTwitchEmbedBridge.m' in project, "isolated legacy Embed bridge must be registered in the Xcode project")
require('TWINLegacyTwitchEmbedNavigationPolicy' in project and 'TWINLegacyTwitchEmbedNavigationPolicy.m' in project, "isolated Embed navigation policy must be registered in the Xcode project")
require("TWINTwitchEmbedSession" in project and "TWINTwitchEmbedSession.m" in project, "isolated Twitch Embed session must be registered in the Xcode project")
require("WKNavigationDelegate, WKUIDelegate" not in player and "TWINTwitchEmbedSessionDelegate" in player, "player controller must no longer own WebKit navigation/UI delegate protocols")
require("webView.navigationDelegate = self" in session and "webView.UIDelegate = self" in session and "self.delegate = nil" in session, "Embed session must own and detach its WebKit delegate lifecycle")
require("[self.embedSession detach]" in player and "[self.embedSession adoptNavigation:navigation]" in player, "player must detach and restore the Embed session across navigation ownership changes")
require("TWINLegacyTwitchEmbedNavigationPolicy policyForNavigationAction:" in session and "allowingInitialHTMLLoad:self.allowingInitialHTMLNavigation" in session, "session must delegate Embed navigation decisions to the isolated policy")
require('BOOL isLocalWrapper = [scheme isEqualToString:@"https"]' in legacy_embed_navigation and 'destinationURL.host.lowercaseString isEqualToString:@"reng1n.github.io"' in legacy_embed_navigation, "legacy Embed navigation must keep top-level documents on the exact HTTPS hosted wrapper")
require('if (!targetFrame || isMainFrame)' in legacy_embed_navigation and 'return allowed ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel;' in legacy_embed_navigation, "legacy Embed navigation must distinguish main-frame and subframe destinations and deny disallowed navigation")
require('return nil;' in session[session.index('- (WKWebView *)webView:'):session.index('- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:')], "legacy Embed session must reject target=_blank popup creation")
require('if (consumedInitialHTMLLoad) self.allowingInitialHTMLNavigation = NO;' in session, "the one-time synthetic initial navigation allowance must be consumed immediately")

legacy_bridge_header = (APP / "UI" / "TWINLegacyTwitchEmbedBridge.h").read_text(encoding="utf-8")
require("+ (BOOL)readEventFromScriptMessage:" in legacy_bridge_header and "currentGeneration:(NSUInteger)currentGeneration" in legacy_bridge_header, "legacy Embed bridge must expose a typed event-validation boundary")
require("rawGeneration" in bridge and "unsignedIntegerValue] != currentGeneration" in bridge and "rawEvent" in bridge and "isKindOfClass:[NSDictionary class]" in bridge, "legacy Embed bridge must reject malformed, empty and stale-generation script events before forwarding")
require("[TWINLegacyTwitchEmbedBridge readEventFromScriptMessage:message" in player and "currentGeneration:self.playerLoadGeneration" in player, "player UI must receive only bridge-validated events for its current load generation")
