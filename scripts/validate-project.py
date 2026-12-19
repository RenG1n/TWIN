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
require("публичный API Twitch не предоставляет TWIN прямой поток для отдельного нативного AVPlayer" in screen and "Системный fullscreen зависит от WebKit и версии iOS." in screen, "settings must clearly describe Twitch playback and native-player limitations")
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
require("var scale=1;" in player_page and "width:400px;height:300px" in player_page and "Math.min(1,window.innerWidth/400,window.innerHeight/300)" not in player_page, "hosted Twitch embed must retain its full 400x300 CSS viewport without scaling below the documented minimum")
require("LAYOUT_SMALL" in player_page and "LAYOUT_OK" in player_page and "Поверните iPhone в альбомную ориентацию для комфортного просмотра Twitch." in player, "narrow iPhone viewports must clearly recommend landscape orientation for the Twitch embed minimum")
require("viewDidLayoutSubviews" in player and "self.view.bounds.size" in player and "viewportSize.width < 400.0" in player, "UIKit must detect the physical narrow viewport even when WKWebView reports a wider CSS viewport")

require("configuration.allowsInlineMediaPlayback = YES" in player, "TWIN custom player must support inline rectangular playback")
require("new Twitch.Player" in player_page and "Twitch.Player[name]" in player_page and "['READY','PLAY','PLAYING','PAUSE','ENDED','OFFLINE','ONLINE','PLAYBACK_BLOCKED','SEEK']" in player_page, "official Twitch Embed JavaScript API and playback events must initialize in hosted page")
require("allowfullscreen:true" in player_page and "frame.setAttribute('allowfullscreen','')" in player_page, "Twitch Embed must explicitly enable fullscreen and preserve the iframe permission")
require("function ensureNativeFullscreenPermission()" in player_page and "frame.setAttribute('allowfullscreen','')" in player_page and "frame.setAttribute('webkitallowfullscreen','')" in player_page, "hosted Twitch iframe must explicitly permit fullscreen presentation on iOS WebKit")
require("new MutationObserver" in player_page and "fullscreenObserver.observe(document.getElementById('twin-player')" in player_page, "hosted player must apply fullscreen permission when Twitch inserts its iframe asynchronously")
require('self.fullscreenButton.accessibilityLabel = @"Развернуть интерфейс TWIN"' in player and 'self.fullscreenButton.accessibilityHint = @"Разворачивает видео на весь экран. На iOS 12 для поворота устройства используй системный автоповорот."' in player, "fullscreen action must expose its landscape behavior and iOS 12 rotation limitation")
require("getQualities()" in player and "setQuality(" in player, "custom player must expose Twitch-provided quality options")
require("getCurrentTime()" in player and "getDuration()" in player and "seek(" in player, "VOD playback must expose time, duration and seeking")
require("normalizedVideoID" in player and 'queryItemWithName:@"video" value:normalizedVideoID' in player, "Twitch VOD hosted player URL must receive the validated Helix numeric video ID")
require('@"Некорректный ID записи Twitch."' in player and "[digits invertedSet]" in player, "VOD embed must reject malformed video IDs before interpolating them into the player configuration")
require("if (!self.isVOD || self.playbackDuration <= 0.0) return;" in player, "live streams must not expose unsupported VOD seeking")
require("togglePlayback" in player and "stopPlayback" in player and "showQualitySettings" in player, "custom player controls are incomplete")
require("WKScriptMessageHandler" in player and "addScriptMessageHandler:handler name:@\"twinPlayer\"" in player, "Twitch player events must be bridged to UIKit")
require("TWINWeakScriptMessageHandler" in player and "removeScriptMessageHandlerForName:@\"twinPlayer\"" in player, "WKWebView event bridge must not retain the player controller")
require("PLAYBACK_BLOCKED" in player and "OFFLINE" in player and "PLAYING" in player, "Twitch playback events must produce actionable UI states")
require("schedulePlayerReadyTimeoutForGeneration" in player and "Twitch не ответил за 100 секунд" in player, "player must expose a bounded readiness timeout")
require("fresh generation token" in player and "[self loadChannelWhenAvailable];" in player and "[self.webView reload];" not in player, "player retry must rebuild its hosted URL so JavaScript and native generation guards stay synchronized")
require("WKNavigation *activeNavigation" in player and "isCurrentNavigation:navigation webView:webView" in player, "navigation callbacks must be bound to the active WKNavigation to ignore stale failures and completions")
require("self.activeNavigation = [self.webView loadRequest:" in player and "https://reng1n.github.io/TWIN/" in player, "the active Twitch document must load from the hosted HTTPS player page and capture its WKNavigation identity")
require("self.webView.userInteractionEnabled = YES" in player and "self.webView.accessibilityElementsHidden = NO" in player, "expanding mini-player must restore WebView interaction and accessibility")
require("navigation:self.activeNavigation" in player and "self.miniPlayerNavigation" in root_controller, "mini-player transfer must preserve the active WKNavigation identity")
require("navigation:(WKNavigation *)navigation" in root_controller, "mini-player controller must retain the document navigation identity while compacted")
popup_navigation = player.split("- (WKWebView *)webView:(WKWebView *)webView createWebViewWithConfiguration", 1)[1].split("- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction", 1)[0]
main_navigation_policy = player.split("- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction", 1)[1].split("- (void)webView:(WKWebView *)webView didStartProvisionalNavigation", 1)[0]
require("target=_blank link must not replace TWIN's active video document" in popup_navigation and "loadRequest:navigationAction.request" not in popup_navigation, "Twitch popups must not replace the active video document")
require("targetFrame.isMainFrame" in main_navigation_policy and 'destinationURL.host.lowercaseString isEqualToString:@"reng1n.github.io"' in main_navigation_policy, "only the hosted HTTPS player page may navigate the WebView main frame; Twitch remains an HTTPS subframe")
require("allowingInitialHTMLNavigation" in player and "loadRequest:" in player and "navigationAction.navigationType == WKNavigationTypeOther" in main_navigation_policy, "the initial hosted player navigation must be tracked for navigation policy")
require("isSyntheticInitialLoad" in main_navigation_policy and "scheme.length == 0" in main_navigation_policy and "isInitialHTMLNavigation) self.allowingInitialHTMLNavigation = NO;" in main_navigation_policy, "only the first synthetic main-frame navigation may bypass the hosted HTTPS main-frame restriction")
require("self.miniPlayerGeneration = generation;" in root_controller and "self.miniPlayerVideoID = [videoID copy];" in root_controller, "mini-player must preserve both the native page generation and active VOD ID")
require("self.playerLoadGeneration = generation;" in player and "self.videoID = [videoID copy];" in player, "expanded mini-player must restore generation and VOD identity before reinstalling the event bridge")
require("self.playerReady = YES" in player and "self.playerReady = NO" in player, "player readiness state must be tracked separately from page navigation")
require("playbackCommandInProgress" in player, "player controls must prevent overlapping playback commands")
require("- (BOOL)isCurrentPlayerGeneration:(NSUInteger)generation webView:(WKWebView *)webView" in player, "player JavaScript callbacks must have a shared generation and WebView identity guard")
require("isCurrentPlayerGeneration:stateGeneration webView:weakWebView" in player, "playback-state polling must ignore results from an older Twitch document")
require("Не удалось восстановить видеоплеер Twitch. Нажми «Повторить загрузку»." in player and "WebKit content process may have exited while the player was" in player, "player polling must expose a retry path if WebKit terminated while the mini-player was active")
require("isCurrentPlayerGeneration:commandGeneration webView:weakWebView" in player, "Play/Stop completions must not update a replacement stream")
require("isCurrentPlayerGeneration:qualityGeneration webView:qualityWebView" in player, "quality-change actions and completions must not target an older Twitch document")
require("self.playButton.enabled = YES;" in player and "stopButton" not in player, "one shared Play/Stop button must recover after interrupted commands")
require('queryItemWithName:@"generation"' in player and "eventGeneration.unsignedIntegerValue != self.playerLoadGeneration" in player, "hosted player URL and native bridge must retain the page generation guard")
require("eventGeneration.unsignedIntegerValue != self.playerLoadGeneration" in player, "stale Twitch player events must not mutate the active player UI");
require("removePlayerScriptBridge" in player and "viewDidDisappear" in player, "player event handlers must be removed during teardown")

require("mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone" in player and "autoplay:false" in player_page, "TWIN Play control must be able to start media without automatic playback")
require("#twin-player iframe{position:absolute;top:0;left:0;right:0;bottom:0" in player_page, "hosted Twitch embed wrapper must use iOS 12-compatible full-surface iframe positioning")
require("https://reng1n.github.io/TWIN/" in player, "native player must use the HTTPS-hosted embed document")
require("controls:false" not in player, "do not pass undocumented Twitch embed options")
require("new Twitch.Player" in player_page and "parent:[window.location.hostname]" in player_page and "window.webkit.messageHandlers.twinPlayer.postMessage" in player_page, "hosted Twitch player must use its real HTTPS hostname as parent and bridge events back to native TWIN")
require("var scale=1;" in player_page and "Math.min(1,window.innerWidth/400" not in player_page, "Twitch embed must retain its documented 400x300 CSS size instead of scaling below minimum on portrait iPhone")
require("function loadDirectIframeFallback(reason)" in player_page and "'https://player.twitch.tv/?'+query.join('&')" in player_page, "Twitch player must provide the documented direct iframe fallback when the JavaScript SDK fails")
require("PLAYER_FALLBACK_READY" in player and "PLAYER_FALLBACK_TIMEOUT" in player and "Iframe Twitch ответил на загрузку, но запуск видео не подтверждён" in player, "native UI must distinguish iframe document load from confirmed video playback")
require("self.playButton.hidden = fallback;" in player and "self.settingsButton.hidden = fallback;" in player and "self.timelineSlider.hidden = fallback || !self.isVOD;" in player and "twinFallbackSetPlayback" not in player_page, "fallback mode must hide unsupported native controls and keep the Twitch iframe's own controls available")
require("return self.isFullscreen ? UIInterfaceOrientationMaskLandscape" in player and "[UIViewController attemptRotationToDeviceOrientation]" in player and "UIInterfaceOrientationLandscapeLeft" in info.get("UISupportedInterfaceOrientations", []) and "UIInterfaceOrientationLandscapeRight" in info.get("UISupportedInterfaceOrientations", []), "fullscreen must request landscape while the app declares both landscape orientations")
require('[livePill.topAnchor constraintEqualToAnchor:preview.topAnchor' in screen, "live badge must appear in the top-right overlay position")

require("controlPanelInternalConstraints" in player and "fullscreenControlConstraints" in player, "fullscreen layout must preserve all custom player controls")
require("constraintEqualToAnchor:self.view.widthAnchor constant:-20.0" in player and "videoWidthConstraint.priority = UILayoutPriorityRequired" in player and "videoMinimumWidthConstraint" not in player, "visible Twitch viewport must fit the device width while the iframe retains its internal minimum")
require("fullscreenPlayerSizeForContainerSize" in player and "fullscreenWebViewWidthConstraint.constant" in player and "fullscreenWebViewHeightConstraint.constant" in player, "fullscreen Twitch player must recompute dimensions on rotation")
require('self.fullscreenButton.accessibilityLabel = self.isFullscreen' in player and '@"Свернуть интерфейс TWIN"' in player and '@"Развернуть интерфейс TWIN"' in player, "fullscreen control VoiceOver label must reflect whether the TWIN layout is expanded")
require("constraintEqualToAnchor:self.fullscreenSurface.centerYAnchor constant:-29.0" in player and "self.controlPanel.bottomAnchor constraintEqualToAnchor:self.fullscreenSurface.bottomAnchor" in player, "fullscreen controls must fit below the video instead of falling off-screen")
require("https://reng1n.github.io/TWIN/" in player, "Twitch embed must use the hosted HTTPS origin rather than a local WKWebView document")
require("[self.view addSubview:self.controlPanel]" in player and "[self.videoSurface addSubview:self.controlPanel]" not in player, "TWIN controls must not cover or obscure the Twitch embed")
require("self.controlPanel.topAnchor constraintEqualToAnchor:self.videoSurface.bottomAnchor" in player, "custom controls must be placed below the Twitch video")
require("self.controlPanel.topAnchor constraintEqualToAnchor:self.webView.bottomAnchor" in player, "fullscreen controls must remain outside the Twitch embed")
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

release_workflow = (ROOT / ".github" / "workflows" / "release.yml").read_text(encoding="utf-8")
version = info.get("CFBundleShortVersionString", "")
require(version == "0.2.1", "marketing version must be TWIN 0.2.1")
require(info.get("CFBundleVersion", "") == "8", "build number must be 8 for TWIN v0.2.1 Beta 7")
require("workflow_run:" in release_workflow and "TWIN iOS Build" in release_workflow, "release must be triggered by completion of the iOS build workflow")
require("if: false" in release_workflow and "Publishing is intentionally disabled while the native TWIN Engine migration is in progress." in release_workflow, "automatic IPA publication must stay disabled until the native TWIN Engine migration is complete")
require("branches:\n      - main" in release_workflow, "release workflow must only accept main-branch builds")
require("RELEASE_TAG: v0.2.1-beta7" in release_workflow and '--title "TWIN v0.2.1 Beta 7"' in release_workflow and "gh release create" in release_workflow, "Beta 7 must publish to its own new release tag")
require("TARGET_SHA: ${{ github.event.workflow_run.head_sha }}" in release_workflow, "release must target the exact source commit that was built")
require("BUILD_RUN_ID: ${{ github.event.workflow_run.id }}" in release_workflow, "release must download the artifact from the triggering iOS build")
require("runs-on: ubuntu-latest" in release_workflow, "release publication should not wait for another macOS runner")
require("verify-ipa.py" in release_workflow and "CFBundleShortVersionString" in release_workflow and "CFBundleVersion" in release_workflow, "release must verify IPA structure and exact app version")
require('"0.2.1"' in release_workflow and '"8"' in release_workflow, "release must pin expected app version 0.2.1 build 8")
require("gh run download" in release_workflow and "TWIN_IPA_PATH" in release_workflow, "release must download and verify the macOS IPA artifact")
require("v0.2.1-beta5" not in release_workflow and 'gh release view "$RELEASE_TAG"' in release_workflow and 'TAG_SHA="$(git rev-list -n 1 "$RELEASE_TAG")"' in release_workflow and 'if [ "$TAG_SHA" != "$TARGET_SHA" ]; then' in release_workflow and "Preserving the verified Beta 7 IPA." in release_workflow, "Beta 7 workflow must preserve its verified asset when a different commit triggers a later build")
require("TWIN v0.2.1 Beta 7" in release_workflow and "TWIN v0.2.1 Beta 6" not in release_workflow, "release metadata must preserve the existing Beta 7 identity while publication is disabled")


print(f"PASS: validated Info.plist, iOS 12 target, {len(objc_files)} Objective-C files, {len(selectors)} selector references, OAuth/chat invariants, and native fullscreen Twitch player configuration.")

require("self.playButton.centerXAnchor constraintEqualToAnchor:self.videoSurface.centerXAnchor" in player and "self.playButton.centerYAnchor constraintEqualToAnchor:self.videoSurface.centerYAnchor" in player and "self.fullscreenButton.trailingAnchor constraintEqualToAnchor:self.videoSurface.trailingAnchor" in player and "self.fullscreenButton.bottomAnchor constraintEqualToAnchor:self.videoSurface.bottomAnchor" in player, "Play/Stop must be centered and fullscreen must sit at the video bottom-right")
require("#import <SafariServices/SafariServices.h>" in player and "openOfficialTwitchInSafari" in player and "SFSafariViewController" in player and "components.host = @\"www.twitch.tv\"" in player, "player must provide a Safari fallback using only the official HTTPS Twitch channel or VOD URL")
require("self.safariButton.hidden = YES;" in player and "self.safariButton.hidden = NO;" in player, "Safari fallback button must be hidden in fullscreen and restored on exit")
require("followedChannelPreviewViews" in screen and "followedStreamsByLogin" in screen and "loadFeedImageFromURL:url intoImageView:preview" in screen, "Following cards must show live Twitch preview thumbnails")
require("followedChannelLiveLabels" in screen and "● В ЭФИРЕ" in screen, "Following cards must expose a dedicated live badge")
require("script.onerror=function()" in player_page and "script.onload=function()" in player_page and "SCRIPT_ATTEMPT_TIMEOUT=20000" in player_page and "MAX_SCRIPT_ATTEMPTS=3" in player_page, "hosted Twitch embed script loading must report network failures and use a bounded timeout")
require("window.twinReadyTimer=setTimeout" in player_page and "Twitch iframe создан, но не прислал READY" in player_page and "clearTimeout(window.twinReadyTimer)" in player_page, "hosted Twitch player initialization must report a bounded READY timeout")
require('self.hidesBottomBarWhenPushed = YES;' in player and 'constraintEqualToAnchor:self.view.centerXAnchor' in player, "full player must reclaim the tab-bar viewport and keep retry controls centered")