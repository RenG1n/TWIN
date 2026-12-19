#import "TWINLegacyTwitchEmbedBridge.h"

@interface TWINLegacyWeakScriptMessageHandler : NSObject <WKScriptMessageHandler>
@property (nonatomic, weak) id<WKScriptMessageHandler> delegate;
@end

@implementation TWINLegacyWeakScriptMessageHandler

- (void)userContentController:(WKUserContentController *)userContentController
       didReceiveScriptMessage:(WKScriptMessage *)message {
    [self.delegate userContentController:userContentController didReceiveScriptMessage:message];
}

@end

@interface TWINLegacyTwitchEmbedBridge ()
@property (nonatomic, weak) WKWebView *webView;
@property (nonatomic, strong) TWINLegacyWeakScriptMessageHandler *handler;
@end

@implementation TWINLegacyTwitchEmbedBridge

+ (BOOL)readEventFromScriptMessage:(WKScriptMessage *)message
                 currentGeneration:(NSUInteger)currentGeneration
                         eventName:(NSString * __autoreleasing *)eventName
                           payload:(NSDictionary * __autoreleasing *)payload {
    if (![message.name isEqualToString:@"twinPlayer"] ||
        ![message.body isKindOfClass:[NSDictionary class]]) return NO;

    NSDictionary *candidate = (NSDictionary *)message.body;
    id rawEvent = candidate[@"event"];
    id rawGeneration = candidate[@"generation"];
    if (![rawEvent isKindOfClass:[NSString class]] ||
        [(NSString *)rawEvent length] == 0 ||
        ![rawGeneration isKindOfClass:[NSNumber class]] ||
        [(NSNumber *)rawGeneration unsignedIntegerValue] != currentGeneration) return NO;

    if (eventName) *eventName = [(NSString *)rawEvent copy];
    if (payload) *payload = candidate;
    return YES;
}

- (void)attachToWebView:(WKWebView *)webView delegate:(id<WKScriptMessageHandler>)delegate {
    if (!webView || !delegate) return;
    if (self.webView != webView) [self detachFromWebView];

    WKUserContentController *controller = webView.configuration.userContentController;
    [controller removeScriptMessageHandlerForName:@"twinPlayer"];

    TWINLegacyWeakScriptMessageHandler *handler = [[TWINLegacyWeakScriptMessageHandler alloc] init];
    handler.delegate = delegate;
    [controller addScriptMessageHandler:handler name:@"twinPlayer"];

    self.webView = webView;
    self.handler = handler;
}

- (void)detachFromWebView {
    WKWebView *webView = self.webView;
    if (webView) {
        [webView.configuration.userContentController removeScriptMessageHandlerForName:@"twinPlayer"];
    }
    self.handler.delegate = nil;
    self.handler = nil;
    self.webView = nil;
}

- (void)dealloc {
    [self detachFromWebView];
}

@end
