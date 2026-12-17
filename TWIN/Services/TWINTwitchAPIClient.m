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
