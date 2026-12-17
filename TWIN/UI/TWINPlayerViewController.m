#import "TWINPlayerViewController.h"
#import "TWINTheme.h"
#import "TWINRootTabBarController.h"
#import "TWINChatViewController.h"
#import "../Services/TWINTwitchAPIClient.h"
#import <WebKit/WebKit.h>

@interface TWINPlayerViewController () <WKNavigationDelegate, WKUIDelegate>
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *externalButton;
@property (nonatomic, strong) UIButton *retryButton;
@property (nonatomic, strong) UIActivityIndicatorView *loadingIndicator;
@property (nonatomic, strong) UIView *videoSurface;
@property (nonatomic, strong) UIView *fullscreenSurface;
@property (nonatomic, strong) UIButton *fullscreenButton;
@property (nonatomic, strong) UIButton *miniPlayerButton;
@property (nonatomic, strong) UIButton *chatButton;
@property (nonatomic, strong) UIButton *vodButton;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *webViewConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *fullscreenConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *fullscreenButtonConstraints;
@property (nonatomic, assign, getter=isFullscreen) BOOL fullscreen;
@property (nonatomic, assign) BOOL retryButtonWasHidden;
@property (nonatomic, assign) BOOL externalButtonWasHidden;
@property (nonatomic, assign) BOOL loadingIndicatorWasHidden;
@end

@implementation TWINPlayerViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = TWINColorBackground();
    BOOL restoringExistingWebView = (self.webView != nil);
    [self buildPlayerInterface];
    if (!restoringExistingWebView) {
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

    WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
    // Let iOS present its native fullscreen media player instead of an inline HTML video.
    configuration.allowsInlineMediaPlayback = NO;
    configuration.allowsAirPlayForMediaPlayback = YES;
    configuration.allowsPictureInPictureMediaPlayback = YES;
    // Keep playback user-initiated on iOS 12 and avoid surprise audio on launch.
    configuration.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeAll;

    if (!self.webView) {
        self.webView = [[WKWebView alloc] initWithFrame:CGRectZero configuration:configuration];
    }
    self.webView.translatesAutoresizingMaskIntoConstraints = NO;
    self.webView.scrollView.scrollEnabled = YES;
    self.webView.scrollView.showsHorizontalScrollIndicator = NO;
    self.webView.scrollView.showsVerticalScrollIndicator = YES;
    self.webView.scrollView.bounces = NO;
    self.webView.allowsBackForwardNavigationGestures = NO;
    self.webView.userInteractionEnabled = YES;
    self.webView.navigationDelegate = self;
    self.webView.UIDelegate = self;
    self.webView.opaque = NO;
    self.webView.backgroundColor = [UIColor blackColor];
    self.webView.scrollView.backgroundColor = [UIColor blackColor];
    self.webView.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [self.videoSurface addSubview:self.webView];

    self.fullscreenButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.fullscreenButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.fullscreenButton setTitle:@"⛶" forState:UIControlStateNormal];
    [self.fullscreenButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.fullscreenButton.titleLabel.font = [UIFont systemFontOfSize:25.0 weight:UIFontWeightMedium];
    self.fullscreenButton.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.58];
    self.fullscreenButton.layer.cornerRadius = 17.0;
    self.fullscreenButton.accessibilityLabel = @"Полноэкранный режим";
    [self.fullscreenButton addTarget:self action:@selector(toggleFullscreen) forControlEvents:UIControlEventTouchUpInside];
    [self.videoSurface addSubview:self.fullscreenButton];

    self.chatButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.chatButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.chatButton setTitle:@"Чат" forState:UIControlStateNormal];
    [self.chatButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.chatButton.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    self.chatButton.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.58];
    self.chatButton.layer.cornerRadius = 11.0;
    self.chatButton.accessibilityLabel = @"Открыть чат трансляции";
    [self.chatButton addTarget:self action:@selector(openChat) forControlEvents:UIControlEventTouchUpInside];
    [self.videoSurface addSubview:self.chatButton];

    self.vodButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.vodButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.vodButton setTitle:@"Записи канала" forState:UIControlStateNormal];
    [self.vodButton setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
    self.vodButton.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    [self.vodButton addTarget:self action:@selector(openChannelVideos) forControlEvents:UIControlEventTouchUpInside];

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
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.text = @"Открой эфир. Нажми Play — полноэкранное видео откроется в системном плеере iOS.";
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
    [self.view addSubview:self.videoSurface];
    [self.view addSubview:self.statusLabel];
    [self.view addSubview:self.externalButton];
    [self.view addSubview:self.vodButton];
    [self.view addSubview:self.loadingIndicator];
    [self.view addSubview:self.retryButton];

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
        [self.videoSurface.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:10.0],
        [self.videoSurface.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-10.0],
        [self.videoSurface.heightAnchor constraintGreaterThanOrEqualToConstant:300.0],
        [self.statusLabel.topAnchor constraintEqualToAnchor:self.videoSurface.bottomAnchor constant:14.0],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:self.videoSurface.leadingAnchor],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:self.videoSurface.trailingAnchor],
        [self.externalButton.topAnchor constraintEqualToAnchor:self.statusLabel.bottomAnchor constant:8.0],
        [self.externalButton.leadingAnchor constraintEqualToAnchor:self.videoSurface.leadingAnchor],
        [self.externalButton.bottomAnchor constraintLessThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-8.0],
        [self.vodButton.topAnchor constraintEqualToAnchor:self.externalButton.bottomAnchor constant:8.0],
        [self.vodButton.leadingAnchor constraintEqualToAnchor:self.videoSurface.leadingAnchor],
        [self.vodButton.bottomAnchor constraintLessThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-8.0],
        [self.loadingIndicator.centerYAnchor constraintEqualToAnchor:self.videoSurface.centerYAnchor],
        [self.loadingIndicator.centerXAnchor constraintEqualToAnchor:self.videoSurface.centerXAnchor],
        [self.retryButton.topAnchor constraintEqualToAnchor:self.vodButton.bottomAnchor constant:4.0],
        [self.retryButton.leadingAnchor constraintEqualToAnchor:self.videoSurface.leadingAnchor],
        [self.retryButton.bottomAnchor constraintLessThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-8.0]
    ]];

    self.webViewConstraints = @[
        [self.webView.topAnchor constraintEqualToAnchor:self.videoSurface.topAnchor],
        [self.webView.leadingAnchor constraintEqualToAnchor:self.videoSurface.leadingAnchor],
        [self.webView.trailingAnchor constraintEqualToAnchor:self.videoSurface.trailingAnchor],
        [self.webView.bottomAnchor constraintEqualToAnchor:self.videoSurface.bottomAnchor]
    ];
    [NSLayoutConstraint activateConstraints:self.webViewConstraints];
    self.fullscreenButtonConstraints = @[
        [self.fullscreenButton.trailingAnchor constraintEqualToAnchor:self.videoSurface.trailingAnchor constant:-10.0],
        [self.fullscreenButton.bottomAnchor constraintEqualToAnchor:self.videoSurface.bottomAnchor constant:-10.0],
        [self.fullscreenButton.widthAnchor constraintEqualToConstant:38.0],
        [self.fullscreenButton.heightAnchor constraintEqualToConstant:38.0],
        [self.chatButton.leadingAnchor constraintEqualToAnchor:self.videoSurface.leadingAnchor constant:10.0],
        [self.chatButton.topAnchor constraintEqualToAnchor:self.videoSurface.topAnchor constant:10.0],
        [self.chatButton.widthAnchor constraintEqualToConstant:54.0],
        [self.chatButton.heightAnchor constraintEqualToConstant:34.0]
    ];
    [NSLayoutConstraint activateConstraints:self.fullscreenButtonConstraints];
}

- (void)toggleFullscreen {
    if (!self.isFullscreen) {
        self.retryButtonWasHidden = self.retryButton.hidden;
        self.externalButtonWasHidden = self.externalButton.hidden;
        self.loadingIndicatorWasHidden = self.loadingIndicator.hidden;
        self.fullscreen = YES;
        [NSLayoutConstraint deactivateConstraints:self.webViewConstraints];
        [NSLayoutConstraint deactivateConstraints:self.fullscreenButtonConstraints];
        [self.webView removeFromSuperview];

        self.fullscreenSurface = [[UIView alloc] initWithFrame:CGRectZero];
        self.fullscreenSurface.translatesAutoresizingMaskIntoConstraints = NO;
        self.fullscreenSurface.backgroundColor = [UIColor blackColor];
        [self.view addSubview:self.fullscreenSurface];

        [self.fullscreenSurface addSubview:self.webView];
        [self.fullscreenSurface addSubview:self.fullscreenButton];
        self.fullscreenConstraints = @[
            [self.fullscreenSurface.topAnchor constraintEqualToAnchor:self.view.topAnchor],
            [self.fullscreenSurface.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
            [self.fullscreenSurface.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
            [self.fullscreenSurface.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
            [self.webView.topAnchor constraintEqualToAnchor:self.fullscreenSurface.topAnchor],
            [self.webView.leadingAnchor constraintEqualToAnchor:self.fullscreenSurface.leadingAnchor],
            [self.webView.trailingAnchor constraintEqualToAnchor:self.fullscreenSurface.trailingAnchor],
            [self.webView.bottomAnchor constraintEqualToAnchor:self.fullscreenSurface.bottomAnchor],
            [self.fullscreenButton.trailingAnchor constraintEqualToAnchor:self.fullscreenSurface.trailingAnchor constant:-14.0],
            [self.fullscreenButton.bottomAnchor constraintEqualToAnchor:self.fullscreenSurface.bottomAnchor constant:-14.0],
            [self.fullscreenButton.widthAnchor constraintEqualToConstant:42.0],
            [self.fullscreenButton.heightAnchor constraintEqualToConstant:42.0]
        ];
        [NSLayoutConstraint activateConstraints:self.fullscreenConstraints];
        self.fullscreenButton.layer.cornerRadius = 21.0;
        [self.fullscreenButton setTitle:@"×" forState:UIControlStateNormal];
        self.fullscreenButton.accessibilityLabel = @"Выйти из полноэкранного режима";
        self.fullscreenSurface.layer.zPosition = 1000.0;
        self.view.backgroundColor = [UIColor blackColor];
        self.statusLabel.hidden = YES;
        self.miniPlayerButton.hidden = YES;
        self.chatButton.hidden = YES;
        self.externalButton.hidden = YES;
        self.vodButton.hidden = YES;
        self.retryButton.hidden = YES;
        self.loadingIndicator.hidden = YES;
    } else {
        self.fullscreen = NO;
        [NSLayoutConstraint deactivateConstraints:self.fullscreenConstraints];
        [self.webView removeFromSuperview];
        [self.fullscreenButton removeFromSuperview];
        [self.fullscreenSurface removeFromSuperview];
        self.fullscreenSurface = nil;

        [self.videoSurface addSubview:self.webView];
        [self.videoSurface addSubview:self.fullscreenButton];
        [NSLayoutConstraint activateConstraints:self.webViewConstraints];
        [NSLayoutConstraint activateConstraints:self.fullscreenButtonConstraints];
        self.fullscreenButton.layer.cornerRadius = 17.0;
        [self.fullscreenButton setTitle:@"⛶" forState:UIControlStateNormal];
        self.fullscreenButton.accessibilityLabel = @"Полноэкранный режим";
        self.view.backgroundColor = TWINColorBackground();
        self.statusLabel.hidden = NO;
        self.miniPlayerButton.hidden = NO;
        self.chatButton.hidden = NO;
        self.externalButton.hidden = self.externalButtonWasHidden;
        self.vodButton.hidden = NO;
        self.retryButton.hidden = self.retryButtonWasHidden;
        self.loadingIndicator.hidden = self.loadingIndicatorWasHidden;
    }
    [self setNeedsStatusBarAppearanceUpdate];
    [self.view setNeedsLayout];
}

- (void)loadChannelWhenAvailable {
    NSString *login = [self.channelLogin stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"];
    if (login.length == 0 || [login rangeOfCharacterFromSet:[allowed invertedSet]].location != NSNotFound) {
        self.statusLabel.text = @"Не удалось определить имя канала. Вернись к списку эфиров и выбери канал ещё раз.";
        return;
    }

    // Load Twitch's official video player directly. The old mobile channel page relies on
    // newer web features that are unreliable in the iOS 12 WebKit shipped with iPhone 6.
    // Inline playback is disabled above so iOS uses its native fullscreen media UI.
    NSURLComponents *playerComponents = [NSURLComponents componentsWithString:@"https://player.twitch.tv/"];
    playerComponents.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"channel" value:login],
        // Twitch requires the parent host to be declared for embedded playback.
        // The player is loaded as the top-level WKWebView document.
        [NSURLQueryItem queryItemWithName:@"parent" value:@"player.twitch.tv"],
        [NSURLQueryItem queryItemWithName:@"autoplay" value:@"false"],
        [NSURLQueryItem queryItemWithName:@"muted" value:@"false"],
        [NSURLQueryItem queryItemWithName:@"theme" value:@"dark"]
    ];
    NSURL *url = playerComponents.URL;
    if (!url) {
        self.statusLabel.text = @"Некорректная ссылка на канал Twitch.";
        return;
    }

    self.externalButton.hidden = NO;
    self.retryButton.hidden = YES;
    self.statusLabel.text = @"Загружаем официальный видеоплеер Twitch. Нажми Play; для лучшего просмотра поверни iPhone горизонтально.";
    [self.loadingIndicator startAnimating];
    [self.webView loadRequest:[NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30.0]];
}


- (void)openChannelVideos {
    if (self.channelLogin.length == 0) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Записи недоступны" message:@"Для этого экрана не определён логин Twitch-канала." preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    self.vodButton.enabled = NO;
    [self.vodButton setTitle:@"Загрузка записей…" forState:UIControlStateNormal];
    [[TWINTwitchAPIClient sharedClient] getVideosForChannelLogin:self.channelLogin completion:^(NSArray<NSDictionary *> * _Nullable items, NSError * _Nullable error) {
        self.vodButton.enabled = YES;
        [self.vodButton setTitle:@"Записи канала" forState:UIControlStateNormal];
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
                NSString *urlString = [NSString stringWithFormat:@"https://m.twitch.tv/videos/%@", videoID];
                NSURL *url = [NSURL URLWithString:urlString];
                if (url) {
                    self.statusLabel.text = @"Открыта запись Twitch. Нажми Play внутри страницы для начала просмотра.";
                    self.retryButton.hidden = YES;
                    [self.webView loadRequest:[NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30.0]];
                }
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
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://www.twitch.tv/%@", self.channelLogin]];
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
    BOOL allowed = [scheme isEqualToString:@"https"];
    decisionHandler(allowed ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}

- (void)webView:(WKWebView *)webView didStartProvisionalNavigation:(WKNavigation *)navigation {
    [self.loadingIndicator startAnimating];
    self.retryButton.hidden = YES;
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    [self.loadingIndicator stopAnimating];
    self.retryButton.hidden = YES;
    self.statusLabel.text = @"Плеер Twitch загружен. Нажми Play — iOS откроет системный полноэкранный видеоплеер. Для лучшего размера поверни iPhone горизонтально.";
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (error.code == NSURLErrorCancelled) return;
    [self.loadingIndicator stopAnimating];
    self.statusLabel.text = [NSString stringWithFormat:@"Не удалось загрузить видеоплеер Twitch: %@. Проверь подключение или открой канал в Safari.", error.localizedDescription ?: @"ошибка сети"];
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

- (void)adoptWebView:(WKWebView *)webView {
    self.webView = webView;
}

- (void)minimizePlayer {
    if (!self.webView || self.isMovingFromParentViewController) return;
    if (self.isFullscreen) {
        [self toggleFullscreen];
    }
    TWINRootTabBarController *root = (TWINRootTabBarController *)self.tabBarController;
    if (![root isKindOfClass:[TWINRootTabBarController class]]) return;
    [NSLayoutConstraint deactivateConstraints:self.webViewConstraints];
    [root showMiniPlayerWithWebView:self.webView channelName:self.channelName ?: @"Twitch" channelLogin:self.channelLogin ?: @""];
    self.webView.navigationDelegate = nil;
    self.webView.UIDelegate = nil;
    self.webView = nil;
    [self.navigationController popViewControllerAnimated:YES];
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
    return self.isFullscreen;
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (self.isMovingFromParentViewController) {
        [self.webView stopLoading];
        if (self.isFullscreen) {
            [NSLayoutConstraint deactivateConstraints:self.fullscreenConstraints];
        }
        self.webView.navigationDelegate = nil;
        self.webView.UIDelegate = nil;
        [self.webView removeFromSuperview];
        self.webView = nil;
    }
}

@end
