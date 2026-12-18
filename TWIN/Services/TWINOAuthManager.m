#import "TWINOAuthManager.h"
#import <AuthenticationServices/AuthenticationServices.h>
#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>
#import "TWINKeychainStore.h"
#import "TWINTwitchAPIClient.h"

static NSString * const TWINOAuthAuthorizeURL = @"https://id.twitch.tv/oauth2/authorize";
static NSString * const TWINOAuthTokenURL = @"https://id.twitch.tv/oauth2/token";
static NSString * const TWINAccessTokenKey = @"access_token";
static NSString * const TWINRefreshTokenKey = @"refresh_token";

static NSString *TWINOAuthStringValue(id value) {
    return [value isKindOfClass:[NSString class]] ? (NSString *)value : nil;
}

static BOOL TWINIsTrustedDeviceVerificationURL(NSString *value) {
    NSURLComponents *components = [NSURLComponents componentsWithString:value ?: @""];
    BOOL trustedScheme = components.scheme.length > 0 && [components.scheme caseInsensitiveCompare:@"https"] == NSOrderedSame;
    BOOL trustedHost = components.host.length > 0 && [components.host caseInsensitiveCompare:@"www.twitch.tv"] == NSOrderedSame;
    BOOL trustedPath = [components.path isEqualToString:@"/activate"];
    BOOL standardPort = components.port == nil || components.port.integerValue == 443;
    return components && trustedScheme && trustedHost && trustedPath && standardPort &&
        components.user.length == 0 && components.password.length == 0 && components.fragment.length == 0;
}

static BOOL TWINStoreOAuthTokenPair(NSString *accessToken, NSString *refreshToken, NSError **error) {
    if (accessToken.length == 0 || refreshToken.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"TWIN.OAuth" code:30
                                     userInfo:@{NSLocalizedDescriptionKey: @"Twitch returned an incomplete token pair."}];
        }
        return NO;
    }

    NSString *previousAccessToken = [TWINKeychainStore stringForKey:TWINAccessTokenKey];
    NSString *previousRefreshToken = [TWINKeychainStore stringForKey:TWINRefreshTokenKey];
    NSError *writeError = nil;
    BOOL savedAccess = [TWINKeychainStore saveString:accessToken forKey:TWINAccessTokenKey error:&writeError];
    BOOL savedRefresh = savedAccess &&
        [TWINKeychainStore saveString:refreshToken forKey:TWINRefreshTokenKey error:&writeError];
    if (savedAccess && savedRefresh) {
        return YES;
    }

    NSError *rollbackError = nil;
    BOOL restoredAccess = previousAccessToken.length > 0
        ? [TWINKeychainStore saveString:previousAccessToken forKey:TWINAccessTokenKey error:&rollbackError]
        : [TWINKeychainStore deleteValueForKey:TWINAccessTokenKey];
    BOOL restoredRefresh = previousRefreshToken.length > 0
        ? [TWINKeychainStore saveString:previousRefreshToken forKey:TWINRefreshTokenKey error:&rollbackError]
        : [TWINKeychainStore deleteValueForKey:TWINRefreshTokenKey];

    if (!restoredAccess || !restoredRefresh) {
        // Never leave an unknown mixed pair when rollback itself fails.
        [TWINKeychainStore deleteValueForKey:TWINAccessTokenKey];
        [TWINKeychainStore deleteValueForKey:TWINRefreshTokenKey];
    }

    if (error) {
        *error = writeError ?: rollbackError ?: [NSError errorWithDomain:@"TWIN.OAuth" code:31
            userInfo:@{NSLocalizedDescriptionKey: @"Could not save Twitch tokens securely."}];
    }
    return NO;
}

@interface TWINOAuthManager () <ASWebAuthenticationPresentationContextProviding>
@property (nonatomic, strong) ASWebAuthenticationSession *session;
@property (nonatomic, weak) UIViewController *presentingViewController;
@property (nonatomic, copy) NSString *clientID;
@property (nonatomic, copy) NSString *redirectURI;
@property (nonatomic, copy) NSString *codeVerifier;
@property (nonatomic, copy) NSString *state;
@property (nonatomic, copy) TWINOAuthCompletion pendingCompletion;
@property (nonatomic, assign) BOOL refreshInProgress;
@property (nonatomic, assign) BOOL validationInProgress;
@property (nonatomic, assign) NSUInteger sessionGeneration;
@property (nonatomic, assign) NSUInteger deviceFlowGeneration;
@property (nonatomic, assign) NSUInteger interactiveAttemptGeneration;

- (NSUInteger)beginInteractiveAuthorizationWithCompletion:(TWINOAuthCompletion)completion;
- (BOOL)isCurrentInteractiveAttempt:(NSUInteger)attempt;
- (BOOL)isCurrentDeviceFlowGeneration:(NSUInteger)generation attempt:(NSUInteger)attempt;
- (void)finishInteractiveAttempt:(NSUInteger)attempt success:(BOOL)success error:(NSError *)error;
- (void)handleAuthorizationCallback:(NSURL *)callbackURL attempt:(NSUInteger)attempt;
- (void)exchangeAuthorizationCode:(NSString *)code attempt:(NSUInteger)attempt;
- (void)pollDeviceCode:(NSString *)deviceCode
                scopes:(NSString *)scopes
              interval:(NSTimeInterval)interval
             expiresAt:(NSDate *)expiresAt
            generation:(NSUInteger)generation
               attempt:(NSUInteger)attempt;
- (void)fetchCurrentUserWithAccessToken:(NSString *)accessToken
                                attempt:(NSUInteger)attempt
                             completion:(dispatch_block_t)completion;
@end

@implementation TWINOAuthManager

- (NSURLSession *)networkSession {
    static NSURLSession *session;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        configuration.timeoutIntervalForRequest = 20.0;
        configuration.timeoutIntervalForResource = 45.0;
        configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        configuration.URLCache = nil;
        configuration.HTTPMaximumConnectionsPerHost = 2;
        configuration.HTTPShouldSetCookies = NO;
        session = [NSURLSession sessionWithConfiguration:configuration];
    });
    return session;
}

+ (instancetype)sharedManager {
    static TWINOAuthManager *manager;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [[TWINOAuthManager alloc] init];
    });
    return manager;
}

- (NSUInteger)beginInteractiveAuthorizationWithCompletion:(TWINOAuthCompletion)completion {
    TWINOAuthCompletion previousCompletion = nil;
    ASWebAuthenticationSession *previousSession = nil;
    NSUInteger attempt = 0;
    @synchronized (self) {
        self.interactiveAttemptGeneration += 1;
        attempt = self.interactiveAttemptGeneration;
        self.deviceFlowGeneration += 1;
        previousCompletion = self.pendingCompletion;
        self.pendingCompletion = [completion copy];
        previousSession = self.session;
        self.session = nil;
    }
    [previousSession cancel];
    if (previousCompletion) {
        NSError *cancelledError = [NSError errorWithDomain:@"TWIN.OAuth" code:25
            userInfo:@{NSLocalizedDescriptionKey: @"Предыдущая попытка входа отменена новой авторизацией."}];
        dispatch_async(dispatch_get_main_queue(), ^{ previousCompletion(NO, cancelledError); });
    }
    return attempt;
}

- (BOOL)isCurrentInteractiveAttempt:(NSUInteger)attempt {
    @synchronized (self) {
        return attempt != 0 && attempt == self.interactiveAttemptGeneration && self.pendingCompletion != nil;
    }
}

- (BOOL)isCurrentDeviceFlowGeneration:(NSUInteger)generation attempt:(NSUInteger)attempt {
    @synchronized (self) {
        return generation != 0 && generation == self.deviceFlowGeneration &&
            attempt != 0 && attempt == self.interactiveAttemptGeneration && self.pendingCompletion != nil;
    }
}

- (NSString *)configuredClientID {
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:@"TWINTwitchClientID"];
    if (saved.length > 0) return [saved stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return [[NSBundle mainBundle] objectForInfoDictionaryKey:@"TwitchClientID"] ?: @"";
}

- (void)authorizeFromViewController:(UIViewController *)viewController completion:(TWINOAuthCompletion)completion {
    NSUInteger attempt = [self beginInteractiveAuthorizationWithCompletion:completion];
    self.presentingViewController = viewController;
    self.clientID = [self configuredClientID];
    self.redirectURI = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"TWINOAuthRedirectURI"] ?: @"com.rengin.twin://oauth";

    if (self.clientID.length == 0) {
        [self finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:1 userInfo:@{NSLocalizedDescriptionKey: @"Twitch Client ID is not configured in the app yet."}]];
        return;
    }

    NSURLComponents *redirectComponents = [NSURLComponents componentsWithString:self.redirectURI];
    NSString *callbackScheme = redirectComponents.scheme;
    if (callbackScheme.length == 0 || redirectComponents.host.length == 0) {
        [self finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:2 userInfo:@{NSLocalizedDescriptionKey: @"The OAuth redirect URI is invalid. Configure a registered callback URI first."}]];
        return;
    }

    self.codeVerifier = [self randomBase64URLStringWithByteCount:32];
    self.state = [self randomBase64URLStringWithByteCount:24];
    if (self.codeVerifier.length == 0 || self.state.length == 0) {
        [self finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:3 userInfo:@{NSLocalizedDescriptionKey: @"Could not generate secure OAuth parameters."}]];
        return;
    }

    NSString *challenge = [self codeChallengeForVerifier:self.codeVerifier];
    NSURLComponents *authorization = [NSURLComponents componentsWithString:TWINOAuthAuthorizeURL];
    authorization.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"client_id" value:self.clientID],
        [NSURLQueryItem queryItemWithName:@"redirect_uri" value:self.redirectURI],
        [NSURLQueryItem queryItemWithName:@"response_type" value:@"code"],
        [NSURLQueryItem queryItemWithName:@"scope" value:([[NSUserDefaults standardUserDefaults] boolForKey:@"TWINChatEnabled"] ? @"user:read:follows chat:read chat:edit" : @"user:read:follows")],
        [NSURLQueryItem queryItemWithName:@"state" value:self.state],
        [NSURLQueryItem queryItemWithName:@"code_challenge" value:challenge],
        [NSURLQueryItem queryItemWithName:@"code_challenge_method" value:@"S256"]
    ];

    if (!authorization.URL) {
        [self finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:4 userInfo:@{NSLocalizedDescriptionKey: @"Could not create Twitch authorization URL."}]];
        return;
    }

    __weak typeof(self) weakSelf = self;
    self.session = [[ASWebAuthenticationSession alloc] initWithURL:authorization.URL
                                                 callbackURLScheme:callbackScheme
                                                 completionHandler:^(NSURL * _Nullable callbackURL, NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        @synchronized (strongSelf) {
            if (attempt != strongSelf.interactiveAttemptGeneration) return;
            strongSelf.session = nil;
        }
        if (error) {
            [strongSelf finishInteractiveAttempt:attempt success:NO error:error];
            return;
        }
        [strongSelf handleAuthorizationCallback:callbackURL attempt:attempt];
    }];

    if (@available(iOS 13.0, *)) {
        self.session.presentationContextProvider = self;
    }

    if (![self.session start]) {
        self.session = nil;
        [self finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:5 userInfo:@{NSLocalizedDescriptionKey: @"iOS could not start the secure Twitch sign-in session."}]];
    }
}

- (void)handleAuthorizationCallback:(NSURL *)callbackURL attempt:(NSUInteger)attempt {
    if (![self isCurrentInteractiveAttempt:attempt]) return;
    if (!callbackURL) {
        [self finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:6 userInfo:@{NSLocalizedDescriptionKey: @"Twitch returned an empty authorization callback."}]];
        return;
    }

    NSURLComponents *components = [NSURLComponents componentsWithURL:callbackURL resolvingAgainstBaseURL:NO];
    NSURLComponents *expectedRedirect = [NSURLComponents componentsWithString:self.redirectURI];
    BOOL validCallback = components && expectedRedirect &&
        components.scheme.length > 0 && expectedRedirect.scheme.length > 0 &&
        components.host.length > 0 && expectedRedirect.host.length > 0 &&
        [components.scheme caseInsensitiveCompare:expectedRedirect.scheme] == NSOrderedSame &&
        [components.host caseInsensitiveCompare:expectedRedirect.host] == NSOrderedSame &&
        [(components.path ?: @"") isEqualToString:(expectedRedirect.path ?: @"")] &&
        components.port == nil && components.user.length == 0 &&
        components.password.length == 0 && components.fragment.length == 0;
    if (!validCallback) {
        [self finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:10 userInfo:@{NSLocalizedDescriptionKey: @"Twitch вернул неожиданный адрес авторизации. Вход отменён."}]];
        return;
    }

    NSMutableDictionary<NSString *, NSString *> *parameters = [NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *seenParameterNames = [NSMutableSet set];
    BOOL hasDuplicateParameter = NO;
    for (NSURLQueryItem *item in components.queryItems) {
        if (item.name.length == 0) continue;
        if ([seenParameterNames containsObject:item.name]) {
            hasDuplicateParameter = YES;
            break;
        }
        [seenParameterNames addObject:item.name];
        if (item.value.length > 0) parameters[item.name] = item.value;
    }
    if (hasDuplicateParameter) {
        [self finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:11 userInfo:@{NSLocalizedDescriptionKey: @"Twitch вернул повторяющиеся параметры авторизации. Вход отменён."}]];
        return;
    }

    if (![parameters[@"state"] isEqualToString:self.state]) {
        [self finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:7 userInfo:@{NSLocalizedDescriptionKey: @"OAuth state validation failed. Sign-in was cancelled for safety."}]];
        return;
    }

    NSString *code = parameters[@"code"];
    if (parameters[@"error"].length > 0 || code.length == 0) {
        NSString *description = parameters[@"error_description"] ?: parameters[@"error"] ?: @"Twitch did not return an authorization code.";
        [self finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:8 userInfo:@{NSLocalizedDescriptionKey: description}]];
        return;
    }

    [self exchangeAuthorizationCode:code attempt:attempt];
}

- (void)exchangeAuthorizationCode:(NSString *)code attempt:(NSUInteger)attempt {
    NSURL *url = [NSURL URLWithString:TWINOAuthTokenURL];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:25.0];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    NSURLComponents *form = [[NSURLComponents alloc] init];
    form.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"client_id" value:self.clientID],
        [NSURLQueryItem queryItemWithName:@"code" value:code],
        [NSURLQueryItem queryItemWithName:@"code_verifier" value:self.codeVerifier],
        [NSURLQueryItem queryItemWithName:@"grant_type" value:@"authorization_code"],
        [NSURLQueryItem queryItemWithName:@"redirect_uri" value:self.redirectURI]
    ];
    request.HTTPBody = [form.percentEncodedQuery dataUsingEncoding:NSUTF8StringEncoding];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[self networkSession] dataTaskWithRequest:request completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable networkError) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || ![strongSelf isCurrentInteractiveAttempt:attempt]) {
            return;
        }
        if (networkError) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [strongSelf finishInteractiveAttempt:attempt success:NO error:networkError];
            });
            return;
        }

        if (![response isKindOfClass:[NSHTTPURLResponse class]]) {
            NSError *responseError = [NSError errorWithDomain:@"TWIN.OAuth" code:27
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch returned an invalid token response."}];
            dispatch_async(dispatch_get_main_queue(), ^{
                [strongSelf finishInteractiveAttempt:attempt success:NO error:responseError];
            });
            return;
        }

        NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
        NSError *jsonError = nil;
        NSDictionary *payload = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError] : nil;
        NSString *accessToken = [payload isKindOfClass:[NSDictionary class]] ? TWINOAuthStringValue(payload[@"access_token"]) : nil;
        NSString *refreshToken = [payload isKindOfClass:[NSDictionary class]] ? TWINOAuthStringValue(payload[@"refresh_token"]) : nil;

        if (httpResponse.statusCode < 200 || httpResponse.statusCode >= 300 || accessToken.length == 0 || refreshToken.length == 0) {
            NSString *message = [payload isKindOfClass:[NSDictionary class]] ? (TWINOAuthStringValue(payload[@"message"]) ?: TWINOAuthStringValue(payload[@"error_description"])) : nil;
            if (message.length == 0) {
                message = jsonError.localizedDescription ?: [NSString stringWithFormat:@"Twitch token request failed (HTTP %ld).", (long)httpResponse.statusCode];
            }
            NSError *tokenError = [NSError errorWithDomain:@"TWIN.OAuth" code:httpResponse.statusCode userInfo:@{NSLocalizedDescriptionKey: message}];
            dispatch_async(dispatch_get_main_queue(), ^{
                [strongSelf finishInteractiveAttempt:attempt success:NO error:tokenError];
            });
            return;
        }

        NSError *keychainError = nil;
        BOOL tokenPairSaved = NO;
        @synchronized (strongSelf) {
            if (attempt != strongSelf.interactiveAttemptGeneration || !strongSelf.pendingCompletion) return;
            tokenPairSaved = TWINStoreOAuthTokenPair(accessToken, refreshToken, &keychainError);
            if (tokenPairSaved) {
                strongSelf.sessionGeneration++;
                strongSelf.validationInProgress = NO;
                strongSelf.refreshInProgress = NO;
                [[TWINTwitchAPIClient sharedClient] configureWithClientID:strongSelf.clientID accessToken:accessToken];
            }
        }
        if (!tokenPairSaved) {
            [strongSelf finishInteractiveAttempt:attempt success:NO error:(keychainError ?: [NSError errorWithDomain:@"TWIN.OAuth" code:9 userInfo:@{NSLocalizedDescriptionKey: @"Could not save Twitch tokens securely."}])];
            return;
        }
        [strongSelf fetchCurrentUserWithAccessToken:accessToken attempt:attempt completion:^{
            if (![strongSelf isCurrentInteractiveAttempt:attempt]) return;
            [strongSelf validateStoredSessionIfNeeded];
            [strongSelf finishInteractiveAttempt:attempt success:YES error:nil];
        }];
    }];
    [task resume];
}


- (void)fetchCurrentUserWithAccessToken:(NSString *)accessToken attempt:(NSUInteger)attempt completion:(dispatch_block_t)completion {
    NSURL *url = [NSURL URLWithString:@"https://api.twitch.tv/helix/users"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:15.0];
    request.HTTPMethod = @"GET";
    [request setValue:self.clientID forHTTPHeaderField:@"Client-Id"];
    [request setValue:[NSString stringWithFormat:@"Bearer %@", accessToken] forHTTPHeaderField:@"Authorization"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[self networkSession] dataTaskWithRequest:request completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || ![strongSelf isCurrentInteractiveAttempt:attempt]) return;

        if (error || ![response isKindOfClass:[NSHTTPURLResponse class]]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion();
            });
            return;
        }

        NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
        if (httpResponse.statusCode >= 200 && httpResponse.statusCode < 300 && data.length > 0) {
            NSError *jsonError = nil;
            NSDictionary *payload = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
            NSArray *users = [payload isKindOfClass:[NSDictionary class]] && [payload[@"data"] isKindOfClass:[NSArray class]] ? payload[@"data"] : nil;
            NSDictionary *user = users.firstObject;
            NSString *userID = [user isKindOfClass:[NSDictionary class]] ? TWINOAuthStringValue(user[@"id"]) : nil;
            NSString *login = [user isKindOfClass:[NSDictionary class]] ? TWINOAuthStringValue(user[@"login"]) : nil;
            if (userID.length > 0) {
                [[NSUserDefaults standardUserDefaults] setObject:userID forKey:@"TWINUserID"];
            }
            if (login.length > 0) {
                [[NSUserDefaults standardUserDefaults] setObject:login forKey:@"TWINUserLogin"];
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion();
        });
    }];
    [task resume];
}

- (void)validateStoredSessionIfNeeded {
    NSString *accessToken = [self storedAccessToken];
    if (accessToken.length == 0) {
        return;
    }

    self.clientID = [self configuredClientID];
    NSString *requestClientID = [self.clientID copy];
    if (requestClientID.length == 0) {
        return;
    }

    __block NSUInteger requestGeneration = 0;
    @synchronized (self) {
        if (self.validationInProgress || self.refreshInProgress) {
            return;
        }
        self.validationInProgress = YES;
        requestGeneration = self.sessionGeneration;
    }

    // Restore in-memory API credentials on every cold launch.
    [[TWINTwitchAPIClient sharedClient] configureWithClientID:requestClientID accessToken:accessToken];

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSURL *url = [NSURL URLWithString:@"https://id.twitch.tv/oauth2/validate"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:15.0];
    request.HTTPMethod = @"GET";
    [request setValue:[NSString stringWithFormat:@"Bearer %@", accessToken] forHTTPHeaderField:@"Authorization"];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[self networkSession] dataTaskWithRequest:request completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }

        BOOL isCurrentRequest = NO;
        @synchronized (strongSelf) {
            isCurrentRequest = (requestGeneration == strongSelf.sessionGeneration);
        }
        if (!isCurrentRequest || ![[strongSelf storedAccessToken] isEqualToString:accessToken]) {
            return;
        }

        if (error) {
            @synchronized (strongSelf) {
                if (requestGeneration == strongSelf.sessionGeneration) strongSelf.validationInProgress = NO;
            }
            return;
        }
        if (![response isKindOfClass:[NSHTTPURLResponse class]]) {
            @synchronized (strongSelf) {
                if (requestGeneration == strongSelf.sessionGeneration) strongSelf.validationInProgress = NO;
            }
            return;
        }

        NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
        NSInteger statusCode = httpResponse.statusCode;
        if (statusCode == 200 && data.length > 0) {
            NSError *jsonError = nil;
            id parsedPayload = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
            NSDictionary *validationPayload = [parsedPayload isKindOfClass:[NSDictionary class]] ? (NSDictionary *)parsedPayload : nil;
            NSString *returnedClientID = TWINOAuthStringValue(validationPayload[@"client_id"]);
            if (jsonError || !validationPayload || ![returnedClientID isEqualToString:requestClientID]) {
                [strongSelf signOut];
                return;
            }

            NSString *userID = TWINOAuthStringValue(validationPayload[@"user_id"]);
            if (userID.length == 0) {
                [strongSelf signOut];
                return;
            }

            [[NSUserDefaults standardUserDefaults] setObject:userID forKey:@"TWINUserID"];
            NSArray *rawScopes = [validationPayload[@"scopes"] isKindOfClass:[NSArray class]] ? validationPayload[@"scopes"] : @[];
            NSMutableArray<NSString *> *grantedScopes = [NSMutableArray arrayWithCapacity:rawScopes.count];
            for (id scope in rawScopes) {
                if ([scope isKindOfClass:[NSString class]] && [(NSString *)scope length] > 0) {
                    [grantedScopes addObject:(NSString *)scope];
                }
            }
            [[NSUserDefaults standardUserDefaults] setObject:grantedScopes forKey:@"TWINGrantedOAuthScopes"];
            [[TWINTwitchAPIClient sharedClient] configureWithClientID:requestClientID accessToken:accessToken];
            NSString *login = TWINOAuthStringValue(validationPayload[@"login"]);
            if (login.length > 0) {
                [[NSUserDefaults standardUserDefaults] setObject:login forKey:@"TWINUserLogin"];
            }
            [[NSUserDefaults standardUserDefaults] setDouble:now forKey:@"TWINLastOAuthValidation"];
            @synchronized (strongSelf) {
                if (requestGeneration == strongSelf.sessionGeneration) strongSelf.validationInProgress = NO;
            }
            return;
        }

        if (statusCode == 401) {
            // Start refresh before clearing the validation flag so another
            // activation cannot race in with a duplicate validation request.
            [strongSelf refreshStoredSession];
        }
        @synchronized (strongSelf) {
            if (requestGeneration == strongSelf.sessionGeneration) strongSelf.validationInProgress = NO;
        }
    }];
    [task resume];
}

- (void)refreshStoredSession {
    NSString *requestClientID = [self.clientID copy];
    NSUInteger requestGeneration = 0;
    @synchronized (self) {
        if (self.refreshInProgress) return;
        self.refreshInProgress = YES;
        requestGeneration = self.sessionGeneration;
    }

    NSString *refreshToken = [TWINKeychainStore stringForKey:TWINRefreshTokenKey];
    if (refreshToken.length == 0 || requestClientID.length == 0) {
        @synchronized (self) {
            if (requestGeneration == self.sessionGeneration) self.refreshInProgress = NO;
        }
        [self signOut];
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:TWINOAuthTokenURL]
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:20.0];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    NSURLComponents *form = [[NSURLComponents alloc] init];
    form.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"client_id" value:requestClientID],
        [NSURLQueryItem queryItemWithName:@"grant_type" value:@"refresh_token"],
        [NSURLQueryItem queryItemWithName:@"refresh_token" value:refreshToken]
    ];
    request.HTTPBody = [form.percentEncodedQuery dataUsingEncoding:NSUTF8StringEncoding];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[self networkSession] dataTaskWithRequest:request completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }

        BOOL isCurrentRequest = NO;
        @synchronized (strongSelf) {
            isCurrentRequest = (requestGeneration == strongSelf.sessionGeneration);
        }
        if (!isCurrentRequest || ![refreshToken isEqualToString:[TWINKeychainStore stringForKey:TWINRefreshTokenKey]]) {
            return;
        }

        if (error) {
            @synchronized (strongSelf) {
                if (requestGeneration == strongSelf.sessionGeneration) strongSelf.refreshInProgress = NO;
            }
            return;
        }
        if (![response isKindOfClass:[NSHTTPURLResponse class]]) {
            @synchronized (strongSelf) {
                if (requestGeneration == strongSelf.sessionGeneration) strongSelf.refreshInProgress = NO;
            }
            return;
        }

        NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
        NSInteger statusCode = httpResponse.statusCode;
        NSError *jsonError = nil;
        NSDictionary *payload = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError] : nil;
        NSString *newAccessToken = [payload isKindOfClass:[NSDictionary class]] ? TWINOAuthStringValue(payload[@"access_token"]) : nil;
        NSString *newRefreshToken = [payload isKindOfClass:[NSDictionary class]] ? TWINOAuthStringValue(payload[@"refresh_token"]) : nil;

        if (statusCode == 400 || statusCode == 401 || statusCode == 403) {
            [strongSelf signOut];
            return;
        }
        if (statusCode < 200 || statusCode >= 300 || newAccessToken.length == 0 || newRefreshToken.length == 0) {
            @synchronized (strongSelf) {
                if (requestGeneration == strongSelf.sessionGeneration) strongSelf.refreshInProgress = NO;
            }
            return;
        }

        NSError *keychainError = nil;
        BOOL saved = NO;
        @synchronized (strongSelf) {
            BOOL stillCurrent = (requestGeneration == strongSelf.sessionGeneration) &&
                [refreshToken isEqualToString:[TWINKeychainStore stringForKey:TWINRefreshTokenKey]];
            if (stillCurrent) {
                saved = TWINStoreOAuthTokenPair(newAccessToken, newRefreshToken, &keychainError);
                strongSelf.refreshInProgress = NO;
                if (saved) {
                    strongSelf.sessionGeneration++;
                    strongSelf.validationInProgress = NO;
                }
            }
        }

        if (!saved) {
            BOOL requestStillCurrent = NO;
            @synchronized (strongSelf) {
                requestStillCurrent = (requestGeneration == strongSelf.sessionGeneration);
            }
            if (requestStillCurrent) [strongSelf signOut];
            return;
        }

        [[TWINTwitchAPIClient sharedClient] configureWithClientID:requestClientID accessToken:newAccessToken];
        [[NSUserDefaults standardUserDefaults] setDouble:0 forKey:@"TWINLastOAuthValidation"];
        dispatch_async(dispatch_get_main_queue(), ^{
            [strongSelf validateStoredSessionIfNeeded];
        });
    }];
    [task resume];
}


- (NSData *)formURLEncodedBodyWithFields:(NSDictionary<NSString *, NSString *> *)fields {
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray arrayWithCapacity:fields.count];
    for (NSString *key in fields) {
        [items addObject:[NSURLQueryItem queryItemWithName:key value:(fields[key] ?: @"")]];
    }
    NSURLComponents *components = [[NSURLComponents alloc] init];
    components.queryItems = items;
    return [components.percentEncodedQuery dataUsingEncoding:NSUTF8StringEncoding];
}

- (void)authorizeWithDeviceCode:(TWINOAuthDeviceCodeHandler)deviceCodeHandler completion:(TWINOAuthCompletion)completion {
    NSUInteger attempt = [self beginInteractiveAuthorizationWithCompletion:completion];
    self.clientID = [self configuredClientID];
    if (self.clientID.length == 0) {
        [self finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:20 userInfo:@{NSLocalizedDescriptionKey: @"Сначала укажи Twitch Client ID в настройках TWIN."}]];
        return;
    }

    NSUInteger generation = 0;
    @synchronized (self) { generation = ++self.deviceFlowGeneration; }
    NSString *scopes = [[NSUserDefaults standardUserDefaults] boolForKey:@"TWINChatEnabled"]
        ? @"user:read:follows chat:read chat:edit" : @"user:read:follows";
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://id.twitch.tv/oauth2/device"]
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:25.0];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    request.HTTPBody = [self formURLEncodedBodyWithFields:@{@"client_id": self.clientID, @"scopes": scopes}];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[self networkSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || ![strongSelf isCurrentDeviceFlowGeneration:generation attempt:attempt]) return;
        if (error || ![response isKindOfClass:[NSHTTPURLResponse class]]) {
            NSError *responseError = error ?: [NSError errorWithDomain:@"TWIN.OAuth" code:28
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch returned an invalid device-code response."}];
            dispatch_async(dispatch_get_main_queue(), ^{
                [strongSelf finishInteractiveAttempt:attempt success:NO error:responseError];
            });
            return;
        }
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        NSDictionary *payload = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSDictionary *devicePayload = [payload isKindOfClass:[NSDictionary class]] ? payload : nil;
        NSString *deviceCode = TWINOAuthStringValue(devicePayload[@"device_code"]);
        NSString *userCode = TWINOAuthStringValue(devicePayload[@"user_code"]);
        NSString *verificationURL = TWINOAuthStringValue(devicePayload[@"verification_uri"]);
        NSTimeInterval expiresIn = [devicePayload[@"expires_in"] isKindOfClass:[NSNumber class]] ? [devicePayload[@"expires_in"] doubleValue] : 0;
        NSTimeInterval interval = [devicePayload[@"interval"] isKindOfClass:[NSNumber class]] ? [devicePayload[@"interval"] doubleValue] : 5.0;

        if (error || http.statusCode < 200 || http.statusCode >= 300 || deviceCode.length == 0 || userCode.length == 0 || !TWINIsTrustedDeviceVerificationURL(verificationURL) || expiresIn <= 0) {
            NSString *message = devicePayload ? (TWINOAuthStringValue(devicePayload[@"message"]) ?: TWINOAuthStringValue(devicePayload[@"error"])) : nil;
            if (!TWINIsTrustedDeviceVerificationURL(verificationURL)) message = @"Twitch вернул недопустимую ссылку для входа.";
            if (message.length == 0) message = error.localizedDescription ?: [NSString stringWithFormat:@"Twitch не выдал код авторизации (HTTP %ld).", (long)http.statusCode];
            dispatch_async(dispatch_get_main_queue(), ^{
                [strongSelf finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:http.statusCode userInfo:@{NSLocalizedDescriptionKey: message}]];
            });
            return;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            if ([strongSelf isCurrentDeviceFlowGeneration:generation attempt:attempt] && deviceCodeHandler) {
                deviceCodeHandler(verificationURL, userCode, expiresIn);
            }
        });
        [strongSelf pollDeviceCode:deviceCode scopes:scopes interval:MAX(1.0, interval) expiresAt:[NSDate dateWithTimeIntervalSinceNow:expiresIn] generation:generation attempt:attempt];
    }];
    [task resume];
}

- (void)pollDeviceCode:(NSString *)deviceCode
                scopes:(NSString *)scopes
              interval:(NSTimeInterval)interval
             expiresAt:(NSDate *)expiresAt
            generation:(NSUInteger)generation
               attempt:(NSUInteger)attempt {
    if (![self isCurrentDeviceFlowGeneration:generation attempt:attempt]) return;
    if ([[NSDate date] compare:expiresAt] != NSOrderedAscending) {
        [self finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:21 userInfo:@{NSLocalizedDescriptionKey: @"Время действия QR-кода истекло. Запроси новый код и попробуй ещё раз."}]];
        return;
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(interval * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        if (![self isCurrentDeviceFlowGeneration:generation attempt:attempt]) return;
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:TWINOAuthTokenURL]
                                                               cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                           timeoutInterval:20.0];
        request.HTTPMethod = @"POST";
        [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
        request.HTTPBody = [self formURLEncodedBodyWithFields:@{
            @"client_id": self.clientID,
            @"scopes": scopes,
            @"device_code": deviceCode,
            @"grant_type": @"urn:ietf:params:oauth:grant-type:device_code"
        }];

        NSURLSessionDataTask *task = [[self networkSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            if (![self isCurrentDeviceFlowGeneration:generation attempt:attempt]) return;
            if (error) {
                [self pollDeviceCode:deviceCode scopes:scopes interval:interval expiresAt:expiresAt generation:generation attempt:attempt];
                return;
            }
            if (![response isKindOfClass:[NSHTTPURLResponse class]]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:29
                        userInfo:@{NSLocalizedDescriptionKey:@"Twitch returned an invalid device-token response."}]];
                });
                return;
            }
            NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
            NSDictionary *payload = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            NSString *accessToken = [payload isKindOfClass:[NSDictionary class]] ? TWINOAuthStringValue(payload[@"access_token"]) : nil;
            NSString *refreshToken = [payload isKindOfClass:[NSDictionary class]] ? TWINOAuthStringValue(payload[@"refresh_token"]) : nil;

            if (!error && http.statusCode >= 200 && http.statusCode < 300 && accessToken.length > 0 && refreshToken.length > 0) {
                NSError *keychainError = nil;
                BOOL saved = NO;
                @synchronized (self) {
                    if (generation != self.deviceFlowGeneration ||
                        attempt != self.interactiveAttemptGeneration || !self.pendingCompletion) return;
                    saved = TWINStoreOAuthTokenPair(accessToken, refreshToken, &keychainError);
                    if (saved) {
                        self.sessionGeneration++;
                        self.validationInProgress = NO;
                        self.refreshInProgress = NO;
                        [[TWINTwitchAPIClient sharedClient] configureWithClientID:self.clientID accessToken:accessToken];
                    }
                }
                if (!saved) {
                    [self finishInteractiveAttempt:attempt success:NO error:(keychainError ?: [NSError errorWithDomain:@"TWIN.OAuth" code:22 userInfo:@{NSLocalizedDescriptionKey: @"Не удалось безопасно сохранить токены Twitch."}])];
                    return;
                }
                [self fetchCurrentUserWithAccessToken:accessToken attempt:attempt completion:^{
                    if (![self isCurrentDeviceFlowGeneration:generation attempt:attempt]) return;
                    [self validateStoredSessionIfNeeded];
                    [self finishInteractiveAttempt:attempt success:YES error:nil];
                }];
                return;
            }

            NSString *oauthError = [payload isKindOfClass:[NSDictionary class]] ? (TWINOAuthStringValue(payload[@"message"]) ?: TWINOAuthStringValue(payload[@"error"])) : nil;
            if ([oauthError isEqualToString:@"authorization_pending"]) {
                [self pollDeviceCode:deviceCode scopes:scopes interval:interval expiresAt:expiresAt generation:generation attempt:attempt];
                return;
            }
            if ([oauthError isEqualToString:@"slow_down"]) {
                [self pollDeviceCode:deviceCode scopes:scopes interval:(interval + 5.0) expiresAt:expiresAt generation:generation attempt:attempt];
                return;
            }
            if ([oauthError isEqualToString:@"expired_token"] || [oauthError isEqualToString:@"invalid device code"]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:21 userInfo:@{NSLocalizedDescriptionKey: @"Срок действия QR-кода истёк. Запроси новый код и повтори вход."}]];
                });
                return;
            }
            if ([oauthError isEqualToString:@"access_denied"]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:24 userInfo:@{NSLocalizedDescriptionKey: @"Вход отменён на странице Twitch."}]];
                });
                return;
            }
            NSString *message = oauthError.length ? oauthError : [NSString stringWithFormat:@"Ошибка авторизации Twitch (HTTP %ld).", (long)http.statusCode];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:http.statusCode userInfo:@{NSLocalizedDescriptionKey: message}]];
            });
        }];
        [task resume];
    });
}

- (void)cancelDeviceAuthorization {
    NSUInteger attempt = 0;
    @synchronized (self) { attempt = self.interactiveAttemptGeneration; }
    [self finishInteractiveAttempt:attempt success:NO error:[NSError errorWithDomain:@"TWIN.OAuth" code:23 userInfo:@{NSLocalizedDescriptionKey: @"Вход отменён."}]];
}

- (NSString *)randomBase64URLStringWithByteCount:(NSUInteger)count {
    if (count == 0) {
        return nil;
    }
    uint8_t bytes[64] = {0};
    if (count > sizeof(bytes) || SecRandomCopyBytes(kSecRandomDefault, count, bytes) != errSecSuccess) {
        return nil;
    }
    NSData *data = [NSData dataWithBytes:bytes length:count];
    NSString *base64 = [data base64EncodedStringWithOptions:0];
    NSString *urlSafe = [[base64 stringByReplacingOccurrencesOfString:@"+" withString:@"-"] stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    return [urlSafe stringByReplacingOccurrencesOfString:@"=" withString:@""];
}

- (NSString *)codeChallengeForVerifier:(NSString *)verifier {
    NSData *input = [verifier dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(input.bytes, (CC_LONG)input.length, hash);
    NSData *digest = [NSData dataWithBytes:hash length:sizeof(hash)];
    NSString *base64 = [digest base64EncodedStringWithOptions:0];
    NSString *urlSafe = [[base64 stringByReplacingOccurrencesOfString:@"+" withString:@"-"] stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    return [urlSafe stringByReplacingOccurrencesOfString:@"=" withString:@""];
}

- (NSString *)storedAccessToken {
    return [TWINKeychainStore stringForKey:TWINAccessTokenKey];
}

- (void)signOut {
    TWINOAuthCompletion pendingCompletion = nil;
    ASWebAuthenticationSession *sessionToCancel = nil;
    @synchronized (self) {
        self.sessionGeneration++;
        self.deviceFlowGeneration++;
        self.interactiveAttemptGeneration++;
        self.refreshInProgress = NO;
        self.validationInProgress = NO;
        pendingCompletion = self.pendingCompletion;
        self.pendingCompletion = nil;
        sessionToCancel = self.session;
        self.session = nil;
    }
    [sessionToCancel cancel];
    [TWINKeychainStore deleteValueForKey:TWINAccessTokenKey];
    [TWINKeychainStore deleteValueForKey:TWINRefreshTokenKey];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"TWINUserID"];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"TWINUserLogin"];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"TWINGrantedOAuthScopes"];
    [[NSUserDefaults standardUserDefaults] setDouble:0 forKey:@"TWINLastOAuthValidation"];
    [[TWINTwitchAPIClient sharedClient] configureWithClientID:self.clientID accessToken:@""];
    if (pendingCompletion) {
        NSError *cancelledError = [NSError errorWithDomain:@"TWIN.OAuth" code:26
            userInfo:@{NSLocalizedDescriptionKey: @"Авторизация отменена после выхода из аккаунта."}];
        dispatch_async(dispatch_get_main_queue(), ^{
            pendingCompletion(NO, cancelledError);
        });
    }
}

- (void)finishInteractiveAttempt:(NSUInteger)attempt success:(BOOL)success error:(NSError *)error {
    TWINOAuthCompletion completion = nil;
    ASWebAuthenticationSession *sessionToCancel = nil;
    @synchronized (self) {
        if (attempt == 0 || attempt != self.interactiveAttemptGeneration) return;
        completion = self.pendingCompletion;
        self.pendingCompletion = nil;
        self.interactiveAttemptGeneration++;
        self.deviceFlowGeneration++;
        sessionToCancel = self.session;
        self.session = nil;
    }
    [sessionToCancel cancel];
    if (completion) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(success, error);
        });
    }
}

- (ASPresentationAnchor)presentationAnchorForWebAuthenticationSession:(ASWebAuthenticationSession *)session API_AVAILABLE(ios(13.0)) {
    return self.presentingViewController.view.window ?: [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
}

@end
