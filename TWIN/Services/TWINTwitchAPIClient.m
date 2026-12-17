#import "TWINTwitchAPIClient.h"

static NSString * const TWINHelixBaseURL = @"https://api.twitch.tv/helix";

@interface TWINTwitchAPIClient ()
@property (nonatomic, copy) NSString *clientID;
@property (nonatomic, copy) NSString *accessToken;
@end

@implementation TWINTwitchAPIClient

+ (instancetype)sharedClient {
    static TWINTwitchAPIClient *client;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        client = [[TWINTwitchAPIClient alloc] init];
        client.clientID = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"TwitchClientID"] ?: @"";
    });
    return client;
}

- (void)configureWithClientID:(NSString *)clientID accessToken:(NSString *)accessToken {
    self.clientID = [clientID copy] ?: @"";
    self.accessToken = [accessToken copy] ?: @"";
}

- (void)searchChannelsWithQuery:(NSString *)query completion:(TWINAPICompletion)completion {
    [self performSearchAtPath:@"/search/channels" query:query completion:completion];
}

- (void)searchCategoriesWithQuery:(NSString *)query completion:(TWINAPICompletion)completion {
    [self performSearchAtPath:@"/search/categories" query:query completion:completion];
}


- (void)getFollowedStreamsWithCompletion:(TWINAPICompletion)completion {
    NSString *userID = [[NSUserDefaults standardUserDefaults] stringForKey:@"TWINUserID"] ?: @"";
    if (self.clientID.length == 0 || self.accessToken.length == 0 || userID.length == 0) {
        if (completion) {
            completion(nil, [NSError errorWithDomain:@"TWIN.API" code:4 userInfo:@{NSLocalizedDescriptionKey: @"Sign in to Twitch to load followed streams."}]);
        }
        return;
    }

    NSURLComponents *components = [NSURLComponents componentsWithString:[TWINHelixBaseURL stringByAppendingString:@"/streams/followed"]];
    components.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"user_id" value:userID],
        [NSURLQueryItem queryItemWithName:@"first" value:@"50"]
    ];
    if (!components.URL) {
        if (completion) {
            completion(nil, [NSError errorWithDomain:@"TWIN.API" code:5 userInfo:@{NSLocalizedDescriptionKey: @"Could not create followed streams request URL."}]);
        }
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:components.URL
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:20.0];
    request.HTTPMethod = @"GET";
    [request setValue:self.clientID forHTTPHeaderField:@"Client-Id"];
    [request setValue:[NSString stringWithFormat:@"Bearer %@", self.accessToken] forHTTPHeaderField:@"Authorization"];

    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        if (error) {
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, error); });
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
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(items, jsonError); });
        }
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

    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        if (error) {
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, error); });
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

    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        if (error) {
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, error); });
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
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(items, jsonError); });
        }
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

    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
                                                                 completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        if (error) {
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, error); });
            }
            return;
        }

        NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
        if (httpResponse.statusCode < 200 || httpResponse.statusCode >= 300) {
            NSError *apiError = [NSError errorWithDomain:@"TWIN.API"
                                                    code:httpResponse.statusCode
                                                userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Twitch API returned HTTP %ld.", (long)httpResponse.statusCode]}];
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, apiError); });
            }
            return;
        }

        NSError *jsonError = nil;
        NSDictionary *payload = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:&jsonError];
        NSArray *items = [payload isKindOfClass:[NSDictionary class]] && [payload[@"data"] isKindOfClass:[NSArray class]] ? payload[@"data"] : nil;
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(items, jsonError); });
        }
    }];
    [task resume];
}

@end
