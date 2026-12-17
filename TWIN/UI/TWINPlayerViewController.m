#import "TWINPlayerViewController.h"
#import "TWINTheme.h"
#import <WebKit/WebKit.h>

@interface TWINPlayerViewController () <WKNavigationDelegate, WKUIDelegate>
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *externalButton;
@property (nonatomic, strong) UIButton *retryButton;
@property (nonatomic, strong) UIActivityIndicatorView *loadingIndicator;
@end

@implementation TWINPlayerViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = TWINColorBackground();
    [self buildPlayerInterface];
    [self loadChannelWhenAvailable];
}

- (void)buildPlayerInterface {
    UILabel *heading = [[UILabel alloc] initWithFrame:CGRectZero];
    heading.translatesAutoresizingMaskIntoConstraints = NO;
    heading.text = self.channelName.length > 0 ? self.channelName : @"Плеер";
    heading.font = [UIFont systemFontOfSize:20.0 weight:UIFontWeightBold];
    heading.textColor = TWINColorTextPrimary();
    heading.numberOfLines = 1;

    UIButton *backButton = [UIButton buttonWithType:UIButtonTypeSystem];
    backButton.translatesAutoresizingMaskIntoConstraints = NO;
    [backButton setTitle:@"‹" forState:UIControlStateNormal];
    [backButton setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
    backButton.titleLabel.font = [UIFont systemFontOfSize:34.0 weight:UIFontWeightRegular];
    [backButton addTarget:self action:@selector(goBack) forControlEvents:UIControlEventTouchUpInside];
    backButton.accessibilityLabel = @"Назад";

    UIView *videoSurface = [[UIView alloc] initWithFrame:CGRectZero];
    videoSurface.translatesAutoresizingMaskIntoConstraints = NO;
    videoSurface.backgroundColor = [UIColor blackColor];
    videoSurface.layer.cornerRadius = 12.0;
    videoSurface.layer.masksToBounds = YES;

    WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
    configuration.allowsInlineMediaPlayback = YES;
    configuration.allowsAirPlayForMediaPlayback = YES;
    configuration.allowsPictureInPictureMediaPlayback = YES;
    // Keep playback user-initiated on iOS 12 and avoid surprise audio on launch.
    configuration.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeAll;

    self.webView = [[WKWebView alloc] initWithFrame:CGRectZero configuration:configuration];
    self.webView.translatesAutoresizingMaskIntoConstraints = NO;
    self.webView.navigationDelegate = self;
    self.webView.UIDelegate = self;
    self.webView.opaque = NO;
    self.webView.backgroundColor = [UIColor blackColor];
    self.webView.scrollView.backgroundColor = [UIColor blackColor];
    self.webView.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [videoSurface addSubview:self.webView];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.text = @"Открой эфир. Воспроизведение запускается вручную на странице Twitch.";
    self.statusLabel.textColor = TWINColorTextSecondary();
    self.statusLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];

    self.loadingIndicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    self.loadingIndicator.translatesAutoresizingMaskIntoConstraints = NO;
    self.loadingIndicator.hidesWhenStopped = YES;

    self.retryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.retryButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.retryButton setTitle:@"Повторить загрузку" forState:UIControlStateNormal];
    [self.retryButton setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
    self.retryButton.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    [self.retryButton addTarget:self action:@selector(retryLoading) forControlEvents:UIControlEventTouchUpInside];
    self.retryButton.hidden = YES;

    self.externalButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.externalButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.externalButton setTitle:@"Открыть в Safari" forState:UIControlStateNormal];
    [self.externalButton setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
    self.externalButton.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    [self.externalButton addTarget:self action:@selector(openInSafari) forControlEvents:UIControlEventTouchUpInside];
    self.externalButton.hidden = YES;

    [self.view addSubview:heading];
    [self.view addSubview:backButton];
    [self.view addSubview:videoSurface];
    [self.view addSubview:self.statusLabel];
    [self.view addSubview:self.externalButton];
    [self.view addSubview:self.loadingIndicator];
    [self.view addSubview:self.retryButton];

    [NSLayoutConstraint activateConstraints:@[
        [backButton.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:2.0],
        [backButton.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:14.0],
        [backButton.widthAnchor constraintEqualToConstant:34.0],
        [backButton.heightAnchor constraintEqualToConstant:44.0],
        [heading.centerYAnchor constraintEqualToAnchor:backButton.centerYAnchor],
        [heading.leadingAnchor constraintEqualToAnchor:backButton.trailingAnchor constant:8.0],
        [heading.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-16.0],
        [videoSurface.topAnchor constraintEqualToAnchor:backButton.bottomAnchor constant:12.0],
        [videoSurface.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:10.0],
        [videoSurface.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-10.0],
        [videoSurface.heightAnchor constraintEqualToAnchor:videoSurface.widthAnchor multiplier:0.5625],
        [self.webView.topAnchor constraintEqualToAnchor:videoSurface.topAnchor],
        [self.webView.leadingAnchor constraintEqualToAnchor:videoSurface.leadingAnchor],
        [self.webView.trailingAnchor constraintEqualToAnchor:videoSurface.trailingAnchor],
        [self.webView.bottomAnchor constraintEqualToAnchor:videoSurface.bottomAnchor],
        [self.statusLabel.topAnchor constraintEqualToAnchor:videoSurface.bottomAnchor constant:14.0],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:videoSurface.leadingAnchor],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:videoSurface.trailingAnchor],
        [self.externalButton.topAnchor constraintEqualToAnchor:self.statusLabel.bottomAnchor constant:8.0],
        [self.externalButton.leadingAnchor constraintEqualToAnchor:videoSurface.leadingAnchor],
        [self.externalButton.bottomAnchor constraintLessThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-8.0],
        [self.loadingIndicator.centerYAnchor constraintEqualToAnchor:videoSurface.centerYAnchor],
        [self.loadingIndicator.centerXAnchor constraintEqualToAnchor:videoSurface.centerXAnchor],
        [self.retryButton.topAnchor constraintEqualToAnchor:self.externalButton.bottomAnchor constant:4.0],
        [self.retryButton.leadingAnchor constraintEqualToAnchor:videoSurface.leadingAnchor],
        [self.retryButton.bottomAnchor constraintLessThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-8.0]
    ]];
}

- (void)loadChannelWhenAvailable {
    NSString *login = [self.channelLogin stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"];
    if (login.length == 0 || [login rangeOfCharacterFromSet:[allowed invertedSet]].location != NSNotFound) {
        self.statusLabel.text = @"Не удалось определить имя канала. Вернись к списку эфиров и выбери канал ещё раз.";
        return;
    }

    NSString *urlString = [NSString stringWithFormat:@"https://m.twitch.tv/%@", login];
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        self.statusLabel.text = @"Некорректная ссылка на канал Twitch.";
        return;
    }

    self.externalButton.hidden = NO;
    self.retryButton.hidden = YES;
    self.statusLabel.text = @"Загрузка официальной мобильной страницы Twitch. Нажми Play на видео, чтобы начать эфир.";
    [self.loadingIndicator startAnimating];
    [self.webView loadRequest:[NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30.0]];
}

- (void)retryLoading {
    if (self.channelLogin.length == 0) return;
    self.retryButton.hidden = YES;
    self.statusLabel.text = @"Повторная загрузка Twitch…";
    [self.loadingIndicator startAnimating];
    [self.webView reload];
}

- (void)openInSafari {
    if (self.channelLogin.length == 0) {
        return;
    }
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://m.twitch.tv/%@", self.channelLogin]];
    if (url) {
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
    }
}

- (WKWebView *)webView:(WKWebView *)webView createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration
 forNavigationAction:(WKNavigationAction *)navigationAction windowFeatures:(WKWindowFeatures *)windowFeatures {
    // Reuse the existing view for Twitch popups to avoid extra web processes.
    if (navigationAction.targetFrame == nil && navigationAction.request.URL != nil) {
        [webView loadRequest:navigationAction.request];
    }
    return nil;
}

- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction
 decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    NSString *scheme = navigationAction.request.URL.scheme.lowercaseString;
    BOOL allowed = [scheme isEqualToString:@"https"] || [scheme isEqualToString:@"http"];
    decisionHandler(allowed ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}

- (void)webView:(WKWebView *)webView didStartProvisionalNavigation:(WKNavigation *)navigation {
    [self.loadingIndicator startAnimating];
    self.retryButton.hidden = YES;
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    [self.loadingIndicator stopAnimating];
    self.retryButton.hidden = YES;
    self.statusLabel.text = @"Страница Twitch загружена. Запусти эфир вручную внутри плеера.";
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (error.code == NSURLErrorCancelled) return;
    [self.loadingIndicator stopAnimating];
    self.statusLabel.text = [NSString stringWithFormat:@"Не удалось открыть Twitch: %@", error.localizedDescription ?: @"ошибка сети"];
    self.externalButton.hidden = NO;
    self.retryButton.hidden = NO;
}

- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (error.code == NSURLErrorCancelled) return;
    [self.loadingIndicator stopAnimating];
    self.statusLabel.text = [NSString stringWithFormat:@"Ошибка воспроизведения Twitch: %@", error.localizedDescription ?: @"ошибка"];
    self.externalButton.hidden = NO;
    self.retryButton.hidden = NO;
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    [self.loadingIndicator stopAnimating];
    self.statusLabel.text = @"Twitch перезапустил веб-плеер из-за нехватки памяти. Попробуй загрузить страницу ещё раз.";
    self.retryButton.hidden = NO;
}

- (void)goBack {
    [self.webView stopLoading];
    [self.navigationController popViewControllerAnimated:YES];
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAllButUpsideDown;
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (self.isMovingFromParentViewController) {
        [self.webView stopLoading];
        self.webView.navigationDelegate = nil;
        self.webView.UIDelegate = nil;
        [self.webView removeFromSuperview];
        self.webView = nil;
    }
}

@end
