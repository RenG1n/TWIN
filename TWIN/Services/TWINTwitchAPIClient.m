#import "TWINTwitchAPIClient.h"

static NSString * const TWINHelixBaseURL = @"https://api.twitch.tv/helix";

@interface TWINTwitchAPIClient ()
@property (atomic, copy) NSString *clientID;
@property (atomic, copy) NSString *accessToken;
@property (atomic, assign) NSUInteger credentialGeneration;
- (NSURLSession *)networkSession;
- (BOOL)hasCurrentCredentialsForClientID:(NSString *)clientID accessToken:(NSString *)accessToken generation:(NSUInteger)generation;
- (BOOL)captureCredentialsWithClientID:(NSString **)clientID accessToken:(NSString **)accessToken generation:(NSUInteger *)generation;
- (void)requestFollowedStreamsForUserID:(NSString *)userID
                              clientID:(NSString *)clientID
                           accessToken:(NSString *)accessToken
                  credentialGeneration:(NSUInteger)credentialGeneration
                                cursor:(nullable NSString *)cursor
                            pageNumber:(NSUInteger)pageNumber
                       accumulatedItems:(NSMutableArray<NSDictionary *> *)accumulatedItems
                            seenCursors:(NSMutableSet<NSString *> *)seenCursors
                             completion:(TWINAPICompletion)completion;
@end

@implementation TWINTwitchAPIClient

+ (instancetype)sharedClient {
    static TWINTwitchAPIClient *client;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        client = [[TWINTwitchAPIClient alloc] init];
        client.clientID = [[NSUserDefaults standardUserDefaults] stringForKey:@"TWINTwitchClientID"] ?: ([[NSBundle mainBundle] objectForInfoDictionaryKey:@"TwitchClientID"] ?: @"");
    });
    return client;
}

- (NSURLSession *)networkSession {
    static NSURLSession *session;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        configuration.timeoutIntervalForRequest = 20.0;
        configuration.timeoutIntervalForResource = 45.0;
        configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        configuration.URLCache = nil;
        configuration.HTTPMaximumConnectionsPerHost = 4;
        session = [NSURLSession sessionWithConfiguration:configuration];
    });
    return session;
}

- (void)configureWithClientID:(NSString *)clientID accessToken:(NSString *)accessToken {
    NSString *nextClientID = [clientID copy] ?: @"";
    NSString *nextAccessToken = [accessToken copy] ?: @"";
    @synchronized (self) {
        BOOL changed = ![self.clientID isEqualToString:nextClientID] ||
            ![self.accessToken isEqualToString:nextAccessToken];
        if (changed) self.credentialGeneration += 1;
        self.clientID = nextClientID;
        self.accessToken = nextAccessToken;
    }
}

- (BOOL)hasCurrentCredentialsForClientID:(NSString *)clientID accessToken:(NSString *)accessToken generation:(NSUInteger)generation {
    @synchronized (self) {
        return self.credentialGeneration == generation &&
            [self.clientID isEqualToString:clientID] &&
            [self.accessToken isEqualToString:accessToken];
    }
}

- (BOOL)captureCredentialsWithClientID:(NSString **)clientID accessToken:(NSString **)accessToken generation:(NSUInteger *)generation {
    if (!clientID || !accessToken || !generation) return NO;
    @synchronized (self) {
        *clientID = [self.clientID copy] ?: @"";
        *accessToken = [self.accessToken copy] ?: @"";
        *generation = self.credentialGeneration;
    }
    return [*clientID length] > 0 && [*accessToken length] > 0;
}

- (void)searchChannelsWithQuery:(NSString *)query completion:(TWINAPICompletion)completion {
    [self performSearchAtPath:@"/search/channels" query:query completion:completion];
}

- (void)searchCategoriesWithQuery:(NSString *)query completion:(TWINAPICompletion)completion {
    [self performSearchAtPath:@"/search/categories" query:query completion:completion];
}


- (void)getFollowedStreamsWithCompletion:(TWINAPICompletion)completion {
    NSString *userID = [[NSUserDefaults standardUserDefaults] stringForKey:@"TWINUserID"] ?: @"";
    NSString *clientID = @"";
    NSString *accessToken = @"";
    NSUInteger credentialGeneration = 0;
    @synchronized (self) {
        clientID = [self.clientID copy] ?: @"";
        accessToken = [self.accessToken copy] ?: @"";
        credentialGeneration = self.credentialGeneration;
    }
    if (clientID.length == 0 || accessToken.length == 0 || userID.length == 0) {
        NSError *authError = [NSError errorWithDomain:@"TWIN.API" code:4
            userInfo:@{NSLocalizedDescriptionKey:@"Sign in to Twitch to load followed streams."}];
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, authError); });
        return;
    }

    NSMutableArray<NSDictionary *> *accumulatedItems = [NSMutableArray array];
    NSMutableSet<NSString *> *seenCursors = [NSMutableSet set];
    [self requestFollowedStreamsForUserID:userID
                                 clientID:clientID
                              accessToken:accessToken
                     credentialGeneration:credentialGeneration
                                   cursor:nil
                               pageNumber:1
                          accumulatedItems:accumulatedItems
                               seenCursors:seenCursors
                                completion:completion];
}

- (void)requestFollowedStreamsForUserID:(NSString *)userID
                              clientID:(NSString *)clientID
                           accessToken:(NSString *)accessToken
                  credentialGeneration:(NSUInteger)credentialGeneration
                                cursor:(NSString *)cursor
                            pageNumber:(NSUInteger)pageNumber
                       accumulatedItems:(NSMutableArray<NSDictionary *> *)accumulatedItems
                            seenCursors:(NSMutableSet<NSString *> *)seenCursors
                             completion:(TWINAPICompletion)completion {
    NSURLComponents *components = [NSURLComponents componentsWithString:[TWINHelixBaseURL stringByAppendingString:@"/streams/followed"]];
    NSMutableArray<NSURLQueryItem *> *queryItems = [NSMutableArray arrayWithArray:@[
        [NSURLQueryItem queryItemWithName:@"user_id" value:userID],
        [NSURLQueryItem queryItemWithName:@"first" value:@"100"]
    ]];
    if (cursor.length > 0) {
        [queryItems addObject:[NSURLQueryItem queryItemWithName:@"after" value:cursor]];
    }
    components.queryItems = queryItems;
    if (!components.URL) {
        NSError *urlError = [NSError errorWithDomain:@"TWIN.API" code:5
            userInfo:@{NSLocalizedDescriptionKey:@"Could not create followed streams request URL."}];
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, urlError); });
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:components.URL
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:20.0];
    request.HTTPMethod = @"GET";
    [request setValue:clientID forHTTPHeaderField:@"Client-Id"];
    [request setValue:[NSString stringWithFormat:@"Bearer %@", accessToken] forHTTPHeaderField:@"Authorization"];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[self networkSession] dataTaskWithRequest:request completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        NSString *currentUserID = [[NSUserDefaults standardUserDefaults] stringForKey:@"TWINUserID"] ?: @"";
        BOOL credentialsStillCurrent = NO;
        @synchronized (strongSelf) {
            credentialsStillCurrent = strongSelf.credentialGeneration == credentialGeneration &&
                [strongSelf.clientID isEqualToString:clientID] &&
                [strongSelf.accessToken isEqualToString:accessToken];
        }
        if (!credentialsStillCurrent || ![currentUserID isEqualToString:userID]) {
            NSError *sessionChangedError = [NSError errorWithDomain:@"TWIN.API" code:39
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch account or authorization changed while loading followed streams. Refresh the list to continue."}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, sessionChangedError); });
            return;
        }
        if (error) {
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, error); });
            return;
        }
        if (![response isKindOfClass:[NSHTTPURLResponse class]]) {
            NSError *responseError = [NSError errorWithDomain:@"TWIN.API" code:9
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch returned an invalid network response."}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, responseError); });
            return;
        }

        NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
        NSError *jsonError = nil;
        id rawPayload = data.length > 0 ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError] : nil;
        NSDictionary *payload = [rawPayload isKindOfClass:[NSDictionary class]] ? rawPayload : nil;
        NSArray *items = [payload[@"data"] isKindOfClass:[NSArray class]] ? payload[@"data"] : nil;
        if (httpResponse.statusCode < 200 || httpResponse.statusCode >= 300) {
            NSString *message = payload[@"message"] ?: [NSString stringWithFormat:@"Twitch API returned HTTP %ld.", (long)httpResponse.statusCode];
            NSError *apiError = [NSError errorWithDomain:@"TWIN.API" code:httpResponse.statusCode
                userInfo:@{NSLocalizedDescriptionKey:message}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, apiError); });
            return;
        }
        if (!items) {
            NSError *parseError = jsonError ?: [NSError errorWithDomain:@"TWIN.API" code:10
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch returned an empty or unexpected followed streams response."}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, parseError); });
            return;
        }

        for (id item in items) {
            if ([item isKindOfClass:[NSDictionary class]]) [accumulatedItems addObject:item];
        }

        NSDictionary *pagination = [payload[@"pagination"] isKindOfClass:[NSDictionary class]] ? payload[@"pagination"] : nil;
        NSString *nextCursor = [pagination[@"cursor"] isKindOfClass:[NSString class]] ? pagination[@"cursor"] : nil;
        if (nextCursor.length == 0 || pageNumber >= 20) {
            // Twitch documents this endpoint as returning at most the first
            // 2,000 followed broadcasters, so 20 pages of 100 is the ceiling.
            // Live viewer counts change while paging, so the same broadcaster
            // can appear on adjacent pages. Keep one card per user and prefer
            // the newest occurrence without changing the original list order.
            NSMutableArray<NSDictionary *> *uniqueItems = [NSMutableArray arrayWithCapacity:accumulatedItems.count];
            NSMutableDictionary<NSString *, NSNumber *> *indexByBroadcasterIdentity = [NSMutableDictionary dictionary];
            for (NSDictionary *item in accumulatedItems) {
                NSString *userID = [item[@"user_id"] isKindOfClass:[NSString class]] ? item[@"user_id"] : @"";
                NSString *login = [item[@"user_login"] isKindOfClass:[NSString class]] ? [item[@"user_login"] lowercaseString] : @"";
                NSString *identity = userID.length > 0 ? [@"user:" stringByAppendingString:userID] :
                    (login.length > 0 ? [@"login:" stringByAppendingString:login] : @"");
                NSNumber *existingIndex = identity.length > 0 ? indexByBroadcasterIdentity[identity] : nil;
                if (existingIndex) {
                    uniqueItems[existingIndex.unsignedIntegerValue] = item;
                } else {
                    if (identity.length > 0) indexByBroadcasterIdentity[identity] = @(uniqueItems.count);
                    [uniqueItems addObject:item];
                }
            }
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{
                completion([uniqueItems copy], nil);
            });
            return;
        }
        if ([seenCursors containsObject:nextCursor]) {
            NSError *paginationError = [NSError errorWithDomain:@"TWIN.API" code:38
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch returned a repeated followed-streams cursor. The page sequence was stopped safely."}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, paginationError); });
            return;
        }

        [seenCursors addObject:nextCursor];
        [strongSelf requestFollowedStreamsForUserID:userID
                                           clientID:clientID
                                        accessToken:accessToken
                               credentialGeneration:credentialGeneration
                                             cursor:nextCursor
                                         pageNumber:pageNumber + 1
                                    accumulatedItems:accumulatedItems
                                         seenCursors:seenCursors
                                          completion:completion];
    }];
    [task resume];
}


- (void)getFollowedChannelsAfterCursor:(NSString *)cursor completion:(TWINAPIPaginatedCompletion)completion {
    NSString *userID = [[NSUserDefaults standardUserDefaults] stringForKey:@"TWINUserID"] ?: @"";
    NSString *clientID = @"";
    NSString *accessToken = @"";
    NSUInteger credentialGeneration = 0;
    BOOL hasCredentials = [self captureCredentialsWithClientID:&clientID accessToken:&accessToken generation:&credentialGeneration];
    if (!hasCredentials || userID.length == 0) {
        NSError *error = [NSError errorWithDomain:@"TWIN.API" code:23
            userInfo:@{NSLocalizedDescriptionKey:@"Для загрузки подписок нужен вход в Twitch и Client ID."}];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, nil, error); });
        return;
    }

    NSURLComponents *components = [NSURLComponents componentsWithString:[TWINHelixBaseURL stringByAppendingString:@"/channels/followed"]];
    NSMutableArray<NSURLQueryItem *> *queryItems = [NSMutableArray arrayWithArray:@[
        [NSURLQueryItem queryItemWithName:@"user_id" value:userID],
        [NSURLQueryItem queryItemWithName:@"first" value:@"100"]
    ]];
    if (cursor.length > 0) {
        [queryItems addObject:[NSURLQueryItem queryItemWithName:@"after" value:cursor]];
    }
    components.queryItems = queryItems;
    if (!components.URL) {
        NSError *error = [NSError errorWithDomain:@"TWIN.API" code:24
            userInfo:@{NSLocalizedDescriptionKey:@"Не удалось создать запрос списка подписок Twitch."}];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, nil, error); });
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:components.URL
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20.0];
    request.HTTPMethod = @"GET";
    [request setValue:clientID forHTTPHeaderField:@"Client-Id"];
    [request setValue:[NSString stringWithFormat:@"Bearer %@", accessToken] forHTTPHeaderField:@"Authorization"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[self networkSession] dataTaskWithRequest:request
        completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable networkError) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;

        NSString *currentUserID = [[NSUserDefaults standardUserDefaults] stringForKey:@"TWINUserID"] ?: @"";
        BOOL sameSession = [strongSelf hasCurrentCredentialsForClientID:clientID accessToken:accessToken generation:credentialGeneration] &&
            [currentUserID isEqualToString:userID];
        if (!sameSession) {
            NSError *sessionError = [NSError errorWithDomain:@"TWIN.API" code:39
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch account or authorization changed while loading followed channels. Refresh the list to continue."}];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, nil, sessionError); });
            return;
        }
        if (networkError) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, nil, networkError); });
            return;
        }
        if (![response isKindOfClass:[NSHTTPURLResponse class]]) {
            NSError *error = [NSError errorWithDomain:@"TWIN.API" code:25
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch вернул некорректный ответ списка подписок."}];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, nil, error); });
            return;
        }

        NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
        NSError *jsonError = nil;
        id payload = data.length > 0 ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError] : nil;
        NSArray *items = [payload isKindOfClass:[NSDictionary class]] &&
            [payload[@"data"] isKindOfClass:[NSArray class]] ? payload[@"data"] : nil;

        if (httpResponse.statusCode < 200 || httpResponse.statusCode >= 300) {
            NSString *message = [payload isKindOfClass:[NSDictionary class]] &&
                [payload[@"message"] isKindOfClass:[NSString class]] ? payload[@"message"] : nil;
            if (httpResponse.statusCode == 401) {
                message = @"Twitch не разрешил прочитать подписки. Проверь разрешение user:read:follows: выйди из аккаунта и войди снова.";
            } else if (message.length == 0) {
                message = [NSString stringWithFormat:@"Twitch API вернул HTTP %ld при загрузке подписок.", (long)httpResponse.statusCode];
            }
            NSError *error = [NSError errorWithDomain:@"TWIN.API" code:httpResponse.statusCode
                userInfo:@{NSLocalizedDescriptionKey:message}];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, nil, error); });
            return;
        }

        if (!items) {
            NSError *error = jsonError ?: [NSError errorWithDomain:@"TWIN.API" code:26
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch вернул неожиданный формат списка подписок."}];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, nil, error); });
            return;
        }

        NSDictionary *pagination = [payload[@"pagination"] isKindOfClass:[NSDictionary class]] ? payload[@"pagination"] : nil;
        NSString *nextCursor = [pagination[@"cursor"] isKindOfClass:[NSString class]] ? pagination[@"cursor"] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(items, nextCursor, nil);
        });
    }];
    [task resume];
}

- (void)getTopStreamsWithCompletion:(TWINAPICompletion)completion {
    if (self.clientID.length == 0 || self.accessToken.length == 0) {
        if (completion) {
            completion(nil, [NSError errorWithDomain:@"TWIN.API" code:6 userInfo:@{NSLocalizedDescriptionKey: @"Sign in to Twitch to load live streams."}]);
        }
        return;
    }

    NSURLComponents *components = [NSURLComponents componentsWithString:[TWINHelixBaseURL stringByAppendingString:@"/streams"]];
    components.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"first" value:@"25"]
    ];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:components.URL
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:20.0];
    request.HTTPMethod = @"GET";
    [request setValue:self.clientID forHTTPHeaderField:@"Client-Id"];
    [request setValue:[NSString stringWithFormat:@"Bearer %@", self.accessToken] forHTTPHeaderField:@"Authorization"];

    NSURLSessionDataTask *task = [[self networkSession] dataTaskWithRequest:request completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        if (error) {
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, error); });
            }
            return;
        }

        if (![response isKindOfClass:[NSHTTPURLResponse class]]) {
            NSError *responseError = [NSError errorWithDomain:@"TWIN.API"
                                                          code:9
                                                      userInfo:@{NSLocalizedDescriptionKey: @"Twitch returned an invalid network response."}];
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, responseError); });
            }
            return;
        }

        NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
        NSError *jsonError = nil;
        NSDictionary *payload = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError] : nil;
        NSArray *items = [payload isKindOfClass:[NSDictionary class]] && [payload[@"data"] isKindOfClass:[NSArray class]] ? payload[@"data"] : nil;
        if (httpResponse.statusCode < 200 || httpResponse.statusCode >= 300) {
            NSString *message = [payload isKindOfClass:[NSDictionary class]] ? payload[@"message"] : nil;
            NSError *apiError = [NSError errorWithDomain:@"TWIN.API" code:httpResponse.statusCode userInfo:@{NSLocalizedDescriptionKey: message ?: [NSString stringWithFormat:@"Twitch API returned HTTP %ld.", (long)httpResponse.statusCode]}];
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, apiError); });
            }
            return;
        }
        if (!items && !jsonError) {
            jsonError = [NSError errorWithDomain:@"TWIN.API"
                                             code:10
                                         userInfo:@{NSLocalizedDescriptionKey: @"Twitch returned an empty or unexpected streams response."}];
        }
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(items, jsonError); });
        }
    }];
    [task resume];
}


- (void)getStreamsForGameID:(NSString *)gameID completion:(TWINAPICompletion)completion {
    NSString *cleanGameID = [gameID stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (cleanGameID.length == 0 || self.clientID.length == 0 || self.accessToken.length == 0) {
        if (completion) {
            completion(nil, [NSError errorWithDomain:@"TWIN.API" code:7 userInfo:@{NSLocalizedDescriptionKey: @"A valid game ID and Twitch login are required."}]);
        }
        return;
    }

    NSURLComponents *components = [NSURLComponents componentsWithString:[TWINHelixBaseURL stringByAppendingString:@"/streams"]];
    components.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"game_id" value:cleanGameID],
        [NSURLQueryItem queryItemWithName:@"first" value:@"25"]
    ];
    if (!components.URL) {
        if (completion) {
            completion(nil, [NSError errorWithDomain:@"TWIN.API" code:8 userInfo:@{NSLocalizedDescriptionKey: @"Could not create category streams request URL."}]);
        }
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:components.URL
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:20.0];
    request.HTTPMethod = @"GET";
    [request setValue:self.clientID forHTTPHeaderField:@"Client-Id"];
    [request setValue:[NSString stringWithFormat:@"Bearer %@", self.accessToken] forHTTPHeaderField:@"Authorization"];

    NSURLSessionDataTask *task = [[self networkSession] dataTaskWithRequest:request completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        if (error) {
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, error); });
            }
            return;
        }

        if (![response isKindOfClass:[NSHTTPURLResponse class]]) {
            NSError *responseError = [NSError errorWithDomain:@"TWIN.API"
                                                          code:9
                                                      userInfo:@{NSLocalizedDescriptionKey: @"Twitch returned an invalid network response."}];
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, responseError); });
            }
            return;
        }

        NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
        NSError *jsonError = nil;
        NSDictionary *payload = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError] : nil;
        NSArray *items = [payload isKindOfClass:[NSDictionary class]] && [payload[@"data"] isKindOfClass:[NSArray class]] ? payload[@"data"] : nil;
        if (httpResponse.statusCode < 200 || httpResponse.statusCode >= 300) {
            NSString *message = [payload isKindOfClass:[NSDictionary class]] ? payload[@"message"] : nil;
            NSError *apiError = [NSError errorWithDomain:@"TWIN.API" code:httpResponse.statusCode userInfo:@{NSLocalizedDescriptionKey: message ?: [NSString stringWithFormat:@"Twitch API returned HTTP %ld.", (long)httpResponse.statusCode]}];
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, apiError); });
            }
            return;
        }
        if (!items && !jsonError) {
            jsonError = [NSError errorWithDomain:@"TWIN.API"
                                             code:10
                                         userInfo:@{NSLocalizedDescriptionKey: @"Twitch returned an empty or unexpected streams response."}];
        }
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(items, jsonError); });
        }
    }];
    [task resume];
}


- (void)getVideosForChannelLogin:(NSString *)login completion:(TWINAPICompletion)completion {
    NSString *cleanLogin = [[login lowercaseString] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789_"];
    if (cleanLogin.length == 0 || cleanLogin.length > 25 || [cleanLogin rangeOfCharacterFromSet:[allowed invertedSet]].location != NSNotFound) {
        NSError *invalidLogin = [NSError errorWithDomain:@"TWIN.API" code:11 userInfo:@{NSLocalizedDescriptionKey:@"Invalid Twitch channel login."}];
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, invalidLogin); });
        return;
    }

    NSString *clientID = @"";
    NSString *accessToken = @"";
    NSUInteger credentialGeneration = 0;
    @synchronized (self) {
        clientID = [self.clientID copy] ?: @"";
        accessToken = [self.accessToken copy] ?: @"";
        credentialGeneration = self.credentialGeneration;
    }
    if (clientID.length == 0 || accessToken.length == 0) {
        NSError *missingCredentials = [NSError errorWithDomain:@"TWIN.API" code:12 userInfo:@{NSLocalizedDescriptionKey:@"Twitch Client ID and sign-in are required to load channel videos."}];
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, missingCredentials); });
        return;
    }

    NSURLComponents *userComponents = [NSURLComponents componentsWithString:[TWINHelixBaseURL stringByAppendingString:@"/users"]];
    userComponents.queryItems = @[[NSURLQueryItem queryItemWithName:@"login" value:cleanLogin]];
    if (!userComponents.URL) {
        NSError *urlError = [NSError errorWithDomain:@"TWIN.API" code:13 userInfo:@{NSLocalizedDescriptionKey:@"Could not create Twitch channel lookup URL."}];
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, urlError); });
        return;
    }

    NSMutableURLRequest *userRequest = [NSMutableURLRequest requestWithURL:userComponents.URL
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20.0];
    userRequest.HTTPMethod = @"GET";
    [userRequest setValue:clientID forHTTPHeaderField:@"Client-Id"];
    [userRequest setValue:[NSString stringWithFormat:@"Bearer %@", accessToken] forHTTPHeaderField:@"Authorization"];
    [userRequest setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *userTask = [[self networkSession] dataTaskWithRequest:userRequest completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (![strongSelf hasCurrentCredentialsForClientID:clientID accessToken:accessToken generation:credentialGeneration]) {
            NSError *sessionChanged = [NSError errorWithDomain:@"TWIN.API" code:39
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch authorization changed while loading channel videos. Open the videos list again."}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, sessionChanged); });
            return;
        }
        if (error) {
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, error); });
            return;
        }
        if (![response isKindOfClass:[NSHTTPURLResponse class]]) {
            NSError *invalidResponse = [NSError errorWithDomain:@"TWIN.API" code:14
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch returned an invalid channel response."}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, invalidResponse); });
            return;
        }

        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        NSError *parseError = nil;
        id payload = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&parseError] : nil;
        NSArray *users = [payload isKindOfClass:[NSDictionary class]] && [payload[@"data"] isKindOfClass:[NSArray class]] ? payload[@"data"] : nil;
        if (http.statusCode < 200 || http.statusCode >= 300) {
            NSString *message = [payload isKindOfClass:[NSDictionary class]] && [payload[@"message"] isKindOfClass:[NSString class]]
                ? payload[@"message"] : [NSString stringWithFormat:@"Twitch channel lookup failed (HTTP %ld).", (long)http.statusCode];
            NSError *apiError = [NSError errorWithDomain:@"TWIN.API" code:http.statusCode userInfo:@{NSLocalizedDescriptionKey:message}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, apiError); });
            return;
        }
        if (![users isKindOfClass:[NSArray class]]) {
            NSError *responseError = parseError ?: [NSError errorWithDomain:@"TWIN.API" code:15
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch returned an unexpected channel response."}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, responseError); });
            return;
        }
        if (users.count == 0) {
            NSError *notFound = [NSError errorWithDomain:@"TWIN.API" code:15
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch channel was not found."}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, notFound); });
            return;
        }

        NSDictionary *firstUser = [users.firstObject isKindOfClass:[NSDictionary class]] ? users.firstObject : nil;
        NSString *userID = [firstUser[@"id"] isKindOfClass:[NSString class]] ? firstUser[@"id"] : nil;
        if (userID.length == 0) {
            NSError *missingUserID = [NSError errorWithDomain:@"TWIN.API" code:16
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch did not return a channel ID."}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, missingUserID); });
            return;
        }

        NSURLComponents *videosComponents = [NSURLComponents componentsWithString:[TWINHelixBaseURL stringByAppendingString:@"/videos"]];
        videosComponents.queryItems = @[
            [NSURLQueryItem queryItemWithName:@"user_id" value:userID],
            [NSURLQueryItem queryItemWithName:@"type" value:@"archive"],
            [NSURLQueryItem queryItemWithName:@"first" value:@"20"]
        ];
        if (!videosComponents.URL) {
            NSError *videosURLError = [NSError errorWithDomain:@"TWIN.API" code:17
                userInfo:@{NSLocalizedDescriptionKey:@"Could not create Twitch videos URL."}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, videosURLError); });
            return;
        }

        NSMutableURLRequest *videosRequest = [NSMutableURLRequest requestWithURL:videosComponents.URL
            cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20.0];
        videosRequest.HTTPMethod = @"GET";
        [videosRequest setValue:clientID forHTTPHeaderField:@"Client-Id"];
        [videosRequest setValue:[NSString stringWithFormat:@"Bearer %@", accessToken] forHTTPHeaderField:@"Authorization"];
        [videosRequest setValue:@"application/json" forHTTPHeaderField:@"Accept"];

        NSURLSessionDataTask *videosTask = [[strongSelf networkSession] dataTaskWithRequest:videosRequest completionHandler:^(NSData * _Nullable videosData, NSURLResponse * _Nullable videosResponse, NSError * _Nullable videosError) {
            __strong typeof(weakSelf) videoStrongSelf = weakSelf;
            if (!videoStrongSelf) return;
            if (![videoStrongSelf hasCurrentCredentialsForClientID:clientID accessToken:accessToken generation:credentialGeneration]) {
                NSError *sessionChanged = [NSError errorWithDomain:@"TWIN.API" code:39
                    userInfo:@{NSLocalizedDescriptionKey:@"Twitch authorization changed while loading channel videos. Open the videos list again."}];
                if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, sessionChanged); });
                return;
            }
            if (videosError) {
                if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, videosError); });
                return;
            }
            if (![videosResponse isKindOfClass:[NSHTTPURLResponse class]]) {
                NSError *invalidVideosResponse = [NSError errorWithDomain:@"TWIN.API" code:14
                    userInfo:@{NSLocalizedDescriptionKey:@"Twitch returned an invalid videos response."}];
                if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, invalidVideosResponse); });
                return;
            }

            NSHTTPURLResponse *videosHTTP = (NSHTTPURLResponse *)videosResponse;
            NSError *videosParseError = nil;
            id videosPayload = videosData.length ? [NSJSONSerialization JSONObjectWithData:videosData options:0 error:&videosParseError] : nil;
            NSArray *videos = [videosPayload isKindOfClass:[NSDictionary class]] && [videosPayload[@"data"] isKindOfClass:[NSArray class]] ? videosPayload[@"data"] : nil;
            NSError *resultError = nil;
            if (videosHTTP.statusCode < 200 || videosHTTP.statusCode >= 300) {
                NSString *message = [videosPayload isKindOfClass:[NSDictionary class]] && [videosPayload[@"message"] isKindOfClass:[NSString class]]
                    ? videosPayload[@"message"] : [NSString stringWithFormat:@"Twitch videos request failed (HTTP %ld).", (long)videosHTTP.statusCode];
                resultError = [NSError errorWithDomain:@"TWIN.API" code:videosHTTP.statusCode
                    userInfo:@{NSLocalizedDescriptionKey:message}];
            } else if (!videos) {
                resultError = videosParseError ?: [NSError errorWithDomain:@"TWIN.API" code:18
                    userInfo:@{NSLocalizedDescriptionKey:@"Twitch returned an unexpected videos response."}];
            }
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(videos, resultError); });
        }];
        [videosTask resume];
    }];
    [userTask resume];
}

- (void)getCurrentUserProfileWithCompletion:(TWINAPICompletion)completion {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *userID = [defaults stringForKey:@"TWINUserID"] ?: @"";
    NSString *login = [defaults stringForKey:@"TWINUserLogin"] ?: @"";
    NSString *clientID = @"";
    NSString *accessToken = @"";
    NSUInteger credentialGeneration = 0;
    BOOL hasCredentials = [self captureCredentialsWithClientID:&clientID accessToken:&accessToken generation:&credentialGeneration];
    if (!hasCredentials || (userID.length == 0 && login.length == 0)) {
        NSError *missingCredentials = [NSError errorWithDomain:@"TWIN.API" code:19
            userInfo:@{NSLocalizedDescriptionKey:@"Twitch login and Client ID are required to load the profile."}];
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, missingCredentials); });
        return;
    }

    NSURLComponents *components = [NSURLComponents componentsWithString:[TWINHelixBaseURL stringByAppendingString:@"/users"]];
    components.queryItems = userID.length > 0
        ? @[[NSURLQueryItem queryItemWithName:@"id" value:userID]]
        : @[[NSURLQueryItem queryItemWithName:@"login" value:login]];
    if (!components.URL) {
        NSError *urlError = [NSError errorWithDomain:@"TWIN.API" code:20
            userInfo:@{NSLocalizedDescriptionKey:@"Could not create Twitch profile request URL."}];
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, urlError); });
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:components.URL
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20.0];
    request.HTTPMethod = @"GET";
    [request setValue:clientID forHTTPHeaderField:@"Client-Id"];
    [request setValue:[NSString stringWithFormat:@"Bearer %@", accessToken] forHTTPHeaderField:@"Authorization"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[self networkSession] dataTaskWithRequest:request completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;

        NSUserDefaults *currentDefaults = [NSUserDefaults standardUserDefaults];
        NSString *currentUserID = [currentDefaults stringForKey:@"TWINUserID"] ?: @"";
        NSString *currentLogin = [currentDefaults stringForKey:@"TWINUserLogin"] ?: @"";
        BOOL sameUser = userID.length > 0
            ? [currentUserID isEqualToString:userID]
            : [currentLogin caseInsensitiveCompare:login] == NSOrderedSame;
        BOOL sameSession = [strongSelf hasCurrentCredentialsForClientID:clientID accessToken:accessToken generation:credentialGeneration];
        if (!sameSession || !sameUser) {
            NSError *sessionChanged = [NSError errorWithDomain:@"TWIN.API" code:39
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch account or authorization changed while loading the profile. Refresh the profile to continue."}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, sessionChanged); });
            return;
        }
        if (error) {
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, error); });
            return;
        }
        if (![response isKindOfClass:[NSHTTPURLResponse class]]) {
            NSError *responseError = [NSError errorWithDomain:@"TWIN.API" code:21
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch returned an invalid profile response."}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, responseError); });
            return;
        }

        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        NSError *parseError = nil;
        id payload = data.length > 0 ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&parseError] : nil;
        NSArray *users = [payload isKindOfClass:[NSDictionary class]] && [payload[@"data"] isKindOfClass:[NSArray class]] ? payload[@"data"] : nil;
        NSError *resultError = nil;
        if (http.statusCode < 200 || http.statusCode >= 300) {
            NSString *message = [payload isKindOfClass:[NSDictionary class]] &&
                [payload[@"message"] isKindOfClass:[NSString class]] ? payload[@"message"] : nil;
            resultError = [NSError errorWithDomain:@"TWIN.API" code:http.statusCode
                userInfo:@{NSLocalizedDescriptionKey:message ?: [NSString stringWithFormat:@"Twitch profile request failed (HTTP %ld).", (long)http.statusCode]}];
        } else if (!users || users.count == 0) {
            resultError = parseError ?: [NSError errorWithDomain:@"TWIN.API" code:22
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch did not return the signed-in user profile."}];
        }
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(users, resultError); });
    }];
    [task resume];
}

- (void)performSearchAtPath:(NSString *)path query:(NSString *)query completion:(TWINAPICompletion)completion {
    NSString *cleanQuery = [query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (cleanQuery.length == 0) {
        if (completion) {
            completion(nil, [NSError errorWithDomain:@"TWIN.API" code:1 userInfo:@{NSLocalizedDescriptionKey: @"Search query is empty."}]);
        }
        return;
    }
    if (self.clientID.length == 0 || self.accessToken.length == 0) {
        if (completion) {
            completion(nil, [NSError errorWithDomain:@"TWIN.API" code:2 userInfo:@{NSLocalizedDescriptionKey: @"Twitch Client ID and a valid user access token are required. OAuth setup is not complete yet."}]);
        }
        return;
    }

    NSURLComponents *components = [NSURLComponents componentsWithString:[TWINHelixBaseURL stringByAppendingString:path]];
    components.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"query" value:cleanQuery],
        [NSURLQueryItem queryItemWithName:@"first" value:@"25"]
    ];
    NSURL *url = components.URL;
    if (!url) {
        if (completion) {
            completion(nil, [NSError errorWithDomain:@"TWIN.API" code:3 userInfo:@{NSLocalizedDescriptionKey: @"Could not create Twitch API request URL."}]);
        }
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:20.0];
    request.HTTPMethod = @"GET";
    [request setValue:self.clientID forHTTPHeaderField:@"Client-Id"];
    [request setValue:[NSString stringWithFormat:@"Bearer %@", self.accessToken] forHTTPHeaderField:@"Authorization"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    NSURLSessionDataTask *task = [[self networkSession] dataTaskWithRequest:request
                                                                 completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        if (error) {
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, error); });
            }
            return;
        }

        if (![response isKindOfClass:[NSHTTPURLResponse class]]) {
            NSError *responseError = [NSError errorWithDomain:@"TWIN.API"
                                                          code:9
                                                      userInfo:@{NSLocalizedDescriptionKey: @"Twitch returned an invalid network response."}];
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, responseError); });
            }
            return;
        }

        NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
        NSError *jsonError = nil;
        id payload = data.length > 0 ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError] : nil;

        if (httpResponse.statusCode < 200 || httpResponse.statusCode >= 300) {
            NSString *message = [payload isKindOfClass:[NSDictionary class]] ? payload[@"message"] : nil;
            if (message.length == 0) {
                message = [NSString stringWithFormat:@"Twitch API returned HTTP %ld.", (long)httpResponse.statusCode];
            }
            NSError *apiError = [NSError errorWithDomain:@"TWIN.API"
                                                    code:httpResponse.statusCode
                                                userInfo:@{NSLocalizedDescriptionKey: message}];
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, apiError); });
            }
            return;
        }

        NSArray *items = [payload isKindOfClass:[NSDictionary class]] && [payload[@"data"] isKindOfClass:[NSArray class]] ? payload[@"data"] : nil;
        if (!items && !jsonError) {
            jsonError = [NSError errorWithDomain:@"TWIN.API"
                                             code:10
                                         userInfo:@{NSLocalizedDescriptionKey: @"Twitch returned an unexpected search response."}];
        }
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(items, jsonError); });
        }
    }];
    [task resume];
}


- (void)getUsersForIDs:(NSArray<NSString *> *)userIDs completion:(TWINAPICompletion)completion {
    NSMutableArray<NSString *> *cleanIDs = [NSMutableArray array];
    for (NSString *userID in userIDs) {
        if (![userID isKindOfClass:[NSString class]] || userID.length == 0) continue;
        if (![cleanIDs containsObject:userID]) [cleanIDs addObject:userID];
        if (cleanIDs.count >= 100) break;
    }
    if (cleanIDs.count == 0 || self.clientID.length == 0 || self.accessToken.length == 0) {
        NSError *error = [NSError errorWithDomain:@"TWIN.API" code:31
            userInfo:@{NSLocalizedDescriptionKey:@"Twitch user lookup requires a Client ID, access token and user IDs."}];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
        return;
    }

    NSURLComponents *components = [NSURLComponents componentsWithString:[TWINHelixBaseURL stringByAppendingString:@"/users"]];
    NSMutableArray<NSURLQueryItem *> *queryItems = [NSMutableArray array];
    for (NSString *userID in cleanIDs) {
        [queryItems addObject:[NSURLQueryItem queryItemWithName:@"id" value:userID]];
    }
    components.queryItems = queryItems;
    if (!components.URL) {
        NSError *error = [NSError errorWithDomain:@"TWIN.API" code:32
            userInfo:@{NSLocalizedDescriptionKey:@"Could not create Twitch user lookup URL."}];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:components.URL
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20.0];
    request.HTTPMethod = @"GET";
    [request setValue:self.clientID forHTTPHeaderField:@"Client-Id"];
    [request setValue:[NSString stringWithFormat:@"Bearer %@", self.accessToken] forHTTPHeaderField:@"Authorization"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    NSURLSessionDataTask *task = [[self networkSession] dataTaskWithRequest:request
        completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, error); });
            return;
        }
        if (![response isKindOfClass:[NSHTTPURLResponse class]]) {
            NSError *invalid = [NSError errorWithDomain:@"TWIN.API" code:33
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch returned an invalid user lookup response."}];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, invalid); });
            return;
        }
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        NSError *jsonError = nil;
        NSDictionary *payload = data.length > 0 ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError] : nil;
        NSArray *items = [payload isKindOfClass:[NSDictionary class]] && [payload[@"data"] isKindOfClass:[NSArray class]] ? payload[@"data"] : nil;
        if (http.statusCode < 200 || http.statusCode >= 300) {
            NSString *message = [payload isKindOfClass:[NSDictionary class]] && [payload[@"message"] isKindOfClass:[NSString class]]
                ? payload[@"message"] : [NSString stringWithFormat:@"Twitch API returned HTTP %ld.", (long)http.statusCode];
            NSError *apiError = [NSError errorWithDomain:@"TWIN.API" code:http.statusCode
                userInfo:@{NSLocalizedDescriptionKey:message}];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, apiError); });
            return;
        }
        if (!items && !jsonError) {
            jsonError = [NSError errorWithDomain:@"TWIN.API" code:34
                userInfo:@{NSLocalizedDescriptionKey:@"Twitch returned an unexpected users response."}];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(items, jsonError); });
    }];
    [task resume];
}

@end
