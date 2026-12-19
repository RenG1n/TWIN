#import "TWINTwitchEmbedSession.h"
#import "TWINLegacyTwitchEmbedNavigationPolicy.h"

@interface TWINTwitchEmbedSession ()
@property (nonatomic, weak, readwrite) WKWebView *webView;
@property (nonatomic, strong, readwrite) WKNavigation *activeNavigation;
@property (nonatomic, assign) BOOL allowingInitialHTMLNavigation;
@end

@implementation TWINTwitchEmbedSession

- (instancetype)initWithWebView:(WKWebView *)webView delegate:(id<TWINTwitchEmbedSessionDelegate>)delegate {
    self = [super init];
    if (self) {
        _webView = webView;
        _delegate = delegate;
        webView.navigationDelegate = self;
        webView.UIDelegate = self;
    }
    return self;
}

- (void)loadRequest:(NSURLRequest *)request {
    WKWebView *webView = self.webView;
    if (!webView || !request.URL) return;
    self.allowingInitialHTMLNavigation = YES;
    self.activeNavigation = [webView loadRequest:request];
}

- (void)adoptNavigation:(WKNavigation *)navigation {
    self.activeNavigation = navigation;
    self.allowingInitialHTMLNavigation = NO;
}

- (BOOL)isCurrentNavigation:(WKNavigation *)navigation webView:(WKWebView *)webView {
    return webView != nil && webView == self.webView && navigation != nil && navigation == self.activeNavigation;
}

- (void)detach {
    WKWebView *webView = self.webView;
    if (webView.navigationDelegate == self) webView.navigationDelegate = nil;
    if (webView.UIDelegate == self) webView.UIDelegate = nil;
    self.activeNavigation = nil;
    self.allowingInitialHTMLNavigation = NO;
    self.delegate = nil;
    self.webView = nil;
}

- (WKWebView *)webView:(WKWebView *)webView createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration
 forNavigationAction:(WKNavigationAction *)navigationAction windowFeatures:(WKWindowFeatures *)windowFeatures {
    (void)webView; (void)configuration; (void)navigationAction; (void)windowFeatures;
    return nil;
}

- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction
 decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    if (webView != self.webView) {
        decisionHandler(WKNavigationActionPolicyCancel);
        return;
    }
    BOOL consumedInitialHTMLLoad = NO;
    WKNavigationActionPolicy policy = [TWINLegacyTwitchEmbedNavigationPolicy policyForNavigationAction:navigationAction
        allowingInitialHTMLLoad:self.allowingInitialHTMLNavigation
        consumedInitialHTMLLoad:&consumedInitialHTMLLoad];
    if (consumedInitialHTMLLoad) self.allowingInitialHTMLNavigation = NO;
    decisionHandler(policy);
}

- (void)webView:(WKWebView *)webView didStartProvisionalNavigation:(WKNavigation *)navigation {
    if (![self isCurrentNavigation:navigation webView:webView]) return;
    self.allowingInitialHTMLNavigation = NO;
    [self.delegate twitchEmbedSessionDidStartNavigation:self];
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    if (![self isCurrentNavigation:navigation webView:webView]) return;
    [self.delegate twitchEmbedSessionDidFinishNavigation:self];
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (![self isCurrentNavigation:navigation webView:webView] || error.code == NSURLErrorCancelled) return;
    self.activeNavigation = nil;
    self.allowingInitialHTMLNavigation = NO;
    [self.delegate twitchEmbedSession:self didFailProvisionalNavigationWithError:error];
}

- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (![self isCurrentNavigation:navigation webView:webView] || error.code == NSURLErrorCancelled) return;
    self.activeNavigation = nil;
    [self.delegate twitchEmbedSession:self didFailNavigationWithError:error];
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    if (webView != self.webView) return;
    self.activeNavigation = nil;
    self.allowingInitialHTMLNavigation = NO;
    [self.delegate twitchEmbedSessionWebContentProcessDidTerminate:self];
}

@end
