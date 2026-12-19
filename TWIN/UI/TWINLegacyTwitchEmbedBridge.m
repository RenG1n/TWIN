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
