#import "TWINPlayerViewController.h"
#import <math.h>

static void TWINRecordPlayerError(NSString *code, NSString *message) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableArray *history = [[defaults arrayForKey:@"TWINErrorHistory"] mutableCopy] ?: [NSMutableArray array];
    [history insertObject:@{@"code": code ?: @"TWIN-P000",
                            @"message": message ?: @"",
                            @"date": @([[NSDate date] timeIntervalSince1970])} atIndex:0];
    if (history.count > 100) [history removeObjectsInRange:NSMakeRange(100, history.count - 100)];
    [defaults setObject:history forKey:@"TWINErrorHistory"];
}

#import "TWINTheme.h"
#import "TWINRootTabBarController.h"
#import "TWINChatViewController.h"
#import "../Services/TWINEngine.h"
#import "../Services/TWINPlaybackSource.h"
#import "TWINEngineVideoView.h"
#import "TWINLegacyTwitchEmbedFactory.h"
#import "TWINLegacyTwitchEmbedBridge.h"
#import "TWINLegacyTwitchEmbedNavigationPolicy.h"
#import "TWINTwitchEmbedSession.h"
#import "../Services/TWINTwitchAPIClient.h"
#import <WebKit/WebKit.h>

@interface TWINPlayerViewController () <WKScriptMessageHandler, TWINEngineDelegate, TWINTwitchEmbedSessionDelegate>
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) TWINTwitchEmbedSession *embedSession;
@property (nonatomic, strong) UIView *playbackView;
@property (nonatomic, strong) TWINEngine *nativeEngine;
@property (nonatomic, strong) TWINPlaybackSource *playbackSource;
@property (nonatomic, strong) TWINEngineVideoView *nativeVideoView;
@property (nonatomic, copy) NSURL *authorizedHLSURL;
@property (nonatomic, assign) BOOL usesNativeHLS;
@property (nonatomic, assign) BOOL usesLegacyTwitchEmbed;
@property (nonatomic, strong) WKNavigation *activeNavigation;
@property (nonatomic, assign) BOOL allowingInitialHTMLNavigation;
@property (nonatomic, assign) NSUInteger vodRequestGeneration;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) NSLayoutConstraint *statusTopConstraint;
@property (nonatomic, strong) UIButton *retryButton;
@property (nonatomic, strong) UIActivityIndicatorView *loadingIndicator;
@property (nonatomic, strong) UIView *videoSurface;
@property (nonatomic, strong) UIView *fullscreenSurface;
@property (nonatomic, strong) UIView *controlPanel;
@property (nonatomic, strong) UIButton *fullscreenButton;
@property (nonatomic, strong) UIButton *miniPlayerButton;
@property (nonatomic, strong) UIButton *chatButton;
@property (nonatomic, strong) UIButton *vodButton;
@property (nonatomic, strong) UIButton *safariButton;
@property (nonatomic, strong) UIButton *playButton;
@property (nonatomic, strong) UIButton *settingsButton;
@property (nonatomic, strong) UISlider *timelineSlider;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, strong) UILabel *liveBadge;
@property (nonatomic, strong) NSTimer *playbackTimer;
@property (nonatomic, strong) TWINLegacyTwitchEmbedBridge *scriptMessageBridge;
@property (nonatomic, assign) BOOL playerReady;
@property (nonatomic, assign) BOOL fallbackMode;
@property (nonatomic, assign) BOOL playbackCommandInProgress;
@property (nonatomic, assign) NSUInteger playbackCommandGeneration;
@property (nonatomic, assign) NSUInteger playbackStateRequestGeneration;
@property (nonatomic, assign) NSUInteger timelineSeekGeneration;
@property (nonatomic, assign) NSUInteger playerLoadGeneration;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *webViewConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *controlPanelConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *controlPanelInternalConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *playButtonConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *fullscreenButtonConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *fullscreenButtonFullscreenConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *fullscreenPlayButtonConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *fullscreenConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *fullscreenControlConstraints;
@property (nonatomic, strong) NSLayoutConstraint *fullscreenWebViewWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *fullscreenWebViewHeightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *videoSurfaceWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *videoSurfaceAspectConstraint;
@property (nonatomic, assign) BOOL playerViewportBelowTwitchMinimum;
@property (nonatomic, assign, getter=isFullscreen) BOOL fullscreen;
@property (nonatomic, assign) BOOL retryButtonWasHidden;
@property (nonatomic, assign) BOOL isVOD;
@property (nonatomic, assign) BOOL isPlaying;
@property (nonatomic, assign) BOOL isSeeking;
@property (nonatomic, assign) NSTimeInterval playbackDuration;
@property (nonatomic, copy) NSString *videoID;
@property (nonatomic, copy) NSArray<NSString *> *availableQualities;
- (void)schedulePlaybackCommandTimeout:(NSUInteger)commandGeneration
                       playerGeneration:(NSUInteger)playerGeneration
                                webView:(WKWebView *)webView
                              operation:(NSString *)operation;
@end

@implementation TWINPlayerViewController

- (instancetype)init {
    self = [super init];
    if (self) {
        // A pushed player needs the full vertical viewport; the tab bar returns
        // when this controller is popped and the mini-player remains available.
        self.hidesBottomBarWhenPushed = YES;
    }
    return self;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];

    if (self.isFullscreen) return;

    // Fit the normal player to both axes. On iPhone 6 in landscape, width alone
    // would create a video taller than the space left for its controls and status.
    CGSize viewSize = self.view.bounds.size;
    if (self.videoSurfaceWidthConstraint && viewSize.width > 0.0 && viewSize.height > 0.0) {
        CGFloat availableWidth = MAX(1.0, viewSize.width - 20.0);
        CGFloat videoTop = MAX(0.0, CGRectGetMinY(self.videoSurface.frame));
        CGFloat statusHeight = 18.0;
        if (self.statusLabel) {
            CGFloat statusTextWidth = CGRectGetWidth(self.statusLabel.bounds);
            if (statusTextWidth <= 0.0) statusTextWidth = availableWidth;
            CGSize statusSize = [self.statusLabel sizeThatFits:CGSizeMake(statusTextWidth, CGFLOAT_MAX)];
            statusHeight = MIN(48.0, MAX(18.0, statusSize.height));
        }
        CGFloat reservedBottomHeight = 8.0 + 58.0 + 10.0 + statusHeight +
            8.0 + 36.0 + 8.0 + 36.0 + 8.0 +
            self.view.safeAreaInsets.bottom;
        CGFloat availableVideoHeight = MAX(1.0, viewSize.height - videoTop - reservedBottomHeight);
        CGFloat aspectRatio = self.usesNativeHLS ? (16.0 / 9.0) : (4.0 / 3.0);
        CGFloat fittedWidth = MIN(availableWidth, availableVideoHeight * aspectRatio);
        CGFloat targetConstant = fittedWidth - viewSize.width;
        if (fabs(self.videoSurfaceWidthConstraint.constant - targetConstant) > 0.5) {
            self.videoSurfaceWidthConstraint.constant = targetConstant;
        }
    }

    if (self.usesNativeHLS || !self.usesLegacyTwitchEmbed) return;
    CGSize viewportSize = self.videoSurface.bounds.size;
    BOOL belowTwitchMinimum = (viewportSize.width < 400.0 || viewportSize.height < 300.0);
    if (belowTwitchMinimum == self.playerViewportBelowTwitchMinimum) return;

    self.playerViewportBelowTwitchMinimum = belowTwitchMinimum;
    if (!self.playerReady || !self.statusLabel) return;

    if (belowTwitchMinimum) {
        self.statusLabel.text = @"Открой полноэкранный режим, чтобы увеличить видео Twitch.";
    } else if ([self.statusLabel.text isEqualToString:@"Открой полноэкранный режим, чтобы увеличить видео Twitch."]) {
        self.statusLabel.text = self.isPlaying ? @"Трансляция воспроизводится." : @"Плеер Twitch готов. Нажми Play для запуска эфира.";
    }
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = TWINColorBackground();
    if (!self.usesNativeHLS) {
        self.usesLegacyTwitchEmbed = (self.webView != nil) ||
            [[NSUserDefaults standardUserDefaults] boolForKey:@"TWINLegacyTwitchEmbedEnabled"];
    }
    BOOL restoringExistingWebView = (self.webView != nil);
    [self buildPlayerInterface];
    if (self.usesNativeHLS) {
        self.chatButton.hidden = YES;
        self.vodButton.hidden = YES;
        self.safariButton.hidden = YES;
        self.miniPlayerButton.hidden = YES;
        [self loadAuthorizedHLSStream];
    } else if (!restoringExistingWebView) {
        [self loadChannelWhenAvailable];
    }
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

    self.videoSurface = [[UIView alloc] initWithFrame:CGRectZero];
    self.videoSurface.translatesAutoresizingMaskIntoConstraints = NO;
    self.videoSurface.backgroundColor = [UIColor blackColor];
    self.videoSurface.layer.cornerRadius = 12.0;
    self.videoSurface.layer.masksToBounds = YES;

    if (self.usesNativeHLS) {
        if (!self.nativeEngine) self.nativeEngine = [[TWINEngine alloc] init];
        self.nativeEngine.delegate = self;
        self.nativeVideoView = [[TWINEngineVideoView alloc] initWithFrame:CGRectZero];
        self.nativeVideoView.translatesAutoresizingMaskIntoConstraints = NO;
        self.nativeVideoView.backgroundColor = [UIColor blackColor];
        self.playbackView = self.nativeVideoView;
        [self.videoSurface addSubview:self.playbackView];
    } else if (self.usesLegacyTwitchEmbed) {
        if (!self.webView) {
            self.webView = [TWINLegacyTwitchEmbedFactory newEmbedViewWithFrame:CGRectZero];
        }
        self.playbackView = self.webView;
        [self installPlayerScriptBridge];
        self.webView.translatesAutoresizingMaskIntoConstraints = NO;
        self.webView.scrollView.scrollEnabled = NO;
        self.webView.scrollView.showsHorizontalScrollIndicator = NO;
        self.webView.scrollView.showsVerticalScrollIndicator = NO;
        self.webView.scrollView.bounces = NO;
        self.webView.allowsBackForwardNavigationGestures = NO;
        self.webView.userInteractionEnabled = YES;
        self.embedSession = [[TWINTwitchEmbedSession alloc] initWithWebView:self.webView delegate:self];
        [self.embedSession adoptNavigation:self.activeNavigation];
        self.webView.opaque = NO;
        self.webView.backgroundColor = [UIColor blackColor];
        self.webView.scrollView.backgroundColor = [UIColor blackColor];
        self.webView.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        [self.videoSurface addSubview:self.playbackView];
    } else {
        // Native Twitch UI is intentionally independent from the legacy WebKit Embed.
        // AVPlayer can be used only when a supported, authorized media source exists.
        UIView *nativePlaceholder = [[UIView alloc] initWithFrame:CGRectZero];
        nativePlaceholder.translatesAutoresizingMaskIntoConstraints = NO;
        nativePlaceholder.backgroundColor = [UIColor blackColor];
        self.playbackView = nativePlaceholder;
        [self.videoSurface addSubview:nativePlaceholder];
    }

    self.controlPanel = [[UIView alloc] initWithFrame:CGRectZero];
    self.controlPanel.translatesAutoresizingMaskIntoConstraints = NO;
    self.controlPanel.backgroundColor = [UIColor clearColor];
    self.controlPanel.userInteractionEnabled = YES;
    [self.view addSubview:self.controlPanel];

    self.playButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.playButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.playButton setTitle:@"▶" forState:UIControlStateNormal];
    [self.playButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.playButton.titleLabel.font = [UIFont systemFontOfSize:35.0 weight:UIFontWeightSemibold];
    self.playButton.backgroundColor = UIColor.clearColor;
    self.playButton.contentEdgeInsets = UIEdgeInsetsMake(5.0, 9.0, 5.0, 9.0);
    self.playButton.accessibilityLabel = @"Воспроизвести";
    self.playButton.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.48];
    self.playButton.layer.cornerRadius = 32.0;
    self.playButton.layer.masksToBounds = YES;
    [self.playButton addTarget:self action:@selector(togglePlayback) forControlEvents:UIControlEventTouchUpInside];
    [self.videoSurface addSubview:self.playButton];

    self.settingsButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.settingsButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.settingsButton setTitle:@"⚙" forState:UIControlStateNormal];
    [self.settingsButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.settingsButton.titleLabel.font = [UIFont systemFontOfSize:23.0 weight:UIFontWeightMedium];
    self.settingsButton.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.48];
    self.settingsButton.layer.cornerRadius = 18.0;
    self.settingsButton.accessibilityLabel = @"Настройки качества видео";
    [self.settingsButton addTarget:self action:@selector(showQualitySettings) forControlEvents:UIControlEventTouchUpInside];
    [self.controlPanel addSubview:self.settingsButton];

    self.timeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.timeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.timeLabel.text = @"LIVE";
    self.timeLabel.textColor = [UIColor whiteColor];
    self.timeLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.0 weight:UIFontWeightMedium];
    self.timeLabel.textAlignment = NSTextAlignmentCenter;

    self.timelineSlider = [[UISlider alloc] initWithFrame:CGRectZero];
    self.timelineSlider.translatesAutoresizingMaskIntoConstraints = NO;
    self.timelineSlider.accessibilityLabel = @"Позиция записи";
    self.timelineSlider.accessibilityHint = @"Перемещай ползунок, чтобы выбрать момент записи. В прямом эфире перемотка недоступна.";
    self.timelineSlider.minimumValue = 0.0;
    self.timelineSlider.maximumValue = 1.0;
    self.timelineSlider.value = 0.0;
    self.timelineSlider.minimumTrackTintColor = TWINColorPurple();
    self.timelineSlider.maximumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.32];
    self.timelineSlider.thumbTintColor = [UIColor whiteColor];
    self.timelineSlider.continuous = YES;
    [self.timelineSlider addTarget:self action:@selector(timelineTouchBegan:) forControlEvents:UIControlEventTouchDown];
    [self.timelineSlider addTarget:self action:@selector(timelineValueChanged:) forControlEvents:UIControlEventValueChanged];
    [self.timelineSlider addTarget:self action:@selector(timelineTouchEnded:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];
    [self.timelineSlider addTarget:self action:@selector(timelineTouchCancelled:) forControlEvents:UIControlEventTouchCancel];

    self.fullscreenButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.fullscreenButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.fullscreenButton setTitle:@"⛶" forState:UIControlStateNormal];
    [self.fullscreenButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.fullscreenButton.titleLabel.font = [UIFont systemFontOfSize:24.0 weight:UIFontWeightMedium];
    self.fullscreenButton.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.58];
    self.fullscreenButton.layer.cornerRadius = 20.0;
    self.fullscreenButton.layer.masksToBounds = YES;
    self.fullscreenButton.accessibilityLabel = @"Развернуть интерфейс TWIN";
    self.fullscreenButton.accessibilityHint = @"Разворачивает видео на весь экран. На iOS 12 для поворота устройства используй системный автоповорот.";
    [self.fullscreenButton addTarget:self action:@selector(toggleFullscreen) forControlEvents:UIControlEventTouchUpInside];
    [self.videoSurface addSubview:self.fullscreenButton];

    [self.controlPanel addSubview:self.timeLabel];
    [self.controlPanel addSubview:self.timelineSlider];

    self.chatButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.chatButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.chatButton setTitle:@"Чат" forState:UIControlStateNormal];
    self.chatButton.accessibilityLabel = @"Открыть чат Twitch";
    self.chatButton.accessibilityHint = @"Открывает чат трансляции";
    [self.chatButton setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
    self.chatButton.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    [self.chatButton addTarget:self action:@selector(openChat) forControlEvents:UIControlEventTouchUpInside];

    self.vodButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.vodButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.vodButton setTitle:@"Записи канала" forState:UIControlStateNormal];
    self.vodButton.accessibilityLabel = @"Записи канала";
    self.vodButton.accessibilityHint = @"Показывает доступные записи трансляций";
    [self.vodButton setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
    self.vodButton.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    [self.vodButton addTarget:self action:@selector(openChannelVideos) forControlEvents:UIControlEventTouchUpInside];

    self.safariButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.safariButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.safariButton setTitle:@"↗ Twitch" forState:UIControlStateNormal];
    [self.safariButton setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
    self.safariButton.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    self.safariButton.accessibilityLabel = @"Открыть официальный Twitch";
    self.safariButton.accessibilityHint = @"Открывает страницу трансляции в системном браузере Safari";
    [self.safariButton addTarget:self action:@selector(openOfficialTwitchInSafari) forControlEvents:UIControlEventTouchUpInside];

    self.miniPlayerButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.miniPlayerButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.miniPlayerButton setTitle:@"⌄" forState:UIControlStateNormal];
    [self.miniPlayerButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.miniPlayerButton.titleLabel.font = [UIFont systemFontOfSize:24.0 weight:UIFontWeightMedium];
    self.miniPlayerButton.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.58];
    self.miniPlayerButton.layer.cornerRadius = 17.0;
    self.miniPlayerButton.accessibilityLabel = @"Свернуть в мини-плеер";
    [self.miniPlayerButton addTarget:self action:@selector(minimizePlayer) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.miniPlayerButton];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    // Keep long network/player errors from pushing the action row off-screen.
    // VoiceOver can still read the complete label text when the visual text is truncated.
    self.statusLabel.numberOfLines = 3;
    self.statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.statusLabel.text = @"Открой эфир и нажми Play. Качество настраивается через ⚙.";
    self.statusLabel.textColor = TWINColorTextSecondary();
    self.statusLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];

    self.loadingIndicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    self.loadingIndicator.translatesAutoresizingMaskIntoConstraints = NO;
    self.loadingIndicator.hidesWhenStopped = YES;

    self.retryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.retryButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.retryButton setTitle:@"Повторить загрузку" forState:UIControlStateNormal];
    self.retryButton.accessibilityLabel = @"Повторить загрузку плеера";
    [self.retryButton setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
    self.retryButton.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    [self.retryButton addTarget:self action:@selector(retryLoading) forControlEvents:UIControlEventTouchUpInside];
    self.retryButton.hidden = YES;


    [self.view addSubview:heading];
    [self.view addSubview:backButton];
    [self.view addSubview:self.videoSurface];
    [self.view addSubview:self.controlPanel];
    [self.view addSubview:self.statusLabel];
    [self.view addSubview:self.chatButton];
    [self.view addSubview:self.vodButton];
    [self.view addSubview:self.safariButton];
    [self.view addSubview:self.loadingIndicator];
    [self.view addSubview:self.retryButton];

    self.statusTopConstraint = [self.statusLabel.topAnchor constraintEqualToAnchor:self.controlPanel.bottomAnchor constant:10.0];

    [NSLayoutConstraint activateConstraints:@[
        [backButton.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:2.0],
        [backButton.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:14.0],
        [backButton.widthAnchor constraintEqualToConstant:34.0],
        [backButton.heightAnchor constraintEqualToConstant:44.0],
        [heading.centerYAnchor constraintEqualToAnchor:backButton.centerYAnchor],
        [heading.leadingAnchor constraintEqualToAnchor:backButton.trailingAnchor constant:8.0],
        [heading.trailingAnchor constraintLessThanOrEqualToAnchor:self.miniPlayerButton.leadingAnchor constant:-8.0],
        [self.miniPlayerButton.centerYAnchor constraintEqualToAnchor:backButton.centerYAnchor],
        [self.miniPlayerButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-14.0],
        [self.miniPlayerButton.widthAnchor constraintEqualToConstant:38.0],
        [self.miniPlayerButton.heightAnchor constraintEqualToConstant:38.0],
        [self.videoSurface.topAnchor constraintEqualToAnchor:backButton.bottomAnchor constant:12.0],
        [self.videoSurface.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        self.statusTopConstraint,
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:self.videoSurface.leadingAnchor],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:self.videoSurface.trailingAnchor],
        [self.chatButton.topAnchor constraintEqualToAnchor:self.statusLabel.bottomAnchor constant:8.0],
        [self.chatButton.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:14.0],
        [self.chatButton.widthAnchor constraintEqualToConstant:68.0],
        [self.chatButton.heightAnchor constraintEqualToConstant:36.0],
        [self.vodButton.centerYAnchor constraintEqualToAnchor:self.chatButton.centerYAnchor],
        [self.vodButton.leadingAnchor constraintEqualToAnchor:self.chatButton.trailingAnchor constant:8.0],
        [self.vodButton.widthAnchor constraintEqualToConstant:124.0],
        [self.vodButton.heightAnchor constraintEqualToConstant:36.0],
        [self.safariButton.centerYAnchor constraintEqualToAnchor:self.chatButton.centerYAnchor],
        [self.safariButton.leadingAnchor constraintEqualToAnchor:self.vodButton.trailingAnchor constant:8.0],
        [self.safariButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-14.0],
        [self.safariButton.heightAnchor constraintEqualToConstant:36.0],
        [self.retryButton.topAnchor constraintEqualToAnchor:self.chatButton.bottomAnchor constant:8.0],
        [self.retryButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [self.retryButton.heightAnchor constraintEqualToConstant:36.0],
        [self.loadingIndicator.centerYAnchor constraintEqualToAnchor:self.videoSurface.centerYAnchor],
        [self.loadingIndicator.centerXAnchor constraintEqualToAnchor:self.videoSurface.centerXAnchor]
    ]];

    // Fit the video viewport to the actual device width. iPhone 6 is narrower than
    // Twitch's desktop embed minimum, so never force a 400pt surface off-screen.
    // Twitch's official embed requires a 400x300 viewport. Keep that real size
    // even on the 375pt-wide iPhone 6; landscape/fullscreen can show it in full.
    self.videoSurfaceWidthConstraint = [self.videoSurface.widthAnchor constraintEqualToAnchor:self.view.widthAnchor constant:-20.0];
    self.videoSurfaceWidthConstraint.priority = UILayoutPriorityRequired;
    self.videoSurfaceWidthConstraint.active = YES;
    self.videoSurfaceAspectConstraint = [self.videoSurface.heightAnchor constraintEqualToAnchor:self.videoSurface.widthAnchor multiplier:(self.usesNativeHLS ? (9.0 / 16.0) : (3.0 / 4.0))];
    self.videoSurfaceAspectConstraint.priority = UILayoutPriorityDefaultHigh;
    self.videoSurfaceAspectConstraint.active = YES;

    self.webViewConstraints = @[
        [self.playbackView.topAnchor constraintEqualToAnchor:self.videoSurface.topAnchor],
        [self.playbackView.leadingAnchor constraintEqualToAnchor:self.videoSurface.leadingAnchor],
        [self.playbackView.trailingAnchor constraintEqualToAnchor:self.videoSurface.trailingAnchor],
        [self.playbackView.bottomAnchor constraintEqualToAnchor:self.videoSurface.bottomAnchor]
    ];
    self.controlPanelConstraints = @[
        [self.controlPanel.topAnchor constraintEqualToAnchor:self.videoSurface.bottomAnchor constant:8.0],
        [self.controlPanel.leadingAnchor constraintEqualToAnchor:self.videoSurface.leadingAnchor],
        [self.controlPanel.trailingAnchor constraintEqualToAnchor:self.videoSurface.trailingAnchor],
        [self.controlPanel.heightAnchor constraintEqualToConstant:58.0]
    ];
    self.controlPanelInternalConstraints = @[
        [self.timeLabel.leadingAnchor constraintEqualToAnchor:self.controlPanel.leadingAnchor constant:4.0],
        [self.timeLabel.centerYAnchor constraintEqualToAnchor:self.controlPanel.centerYAnchor],
        [self.timeLabel.widthAnchor constraintEqualToConstant:54.0],
        [self.timelineSlider.leadingAnchor constraintEqualToAnchor:self.timeLabel.trailingAnchor constant:5.0],
        [self.timelineSlider.trailingAnchor constraintEqualToAnchor:self.settingsButton.leadingAnchor constant:-5.0],
        [self.timelineSlider.centerYAnchor constraintEqualToAnchor:self.controlPanel.centerYAnchor],
        [self.settingsButton.trailingAnchor constraintEqualToAnchor:self.controlPanel.trailingAnchor constant:-5.0],
        [self.settingsButton.centerYAnchor constraintEqualToAnchor:self.controlPanel.centerYAnchor],
        [self.settingsButton.widthAnchor constraintEqualToConstant:30.0],
        [self.settingsButton.heightAnchor constraintEqualToConstant:34.0]
    ];
    self.playButtonConstraints = @[
        [self.playButton.centerXAnchor constraintEqualToAnchor:self.videoSurface.centerXAnchor],
        [self.playButton.centerYAnchor constraintEqualToAnchor:self.videoSurface.centerYAnchor],
        [self.playButton.widthAnchor constraintEqualToConstant:64.0],
        [self.playButton.heightAnchor constraintEqualToConstant:64.0]
    ];
    self.fullscreenButtonConstraints = @[
        [self.fullscreenButton.trailingAnchor constraintEqualToAnchor:self.videoSurface.trailingAnchor constant:-8.0],
        [self.fullscreenButton.bottomAnchor constraintEqualToAnchor:self.videoSurface.bottomAnchor constant:-8.0],
        [self.fullscreenButton.widthAnchor constraintEqualToConstant:40.0],
        [self.fullscreenButton.heightAnchor constraintEqualToConstant:40.0]
    ];
    [NSLayoutConstraint activateConstraints:self.webViewConstraints];
    [NSLayoutConstraint activateConstraints:self.controlPanelConstraints];
    [NSLayoutConstraint activateConstraints:self.controlPanelInternalConstraints];
    [NSLayoutConstraint activateConstraints:self.playButtonConstraints];
    [NSLayoutConstraint activateConstraints:self.fullscreenButtonConstraints];
}

- (void)setRetryButtonHidden:(BOOL)hidden {
    if (!self.retryButton) return;

    if (self.isFullscreen) {
        // The retry button lives below the fullscreen overlay. Keep it hidden
        // while fullscreen is active, but remember the latest requested state
        // so an error received in fullscreen is visible after exiting.
        self.retryButtonWasHidden = hidden;
        self.retryButton.hidden = YES;
        return;
    }

    self.retryButton.hidden = hidden;
}

- (void)toggleFullscreen {
    if (!self.usesNativeHLS && !self.usesLegacyTwitchEmbed) return;
    if (!self.isFullscreen) {
        self.retryButtonWasHidden = self.retryButton.hidden;
        self.fullscreen = YES;
        [NSLayoutConstraint deactivateConstraints:self.webViewConstraints];
        [NSLayoutConstraint deactivateConstraints:self.controlPanelConstraints];
        [self.playbackView removeFromSuperview];
        [self.controlPanel removeFromSuperview];
        [self.playButton removeFromSuperview];
        [NSLayoutConstraint deactivateConstraints:self.playButtonConstraints];
        [NSLayoutConstraint deactivateConstraints:self.fullscreenButtonConstraints];
        [self.fullscreenButton removeFromSuperview];

        self.fullscreenSurface = [[UIView alloc] initWithFrame:CGRectZero];
        self.fullscreenSurface.translatesAutoresizingMaskIntoConstraints = NO;
        self.fullscreenSurface.backgroundColor = [UIColor blackColor];
        [self.view addSubview:self.fullscreenSurface];
        [self.fullscreenSurface addSubview:self.playbackView];
        [self.fullscreenSurface addSubview:self.controlPanel];
        [self.fullscreenSurface addSubview:self.playButton];
        [self.fullscreenSurface addSubview:self.fullscreenButton];

        CGSize fullscreenPlayerSize = [self fullscreenPlayerSizeForContainerSize:self.view.bounds.size];
        self.fullscreenWebViewWidthConstraint = [self.playbackView.widthAnchor constraintEqualToConstant:fullscreenPlayerSize.width];
        self.fullscreenWebViewHeightConstraint = [self.playbackView.heightAnchor constraintEqualToConstant:fullscreenPlayerSize.height];
        self.fullscreenConstraints = @[
            [self.fullscreenSurface.topAnchor constraintEqualToAnchor:self.view.topAnchor],
            [self.fullscreenSurface.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
            [self.fullscreenSurface.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
            [self.fullscreenSurface.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
            [self.playbackView.centerXAnchor constraintEqualToAnchor:self.fullscreenSurface.centerXAnchor],
            [self.playbackView.centerYAnchor constraintEqualToAnchor:self.fullscreenSurface.centerYAnchor constant:-29.0],
            self.fullscreenWebViewWidthConstraint,
            self.fullscreenWebViewHeightConstraint
        ];
        self.fullscreenControlConstraints = @[
            [self.controlPanel.topAnchor constraintEqualToAnchor:self.playbackView.bottomAnchor constant:0.0],
            [self.controlPanel.leadingAnchor constraintEqualToAnchor:self.fullscreenSurface.leadingAnchor constant:8.0],
            [self.controlPanel.trailingAnchor constraintEqualToAnchor:self.fullscreenSurface.trailingAnchor constant:-8.0],
            [self.controlPanel.heightAnchor constraintEqualToConstant:58.0]
        ];
        self.fullscreenPlayButtonConstraints = @[
            [self.playButton.centerXAnchor constraintEqualToAnchor:self.playbackView.centerXAnchor],
            [self.playButton.centerYAnchor constraintEqualToAnchor:self.playbackView.centerYAnchor],
            [self.playButton.widthAnchor constraintEqualToConstant:64.0],
            [self.playButton.heightAnchor constraintEqualToConstant:64.0]
        ];
        self.fullscreenButtonFullscreenConstraints = @[
            [self.fullscreenButton.trailingAnchor constraintEqualToAnchor:self.playbackView.trailingAnchor constant:-8.0],
            [self.fullscreenButton.bottomAnchor constraintEqualToAnchor:self.playbackView.bottomAnchor constant:-8.0],
            [self.fullscreenButton.widthAnchor constraintEqualToConstant:40.0],
            [self.fullscreenButton.heightAnchor constraintEqualToConstant:40.0]
        ];
        [NSLayoutConstraint activateConstraints:self.fullscreenConstraints];
        [NSLayoutConstraint activateConstraints:self.fullscreenControlConstraints];
        [NSLayoutConstraint activateConstraints:self.fullscreenPlayButtonConstraints];
        [NSLayoutConstraint activateConstraints:self.fullscreenButtonFullscreenConstraints];
        self.fullscreenSurface.layer.zPosition = 1000.0;
        self.view.backgroundColor = [UIColor blackColor];
        self.statusLabel.hidden = YES;
        self.miniPlayerButton.hidden = YES;
        self.chatButton.hidden = YES;
        self.vodButton.hidden = YES;
        self.safariButton.hidden = YES;
        self.retryButton.hidden = YES;
        self.loadingIndicator.hidden = YES;
    } else {
        self.fullscreen = NO;
        [NSLayoutConstraint deactivateConstraints:self.fullscreenConstraints];
        [NSLayoutConstraint deactivateConstraints:self.fullscreenControlConstraints];
        [NSLayoutConstraint deactivateConstraints:self.fullscreenPlayButtonConstraints];
        [NSLayoutConstraint deactivateConstraints:self.fullscreenButtonFullscreenConstraints];
        [self.playbackView removeFromSuperview];
        [self.controlPanel removeFromSuperview];
        [self.fullscreenSurface removeFromSuperview];
        self.fullscreenSurface = nil;

        [self.videoSurface addSubview:self.playbackView];
        [self.videoSurface addSubview:self.playButton];
        [self.videoSurface addSubview:self.fullscreenButton];
        [self.view addSubview:self.controlPanel];
        [NSLayoutConstraint activateConstraints:self.webViewConstraints];
        [NSLayoutConstraint activateConstraints:self.controlPanelConstraints];
        [NSLayoutConstraint activateConstraints:self.playButtonConstraints];
        [NSLayoutConstraint activateConstraints:self.fullscreenButtonConstraints];
        self.view.backgroundColor = TWINColorBackground();
        self.statusLabel.hidden = NO;
        self.miniPlayerButton.hidden = NO;
        self.chatButton.hidden = self.usesNativeHLS;
        self.vodButton.hidden = self.usesNativeHLS;
        self.safariButton.hidden = self.usesNativeHLS;
        self.retryButton.hidden = self.retryButtonWasHidden;
        self.loadingIndicator.hidden = !self.loadingIndicator.isAnimating;
    }
    if (!self.isFullscreen) {
        self.fullscreenWebViewWidthConstraint = nil;
        self.fullscreenWebViewHeightConstraint = nil;
    }
    self.fullscreenButton.accessibilityLabel = self.isFullscreen
        ? @"Свернуть интерфейс TWIN"
        : @"Развернуть интерфейс TWIN";
    self.fullscreenButton.accessibilityHint = self.isFullscreen
        ? @"Возвращает плеер к обычному экрану TWIN."
        : @"Разворачивает плеер TWIN. На iOS 12 включи автоповорот и поверни iPhone в альбомную ориентацию.";
    [self setNeedsStatusBarAppearanceUpdate];
    [self.view setNeedsLayout];
    [UIViewController attemptRotationToDeviceOrientation];
}

- (CGSize)fullscreenPlayerSizeForContainerSize:(CGSize)containerSize {
    if (self.usesNativeHLS) {
        CGFloat availableWidth = MAX(1.0, containerSize.width - 16.0);
        CGFloat availableHeight = MAX(1.0, containerSize.height - 58.0);
        CGFloat width = MIN(availableWidth, availableHeight * (16.0 / 9.0));
        return CGSizeMake(width, width * (9.0 / 16.0));
    }
    // Twitch's intrinsic embed viewport is 4:3 (400x300 CSS px).
    // The hosted page preserves that internal size and scales its presentation
    // to the available WKWebView viewport, so the outer layout stays on-screen.
    CGFloat availableWidth = MAX(1.0, containerSize.width - 16.0);
    CGFloat availableHeight = MAX(1.0, containerSize.height - 58.0);
    CGFloat width = MIN(availableWidth, availableHeight * (4.0 / 3.0));
    CGFloat height = width * (3.0 / 4.0);
    return CGSizeMake(width, height);
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    if (!self.isFullscreen) return;

    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        CGSize target = [self fullscreenPlayerSizeForContainerSize:size];
        self.fullscreenWebViewWidthConstraint.constant = target.width;
        self.fullscreenWebViewHeightConstraint.constant = target.height;
        [self.view layoutIfNeeded];
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        CGSize target = [self fullscreenPlayerSizeForContainerSize:self.view.bounds.size];
        self.fullscreenWebViewWidthConstraint.constant = target.width;
        self.fullscreenWebViewHeightConstraint.constant = target.height;
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
    }];
}

- (NSString *)formattedTime:(NSTimeInterval)time {
    NSInteger total = MAX(0, (NSInteger)floor(time));
    NSInteger hours = total / 3600;
    NSInteger minutes = (total % 3600) / 60;
    NSInteger seconds = total % 60;
    if (hours > 0) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)hours, (long)minutes, (long)seconds];
    return [NSString stringWithFormat:@"%ld:%02ld", (long)minutes, (long)seconds];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self.playbackTimer invalidate];
    self.playbackTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(refreshPlaybackState) userInfo:nil repeats:YES];
    [self refreshPlaybackState];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.playbackTimer invalidate];
    self.playbackTimer = nil;
    self.timelineSeekGeneration += 1;
    self.isSeeking = NO;

    // A WebKit command callback may be discarded while another screen is
    // presented. Release the control lock now; the next appearance polls state.
    if (self.playbackCommandInProgress) {
        self.playbackCommandGeneration += 1;
        self.playbackCommandInProgress = NO;
        self.playButton.enabled = YES;
    }
}

- (void)installPlayerScriptBridge {
    if (!self.webView) return;
    if (!self.scriptMessageBridge) self.scriptMessageBridge = [[TWINLegacyTwitchEmbedBridge alloc] init];
    [self.scriptMessageBridge attachToWebView:self.webView delegate:self];
}

- (void)removePlayerScriptBridge {
    [self.scriptMessageBridge detachFromWebView];
    self.scriptMessageBridge = nil;
}

- (void)invalidatePendingPlaybackCommand {
    if (!self.playbackCommandInProgress) return;
    self.playbackCommandGeneration += 1;
    self.playbackCommandInProgress = NO;
    self.playButton.enabled = YES;
}

- (void)userContentController:(WKUserContentController *)userContentController didReceiveScriptMessage:(WKScriptMessage *)message {
    NSString *event = nil;
    NSDictionary *payload = nil;
    if (![TWINLegacyTwitchEmbedBridge readEventFromScriptMessage:message
                                               currentGeneration:self.playerLoadGeneration
                                                       eventName:&event
                                                         payload:&payload]) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.isViewLoaded || !self.view.window || ![event isKindOfClass:[NSString class]]) return;
        if ([event isEqualToString:@"SCRIPT_LOADING"]) {
            [self.loadingIndicator startAnimating];
            self.statusLabel.text = [payload[@"message"] isKindOfClass:[NSString class]] ? payload[@"message"] : @"Загружаем библиотеку Twitch…";
        } else if ([event isEqualToString:@"SCRIPT_RETRY"]) {
            [self.loadingIndicator startAnimating];
            self.statusLabel.text = [payload[@"message"] isKindOfClass:[NSString class]] ? payload[@"message"] : @"Повторяем загрузку Twitch Embed…";
        } else if ([event isEqualToString:@"SCRIPT_LOADED"]) {
            if (!self.playerReady) self.statusLabel.text = @"Библиотека Twitch загружена. Создаём видеоплеер…";
        } else if ([event isEqualToString:@"LAYOUT_SMALL"]) {
            self.playerViewportBelowTwitchMinimum = YES;
            self.statusLabel.text = @"Открой полноэкранный режим, чтобы увеличить видео Twitch.";
        } else if ([event isEqualToString:@"LAYOUT_OK"]) {
            self.playerViewportBelowTwitchMinimum = NO;
            if (self.playerReady) {
                self.statusLabel.text = self.isPlaying ? @"Трансляция воспроизводится." : @"Плеер Twitch готов. Нажми Play для запуска эфира.";
            }
        } else if ([event isEqualToString:@"WRAPPER_VERSION"]) {
            NSString *version = [payload[@"wrapperVersion"] isKindOfClass:[NSString class]] ? payload[@"wrapperVersion"] : [payload[@"message"] isKindOfClass:[NSString class]] ? payload[@"message"] : @"unknown";
            self.statusLabel.accessibilityValue = [NSString stringWithFormat:@"TWIN wrapper %@", version];
        } else if ([event isEqualToString:@"PLAYER_UNSUPPORTED"]) {
            NSString *detail = [payload[@"message"] isKindOfClass:[NSString class]] ? payload[@"message"] : @"Неизвестные возможности WebKit";
            TWINRecordPlayerError(@"TWIN-P011", detail);
            self.playerReady = NO;
            [self.loadingIndicator stopAnimating];
            self.statusLabel.text = @"Этот WebKit не поддерживает необходимые возможности Twitch Embed. Открой трансляцию в Twitch или Safari.";
            self.statusLabel.accessibilityLabel = detail;
            [self setRetryButtonHidden:NO];
        } else if ([event isEqualToString:@"JS_ERROR"]) {
            NSString *detail = [payload[@"message"] isKindOfClass:[NSString class]] ? payload[@"message"] : @"JavaScript error";
            TWINRecordPlayerError(@"TWIN-P010", detail);
            self.statusLabel.text = [NSString stringWithFormat:@"Ошибка JavaScript плеера: %@", detail];
        } else if ([event isEqualToString:@"PLAYER_READY_NO_PLAYING"]) {
            [self.loadingIndicator stopAnimating];
            self.statusLabel.text = @"Плеер загрузился, но видео не запустилось. Нажми Play внутри Twitch или открой трансляцию в Twitch.";
            TWINRecordPlayerError(@"TWIN-P012", @"Embed sent READY but did not report PLAYING after the initial wait.");
            [self setRetryButtonHidden:NO];
        } else if ([event isEqualToString:@"READY"]) {
            self.playerReady = YES;
            self.fallbackMode = NO;
            [self applyFallbackUI:NO];
            [self setRetryButtonHidden:YES];
            self.statusLabel.text = self.playerViewportBelowTwitchMinimum
                ? @"Открой полноэкранный режим, чтобы увеличить видео Twitch."
                : @"Плеер Twitch готов. Нажми Play для запуска эфира.";
            [self.loadingIndicator stopAnimating];
            [self.playButton setTitle:(self.isPlaying ? @"■" : @"▶") forState:UIControlStateNormal];
            self.playButton.accessibilityLabel = self.isPlaying ? @"Остановить трансляцию" : @"Воспроизвести";
            self.playButton.enabled = YES;
        } else if ([event isEqualToString:@"PLAY"]) {
            [self invalidatePendingPlaybackCommand];
            self.statusLabel.text = @"Twitch принял команду Play. Ожидаем подтверждение PLAYING…";
        } else if ([event isEqualToString:@"PLAYING"]) {
            [self invalidatePendingPlaybackCommand];
            self.isPlaying = YES;
            self.playButton.enabled = YES;
            [self.playButton setTitle:@"■" forState:UIControlStateNormal];
            self.playButton.accessibilityLabel = @"Остановить трансляцию";
            if ([event isEqualToString:@"PLAYING"]) {
                [self.loadingIndicator stopAnimating];
                self.statusLabel.text = self.playerViewportBelowTwitchMinimum
                    ? @"Открой полноэкранный режим, чтобы увеличить видео Twitch."
                    : @"Трансляция воспроизводится.";
            }
        } else if ([event isEqualToString:@"PAUSE"] || [event isEqualToString:@"ENDED"]) {
            [self invalidatePendingPlaybackCommand];
            self.isPlaying = NO;
            self.playButton.enabled = YES;
            [self.playButton setTitle:@"▶" forState:UIControlStateNormal];
            self.playButton.accessibilityLabel = @"Воспроизвести";
            if ([event isEqualToString:@"ENDED"]) self.statusLabel.text = @"Запись завершена.";
        } else if ([event isEqualToString:@"OFFLINE"]) {
            [self invalidatePendingPlaybackCommand];
            self.isPlaying = NO;
            [self.loadingIndicator stopAnimating];
            [self.playButton setTitle:@"▶" forState:UIControlStateNormal];
            self.playButton.accessibilityLabel = @"Воспроизвести";
            self.statusLabel.text = @"Этот канал сейчас не в эфире.";
        } else if ([event isEqualToString:@"ONLINE"]) {
            self.statusLabel.text = @"Канал вышел в эфир. Нажми Play.";
        } else if ([event isEqualToString:@"PLAYBACK_BLOCKED"]) {
            [self invalidatePendingPlaybackCommand];
            TWINRecordPlayerError(@"TWIN-P006", @"Twitch заблокировал программный запуск видео. Требуется ручное нажатие Play.");
            self.isPlaying = NO;
            [self.loadingIndicator stopAnimating];
            self.playButton.enabled = YES;
            [self.playButton setTitle:@"▶" forState:UIControlStateNormal];
            self.playButton.accessibilityLabel = @"Воспроизвести";
            self.statusLabel.text = @"Twitch заблокировал программный запуск. Попробуй нажать Play в самом плеере Twitch.";
        } else if ([event isEqualToString:@"PLAYER_FALLBACK_LOADING"]) {
            [self invalidatePendingPlaybackCommand];
            self.playerReady = NO;
            self.playButton.hidden = YES;
            [self.loadingIndicator startAnimating];
            self.statusLabel.text = @"Не удалось загрузить API Twitch. Открываем резервный плеер…";
            [self setRetryButtonHidden:YES];
        } else if ([event isEqualToString:@"PLAYER_FALLBACK_DOCUMENT_LOADED"]) {
            [self invalidatePendingPlaybackCommand];
            self.playerReady = NO;
            self.fallbackMode = YES;
            self.isPlaying = NO;
            [self applyFallbackUI:YES];
            [self.loadingIndicator stopAnimating];
            [self setRetryButtonHidden:NO];
            [self.retryButton setTitle:@"Повторить подключение" forState:UIControlStateNormal];
            self.statusLabel.text = @"Документ Twitch iframe загружен, воспроизведение не подтверждено. Нажми Play внутри видео. Если эфир не начнётся, открой его в Twitch или Safari.";
        } else if ([event isEqualToString:@"PLAYER_FALLBACK_TIMEOUT"] || [event isEqualToString:@"PLAYER_FALLBACK_ERROR"]) {
            [self invalidatePendingPlaybackCommand];
            NSString *detail = [payload[@"message"] isKindOfClass:[NSString class]] ? payload[@"message"] : @"резервный видеоплеер недоступен";
            TWINRecordPlayerError(@"TWIN-P007", detail);
            self.fallbackMode = YES;
            [self applyFallbackUI:YES];
            [self.loadingIndicator stopAnimating];
            self.statusLabel.text = [NSString stringWithFormat:@"Резервный iframe Twitch не загрузился: %@. Повтори подключение.", detail];
            [self.retryButton setTitle:@"Повторить подключение" forState:UIControlStateNormal];
            [self setRetryButtonHidden:NO];
        } else if ([event isEqualToString:@"PAGE_ERROR"] || [event isEqualToString:@"PLAYER_ERROR"]) {
            [self invalidatePendingPlaybackCommand];
            NSString *detail = [payload[@"message"] isKindOfClass:[NSString class]] ? payload[@"message"] : @"неизвестная ошибка";
            TWINRecordPlayerError([event isEqualToString:@"PAGE_ERROR"] ? @"TWIN-P001" : @"TWIN-P002", detail);
            self.playerReady = NO;
            [self.loadingIndicator stopAnimating];
            self.statusLabel.text = [NSString stringWithFormat:@"Не удалось запустить плеер Twitch: %@", detail];
            [self setRetryButtonHidden:NO];
        }
    });
}

- (BOOL)isCurrentPlayerGeneration:(NSUInteger)generation webView:(WKWebView *)webView {
    return webView != nil && self.playerLoadGeneration == generation && self.webView == webView &&
        self.isViewLoaded && self.view.window != nil;
}

- (void)refreshPlaybackState {
    if (self.usesNativeHLS) {
        if (!self.nativeEngine || !self.isViewLoaded || !self.view.window) return;
        self.isPlaying = self.nativeEngine.playbackRequested;
        [self updateNativeTimelineControlsForState:self.nativeEngine.state];
        return;
    }
    if (!self.webView || !self.isViewLoaded || !self.view.window) return;
    NSUInteger stateGeneration = self.playerLoadGeneration;
    NSUInteger stateRequestGeneration = ++self.playbackStateRequestGeneration;
    __weak WKWebView *weakWebView = self.webView;
    NSString *script = @"(function(){var p=window.twinPlayer;if(!p||!window.twinPlayerReady)return null;var live=!!p.getChannel();var d=live?0:Number(p.getDuration()||0);return {paused:!!p.isPaused(),live:live,duration:d,current:live?0:Number(p.getCurrentTime()||0),qualities:p.getQualities()||[],quality:p.getQuality()||''};})()";
    __weak typeof(self) weakSelf = self;
    [self.webView evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (![self isCurrentPlayerGeneration:stateGeneration webView:weakWebView] ||
            self.playbackStateRequestGeneration != stateRequestGeneration) return;
        if (error) {
            // The WebKit content process may have exited while the player was
            // minimized, when this controller was not the navigation delegate.
            self.playerReady = NO;
            self.isPlaying = NO;
            self.playbackCommandInProgress = NO;
            self.playButton.enabled = YES;
            [self.loadingIndicator stopAnimating];
            self.statusLabel.text = @"Не удалось восстановить видеоплеер Twitch. Нажми «Повторить загрузку».";
            [self setRetryButtonHidden:NO];
            return;
        }
        if (![result isKindOfClass:[NSDictionary class]]) return;
        NSDictionary *state = (NSDictionary *)result;
        self.playerReady = YES;
        [self setRetryButtonHidden:YES];
        self.isPlaying = self.isPlaying && ![state[@"paused"] boolValue]; // PLAYING bridge event is the only source that can confirm startup.
        self.isVOD = ![state[@"live"] boolValue];
        self.playbackDuration = [state[@"duration"] doubleValue];
        NSArray *qualities = [state[@"qualities"] isKindOfClass:[NSArray class]] ? state[@"qualities"] : @[];
        self.availableQualities = qualities;
        NSString *quality = [state[@"quality"] isKindOfClass:[NSString class]] ? state[@"quality"] : @"";
        [self.playButton setTitle:(self.isPlaying ? @"■" : @"▶") forState:UIControlStateNormal];
        self.playButton.accessibilityLabel = self.isPlaying ? @"Остановить трансляцию" : @"Воспроизвести";
        self.timelineSlider.hidden = !self.isVOD;
        self.timelineSlider.enabled = self.isVOD && self.playbackDuration > 0.0;
        if (!self.isSeeking) {
            NSTimeInterval current = [state[@"current"] doubleValue];
            self.timelineSlider.maximumValue = self.isVOD ? MAX(1.0, self.playbackDuration) : 1.0;
            self.timelineSlider.value = self.isVOD ? MIN(self.playbackDuration, MAX(0.0, current)) : 0.0;
            self.timeLabel.text = self.isVOD ? [NSString stringWithFormat:@"%@ / %@", [self formattedTime:current], [self formattedTime:self.playbackDuration]] : @"LIVE";
            self.timelineSlider.accessibilityValue = self.isVOD
                ? [NSString stringWithFormat:@"%@ из %@", [self formattedTime:current], [self formattedTime:self.playbackDuration]]
                : @"Прямой эфир — перемотка недоступна";
        }
        if (quality.length > 0) {
            self.settingsButton.accessibilityValue = [self displayQuality:quality];
        }
    }];
}

- (NSString *)displayQuality:(NSString *)quality {
    if ([quality isEqualToString:@"chunked"]) return @"Источник";
    if ([quality isEqualToString:@"audio_only"]) return @"Только звук";
    return quality;
}

- (void)togglePlayback {
    if (!self.usesNativeHLS && !self.usesLegacyTwitchEmbed) return;
    if (self.usesNativeHLS) {
        if (!self.nativeEngine || self.playbackCommandInProgress) return;
        if (self.nativeEngine.playbackRequested) {
            [self stopPlayback];
        } else {
            [self.nativeEngine play];
        }
        return;
    }
    if (!self.webView || self.playbackCommandInProgress) return;

    if (self.fallbackMode) {
        self.statusLabel.text = @"Для запуска нажми Play внутри видео Twitch: резервный iframe не предоставляет TWIN API управления.";
        return;
    }

    if (!self.playerReady) {
        self.statusLabel.text = @"Плеер Twitch ещё загружается. Подожди немного.";
        return;
    }
    if (self.isPlaying) {
        [self stopPlayback];
        return;
    }

    NSString *script = @"if(!window.twinPlayerReady||!window.twinPlayer){throw new Error('Twitch player is not ready');}window.twinPlayer.play();true;";
    self.playbackCommandInProgress = YES;
    self.playButton.enabled = NO;
    NSUInteger playerGeneration = self.playerLoadGeneration;
    NSUInteger commandGeneration = ++self.playbackCommandGeneration;
    __weak WKWebView *weakWebView = self.webView;
    __weak typeof(self) weakSelf = self;
    [self schedulePlaybackCommandTimeout:commandGeneration playerGeneration:playerGeneration webView:self.webView operation:@"Play"];
    [self.webView evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (![self isCurrentPlayerGeneration:playerGeneration webView:weakWebView] ||
                self.playbackCommandGeneration != commandGeneration) return;
            self.playbackCommandInProgress = NO;
            self.playButton.enabled = YES;
            if (error) {
                self.statusLabel.text = [NSString stringWithFormat:@"Twitch не принял команду Play: %@", error.localizedDescription ?: @"ошибка"];
                [self refreshPlaybackState];
                return;
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self refreshPlaybackState];
            });
        });
    }];
}

- (void)schedulePlaybackCommandTimeout:(NSUInteger)commandGeneration
                         playerGeneration:(NSUInteger)playerGeneration
                                  webView:(WKWebView *)webView
                                operation:(NSString *)operation {
    __weak typeof(self) weakSelf = self;
    __weak WKWebView *weakWebView = webView;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf ||
            strongSelf.playbackCommandGeneration != commandGeneration ||
            !strongSelf.playbackCommandInProgress ||
            ![strongSelf isCurrentPlayerGeneration:playerGeneration webView:weakWebView]) return;

        strongSelf.playbackCommandInProgress = NO;
        strongSelf.playButton.enabled = YES;
        strongSelf.statusLabel.text = [NSString stringWithFormat:@"Twitch не ответил на команду %@ за 12 секунд. Проверь состояние видео и попробуй снова.", operation];
        [strongSelf refreshPlaybackState];
    });
}

- (void)stopPlayback {
    if (!self.usesNativeHLS && !self.usesLegacyTwitchEmbed) return;
    if (self.usesNativeHLS) {
        if (!self.nativeEngine || self.playbackCommandInProgress) return;
        [self.nativeEngine pause];
        if (!self.nativeEngine.isLive) {
            __weak typeof(self) weakSelf = self;
            [self.nativeEngine seekToTime:0 completion:^(BOOL finished) {
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (strongSelf && finished) [strongSelf refreshPlaybackState];
            }];
        }
        return;
    }
    if (!self.webView || self.playbackCommandInProgress) return;

    if (self.fallbackMode) {
        self.statusLabel.text = @"Останови видео средствами управления внутри Twitch: резервный iframe не предоставляет TWIN API управления.";
        return;
    }

    if (!self.playerReady) return;
    NSString *script = self.isVOD
        ? @"if(!window.twinPlayer){throw new Error('Twitch player is not ready');}window.twinPlayer.pause();window.twinPlayer.seek(0);true;"
        : @"if(!window.twinPlayer){throw new Error('Twitch player is not ready');}window.twinPlayer.pause();true;";
    self.playbackCommandInProgress = YES;
    self.playButton.enabled = NO;
    NSUInteger playerGeneration = self.playerLoadGeneration;
    NSUInteger commandGeneration = ++self.playbackCommandGeneration;
    __weak WKWebView *weakWebView = self.webView;
    __weak typeof(self) weakSelf = self;
    [self schedulePlaybackCommandTimeout:commandGeneration playerGeneration:playerGeneration webView:self.webView operation:@"Stop"];
    [self.webView evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (![self isCurrentPlayerGeneration:playerGeneration webView:weakWebView] ||
                self.playbackCommandGeneration != commandGeneration) return;
            self.playbackCommandInProgress = NO;
            self.playButton.enabled = YES;
            if (error) {
                self.statusLabel.text = [NSString stringWithFormat:@"Не удалось остановить видео: %@", error.localizedDescription ?: @"ошибка"];
                // The command may have failed before Twitch applied the pause.
                // Re-read the authoritative player state instead of leaving the
                // native button's optimistic state out of sync with the iframe.
                [self refreshPlaybackState];
                return;
            }
            self.isPlaying = NO;
            [self.playButton setTitle:@"▶" forState:UIControlStateNormal];
            self.playButton.accessibilityLabel = @"Воспроизвести";
            [self refreshPlaybackState];
        });
    }];
}

- (void)timelineTouchBegan:(UISlider *)slider {
    if (!self.isVOD || self.playbackDuration <= 0.0) {
        slider.enabled = NO;
        return;
    }
    self.timelineSeekGeneration += 1;
    self.isSeeking = YES;
}

- (void)timelineValueChanged:(UISlider *)slider {
    if (!self.isVOD || self.playbackDuration <= 0.0) return;
    NSTimeInterval current = MIN(self.playbackDuration, MAX(0.0, slider.value));
    self.timeLabel.text = [NSString stringWithFormat:@"%@ / %@", [self formattedTime:current], [self formattedTime:self.playbackDuration]];
    self.timelineSlider.accessibilityValue = [NSString stringWithFormat:@"%@ из %@", [self formattedTime:current], [self formattedTime:self.playbackDuration]];
}

- (void)timelineTouchEnded:(UISlider *)slider {
    if (self.usesNativeHLS) {
        if (!self.nativeEngine || !self.isVOD || self.playbackDuration <= 0.0) {
            self.timelineSeekGeneration += 1;
            self.isSeeking = NO;
            return;
        }
        NSTimeInterval target = MIN(self.playbackDuration, MAX(0.0, slider.value));
        NSUInteger seekRequestGeneration = self.timelineSeekGeneration;
        TWINEngine *seekEngine = self.nativeEngine;
        __weak typeof(self) weakSelf = self;
        [seekEngine seekToTime:target completion:^(BOOL finished) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.timelineSeekGeneration != seekRequestGeneration ||
                strongSelf.nativeEngine != seekEngine) return;
            strongSelf.isSeeking = NO;
            if (!finished) strongSelf.statusLabel.text = @"Источник не поддержал эту позицию.";
            [strongSelf refreshPlaybackState];
        }];
        return;
    }
    if (!self.isVOD || self.playbackDuration <= 0.0 || !self.playerReady || !self.webView) {
        self.timelineSeekGeneration += 1;
        self.isSeeking = NO;
        return;
    }
    NSTimeInterval target = MIN(self.playbackDuration, MAX(0.0, slider.value));
    NSUInteger seekGeneration = self.playerLoadGeneration;
    NSUInteger seekRequestGeneration = self.timelineSeekGeneration;
    NSString *script = [NSString stringWithFormat:@"(function(){if(!window.twinPlayer||!window.twinPlayerReady)throw new Error('Twitch player is not ready');window.twinPlayer.seek(%.3f);return true;})()", target];
    __weak typeof(self) weakSelf = self;
    [self.webView evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || self.playerLoadGeneration != seekGeneration ||
                self.timelineSeekGeneration != seekRequestGeneration ||
                !self.isViewLoaded || !self.view.window) return;
            self.isSeeking = NO;
            if (error) {
                self.statusLabel.text = [NSString stringWithFormat:@"Не удалось перемотать запись: %@", error.localizedDescription ?: @"ошибка"];
                [self refreshPlaybackState];
                return;
            }
            self.timelineSlider.value = (float)target;
            self.timeLabel.text = [NSString stringWithFormat:@"%@ / %@", [self formattedTime:target], [self formattedTime:self.playbackDuration]];
            self.timelineSlider.accessibilityValue = [NSString stringWithFormat:@"%@ из %@", [self formattedTime:target], [self formattedTime:self.playbackDuration]];
            [self refreshPlaybackState];
        });
    }];
}

- (void)timelineTouchCancelled:(UISlider *)slider {
    self.timelineSeekGeneration += 1;
    self.isSeeking = NO;
    [self refreshPlaybackState];
}

- (void)showQualitySettings {
    if (self.usesNativeHLS) {
        if (!self.nativeEngine) return;
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Качество HLS"
            message:@"Верхний предел битрейта. Разрешение зависит от вариантов, которые предоставляет источник."
            preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray<NSDictionary *> *options = @[
            @{@"title": @"Авто", @"rate": @0},
            @{@"title": @"Эконом · 350 Кбит/с", @"rate": @350000},
            @{@"title": @"Стандарт · 800 Кбит/с", @"rate": @800000},
            @{@"title": @"Высокое · 1,5 Мбит/с", @"rate": @1500000},
            @{@"title": @"Максимум · 3 Мбит/с", @"rate": @3000000}
        ];
        for (NSDictionary *option in options) {
            [sheet addAction:[UIAlertAction actionWithTitle:option[@"title"] style:UIAlertActionStyleDefault
                handler:^(__unused UIAlertAction *action) {
                    NSError *error = nil;
                    float rate = [option[@"rate"] floatValue];
                    if (![self.nativeEngine setPreferredPeakBitRate:rate error:&error]) {
                        self.statusLabel.text = error.localizedDescription ?: @"Не удалось изменить ограничение качества.";
                    } else {
                        self.statusLabel.text = rate == 0.0f ? @"Качество: авто." :
                            [NSString stringWithFormat:@"Предел качества: %@.", option[@"title"]];
                    }
                }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
        if (sheet.popoverPresentationController) {
            sheet.popoverPresentationController.sourceView = self.settingsButton;
            sheet.popoverPresentationController.sourceRect = self.settingsButton.bounds;
        }
        [self presentViewController:sheet animated:YES completion:nil];
        return;
    }
    NSArray<NSString *> *qualities = self.availableQualities;
    if (qualities.count == 0) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Качество пока недоступно" message:@"Подожди, пока Twitch загрузит варианты качества, затем открой настройки ещё раз." preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    NSUInteger qualityGeneration = self.playerLoadGeneration;
    __weak WKWebView *qualityWebView = self.webView;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Качество видео" message:@"Выбери доступное качество Twitch." preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSString *quality in qualities) {
        if (![quality isKindOfClass:[NSString class]] || quality.length == 0) continue;
        NSString *title = [self displayQuality:quality];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            if (![self isCurrentPlayerGeneration:qualityGeneration webView:qualityWebView]) return;
            NSString *escaped = [quality stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
            escaped = [escaped stringByReplacingOccurrencesOfString:@"'" withString:@"\\'"];
            NSString *script = [NSString stringWithFormat:@"window.twinPlayer && window.twinPlayer.setQuality('%@')", escaped];
            [self.webView evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
                if (![self isCurrentPlayerGeneration:qualityGeneration webView:qualityWebView]) return;
                if (error) {
                    UIAlertController *failure = [UIAlertController alertControllerWithTitle:@"Не удалось изменить качество" message:@"Twitch не принял выбранный вариант. Попробуй другое качество." preferredStyle:UIAlertControllerStyleAlert];
                    [failure addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                    [self presentViewController:failure animated:YES completion:nil];
                }
                [self refreshPlaybackState];
            }];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = self.settingsButton;
        sheet.popoverPresentationController.sourceRect = self.settingsButton.bounds;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)applyFallbackUI:(BOOL)fallback {
    // The direct cross-origin iframe has no supported TWIN control API.
    // Hide native controls that would look interactive but cannot control it.
    self.playButton.hidden = fallback;
    self.playButton.enabled = !fallback;
    self.settingsButton.hidden = fallback;
    self.settingsButton.enabled = !fallback;
    self.timeLabel.hidden = fallback;
    self.timelineSlider.hidden = fallback || !self.isVOD;
    self.timelineSlider.enabled = !fallback && self.isVOD && self.playbackDuration > 0.0;
    self.fullscreenButton.hidden = NO;
}

- (void)schedulePlayerReadyTimeoutForGeneration:(NSUInteger)generation {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(100.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.playerLoadGeneration != generation || self.playerReady || self.fallbackMode || !self.isViewLoaded || !self.view.window) return;
        [self.loadingIndicator stopAnimating];
        self.statusLabel.text = @"Twitch не ответил за 100 секунд. Проверь сеть и попробуй перезапустить подключение.";
        [self.retryButton setTitle:@"Повторить загрузку" forState:UIControlStateNormal];
        [self setRetryButtonHidden:NO];
    });
}

- (void)adoptNativeEngine:(TWINEngine *)engine title:(NSString *)title {
    if (self.isViewLoaded || !engine) return;
    self.usesNativeHLS = YES;
    self.nativeEngine = engine;
    self.channelName = title.length > 0 ? [title copy] : @"Видео";
    self.channelLogin = @"";
    self.videoID = nil;
    if (engine.sourceURL) {
        self.playbackSource = [TWINPlaybackSource authorizedHLSWithURL:engine.sourceURL
            title:self.channelName error:nil];
        self.authorizedHLSURL = self.playbackSource.URL;
    }
}

- (BOOL)configureForPlaybackSource:(TWINPlaybackSource *)source error:(NSError **)error {
    if (!source) {
        if (error) *error = [NSError errorWithDomain:@"com.rengin.twin.player" code:1
            userInfo:@{NSLocalizedDescriptionKey: @"Не указан источник воспроизведения."}];
        return NO;
    }
    if (self.isViewLoaded) {
        if (error) *error = [NSError errorWithDomain:@"com.rengin.twin.player" code:2
            userInfo:@{NSLocalizedDescriptionKey: @"Источник нужно назначить до открытия экрана плеера."}];
        return NO;
    }

    self.playbackSource = source;
    self.channelName = source.title;
    switch (source.type) {
        case TWINPlaybackSourceTypeTwitchChannel:
            self.usesNativeHLS = NO;
            self.usesLegacyTwitchEmbed = [[NSUserDefaults standardUserDefaults] boolForKey:@"TWINLegacyTwitchEmbedEnabled"];
            self.channelLogin = source.channelLogin ?: @"";
            self.videoID = nil;
            self.authorizedHLSURL = nil;
            return YES;
        case TWINPlaybackSourceTypeTwitchVOD:
            self.usesNativeHLS = NO;
            self.usesLegacyTwitchEmbed = [[NSUserDefaults standardUserDefaults] boolForKey:@"TWINLegacyTwitchEmbedEnabled"];
            self.channelLogin = source.channelLogin ?: @"";
            self.videoID = source.videoID;
            self.authorizedHLSURL = nil;
            return YES;
        case TWINPlaybackSourceTypeAuthorizedHLS:
            self.usesNativeHLS = YES;
            self.usesLegacyTwitchEmbed = NO;
            self.authorizedHLSURL = source.URL;
            self.channelLogin = @"";
            self.videoID = nil;
            return YES;
    }

    if (error) *error = [NSError errorWithDomain:@"com.rengin.twin.player" code:3
        userInfo:@{NSLocalizedDescriptionKey: @"Неизвестный тип источника воспроизведения."}];
    return NO;
}

- (BOOL)configureForAuthorizedHLSURL:(NSURL *)URL title:(NSString *)title error:(NSError **)error {
    TWINPlaybackSource *source = [TWINPlaybackSource authorizedHLSWithURL:URL title:title error:error];
    return source ? [self configureForPlaybackSource:source error:error] : NO;
}

- (void)loadAuthorizedHLSStream {
    if (!self.usesNativeHLS || !self.nativeEngine) return;
    if (!self.nativeEngine.player) {
        NSError *error = nil;
        self.statusLabel.text = @"Подготавливаем разрешённый HLS-поток…";
        [self.loadingIndicator startAnimating];
        self.playButton.hidden = YES;

        BOOL loaded = NO;
        if (self.playbackSource.nativeMediaSource) {
            loaded = [self.nativeEngine loadSource:self.playbackSource error:&error];
        } else if (self.authorizedHLSURL) {
            loaded = [self.nativeEngine loadHLSURL:self.authorizedHLSURL error:&error];
        } else if (self.nativeEngine.sourceURL) {
            loaded = [self.nativeEngine retryCurrentStream:&error];
        } else {
            error = [NSError errorWithDomain:@"com.rengin.twin.player" code:4
                userInfo:@{NSLocalizedDescriptionKey: @"Не указан разрешённый HLS-источник."}];
        }

        if (!loaded) {
            self.statusLabel.text = error.localizedDescription ?: @"Не удалось загрузить HLS-источник.";
            BOOL blockedTwitchSource = [error.domain isEqualToString:@"com.rengin.twin.engine"] &&
                (error.code == 8 || error.code == 9);
            TWINRecordPlayerError(blockedTwitchSource ? @"TWIN-E005" : @"TWIN-E001", self.statusLabel.text);
            [self.loadingIndicator stopAnimating];
            [self setRetryButtonHidden:NO];
            return;
        }
    }
    self.nativeEngine.delegate = self;
    [self.nativeEngine setNowPlayingTitle:self.channelName ?: @"Видео"];
    self.nativeVideoView.player = self.nativeEngine.player;
    [self twinEngine:self.nativeEngine didChangeState:self.nativeEngine.state];
    self.settingsButton.accessibilityLabel = @"Ограничение качества HLS";
    self.chatButton.hidden = YES;
    self.vodButton.hidden = YES;
    self.safariButton.hidden = YES;
    self.miniPlayerButton.hidden = NO;
    [self updateNativeTimelineControlsForState:self.nativeEngine.state];
}

- (void)updateNativeTimelineControlsForState:(TWINEngineState)state {
    TWINEngine *engine = self.nativeEngine;
    NSTimeInterval duration = engine.duration;

    BOOL stateHasMedia = state != TWINEngineStateIdle &&
        state != TWINEngineStatePreparing &&
        state != TWINEngineStateFailed;
    BOOL isLive = engine && stateHasMedia && engine.isLive;
    BOOL hasSeekableTimeline = engine && stateHasMedia &&
        !engine.isLive && isfinite(duration) && duration > 0.0;

    // A native VOD timeline is only useful once AVPlayerItem exposes a finite
    // duration. Until then, do not show a dead 0:00 scrubber on small screens.
    self.isVOD = hasSeekableTimeline;
    self.playbackDuration = hasSeekableTimeline ? duration : 0.0;
    self.timelineSlider.hidden = !hasSeekableTimeline;
    self.timelineSlider.enabled = hasSeekableTimeline;

    if (!self.isSeeking) {
        if (hasSeekableTimeline) {
            self.timelineSlider.maximumValue = MAX(1.0, duration);
            self.timelineSlider.value = MIN(duration, MAX(0.0, engine.currentTime));
        } else {
            self.timelineSlider.value = 0.0;
        }

        if (isLive) {
            self.timeLabel.text = @"LIVE";
        } else if (hasSeekableTimeline) {
            self.timeLabel.text = [NSString stringWithFormat:@"%@ / %@",
                [self formattedTime:engine.currentTime], [self formattedTime:duration]];
        } else {
            self.timeLabel.text = @"--:-- / --:--";
        }
    }
}

- (void)twinEngine:(TWINEngine *)engine didChangeState:(TWINEngineState)state {
    if (!self.usesNativeHLS || engine != self.nativeEngine) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.playerReady = (state != TWINEngineStateIdle && state != TWINEngineStatePreparing &&
                            state != TWINEngineStateFailed);
        // Playback intent is authoritative; AVPlayer state notifications may be queued.
        self.isPlaying = engine.playbackRequested;
        [self updateNativeTimelineControlsForState:state];
        if (state == TWINEngineStatePreparing || state == TWINEngineStateBuffering) {
            [self.loadingIndicator startAnimating];
        } else {
            [self.loadingIndicator stopAnimating];
        }
        switch (state) {
            case TWINEngineStateIdle: self.statusLabel.text = @"Остановлено."; break;
            case TWINEngineStatePreparing: self.statusLabel.text = @"Подготавливаем HLS-поток…"; break;
            case TWINEngineStateReady: self.statusLabel.text = engine.isLive ? @"Прямой эфир готов. Нажми Play." : @"Видео готово. Нажми Play."; break;
            case TWINEngineStateBuffering: self.statusLabel.text = @"Буферизация HLS…"; break;
            case TWINEngineStatePlaying: self.statusLabel.text = @"Воспроизведение."; break;
            case TWINEngineStatePaused: self.statusLabel.text = @"Пауза."; break;
            case TWINEngineStateEnded: self.statusLabel.text = @"Видео завершено."; break;
            case TWINEngineStateFailed: self.statusLabel.text = @"Ошибка воспроизведения HLS. Нажми «Повторить подключение»."; break;
        }
        [self setRetryButtonHidden:(state != TWINEngineStateFailed)];
        self.playButton.hidden = (state == TWINEngineStateFailed || state == TWINEngineStateIdle || state == TWINEngineStatePreparing);
        [self.playButton setTitle:(self.isPlaying ? @"■" : @"▶") forState:UIControlStateNormal];
        self.playButton.accessibilityLabel = self.isPlaying ? @"Остановить" : @"Воспроизвести";
        self.playButton.enabled = state != TWINEngineStatePreparing && state != TWINEngineStateFailed;
    });
}

- (void)twinEngine:(TWINEngine *)engine didFailWithError:(NSError *)error {
    if (!self.usesNativeHLS || engine != self.nativeEngine) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.statusLabel.text = error.localizedDescription ?: @"Ошибка воспроизведения HLS.";
        BOOL timeout = [error.domain isEqualToString:@"com.rengin.twin.engine"] && error.code == 7;
        TWINRecordPlayerError(timeout ? @"TWIN-E004" : @"TWIN-E002", self.statusLabel.text);
        [self.loadingIndicator stopAnimating];
        [self setRetryButtonHidden:NO];
        self.playButton.hidden = YES;
        self.playerReady = NO;
    });
}

- (void)loadChannelWhenAvailable {
    if (self.usesNativeHLS) {
        [self loadAuthorizedHLSStream];
        return;
    }
    if (!self.usesLegacyTwitchEmbed) {
        self.playerReady = NO;
        self.isPlaying = NO;
        self.controlPanel.hidden = YES;
        [NSLayoutConstraint deactivateConstraints:self.controlPanelConstraints];
        [NSLayoutConstraint deactivateConstraints:@[self.statusTopConstraint]];
        self.statusTopConstraint = [self.statusLabel.topAnchor constraintEqualToAnchor:self.videoSurface.bottomAnchor constant:12.0];
        self.statusTopConstraint.active = YES;
        self.playButton.hidden = YES;
        self.fullscreenButton.hidden = YES;
        self.miniPlayerButton.hidden = YES;
        self.settingsButton.hidden = YES;
        self.timelineSlider.hidden = YES;
        self.timeLabel.hidden = YES;
        [self.loadingIndicator stopAnimating];
        self.statusLabel.text = @"Для Twitch пока нет совместимого прямого источника видео. Можно попробовать официальный встроенный плеер или открыть эфир отдельно.";
        self.statusLabel.accessibilityLabel = @"TWIN использует официальный Twitch Embed. Попробуй встроенный плеер или открой трансляцию в Twitch или Safari.";
        self.safariButton.hidden = NO;
        [self.safariButton setTitle:@"↗ Twitch / Safari" forState:UIControlStateNormal];
        [self.retryButton setTitle:@"Попробовать встроенный плеер Twitch" forState:UIControlStateNormal];
        self.retryButton.accessibilityLabel = @"Попробовать официальный встроенный плеер Twitch";
        [self.retryButton removeTarget:self action:@selector(retryLoading) forControlEvents:UIControlEventTouchUpInside];
        [self.retryButton addTarget:self action:@selector(enableLegacyTwitchEmbedForCurrentSession) forControlEvents:UIControlEventTouchUpInside];
        [self setRetryButtonHidden:NO];
        TWINRecordPlayerError(@"TWIN-P008", @"Native Twitch playback source is not available through the supported public API.");
        return;
    }
    NSError *sourceError = nil;
    TWINPlaybackSource *source = nil;
    if (self.videoID.length > 0) {
        source = [TWINPlaybackSource twitchVideoWithID:self.videoID
                                          channelLogin:self.channelLogin
                                                 title:self.channelName
                                                 error:&sourceError];
    } else {
        source = [TWINPlaybackSource twitchChannelWithLogin:self.channelLogin
                                                       title:self.channelName
                                                       error:&sourceError];
    }
    if (!source) {
        self.statusLabel.text = sourceError.localizedDescription ?: @"Не удалось определить источник Twitch.";
        [self.loadingIndicator stopAnimating];
        [self setRetryButtonHidden:NO];
        return;
    }
    self.playbackSource = source;
    self.channelName = source.title;
    self.channelLogin = source.channelLogin ?: @"";
    self.videoID = source.videoID;
    NSString *login = self.channelLogin;
    self.playerLoadGeneration += 1;
    NSUInteger loadGeneration = self.playerLoadGeneration;
    NSURLComponents *playerComponents = [NSURLComponents componentsWithString:@"https://reng1n.github.io/TWIN/"];
    NSMutableArray<NSURLQueryItem *> *queryItems = [NSMutableArray array];
    if (self.videoID.length > 0) {
        NSString *normalizedVideoID = [self.videoID hasPrefix:@"v"] ? [self.videoID substringFromIndex:1] : self.videoID;
        [queryItems addObject:[NSURLQueryItem queryItemWithName:@"video" value:normalizedVideoID]];
    } else {
        [queryItems addObject:[NSURLQueryItem queryItemWithName:@"channel" value:login]];
    }
    [queryItems addObject:[NSURLQueryItem queryItemWithName:@"generation" value:[NSString stringWithFormat:@"%lu", (unsigned long)loadGeneration]]];
     NSString *appVersion = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"0";
     NSString *appBuild = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"0";
     [queryItems addObject:[NSURLQueryItem queryItemWithName:@"v" value:[NSString stringWithFormat:@"%@-%@", appVersion, appBuild]]];
    playerComponents.queryItems = queryItems;
    NSURL *playerURL = playerComponents.URL;
    if (!playerURL) {
        self.statusLabel.text = @"Не удалось подготовить адрес Twitch-плеера.";
        [self.loadingIndicator stopAnimating];
        [self setRetryButtonHidden:NO];
        return;
    }
    [self setRetryButtonHidden:YES];
    [self.retryButton setTitle:@"Повторить загрузку" forState:UIControlStateNormal];
    self.playerReady = NO;
    self.timelineSeekGeneration += 1;
    self.isSeeking = NO;
    self.fallbackMode = NO;
    self.playbackCommandInProgress = NO;
    self.isPlaying = NO;
    self.isVOD = self.videoID.length > 0;
    [self applyFallbackUI:NO];
    self.availableQualities = @[];
    self.playbackDuration = 0.0;
    self.timelineSlider.value = 0.0;
    self.timelineSlider.enabled = NO;
    self.timelineSlider.hidden = !self.isVOD;
    self.timeLabel.text = self.isVOD ? @"0:00 / --:--" : @"LIVE";
    self.statusLabel.text = self.isVOD ? @"Загружаем запись Twitch…" : @"Загружаем эфир Twitch…";
    [self.loadingIndicator startAnimating];
    [self.embedSession loadRequest:[NSURLRequest requestWithURL:playerURL cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:75.0]];
    self.activeNavigation = self.embedSession.activeNavigation;

    [self schedulePlayerReadyTimeoutForGeneration:loadGeneration];
}

- (BOOL)isActivePlayerScreen {
    if (!self.isViewLoaded || !self.view.window || self.presentedViewController) return NO;
    if (self.navigationController.topViewController != self) return NO;
    if (self.tabBarController.selectedViewController != self.navigationController) return NO;
    return YES;
}

- (void)openOfficialTwitchInSafari {
    if (self.usesNativeHLS) return;

    NSString *login = [self.channelLogin stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSURLComponents *webComponents = [[NSURLComponents alloc] init];
    webComponents.scheme = @"https";
    webComponents.host = @"www.twitch.tv";

    NSURLComponents *appComponents = [[NSURLComponents alloc] init];
    appComponents.scheme = @"twitch";

    if (self.videoID.length > 0) {
        NSString *videoID = [self.videoID hasPrefix:@"v"] ? [self.videoID substringFromIndex:1] : self.videoID;
        NSCharacterSet *digits = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"];
        if (videoID.length == 0 || [videoID rangeOfCharacterFromSet:[digits invertedSet]].location != NSNotFound) {
            self.statusLabel.text = @"Не удалось подготовить безопасную ссылку на запись Twitch.";
            return;
        }
        webComponents.path = [@"/videos/" stringByAppendingString:videoID];
        appComponents.host = @"video";
        appComponents.path = [@"/v" stringByAppendingString:videoID];
    } else {
        NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"];
        if (login.length == 0 || [login rangeOfCharacterFromSet:[allowed invertedSet]].location != NSNotFound) {
            self.statusLabel.text = @"Не удалось подготовить безопасную ссылку на канал Twitch.";
            return;
        }
        webComponents.path = [@"/" stringByAppendingString:login];
        appComponents.host = @"stream";
        appComponents.path = [@"/" stringByAppendingString:login];
    }

    NSURL *webURL = webComponents.URL;
    NSURL *appURL = appComponents.URL;
    if (!webURL || ![webURL.scheme isEqualToString:@"https"] ||
        ![webURL.host isEqualToString:@"www.twitch.tv"] || !appURL) {
        self.statusLabel.text = @"Не удалось подготовить официальную ссылку Twitch.";
        return;
    }

    UIApplication *application = [UIApplication sharedApplication];
    NSURL *probeURL = [NSURL URLWithString:@"twitch://open"];
    if (probeURL && [application canOpenURL:probeURL]) {
        [application openURL:appURL options:@{} completionHandler:^(BOOL success) {
            if (!success) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [application openURL:webURL options:@{} completionHandler:nil];
                });
            }
        }];
        return;
    }

    [application openURL:webURL options:@{} completionHandler:^(BOOL success) {
        if (!success) {
            dispatch_async(dispatch_get_main_queue(), ^{
                self.statusLabel.text = @"Не удалось открыть Twitch. Проверь подключение и наличие совместимого браузера.";
                TWINRecordPlayerError(@"TWIN-P009", self.statusLabel.text);
            });
        }
    }];
}

- (void)openChannelVideos {
    if (self.usesNativeHLS || ![self isActivePlayerScreen]) return;
    if (self.channelLogin.length == 0) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Записи недоступны" message:@"Для этого экрана не определён логин Twitch-канала." preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    self.vodButton.enabled = NO;
    [self.vodButton setTitle:@"Загрузка записей…" forState:UIControlStateNormal];
    NSUInteger requestGeneration = ++self.vodRequestGeneration;
    NSString *requestedChannel = [self.channelLogin copy];
    [[TWINTwitchAPIClient sharedClient] getVideosForChannelLogin:requestedChannel completion:^(NSArray<NSDictionary *> * _Nullable items, NSError * _Nullable error) {
        if (self.vodRequestGeneration != requestGeneration || !self.isViewLoaded) return;
        self.vodButton.enabled = YES;
        [self.vodButton setTitle:@"Записи канала" forState:UIControlStateNormal];
        if (![self isActivePlayerScreen]) {
            self.statusLabel.text = @"Вернись к плееру, чтобы открыть записи Twitch.";
            return;
        }
        if (error) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Не удалось загрузить записи" message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"Понятно" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
            return;
        }
        if (items.count == 0) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Записей пока нет" message:@"У этого канала нет доступных архивных трансляций." preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
            return;
        }
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Записи канала" message:@"Выбери архивную трансляцию. Воспроизведение запускается вручную." preferredStyle:UIAlertControllerStyleActionSheet];
        NSUInteger count = MIN(items.count, 8);
        for (NSUInteger index = 0; index < count; index++) {
            NSDictionary *video = items[index];
            NSString *videoID = [video[@"id"] isKindOfClass:[NSString class]] ? video[@"id"] : @"";
            NSCharacterSet *digits = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"];
            if (videoID.length == 0 || [videoID rangeOfCharacterFromSet:[digits invertedSet]].location != NSNotFound) continue;
            NSString *title = [video[@"title"] isKindOfClass:[NSString class]] ? video[@"title"] : @"Запись Twitch";
            if (title.length > 58) title = [[title substringToIndex:55] stringByAppendingString:@"…"];
            NSNumber *views = [video[@"view_count"] isKindOfClass:[NSNumber class]] ? video[@"view_count"] : @0;
            NSString *duration = [video[@"duration"] isKindOfClass:[NSString class]] ? video[@"duration"] : @"";
            NSString *publishedAt = [video[@"published_at"] isKindOfClass:[NSString class]] ? video[@"published_at"] : @"";
            NSString *publishedLabel = @"";
            if (publishedAt.length >= 19) {
                NSDateFormatter *isoFormatter = [[NSDateFormatter alloc] init];
                isoFormatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
                isoFormatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
                isoFormatter.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss";
                NSDate *publishedDate = [isoFormatter dateFromString:[publishedAt substringToIndex:19]];
                if (publishedDate) {
                    NSDateFormatter *displayFormatter = [[NSDateFormatter alloc] init];
                    displayFormatter.locale = [NSLocale currentLocale];
                    displayFormatter.dateStyle = NSDateFormatterMediumStyle;
                    displayFormatter.timeStyle = NSDateFormatterNoStyle;
                    publishedLabel = [displayFormatter stringFromDate:publishedDate];
                }
            }
            NSMutableArray<NSString *> *metadata = [NSMutableArray arrayWithObject:[NSString stringWithFormat:@"%@ просмотров", views]];
            if (duration.length > 0) [metadata addObject:duration];
            if (publishedLabel.length > 0) [metadata addObject:publishedLabel];
            NSString *actionTitle = [NSString stringWithFormat:@"%@ · %@", title, [metadata componentsJoinedByString:@" · "]];
            [sheet addAction:[UIAlertAction actionWithTitle:actionTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                self.videoID = videoID;
                self.statusLabel.text = @"Открываем запись Twitch в плеере TWIN…";
                [self loadChannelWhenAvailable];
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
        if (sheet.popoverPresentationController) {
            sheet.popoverPresentationController.sourceView = self.vodButton;
            sheet.popoverPresentationController.sourceRect = self.vodButton.bounds;
        }
        [self presentViewController:sheet animated:YES completion:nil];
    }];
}

- (void)openChat {
    if (self.usesNativeHLS) return;
    BOOL enabled = [[NSUserDefaults standardUserDefaults] boolForKey:@"TWINChatEnabled"];
    if (!enabled) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Чат выключен"
            message:@"Включи «Чат трансляций» в настройках. Подключение будет создаваться только при открытии чата."
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Понятно" style:UIAlertActionStyleDefault handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"Настройки" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            self.tabBarController.selectedIndex = 4;
        }]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    TWINChatViewController *chat = [[TWINChatViewController alloc] init];
    chat.channelLogin = self.channelLogin ?: @"";
    chat.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:chat animated:YES completion:nil];
}

- (void)enableLegacyTwitchEmbedForCurrentSession {
    if (self.usesNativeHLS || self.usesLegacyTwitchEmbed || !self.isViewLoaded) return;
    self.usesLegacyTwitchEmbed = YES;
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"TWINLegacyTwitchEmbedEnabled"];

    UIView *placeholder = self.playbackView;
    [placeholder removeFromSuperview];
    self.webView = [TWINLegacyTwitchEmbedFactory newEmbedViewWithFrame:CGRectZero];
    self.webView.translatesAutoresizingMaskIntoConstraints = NO;
    self.webView.scrollView.scrollEnabled = NO;
    self.webView.scrollView.showsHorizontalScrollIndicator = NO;
    self.webView.scrollView.showsVerticalScrollIndicator = NO;
    self.webView.scrollView.bounces = NO;
    self.webView.allowsBackForwardNavigationGestures = NO;
    self.webView.userInteractionEnabled = YES;
    self.webView.opaque = NO;
    self.webView.backgroundColor = [UIColor blackColor];
    self.webView.scrollView.backgroundColor = [UIColor blackColor];
    self.webView.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.playbackView = self.webView;
    [self.videoSurface addSubview:self.webView];

    [NSLayoutConstraint deactivateConstraints:self.webViewConstraints ?: @[]];
    self.webViewConstraints = @[
        [self.webView.topAnchor constraintEqualToAnchor:self.videoSurface.topAnchor],
        [self.webView.leadingAnchor constraintEqualToAnchor:self.videoSurface.leadingAnchor],
        [self.webView.trailingAnchor constraintEqualToAnchor:self.videoSurface.trailingAnchor],
        [self.webView.bottomAnchor constraintEqualToAnchor:self.videoSurface.bottomAnchor]
    ];
    [NSLayoutConstraint activateConstraints:self.webViewConstraints];
    self.embedSession = [[TWINTwitchEmbedSession alloc] initWithWebView:self.webView delegate:self];
    [self installPlayerScriptBridge];

    self.controlPanel.hidden = NO;
    [NSLayoutConstraint activateConstraints:self.controlPanelConstraints];
    [NSLayoutConstraint deactivateConstraints:@[self.statusTopConstraint]];
    self.statusTopConstraint = [self.statusLabel.topAnchor constraintEqualToAnchor:self.controlPanel.bottomAnchor constant:10.0];
    self.statusTopConstraint.active = YES;
    self.fullscreenButton.hidden = NO;
    self.miniPlayerButton.hidden = NO;
    self.settingsButton.hidden = NO;
    self.playButton.hidden = NO;
    self.safariButton.hidden = NO;
    [self.retryButton removeTarget:self action:@selector(enableLegacyTwitchEmbedForCurrentSession) forControlEvents:UIControlEventTouchUpInside];
    [self.retryButton addTarget:self action:@selector(retryLoading) forControlEvents:UIControlEventTouchUpInside];
    [self setRetryButtonHidden:YES];
    [self loadChannelWhenAvailable];
}

- (void)retryLoading {
    if (!self.usesNativeHLS && !self.usesLegacyTwitchEmbed) {
        [self loadChannelWhenAvailable];
        return;
    }
    self.timelineSeekGeneration += 1;
    self.isSeeking = NO;
    if (self.usesNativeHLS) {
        NSError *error = nil;
        if (![self.nativeEngine retryCurrentStream:&error]) {
            self.statusLabel.text = error.localizedDescription ?: @"Не удалось повторить подключение HLS.";
            return;
        }
        self.nativeVideoView.player = self.nativeEngine.player;
        [self setRetryButtonHidden:YES];
        [self.loadingIndicator startAnimating];
        return;
    }
    if (!self.webView || (self.channelLogin.length == 0 && self.videoID.length == 0)) return;
    self.playbackCommandGeneration += 1;
    self.playerReady = NO;
    self.playbackCommandInProgress = NO;
    self.playButton.enabled = YES;
    self.isPlaying = NO;
    [self setRetryButtonHidden:YES];
    [self.playButton setTitle:@"▶" forState:UIControlStateNormal];
    self.playButton.accessibilityLabel = @"Воспроизвести";
    self.statusLabel.text = @"Повторная загрузка Twitch…";
    [self.loadingIndicator startAnimating];

    // Rebuild the HTML with a fresh generation token. Reloading the previous
    // document would keep its old JavaScript generation and all bridge events
    // would be rejected by the native stale-event guard.
    [self loadChannelWhenAvailable];
}

- (BOOL)isCurrentNavigation:(WKNavigation *)navigation webView:(WKWebView *)webView {
    return [self.embedSession isCurrentNavigation:navigation webView:webView];
}

- (void)twitchEmbedSessionDidStartNavigation:(TWINTwitchEmbedSession *)session {
    if (session != self.embedSession) return;
    [self.loadingIndicator startAnimating];
    [self setRetryButtonHidden:YES];
}

- (void)twitchEmbedSessionDidFinishNavigation:(TWINTwitchEmbedSession *)session {
    if (session != self.embedSession) return;
    if (self.playerReady) {
        [self.loadingIndicator stopAnimating];
        [self setRetryButtonHidden:YES];
        return;
    }
    self.statusLabel.text = @"Страница загружена. Ожидаем готовность Twitch Player…";
    [self.loadingIndicator startAnimating];
}

- (void)twitchEmbedSession:(TWINTwitchEmbedSession *)session didFailProvisionalNavigationWithError:(NSError *)error {
    if (session != self.embedSession) return;
    self.activeNavigation = nil;
    self.playerLoadGeneration++;
    self.playerReady = NO;
    self.playbackCommandGeneration += 1;
    self.playbackCommandInProgress = NO;
    self.playButton.enabled = YES;
    self.timelineSeekGeneration += 1;
    self.isSeeking = NO;
    TWINRecordPlayerError(@"TWIN-P003", error.localizedDescription ?: @"Не удалось загрузить страницу плеера.");
    [self.loadingIndicator stopAnimating];
    self.statusLabel.text = [NSString stringWithFormat:@"Не удалось загрузить видеоплеер Twitch: %@.", error.localizedDescription ?: @"ошибка сети"];
    [self setRetryButtonHidden:NO];
}

- (void)twitchEmbedSession:(TWINTwitchEmbedSession *)session didFailNavigationWithError:(NSError *)error {
    if (session != self.embedSession) return;
    self.activeNavigation = nil;
    self.playerLoadGeneration++;
    self.playerReady = NO;
    self.playbackCommandGeneration += 1;
    self.playbackCommandInProgress = NO;
    self.playButton.enabled = YES;
    self.timelineSeekGeneration += 1;
    self.isSeeking = NO;
    TWINRecordPlayerError(@"TWIN-P004", error.localizedDescription ?: @"Ошибка навигации плеера.");
    [self.loadingIndicator stopAnimating];
    self.statusLabel.text = [NSString stringWithFormat:@"Ошибка воспроизведения Twitch: %@", error.localizedDescription ?: @"ошибка"];
    [self setRetryButtonHidden:NO];
}

- (void)twitchEmbedSessionWebContentProcessDidTerminate:(TWINTwitchEmbedSession *)session {
    if (session != self.embedSession) return;
    self.activeNavigation = nil;
    self.playerLoadGeneration++;
    self.playbackCommandGeneration += 1;
    self.playbackCommandInProgress = NO;
    self.playButton.enabled = YES;
    self.playerReady = NO;
    self.isPlaying = NO;
    self.timelineSeekGeneration += 1;
    self.isSeeking = NO;
    TWINRecordPlayerError(@"TWIN-P005", @"WebKit завершил процесс содержимого плеера. Возможна нехватка памяти.");
    [self.loadingIndicator stopAnimating];
    self.statusLabel.text = @"Twitch перезапустил веб-плеер из-за нехватки памяти. Попробуй загрузить страницу ещё раз.";
    [self setRetryButtonHidden:NO];
}

- (void)adoptWebView:(WKWebView *)webView navigation:(WKNavigation *)navigation generation:(NSUInteger)generation videoID:(NSString *)videoID {
    self.webView = webView;
    self.activeNavigation = navigation;
    [self.embedSession adoptNavigation:navigation];
    self.playerLoadGeneration = generation;
    self.videoID = [videoID copy];
    NSError *sourceError = nil;
    if (self.videoID.length > 0) {
        self.playbackSource = [TWINPlaybackSource twitchVideoWithID:self.videoID
            channelLogin:self.channelLogin title:self.channelName error:&sourceError];
        if (self.playbackSource) self.videoID = self.playbackSource.videoID;
    } else if (self.channelLogin.length > 0) {
        self.playbackSource = [TWINPlaybackSource twitchChannelWithLogin:self.channelLogin
            title:self.channelName error:&sourceError];
        if (self.playbackSource) self.channelLogin = self.playbackSource.channelLogin;
    }
    // The mini-player disables interaction; restore the full player state on expand.
    self.webView.userInteractionEnabled = YES;
    self.webView.accessibilityElementsHidden = NO;
    self.webView.scrollView.scrollEnabled = NO;
}

- (void)minimizePlayer {
    if (self.usesNativeHLS) {
        if (!self.nativeEngine || !self.nativeEngine.player || self.isMovingFromParentViewController) return;
        if (self.isFullscreen) [self toggleFullscreen];
        TWINRootTabBarController *root = (TWINRootTabBarController *)self.tabBarController;
        if (![root isKindOfClass:[TWINRootTabBarController class]]) return;

        [NSLayoutConstraint deactivateConstraints:self.webViewConstraints];
        [root showMiniPlayerWithEngine:self.nativeEngine title:self.channelName ?: @"Видео"];

        // Transfer ownership: the root mini-player now retains this running session.
        self.nativeEngine.delegate = nil;
        self.nativeEngine = nil;
        self.nativeVideoView.player = nil;
        [self.nativeVideoView removeFromSuperview];
        self.nativeVideoView = nil;
        self.playbackView = nil;
        [self.navigationController popViewControllerAnimated:YES];
        return;
    }

    if (!self.webView || self.isMovingFromParentViewController) return;
    if (self.isFullscreen) [self toggleFullscreen];
    TWINRootTabBarController *root = (TWINRootTabBarController *)self.tabBarController;
    if (![root isKindOfClass:[TWINRootTabBarController class]]) return;
    [NSLayoutConstraint deactivateConstraints:self.webViewConstraints];
    [root showMiniPlayerWithWebView:self.webView navigation:self.activeNavigation generation:self.playerLoadGeneration videoID:self.videoID channelName:self.channelName ?: @"Twitch" channelLogin:self.channelLogin ?: @""];
    [self removePlayerScriptBridge];
    [self.embedSession detach];
    self.embedSession = nil;
    self.webView = nil;
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)goBack {
    if (self.usesNativeHLS) {
        [self.nativeEngine stop];
    } else {
        [self.webView stopLoading];
    }
    [self.navigationController popViewControllerAnimated:YES];
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return self.isFullscreen ? UIInterfaceOrientationMaskLandscape : UIInterfaceOrientationMaskAllButUpsideDown;
}

- (BOOL)prefersStatusBarHidden {
    return self.isFullscreen;
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (self.isMovingFromParentViewController) {
        // Ignore an outstanding VOD response after this player has been popped.
        self.vodRequestGeneration += 1;
        [self.webView stopLoading];
        if (self.isFullscreen) {
            [NSLayoutConstraint deactivateConstraints:self.fullscreenConstraints];
            [NSLayoutConstraint deactivateConstraints:self.fullscreenControlConstraints];
            [NSLayoutConstraint deactivateConstraints:self.fullscreenButtonFullscreenConstraints];
        }
        [self removePlayerScriptBridge];
        [self.embedSession detach];
        self.embedSession = nil;
        [self.webView stopLoading];
        [self.webView removeFromSuperview];
        [self.controlPanel removeFromSuperview];
        [self.fullscreenSurface removeFromSuperview];
        self.webView = nil;
        if (self.usesNativeHLS) {
            self.nativeEngine.delegate = nil;
            [self.nativeEngine stop];
            self.nativeVideoView.player = nil;
        }
        [self.playbackView removeFromSuperview];
    }
}

- (void)dealloc {
    self.nativeEngine.delegate = nil;
    [self.nativeEngine stop];
    [self.playbackTimer invalidate];
    self.playbackTimer = nil;
    [self removePlayerScriptBridge];
}

@end