#import "TWINScreenViewController.h"
#import <ImageIO/ImageIO.h>
#import <objc/runtime.h>
#import "TWINTheme.h"
#import "TWINPlayerViewController.h"
#import "TWINEngineDemoViewController.h"
#import "../Services/TWINOAuthManager.h"
#import "../Services/TWINTwitchAPIClient.h"
#import "../Services/TWINChatManager.h"
#import <CoreImage/CoreImage.h>


static NSString * const TWINErrorHistoryDefaultsKey = @"TWINErrorHistory";

static void TWINRecordError(NSString *code, NSString *message) {
    if (code.length == 0) return;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableArray *history = [[defaults arrayForKey:TWINErrorHistoryDefaultsKey] mutableCopy] ?: [NSMutableArray array];
    NSDictionary *entry = @{
        @"code": code,
        @"message": message ?: @"",
        @"date": @([[NSDate date] timeIntervalSince1970])
    };
    [history insertObject:entry atIndex:0];
    if (history.count > 100) [history removeObjectsInRange:NSMakeRange(100, history.count - 100)];
    [defaults setObject:history forKey:TWINErrorHistoryDefaultsKey];
}

static char TWINFeedImageTaskAssociationKey;
static char TWINFeedImageRequestAssociationKey;

static void TWINCancelImageTaskForView(UIImageView *imageView) {
    if (!imageView) return;
    NSURLSessionDataTask *previousTask = objc_getAssociatedObject(imageView, &TWINFeedImageTaskAssociationKey);
    [previousTask cancel];
    objc_setAssociatedObject(imageView, &TWINFeedImageTaskAssociationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(imageView, &TWINFeedImageRequestAssociationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static NSURLSession *TWINImageLoadingSession(void) {
    static NSURLSession *session;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        configuration.timeoutIntervalForRequest = 15.0;
        configuration.timeoutIntervalForResource = 25.0;
        configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        configuration.URLCache = nil;
        session = [NSURLSession sessionWithConfiguration:configuration];
    });
    return session;
}

static UIImage *TWINDownsampleImage(NSData *data, size_t maximumPixelSize) {
    if (data.length == 0 || data.length > 8 * 1024 * 1024 || maximumPixelSize == 0) return nil;

    CGImageSourceRef imageSource = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!imageSource) return nil;

    NSDictionary *decodeOptions = @{
        (NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (NSString *)kCGImageSourceShouldCacheImmediately: @YES,
        (NSString *)kCGImageSourceThumbnailMaxPixelSize: @(maximumPixelSize)
    };
    CGImageRef decodedImage = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, (__bridge CFDictionaryRef)decodeOptions);
    CFRelease(imageSource);
    if (!decodedImage) return nil;

    UIImage *image = [UIImage imageWithCGImage:decodedImage
                                         scale:MAX(1.0, UIScreen.mainScreen.scale)
                                   orientation:UIImageOrientationUp];
    CGImageRelease(decodedImage);
    return image;
}


@interface TWINDeviceCodeViewController : UIViewController
@property (nonatomic, strong) UIImageView *qrImageView;
@property (nonatomic, strong) UILabel *codeLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, copy) NSString *verificationURL;
@property (nonatomic, copy) void (^cancelHandler)(void);
- (void)setAuthorizationURL:(NSString *)url userCode:(NSString *)userCode;
@end

@implementation TWINDeviceCodeViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = TWINColorBackground();

    UILabel *title = [[UILabel alloc] init];
    title.text = @"Вход в Twitch";
    title.textColor = TWINColorTextPrimary();
    title.font = [UIFont systemFontOfSize:23 weight:UIFontWeightBold];
    title.textAlignment = NSTextAlignmentCenter;

    UILabel *instructions = [[UILabel alloc] init];
    instructions.text = @"Открой камеру на другом телефоне и отсканируй QR-код. Затем войди в Twitch и подтверди доступ для TWIN.";
    instructions.textColor = TWINColorTextSecondary();
    instructions.font = [UIFont systemFontOfSize:14];
    instructions.numberOfLines = 0;
    instructions.textAlignment = NSTextAlignmentCenter;

    self.qrImageView = [[UIImageView alloc] init];
    self.qrImageView.translatesAutoresizingMaskIntoConstraints = NO;
    self.qrImageView.backgroundColor = [UIColor whiteColor];
    self.qrImageView.contentMode = UIViewContentModeScaleAspectFit;
    self.qrImageView.layer.cornerRadius = 14;
    self.qrImageView.clipsToBounds = YES;

    self.codeLabel = [[UILabel alloc] init];
    self.codeLabel.text = @"Готовим QR-код…";
    self.codeLabel.textColor = TWINColorTextPrimary();
    self.codeLabel.font = [UIFont fontWithName:@"Menlo-Bold" size:25] ?: [UIFont boldSystemFontOfSize:25];
    self.codeLabel.textAlignment = NSTextAlignmentCenter;

    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.text = @"Подключаемся к Twitch…";
    self.statusLabel.textColor = TWINColorTextSecondary();
    self.statusLabel.font = [UIFont systemFontOfSize:12];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.textAlignment = NSTextAlignmentCenter;

    UIButton *openButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [openButton setTitle:@"Открыть ссылку на этом устройстве" forState:UIControlStateNormal];
    [openButton setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
    openButton.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [openButton addTarget:self action:@selector(openVerificationURL) forControlEvents:UIControlEventTouchUpInside];

    UIButton *closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [closeButton setTitle:@"Отмена" forState:UIControlStateNormal];
    [closeButton setTitleColor:TWINColorTextSecondary() forState:UIControlStateNormal];
    closeButton.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [closeButton addTarget:self action:@selector(closeAuthorization) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title, instructions, self.qrImageView, self.codeLabel, self.statusLabel, openButton, closeButton]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.spacing = 15;
    [self.view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:24],
        [stack.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-24],
        [stack.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [self.qrImageView.widthAnchor constraintEqualToConstant:220],
        [self.qrImageView.heightAnchor constraintEqualToConstant:220],
    ]];
    self.qrImageView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.qrImageView.widthAnchor constraintLessThanOrEqualToAnchor:stack.widthAnchor].active = YES;
    self.qrImageView.contentMode = UIViewContentModeScaleAspectFit;
}

- (void)setAuthorizationURL:(NSString *)url userCode:(NSString *)userCode {
    self.verificationURL = url;
    self.codeLabel.text = userCode ?: @"";
    NSData *data = [url dataUsingEncoding:NSUTF8StringEncoding];
    CIFilter *filter = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    [filter setValue:data forKey:@"inputMessage"];
    [filter setValue:@"H" forKey:@"inputCorrectionLevel"];
    CIImage *output = filter.outputImage;
    if (output) {
        CGFloat scale = 8.0;
        CIImage *scaled = [output imageByApplyingTransform:CGAffineTransformMakeScale(scale, scale)];
        CIContext *context = [CIContext contextWithOptions:nil];
        CGImageRef image = [context createCGImage:scaled fromRect:scaled.extent];
        if (image) {
            self.qrImageView.image = [UIImage imageWithCGImage:image];
            CGImageRelease(image);
        }
    }
    self.statusLabel.text = @"Отсканируй код и подтверди вход. TWIN завершит авторизацию автоматически.";
}

- (void)openVerificationURL {
    NSURL *url = [NSURL URLWithString:self.verificationURL ?: @""];
    if (url) [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
}

- (void)closeAuthorization {
    if (self.cancelHandler) self.cancelHandler();
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

@interface TWINScreenViewController () <UIGestureRecognizerDelegate, TWINChatManagerDelegate>
@property (nonatomic, strong) UIStackView *contentStack;
@property (nonatomic, weak) UIScrollView *mainScrollView;
@property (nonatomic, strong) UIRefreshControl *feedRefreshControl;
@property (nonatomic, strong) NSMutableArray<UIView *> *followedStreamCards;
@property (nonatomic, strong) UISegmentedControl *searchTypeControl;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *streamItems;
@property (nonatomic, strong) NSMutableArray<UIView *> *liveStreamViews;
@property (nonatomic, copy) NSArray<NSDictionary *> *followedLiveStreamItems;
@property (nonatomic, assign) NSUInteger visibleFollowedStreamCount;
@property (nonatomic, strong) UIButton *loadMoreFollowedStreamsButton;
@property (nonatomic, assign) NSUInteger streamRequestGeneration;
@property (nonatomic, assign) BOOL streamRequestInProgress;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *followedChannelItems;
@property (nonatomic, strong) NSMutableSet<NSString *> *loadedFollowedChannelLogins;
@property (nonatomic, strong) NSMutableSet<NSString *> *seenFollowedChannelCursors;
@property (nonatomic, strong) NSMutableArray<UIView *> *followedChannelTransientViews;
@property (nonatomic, strong) UIStackView *followedChannelStack;
@property (nonatomic, strong) UIButton *loadMoreFollowedChannelsButton;
@property (nonatomic, copy) NSString *followedChannelsCursor;
@property (nonatomic, assign) NSUInteger followedChannelRequestGeneration;
@property (nonatomic, assign) BOOL followedChannelRequestInProgress;
@property (nonatomic, assign) NSUInteger searchRequestGeneration;
@property (nonatomic, strong) UISearchBar *channelSearchBar;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *searchItems;
@property (nonatomic, strong) NSMutableArray<UIView *> *searchResultViews;
@property (nonatomic, strong) NSMutableArray<UIButton *> *appIconChoiceButtons;
@property (nonatomic, strong) NSMutableArray<UIButton *> *followedChannelButtons;
@property (nonatomic, strong) NSMutableArray<UIImageView *> *followedChannelPreviewViews;
@property (nonatomic, strong) NSMutableArray<UILabel *> *followedChannelLiveLabels;
@property (nonatomic, strong) NSMutableArray<UILabel *> *followedChannelStreamTitleLabels;
@property (nonatomic, strong) NSMutableArray<UILabel *> *followedChannelStreamDetailLabels;
@property (nonatomic, strong) NSMutableSet<NSString *> *liveFollowedChannelLogins;
@property (nonatomic, strong) NSDictionary<NSString *, NSDictionary *> *followedStreamsByLogin;
@property (nonatomic, strong) UIImageView *profileAvatarView;
@property (nonatomic, strong) UILabel *profileNameLabel;
@property (nonatomic, strong) UILabel *profileDetailLabel;
@property (nonatomic, assign) NSUInteger profileRequestGeneration;
@property (nonatomic, copy) NSString *screenStateSignature;
@property (nonatomic, strong) UIProgressView *diagnosticProgressView;
@property (nonatomic, strong) UILabel *diagnosticStatusLabel;
@property (nonatomic, strong) UIButton *diagnosticStartButton;
@property (nonatomic, strong) UIStackView *diagnosticResultsStack;
@property (nonatomic, strong) TWINChatManager *diagnosticChatManager;
@property (nonatomic, assign) NSUInteger diagnosticGeneration;
@property (nonatomic, assign) BOOL diagnosticRunning;
@property (nonatomic, copy) NSString *diagnosticUsername;
@property (nonatomic, copy) NSString *diagnosticChannelLogin;
@property (nonatomic, copy) NSString *diagnosticAccessToken;
@property (nonatomic, copy) NSString *diagnosticClientID;
@property (nonatomic, copy) NSArray<NSString *> *diagnosticScopes;

- (void)loadTopStreams;
- (void)loadFollowedStreams;
- (void)appendNextFollowedStreamBatch;
- (void)showMoreFollowedStreams;
- (void)loadFollowedChannels;
- (void)loadMoreFollowedChannels;
- (void)requestFollowedChannelsAfterCursor:(nullable NSString *)cursor;
- (void)updateFollowedChannelLiveBadges;
- (void)applyFollowedStreamPreviews;
- (void)openSelectedFollowedChannel:(UIButton *)sender;
@end

@implementation TWINScreenViewController

- (void)updateFollowedChannelLiveBadges {
    NSUInteger count = MIN(self.followedChannelButtons.count, self.followedChannelItems.count);
    for (NSUInteger index = 0; index < count; index++) {
        NSDictionary *channel = self.followedChannelItems[index];
        NSString *login = [channel[@"broadcaster_login"] isKindOfClass:[NSString class]]
            ? [channel[@"broadcaster_login"] lowercaseString] : @"";
        BOOL isLive = [self.liveFollowedChannelLogins containsObject:login];
        UILabel *badge = index < self.followedChannelLiveLabels.count ? self.followedChannelLiveLabels[index] : nil;
        badge.hidden = !isLive;
        UILabel *streamTitleLabel = index < self.followedChannelStreamTitleLabels.count ? self.followedChannelStreamTitleLabels[index] : nil;
        UILabel *streamDetailLabel = index < self.followedChannelStreamDetailLabels.count ? self.followedChannelStreamDetailLabels[index] : nil;
        UIButton *button = self.followedChannelButtons[index];
        button.accessibilityValue = isLive ? @"В эфире" : @"Не в эфире";
        NSDictionary *stream = self.followedStreamsByLogin[login];
        UIImageView *preview = index < self.followedChannelPreviewViews.count ? self.followedChannelPreviewViews[index] : nil;
        if (!isLive) {
            streamTitleLabel.text = @"Не в эфире";
            NSString *followedAt = [channel[@"followed_at"] isKindOfClass:[NSString class]] ? channel[@"followed_at"] : @"";
            NSString *followDate = followedAt.length >= 10 ? [followedAt substringToIndex:10] : @"";
            streamDetailLabel.text = followDate.length > 0 ? [NSString stringWithFormat:@"Подписка с %@", followDate] : @"Офлайн";
            if (preview) {
                TWINCancelImageTaskForView(preview);
                preview.image = nil;
                preview.accessibilityIdentifier = nil;
            }
        } else if (stream) {
            NSString *streamTitle = [stream[@"title"] isKindOfClass:[NSString class]] ? stream[@"title"] : @"Прямой эфир";
            NSString *game = [stream[@"game_name"] isKindOfClass:[NSString class]] ? stream[@"game_name"] : @"Категория не указана";
            NSNumber *viewers = [stream[@"viewer_count"] isKindOfClass:[NSNumber class]] ? stream[@"viewer_count"] : @0;
            streamTitleLabel.text = streamTitle;
            streamDetailLabel.text = [NSString stringWithFormat:@"%@ · %@ зрителей", game, viewers];
            if (preview) {
                NSString *url = [self thumbnailURLForStream:stream];
                if (url.length > 0 && ![preview.accessibilityIdentifier isEqualToString:url]) {
                    [self loadFeedImageFromURL:url intoImageView:preview];
                }
            }
        }
    }
}

- (void)applyFollowedStreamPreviews {
    [self updateFollowedChannelLiveBadges];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(handleFeedMemoryWarning:) name:UIApplicationDidReceiveMemoryWarningNotification object:nil];
    self.view.backgroundColor = TWINColorBackground();
    [self buildBaseLayout];
    [self buildScreenContent];
    self.screenStateSignature = [self currentScreenStateSignature];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];

    NSString *currentSignature = [self currentScreenStateSignature];
    if (self.screenStateSignature.length > 0 && ![self.screenStateSignature isEqualToString:currentSignature]) {
        [self rebuildCurrentScreen];
    }
    self.screenStateSignature = currentSignature;
}

- (void)buildBaseLayout {
    UIScrollView *scrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
    self.mainScrollView = scrollView;
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.alwaysBounceVertical = YES;
    scrollView.showsVerticalScrollIndicator = NO;
    if (self.screenType == TWINScreenTypeHome || self.screenType == TWINScreenTypeFollowing) {
        self.feedRefreshControl = [[UIRefreshControl alloc] init];
        [self.feedRefreshControl addTarget:self action:@selector(refreshVisibleStreams) forControlEvents:UIControlEventValueChanged];
        [scrollView addSubview:self.feedRefreshControl];
    }
    [self.view addSubview:scrollView];

    [NSLayoutConstraint activateConstraints:@[
        [scrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];

    self.contentStack = [[UIStackView alloc] initWithFrame:CGRectZero];
    self.contentStack.translatesAutoresizingMaskIntoConstraints = NO;
    self.contentStack.axis = UILayoutConstraintAxisVertical;
    self.contentStack.spacing = 16.0;
    self.contentStack.alignment = UIStackViewAlignmentFill;
    [scrollView addSubview:self.contentStack];

    [NSLayoutConstraint activateConstraints:@[
        [self.contentStack.topAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.topAnchor constant:22.0],
        [self.contentStack.leadingAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.leadingAnchor constant:18.0],
        [self.contentStack.trailingAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.trailingAnchor constant:-18.0],
        [self.contentStack.bottomAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.bottomAnchor constant:-28.0]
    ]];
}

- (void)buildScreenContent {
    switch (self.screenType) {
        case TWINScreenTypeHome: [self buildHomeScreen]; break;
        case TWINScreenTypeFollowing: [self buildFollowingScreen]; break;
        case TWINScreenTypeSearch: [self buildSearchScreen]; break;
        case TWINScreenTypeProfile: [self buildProfileScreen]; break;
        case TWINScreenTypeSettings: [self buildSettingsScreen]; break;
        case TWINScreenTypeAccessibility: [self buildDiagnosticsScreen]; break;
    }
}

- (UILabel *)labelWithText:(NSString *)text size:(CGFloat)size weight:(UIFontWeight)weight color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = text;
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = color;
    label.numberOfLines = 0;
    return label;
}

- (void)addHeader:(NSString *)title subtitle:(NSString *)subtitle {
    UILabel *brand = [self labelWithText:@"TWIN" size:29.0 weight:UIFontWeightBold color:TWINColorTextPrimary()];
    [self.contentStack addArrangedSubview:brand];
    [self.contentStack addArrangedSubview:[self labelWithText:title size:23.0 weight:UIFontWeightBold color:TWINColorTextPrimary()]];
    if (subtitle.length > 0) {
        [self.contentStack addArrangedSubview:[self labelWithText:subtitle size:13.0 weight:UIFontWeightRegular color:TWINColorTextSecondary()]];
    }
}

- (UIView *)cardWithTitle:(NSString *)title detail:(NSString *)detail {
    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = TWINColorSurface();
    card.layer.cornerRadius = 16.0;
    card.layer.masksToBounds = YES;

    UILabel *titleLabel = [self labelWithText:title size:16.0 weight:UIFontWeightSemibold color:TWINColorTextPrimary()];
    UILabel *detailLabel = [self labelWithText:detail size:13.0 weight:UIFontWeightRegular color:TWINColorTextSecondary()];
    UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[titleLabel, detailLabel]];
    labels.translatesAutoresizingMaskIntoConstraints = NO;
    labels.axis = UILayoutConstraintAxisVertical;
    labels.spacing = 6.0;
    [card addSubview:labels];

    [NSLayoutConstraint activateConstraints:@[
        [labels.topAnchor constraintEqualToAnchor:card.topAnchor constant:16.0],
        [labels.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [labels.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],
        [labels.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16.0]
    ]];
    return card;
}

- (UIButton *)primaryButtonWithTitle:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.backgroundColor = TWINColorPurple();
    button.layer.cornerRadius = 13.0;
    button.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [button setTitle:title forState:UIControlStateNormal];
    button.contentEdgeInsets = UIEdgeInsetsMake(13.0, 18.0, 13.0, 18.0);
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (NSArray<NSString *> *)savedFavoriteChannels {
    NSArray *stored = [[NSUserDefaults standardUserDefaults] stringArrayForKey:@"TWINFavoriteChannels"];
    return stored ?: @[];
}

- (NSString *)configuredTwitchClientID {
    NSString *savedID = [[NSUserDefaults standardUserDefaults] stringForKey:@"TWINTwitchClientID"];
    if (savedID.length > 0) {
        return [savedID stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }
    return [[NSBundle mainBundle] objectForInfoDictionaryKey:@"TwitchClientID"] ?: @"";
}

- (NSString *)currentScreenStateSignature {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *authState = [[TWINOAuthManager sharedManager] storedAccessToken].length > 0 ? @"signed-in" : @"guest";
    NSString *clientID = [self configuredTwitchClientID] ?: @"";
    NSString *userID = [defaults stringForKey:@"TWINUserID"] ?: @"";
    NSString *login = [defaults stringForKey:@"TWINUserLogin"] ?: @"";
    NSString *favorites = [[self savedFavoriteChannels] componentsJoinedByString:@","];
    NSArray<NSString *> *scopes = [defaults arrayForKey:@"TWINGrantedOAuthScopes"] ?: @[];
    NSString *scopeSignature = [scopes componentsJoinedByString:@","];
    BOOL chatEnabled = [defaults boolForKey:@"TWINChatEnabled"];
    BOOL legacyEmbedEnabled = [defaults boolForKey:@"TWINLegacyTwitchEmbedEnabled"];

    // Never include access/refresh tokens in this UI refresh signature.
    return [NSString stringWithFormat:@"%@|%@|%@|%@|%@|%@|%d|%d",
        authState, clientID, userID, login, favorites, scopeSignature, chatEnabled, legacyEmbedEnabled];
}

- (BOOL)isValidChannelLogin:(NSString *)login {
    if (login.length < 1 || login.length > 25) return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"];
    return [login rangeOfCharacterFromSet:[allowed invertedSet]].location == NSNotFound;
}

- (void)saveFavoriteChannel:(NSString *)login {
    NSString *normalized = [login.lowercaseString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![self isValidChannelLogin:normalized]) return;
    NSMutableArray<NSString *> *favorites = [[self savedFavoriteChannels] mutableCopy];
    if (![favorites containsObject:normalized]) {
        [favorites addObject:normalized];
        [[NSUserDefaults standardUserDefaults] setObject:favorites forKey:@"TWINFavoriteChannels"];
    }
}

- (void)openChannelLogin:(NSString *)login {
    NSString *normalized = [login.lowercaseString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![self isValidChannelLogin:normalized]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Некорректный канал"
            message:@"Введи Twitch-логин: от 1 до 25 символов, только латинские буквы, цифры и _."
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Понятно" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    TWINPlayerViewController *player = [[TWINPlayerViewController alloc] init];
    player.channelLogin = normalized;
    player.channelName = [NSString stringWithFormat:@"@%@", normalized];
    [self.navigationController pushViewController:player animated:YES];
}

- (void)promptForChannel {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Открыть Twitch-канал"
        message:@"Введи логин канала. Client ID и вход в аккаунт не нужны."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"например, shroud";
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.keyboardType = UIKeyboardTypeASCIICapable;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Открыть" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self openChannelLogin:alert.textFields.firstObject.text ?: @""];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}


- (void)buildHomeScreen {
    BOOL signedIn = [[TWINOAuthManager sharedManager] storedAccessToken].length > 0;
    BOOL apiReady = signedIn && [self configuredTwitchClientID].length > 0;

    [self addHeader:@"Главная" subtitle:@"Смотри, что сейчас происходит на Twitch."];

    if (apiReady) {
        [self.contentStack addArrangedSubview:[self labelWithText:@"ПРЯМО СЕЙЧАС" size:11.0 weight:UIFontWeightBold color:TWINColorTextSecondary()]];
        self.streamItems = [NSMutableArray array];
        self.liveStreamViews = [NSMutableArray array];
        [self loadTopStreams];
    } else {
        NSString *detail = signedIn
            ? @"Client ID не настроен. Добавь его в настройках, чтобы TWIN мог получать список прямых эфиров."
            : @"Войди через Twitch, чтобы загрузить настоящую ленту прямых эфиров с обложками, зрителями и каналами.";
        [self.contentStack addArrangedSubview:[self cardWithTitle:@"Лента Twitch не подключена" detail:detail]];
        if (!signedIn && [self configuredTwitchClientID].length > 0) {
            [self.contentStack addArrangedSubview:[self primaryButtonWithTitle:@"Войти по QR-коду" action:@selector(showDeviceCodeLogin)]];
        }
        [self.contentStack addArrangedSubview:[self primaryButtonWithTitle:@"Открыть канал вручную" action:@selector(promptForChannel)]];
    }

    NSArray<NSString *> *favorites = [self savedFavoriteChannels];
    if (favorites.count > 0) {
        [self.contentStack addArrangedSubview:[self labelWithText:@"ИЗБРАННЫЕ КАНАЛЫ" size:11.0 weight:UIFontWeightBold color:TWINColorTextSecondary()]];
        for (NSString *login in favorites) {
            UIButton *favorite = [self primaryButtonWithTitle:[NSString stringWithFormat:@"▶  %@", login] action:@selector(openFavoriteFromHome:)];
            favorite.accessibilityIdentifier = login;
            [self.contentStack addArrangedSubview:favorite];
        }
    }
}

- (void)openFavoriteFromHome:(UIButton *)sender {
    [self openChannelLogin:sender.accessibilityIdentifier ?: @""];
}

- (void)buildFollowingScreen {
    [self addHeader:@"Избранное" subtitle:@"Локальные каналы и активные эфиры из твоих подписок."];

    [self.contentStack addArrangedSubview:[self primaryButtonWithTitle:@"Добавить канал" action:@selector(promptToAddFavorite)]];
    NSArray<NSString *> *favorites = [self savedFavoriteChannels];
    if (favorites.count == 0) {
        [self.contentStack addArrangedSubview:[self cardWithTitle:@"Список пока пуст"
            detail:@"Добавь Twitch-логин вручную. Список сохранится на устройстве и не требует аккаунта."]];
    } else {
        for (NSUInteger index = 0; index < favorites.count; index++) {
            NSString *login = favorites[index];
            UIView *row = [[UIView alloc] initWithFrame:CGRectZero];
            row.backgroundColor = TWINColorSurface();
            row.layer.cornerRadius = 14.0;
            UIButton *open = [UIButton buttonWithType:UIButtonTypeSystem];
            [open setTitle:[NSString stringWithFormat:@"▶  %@", login] forState:UIControlStateNormal];
            [open setTitleColor:TWINColorTextPrimary() forState:UIControlStateNormal];
            open.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
            open.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
            open.tag = (NSInteger)index;
            [open addTarget:self action:@selector(openFavoriteAtIndex:) forControlEvents:UIControlEventTouchUpInside];
            UIButton *remove = [UIButton buttonWithType:UIButtonTypeSystem];
            [remove setTitle:@"Убрать" forState:UIControlStateNormal];
            [remove setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
            remove.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
            remove.tag = (NSInteger)index;
            [remove addTarget:self action:@selector(removeFavoriteAtIndex:) forControlEvents:UIControlEventTouchUpInside];
            open.translatesAutoresizingMaskIntoConstraints = NO;
            remove.translatesAutoresizingMaskIntoConstraints = NO;
            [row addSubview:open];
            [row addSubview:remove];
            [NSLayoutConstraint activateConstraints:@[
                [row.heightAnchor constraintEqualToConstant:58.0],
                [open.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:14.0],
                [open.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
                [open.trailingAnchor constraintLessThanOrEqualToAnchor:remove.leadingAnchor constant:-8.0],
                [remove.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-14.0],
                [remove.centerYAnchor constraintEqualToAnchor:row.centerYAnchor]
            ]];
            [self.contentStack addArrangedSubview:row];
        }
    }

    BOOL signedIn = [[TWINOAuthManager sharedManager] storedAccessToken].length > 0;
    NSString *clientID = [self configuredTwitchClientID];

    [self.contentStack addArrangedSubview:[self labelWithText:@"КАНАЛЫ, НА КОТОРЫЕ ТЫ ПОДПИСАН" size:11.0 weight:UIFontWeightBold color:TWINColorTextSecondary()]];
    if (signedIn && clientID.length > 0) {
        self.followedChannelStack = [[UIStackView alloc] initWithFrame:CGRectZero];
        self.followedChannelStack.translatesAutoresizingMaskIntoConstraints = NO;
        self.followedChannelStack.axis = UILayoutConstraintAxisVertical;
        self.followedChannelStack.spacing = 9.0;
        self.followedChannelStack.alignment = UIStackViewAlignmentFill;
        [self.contentStack addArrangedSubview:self.followedChannelStack];
        [self loadFollowedChannels];

        [self.contentStack addArrangedSubview:[self labelWithText:@"СЕЙЧАС В ЭФИРЕ" size:11.0 weight:UIFontWeightBold color:TWINColorTextSecondary()]];
        [self.contentStack addArrangedSubview:[self primaryButtonWithTitle:@"Обновить подписки и эфиры" action:@selector(refreshVisibleStreams)]];
        [self loadFollowedStreams];
    } else {
        NSString *detail = signedIn
            ? @"Добавь Twitch Client ID в настройках приложения, чтобы загрузить список подписок и активные эфиры."
            : @"Войди через Twitch после настройки Client ID — TWIN покажет все каналы, на которые ты подписан, и те, которые сейчас ведут эфир.";
        [self.contentStack addArrangedSubview:[self cardWithTitle:@"Подписки Twitch не подключены" detail:detail]];
    }
}

- (void)promptToAddFavorite {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Добавить канал"
        message:@"Введи Twitch-логин канала."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"логин канала";
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.keyboardType = UIKeyboardTypeASCIICapable;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Сохранить" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *rawLogin = alert.textFields.firstObject.text ?: @"";
        NSString *login = [[rawLogin lowercaseString]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (![self isValidChannelLogin:login]) {
            UIAlertController *errorAlert = [UIAlertController alertControllerWithTitle:@"Некорректный логин"
                message:@"Используй от 1 до 25 символов: латинские буквы, цифры или подчёркивание."
                preferredStyle:UIAlertControllerStyleAlert];
            [errorAlert addAction:[UIAlertAction actionWithTitle:@"Понятно" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:errorAlert animated:YES completion:nil];
            return;
        }
        [self saveFavoriteChannel:login];
        [self rebuildCurrentScreen];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)openFavoriteAtIndex:(UIButton *)sender {
    NSArray<NSString *> *favorites = [self savedFavoriteChannels];
    if (sender.tag >= 0 && sender.tag < (NSInteger)favorites.count) {
        [self openChannelLogin:favorites[(NSUInteger)sender.tag]];
    }
}

- (void)removeFavoriteAtIndex:(UIButton *)sender {
    NSMutableArray<NSString *> *favorites = [[self savedFavoriteChannels] mutableCopy];
    if (sender.tag >= 0 && sender.tag < (NSInteger)favorites.count) {
        [favorites removeObjectAtIndex:(NSUInteger)sender.tag];
        [[NSUserDefaults standardUserDefaults] setObject:favorites forKey:@"TWINFavoriteChannels"];
        [self rebuildCurrentScreen];
    }
}

- (void)buildSearchScreen {
    [self addHeader:@"Поиск" subtitle:@"Ищи Twitch-каналы по имени или логину."];
    self.channelSearchBar = [[UISearchBar alloc] initWithFrame:CGRectZero];
    self.channelSearchBar.delegate = self;
    self.channelSearchBar.placeholder = @"Название или логин канала";
    self.channelSearchBar.searchBarStyle = UISearchBarStyleMinimal;
    self.channelSearchBar.barStyle = UIBarStyleBlack;
    self.channelSearchBar.tintColor = TWINColorPurple();
    self.channelSearchBar.backgroundColor = TWINColorSurface();
    self.channelSearchBar.layer.cornerRadius = 12.0;
    self.channelSearchBar.clipsToBounds = YES;
    [self.contentStack addArrangedSubview:self.channelSearchBar];
    self.searchTypeControl = [[UISegmentedControl alloc] initWithItems:@[@"Каналы", @"Категории"]];
    self.searchTypeControl.selectedSegmentIndex = 0;
    self.searchTypeControl.tintColor = TWINColorPurple();
    [self.searchTypeControl addTarget:self action:@selector(searchTypeChanged:) forControlEvents:UIControlEventValueChanged];
    [self.contentStack addArrangedSubview:self.searchTypeControl];
    [self.contentStack addArrangedSubview:[self cardWithTitle:@"Поиск Twitch"
        detail:@"С Client ID и авторизацией результаты загружаются из Twitch API. Без них можно открыть канал напрямую по логину."]];
    [self.contentStack addArrangedSubview:[self primaryButtonWithTitle:@"Открыть канал по логину" action:@selector(promptForChannel)]];
    self.searchItems = [NSMutableArray array];
    self.searchResultViews = [NSMutableArray array];
}

- (void)searchTypeChanged:(UISegmentedControl *)sender {
    self.channelSearchBar.placeholder = sender.selectedSegmentIndex == 1 ? @"Название игры или категории" : @"Название или логин канала";
    [self.channelSearchBar resignFirstResponder];
    [self removeSearchResultViews];
}

- (void)performCategorySearch:(NSString *)query {
    NSString *cleanQuery = [query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (cleanQuery.length == 0) return;
    NSString *clientID = [self configuredTwitchClientID];
    NSString *token = [[TWINOAuthManager sharedManager] storedAccessToken];
    if (clientID.length == 0 || token.length == 0) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Нужен Twitch API"
            message:@"Поиск категорий требует Client ID и входа через Twitch. Открытие канала по логину доступно в режиме гостя."
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Понятно" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }

    [self removeSearchResultViews];
    NSUInteger requestGeneration = self.searchRequestGeneration;
    UIView *loadingCard = [self cardWithTitle:@"Ищем категории…" detail:@"Запрос отправлен в Twitch."];
    [self.contentStack addArrangedSubview:loadingCard];
    [self.searchResultViews addObject:loadingCard];
    __weak typeof(self) weakSelf = self;
    [[TWINTwitchAPIClient sharedClient] searchCategoriesWithQuery:cleanQuery completion:^(NSArray<NSDictionary *> * _Nullable items, NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !strongSelf.isViewLoaded || strongSelf.screenType != TWINScreenTypeSearch ||
                strongSelf.searchRequestGeneration != requestGeneration || strongSelf.searchTypeControl.selectedSegmentIndex != 1) return;
            [strongSelf removeSearchResultViews];
            if (error || items.count == 0) {
                NSString *message = error.localizedDescription ?: @"Подходящие категории не найдены.";
                UIView *card = [strongSelf cardWithTitle:@"Нет результатов" detail:message];
                [strongSelf.contentStack addArrangedSubview:card];
                [strongSelf.searchResultViews addObject:card];
                return;
            }
            for (NSDictionary *item in items) {
                NSString *gameID = [item[@"id"] isKindOfClass:[NSString class]] ? item[@"id"] : @"";
                NSString *name = [item[@"name"] isKindOfClass:[NSString class]] ? item[@"name"] : @"Категория";
                if (gameID.length == 0) continue;
                UIButton *button = [strongSelf primaryButtonWithTitle:[NSString stringWithFormat:@"▣  %@", name] action:@selector(openSelectedCategory:)];
                button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
                button.tag = (NSInteger)strongSelf.searchItems.count;
                [strongSelf.searchItems addObject:item];
                [strongSelf.contentStack addArrangedSubview:button];
                [strongSelf.searchResultViews addObject:button];
            }
        });
    }];
}

- (void)openSelectedCategory:(UIButton *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)self.searchItems.count) return;
    NSDictionary *category = self.searchItems[(NSUInteger)sender.tag];
    NSString *gameID = category[@"id"];
    NSString *categoryName = category[@"name"] ?: @"Категория";
    [self removeSearchResultViews];
    NSUInteger requestGeneration = self.searchRequestGeneration;
    UIView *loadingCard = [self cardWithTitle:@"Загружаем эфиры" detail:categoryName];
    [self.contentStack addArrangedSubview:loadingCard];
    [self.searchResultViews addObject:loadingCard];
    __weak typeof(self) weakSelf = self;
    [[TWINTwitchAPIClient sharedClient] getStreamsForGameID:gameID completion:^(NSArray<NSDictionary *> * _Nullable items, NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !strongSelf.isViewLoaded || strongSelf.screenType != TWINScreenTypeSearch ||
                strongSelf.searchRequestGeneration != requestGeneration) return;
            [strongSelf removeSearchResultViews];
            if (error || items.count == 0) {
                UIView *card = [strongSelf cardWithTitle:@"Эфиров пока нет" detail:error.localizedDescription ?: [NSString stringWithFormat:@"В категории «%@» сейчас нет активных трансляций.", categoryName]];
                [strongSelf.contentStack addArrangedSubview:card];
                [strongSelf.searchResultViews addObject:card];
                return;
            }
            for (NSDictionary *item in items) {
                NSString *login = item[@"user_login"] ?: @"";
                NSString *name = item[@"user_name"] ?: login;
                if (login.length == 0 || ![strongSelf isValidChannelLogin:login]) continue;
                NSString *title = item[@"title"] ?: @"Прямой эфир";
                NSNumber *viewers = [item[@"viewer_count"] isKindOfClass:[NSNumber class]] ? item[@"viewer_count"] : @0;
                UIButton *button = [strongSelf primaryButtonWithTitle:[NSString stringWithFormat:@"● LIVE  %@\n%@ · %@ зрителей", name, title, viewers] action:@selector(openCategoryStream:)];
                button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
                button.titleLabel.numberOfLines = 2;
                button.tag = (NSInteger)strongSelf.searchItems.count;
                [strongSelf.searchItems addObject:item];
                [strongSelf.contentStack addArrangedSubview:button];
                [strongSelf.searchResultViews addObject:button];
            }
        });
    }];
}

- (void)openCategoryStream:(UIButton *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)self.searchItems.count) return;
    NSDictionary *item = self.searchItems[(NSUInteger)sender.tag];
    [self openChannelLogin:item[@"user_login"] ?: @""];
}

- (void)removeSearchResultViews {
    self.searchRequestGeneration += 1;
    for (UIView *view in self.searchResultViews) {
        [self.contentStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    [self.searchResultViews removeAllObjects];
    [self.searchItems removeAllObjects];
}

- (void)performChannelSearch:(NSString *)query {
    NSString *cleanQuery = [query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (cleanQuery.length == 0) return;
    if (self.searchTypeControl.selectedSegmentIndex == 1) {
        [self performCategorySearch:cleanQuery];
        return;
    }

    NSString *clientID = [self configuredTwitchClientID];
    NSString *token = [[TWINOAuthManager sharedManager] storedAccessToken];
    if (clientID.length == 0 || token.length == 0) {
        [self openChannelLogin:cleanQuery];
        return;
    }

    if (!self.searchResultViews) self.searchResultViews = [NSMutableArray array];
    if (!self.searchItems) self.searchItems = [NSMutableArray array];
    [self removeSearchResultViews];
    NSUInteger requestGeneration = self.searchRequestGeneration;
    UIView *loadingCard = [self cardWithTitle:@"Ищем каналы…" detail:@"Запрос отправлен в Twitch."];
    [self.contentStack addArrangedSubview:loadingCard];
    [self.searchResultViews addObject:loadingCard];

    __weak typeof(self) weakSelf = self;
    [[TWINTwitchAPIClient sharedClient] searchChannelsWithQuery:cleanQuery completion:^(NSArray<NSDictionary *> * _Nullable items, NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !strongSelf.isViewLoaded || strongSelf.screenType != TWINScreenTypeSearch ||
                strongSelf.searchRequestGeneration != requestGeneration) return;
            [strongSelf removeSearchResultViews];
            if (error) {
                UIView *errorCard = [strongSelf cardWithTitle:@"Ошибка поиска" detail:error.localizedDescription ?: @"Не удалось получить ответ Twitch."];
                [strongSelf.contentStack addArrangedSubview:errorCard];
                [strongSelf.searchResultViews addObject:errorCard];
                return;
            }
            if (items.count == 0) {
                UIView *emptyCard = [strongSelf cardWithTitle:@"Ничего не найдено" detail:@"Проверь написание или попробуй другой запрос."];
                [strongSelf.contentStack addArrangedSubview:emptyCard];
                [strongSelf.searchResultViews addObject:emptyCard];
                return;
            }
            for (NSDictionary *item in items) {
                NSString *login = [item[@"broadcaster_login"] isKindOfClass:[NSString class]] ? item[@"broadcaster_login"] : @"";
                NSString *name = [item[@"display_name"] isKindOfClass:[NSString class]] ? item[@"display_name"] : login;
                if (login.length == 0 || ![strongSelf isValidChannelLogin:login]) continue;
                NSString *game = [item[@"game_name"] isKindOfClass:[NSString class]] && [item[@"game_name"] length] > 0 ? item[@"game_name"] : @"Категория не указана";
                NSString *detail = [NSString stringWithFormat:@"%@%@", game, [item[@"is_live"] boolValue] ? @" · В ЭФИРЕ" : @""];
                UIButton *resultButton = [strongSelf primaryButtonWithTitle:[NSString stringWithFormat:@"▶  %@\n%@", name, detail] action:@selector(openSelectedSearchResult:)];
                resultButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
                resultButton.titleLabel.numberOfLines = 2;
                resultButton.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
                resultButton.tag = (NSInteger)strongSelf.searchItems.count;
                [strongSelf.searchItems addObject:item];
                [strongSelf.contentStack addArrangedSubview:resultButton];
                [strongSelf.searchResultViews addObject:resultButton];
            }
            if (strongSelf.searchItems.count == 0) {
                UIView *emptyCard = [strongSelf cardWithTitle:@"Нет доступных каналов" detail:@"Twitch вернул результаты без корректных логинов."];
                [strongSelf.contentStack addArrangedSubview:emptyCard];
                [strongSelf.searchResultViews addObject:emptyCard];
            }
        });
    }];
}

- (void)openSelectedSearchResult:(UIButton *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)self.searchItems.count) return;
    NSDictionary *item = self.searchItems[(NSUInteger)sender.tag];
    NSString *login = item[@"broadcaster_login"];
    [self openChannelLogin:login];
}

- (void)buildProfileScreen {
    [self addHeader:@"Профиль" subtitle:@"Аккаунт Twitch и состояние подключения."];
    NSString *login = [[NSUserDefaults standardUserDefaults] stringForKey:@"TWINUserLogin"];
    BOOL signedIn = [[TWINOAuthManager sharedManager] storedAccessToken].length > 0;
    NSString *clientID = [self configuredTwitchClientID];
    BOOL apiConfigured = clientID.length > 0;

    if (signedIn) {
        UIView *profileCard = [[UIView alloc] initWithFrame:CGRectZero];
        profileCard.translatesAutoresizingMaskIntoConstraints = NO;
        profileCard.backgroundColor = TWINColorSurface();
        profileCard.layer.cornerRadius = 18.0;
        profileCard.layer.masksToBounds = YES;

        self.profileAvatarView = [[UIImageView alloc] initWithFrame:CGRectZero];
        self.profileAvatarView.translatesAutoresizingMaskIntoConstraints = NO;
        self.profileAvatarView.backgroundColor = TWINColorPurple();
        self.profileAvatarView.contentMode = UIViewContentModeScaleAspectFill;
        self.profileAvatarView.clipsToBounds = YES;
        self.profileAvatarView.layer.cornerRadius = 34.0;
        UILabel *avatarPlaceholder = [self labelWithText:@"T" size:27.0 weight:UIFontWeightBold color:[UIColor whiteColor]];
        avatarPlaceholder.textAlignment = NSTextAlignmentCenter;
        avatarPlaceholder.translatesAutoresizingMaskIntoConstraints = NO;
        [self.profileAvatarView addSubview:avatarPlaceholder];
        [NSLayoutConstraint activateConstraints:@[
            [avatarPlaceholder.centerXAnchor constraintEqualToAnchor:self.profileAvatarView.centerXAnchor],
            [avatarPlaceholder.centerYAnchor constraintEqualToAnchor:self.profileAvatarView.centerYAnchor]
        ]];

        self.profileNameLabel = [self labelWithText:(login.length ? [NSString stringWithFormat:@"@%@", login] : @"Аккаунт Twitch") size:17.0 weight:UIFontWeightSemibold color:TWINColorTextPrimary()];
        self.profileDetailLabel = [self labelWithText:@"Загружаем данные профиля…" size:12.0 weight:UIFontWeightRegular color:TWINColorTextSecondary()];
        self.profileDetailLabel.numberOfLines = 2;
        UIStackView *profileLabels = [[UIStackView alloc] initWithArrangedSubviews:@[self.profileNameLabel, self.profileDetailLabel]];
        profileLabels.translatesAutoresizingMaskIntoConstraints = NO;
        profileLabels.axis = UILayoutConstraintAxisVertical;
        profileLabels.spacing = 6.0;
        profileLabels.alignment = UIStackViewAlignmentLeading;

        UIStackView *profileRow = [[UIStackView alloc] initWithArrangedSubviews:@[self.profileAvatarView, profileLabels]];
        profileRow.translatesAutoresizingMaskIntoConstraints = NO;
        profileRow.axis = UILayoutConstraintAxisHorizontal;
        profileRow.alignment = UIStackViewAlignmentCenter;
        profileRow.spacing = 14.0;
        [profileCard addSubview:profileRow];
        [NSLayoutConstraint activateConstraints:@[
            [self.profileAvatarView.widthAnchor constraintEqualToConstant:68.0],
            [self.profileAvatarView.heightAnchor constraintEqualToConstant:68.0],
            [profileRow.topAnchor constraintEqualToAnchor:profileCard.topAnchor constant:16.0],
            [profileRow.leadingAnchor constraintEqualToAnchor:profileCard.leadingAnchor constant:16.0],
            [profileRow.trailingAnchor constraintEqualToAnchor:profileCard.trailingAnchor constant:-16.0],
            [profileRow.bottomAnchor constraintEqualToAnchor:profileCard.bottomAnchor constant:-16.0]
        ]];
        [self.contentStack addArrangedSubview:profileCard];

        if (apiConfigured) {
            [self loadTwitchProfile];
        } else {
            self.profileDetailLabel.text = @"Вход выполнен · Client ID не настроен";
        }
        [self.contentStack addArrangedSubview:[self primaryButtonWithTitle:@"Выйти из Twitch" action:@selector(signOutFromTwitch)]];
    } else {
        [self.contentStack addArrangedSubview:[self cardWithTitle:@"Гостевой режим"
            detail:@"Можно открывать каналы и хранить избранное без входа в аккаунт."]];
        NSString *apiDetail = apiConfigured ? @"Подключи аккаунт Twitch, чтобы получить доступ к подпискам и API-функциям." : @"Twitch Client ID пока не задан. Гостевой режим работает; авторизация и API-функции включатся после его настройки.";
        [self.contentStack addArrangedSubview:[self cardWithTitle:@"Twitch API не подключён" detail:apiDetail]];
        if (apiConfigured) {
            [self.contentStack addArrangedSubview:[self primaryButtonWithTitle:@"Войти по QR-коду" action:@selector(showDeviceCodeLogin)]];
            [self.contentStack addArrangedSubview:[self primaryButtonWithTitle:@"Обычный вход через Twitch" action:@selector(showOAuthNotice)]];
        }
    }
}

- (void)loadTwitchProfile {
    NSString *clientID = [self configuredTwitchClientID];
    NSString *token = [[TWINOAuthManager sharedManager] storedAccessToken];
    if (clientID.length == 0 || token.length == 0) return;

    self.profileRequestGeneration += 1;
    NSUInteger generation = self.profileRequestGeneration;
    [[TWINTwitchAPIClient sharedClient] configureWithClientID:clientID accessToken:token];
    __weak typeof(self) weakSelf = self;
    [[TWINTwitchAPIClient sharedClient] getCurrentUserProfileWithCompletion:^(NSArray<NSDictionary *> * _Nullable items, NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.isViewLoaded || strongSelf.screenType != TWINScreenTypeProfile ||
            strongSelf.profileRequestGeneration != generation) return;

        NSDictionary *profile = items.firstObject;
        if (error || ![profile isKindOfClass:[NSDictionary class]]) {
            strongSelf.profileDetailLabel.text = error.localizedDescription ?: @"Не удалось загрузить профиль Twitch.";
            return;
        }

        NSString *displayName = [profile[@"display_name"] isKindOfClass:[NSString class]] ? profile[@"display_name"] : @"";
        NSString *description = [profile[@"description"] isKindOfClass:[NSString class]] ? profile[@"description"] : @"";
        NSString *login = [profile[@"login"] isKindOfClass:[NSString class]] ? profile[@"login"] : @"";
        strongSelf.profileNameLabel.text = displayName.length > 0 ? displayName : (login.length > 0 ? [NSString stringWithFormat:@"@%@", login] : @"Аккаунт Twitch");
        NSString *detail = description.length > 0 ? description : (login.length > 0 ? [NSString stringWithFormat:@"Twitch · @%@", login] : @"Аккаунт Twitch подключён");
        strongSelf.profileDetailLabel.text = detail;

        NSString *avatarURLString = [profile[@"profile_image_url"] isKindOfClass:[NSString class]] ? profile[@"profile_image_url"] : @"";
        NSURL *avatarURL = [NSURL URLWithString:avatarURLString];
        if (avatarURL && [avatarURL.scheme.lowercaseString isEqualToString:@"https"]) {
            [[TWINImageLoadingSession() dataTaskWithURL:avatarURL completionHandler:^(NSData *data, NSURLResponse *response, NSError *downloadError) {
                NSHTTPURLResponse *httpResponse = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
                BOOL validResponse = httpResponse.statusCode >= 200 && httpResponse.statusCode < 300 &&
                    [response.URL.scheme.lowercaseString isEqualToString:@"https"] &&
                    [httpResponse.MIMEType.lowercaseString hasPrefix:@"image/"];
                if (downloadError || !validResponse || data.length == 0 || data.length > 8 * 1024 * 1024) return;
                UIImage *avatar = TWINDownsampleImage(data, 128);
                if (!avatar) return;
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (strongSelf.profileRequestGeneration == generation && strongSelf.profileAvatarView) {
                        [strongSelf.profileAvatarView.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
                        strongSelf.profileAvatarView.image = avatar;
                    }
                });
            }] resume];
        }
    }];
}

- (void)buildSettingsScreen {
    [self addHeader:@"Настройки" subtitle:@"Подключение Twitch, внешний вид и параметры приложения."];
    [self addSettingRow:@"Чат трансляций" detail:@"Выключен по умолчанию; разрешения Twitch для чата запрашиваются только при включённой настройке." key:@"TWINChatEnabled" defaultValue:NO];
    [self.contentStack addArrangedSubview:[self cardWithTitle:@"Воспроизведение и ресурсы"
        detail:@"Интерфейс TWIN работает нативно на UIKit. Для видео Twitch используется официальный Embed (эфиры и VOD); AVFoundation Engine предназначен только для отдельно разрешённых HLS-источников. Если Embed несовместим с устройством, его можно отключить в «Специальных возможностях»."]];
    [self.contentStack addArrangedSubview:[self buildAppIconPicker]];
    [self.contentStack addArrangedSubview:[self buildTwitchClientIDCard]];
    [self.contentStack addArrangedSubview:[self buildErrorHistoryCard]];

    BOOL signedIn = [[TWINOAuthManager sharedManager] storedAccessToken].length > 0;
    BOOL hasClientID = [self configuredTwitchClientID].length > 0;
    NSString *status = signedIn && hasClientID
        ? @"Аккаунт Twitch подключён. API и подписки доступны."
        : (signedIn
            ? @"Вход Twitch сохранён, но Client ID не настроен. Добавь его для доступа к API."
            : (hasClientID
                ? @"Client ID настроен. Войди в Twitch на вкладке «Профиль»."
                : @"Гостевой режим активен. Добавь Client ID, чтобы включить Twitch API и OAuth."));
    NSString *appVersion = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"—";
    [self.contentStack addArrangedSubview:[self cardWithTitle:[NSString stringWithFormat:@"Версия %@", appVersion] detail:status]];
}


- (UIView *)buildErrorHistoryCard {
    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = TWINColorSurface();
    card.layer.cornerRadius = 16.0;
    UILabel *title = [self labelWithText:@"История ошибок" size:16.0 weight:UIFontWeightSemibold color:TWINColorTextPrimary()];
    UILabel *detail = [self labelWithText:@"Сохраняются коды диагностики и проблемы плеера. OAuth-токены и Client Secret не записываются." size:12.0 weight:UIFontWeightRegular color:TWINColorTextSecondary()];
    UIButton *open = [self primaryButtonWithTitle:@"Открыть историю ошибок" action:@selector(showErrorHistory)];
    open.translatesAutoresizingMaskIntoConstraints = NO;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title, detail, open]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 9.0;
    [card addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:14.0],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14.0],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14.0],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14.0],
        [open.heightAnchor constraintEqualToConstant:38.0]
    ]];
    return card;
}

- (void)showErrorHistory {
    NSArray<NSDictionary *> *history = [[NSUserDefaults standardUserDefaults] arrayForKey:TWINErrorHistoryDefaultsKey] ?: @[];
    NSMutableArray<NSString *> *rows = [NSMutableArray array];
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateStyle = NSDateFormatterShortStyle;
    formatter.timeStyle = NSDateFormatterShortStyle;
    for (NSDictionary *entry in [history subarrayWithRange:NSMakeRange(0, MIN(history.count, 25))]) {
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:[entry[@"date"] doubleValue]];
        [rows addObject:[NSString stringWithFormat:@"%@  %@\n%@", [formatter stringFromDate:date], entry[@"code"] ?: @"TWIN-????", entry[@"message"] ?: @""]];
    }
    NSString *message = rows.count ? [rows componentsJoinedByString:@"\n\n"] : @"Ошибок пока нет. Запусти проверку во вкладке «Спец. возможности».";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"История ошибок" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Закрыть" style:UIAlertActionStyleCancel handler:nil]];
    if (history.count > 0) {
        [alert addAction:[UIAlertAction actionWithTitle:@"Очистить" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            [[NSUserDefaults standardUserDefaults] removeObjectForKey:TWINErrorHistoryDefaultsKey];
        }]];
    }
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)buildDiagnosticsScreen {
    [self addHeader:@"Специальные возможности" subtitle:@"Проверка соединения Twitch, аккаунта, трансляции и чата без открытия видеоплеера."];
    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = TWINColorSurface();
    card.layer.cornerRadius = 16.0;
    card.layer.masksToBounds = YES;

    UILabel *title = [self labelWithText:@"Комплексная проверка TWIN" size:17.0 weight:UIFontWeightSemibold color:TWINColorTextPrimary()];
    UILabel *detail = [self labelWithText:@"Приложение проверит авторизацию, Twitch API, доступность Embed-узла и подключение к IRC-чату случайного активного канала. Сообщения в чат отправляться не будут." size:12.0 weight:UIFontWeightRegular color:TWINColorTextSecondary()];
    detail.numberOfLines = 0;
    self.diagnosticProgressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.diagnosticProgressView.progressTintColor = TWINColorPurple();
    self.diagnosticProgressView.trackTintColor = TWINColorBackground();
    self.diagnosticProgressView.progress = 0.0;
    self.diagnosticStatusLabel = [self labelWithText:@"Проверка ещё не запускалась." size:12.0 weight:UIFontWeightMedium color:TWINColorTextSecondary()];
    self.diagnosticStatusLabel.numberOfLines = 0;
    self.diagnosticStartButton = [self primaryButtonWithTitle:@"Проверить на ошибки" action:@selector(startDiagnostics)];
    self.diagnosticStartButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.diagnosticResultsStack = [[UIStackView alloc] initWithFrame:CGRectZero];
    self.diagnosticResultsStack.translatesAutoresizingMaskIntoConstraints = NO;
    self.diagnosticResultsStack.axis = UILayoutConstraintAxisVertical;
    self.diagnosticResultsStack.spacing = 8.0;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title, detail, self.diagnosticProgressView, self.diagnosticStatusLabel, self.diagnosticStartButton, self.diagnosticResultsStack]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 13.0;
    [card addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:16.0],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16.0],
        [self.diagnosticStartButton.heightAnchor constraintEqualToConstant:44.0]
    ]];
    [self.contentStack addArrangedSubview:card];
    [self addSettingRow:@"Устаревший Twitch Embed" detail:@"Включён по умолчанию: официальный Twitch-плеер для эфиров и VOD. Отключи только для диагностики; после изменения открой канал заново." key:@"TWINLegacyTwitchEmbedEnabled" defaultValue:YES];
    [self.contentStack addArrangedSubview:[self cardWithTitle:@"Что проверяется" detail:@"1. Подключение к Twitch и действительность токена.\n2. Доступ к Twitch API и поиск случайного эфира.\n3. Доступность официального Twitch Embed (только при включённом устаревшем режиме).\n4. TLS/IRC-подключение к чату выбранного канала."]];

    UIView *engineCard = [[UIView alloc] initWithFrame:CGRectZero];
    engineCard.translatesAutoresizingMaskIntoConstraints = NO;
    engineCard.backgroundColor = TWINColorSurface();
    engineCard.layer.cornerRadius = 16.0;
    engineCard.layer.masksToBounds = YES;

    UILabel *engineTitle = [self labelWithText:@"TWIN Engine · тест HLS" size:17.0 weight:UIFontWeightSemibold color:TWINColorTextPrimary()];
    UILabel *engineDetail = [self labelWithText:@"Проверь отдельный нативный видеодвижок на разрешённом HLS-источнике. Тест не использует Twitch и не влияет на основной плеер." size:12.0 weight:UIFontWeightRegular color:TWINColorTextSecondary()];
    UIButton *engineButton = [self primaryButtonWithTitle:@"Открыть тестовый плеер" action:@selector(openEngineTest)];
    engineButton.translatesAutoresizingMaskIntoConstraints = NO;

    UIStackView *engineStack = [[UIStackView alloc] initWithArrangedSubviews:@[engineTitle, engineDetail, engineButton]];
    engineStack.translatesAutoresizingMaskIntoConstraints = NO;
    engineStack.axis = UILayoutConstraintAxisVertical;
    engineStack.spacing = 12.0;
    [engineCard addSubview:engineStack];
    [NSLayoutConstraint activateConstraints:@[
        [engineStack.topAnchor constraintEqualToAnchor:engineCard.topAnchor constant:16.0],
        [engineStack.leadingAnchor constraintEqualToAnchor:engineCard.leadingAnchor constant:16.0],
        [engineStack.trailingAnchor constraintEqualToAnchor:engineCard.trailingAnchor constant:-16.0],
        [engineStack.bottomAnchor constraintEqualToAnchor:engineCard.bottomAnchor constant:-16.0],
        [engineButton.heightAnchor constraintEqualToConstant:44.0]
    ]];
    [self.contentStack addArrangedSubview:engineCard];
}

- (void)openEngineTest {
    TWINEngineDemoViewController *controller = [[TWINEngineDemoViewController alloc] init];
    [self.navigationController pushViewController:controller animated:YES];
}

- (void)addDiagnosticResult:(NSString *)title detail:(NSString *)detail success:(BOOL)success code:(NSString *)code {
    NSString *symbol = success ? @"✓" : @"!";
    NSString *message = [NSString stringWithFormat:@"%@ %@\n%@", symbol, title, detail ?: @""];
    UILabel *label = [self labelWithText:message size:12.0 weight:UIFontWeightMedium color:success ? TWINColorTextPrimary() : [UIColor colorWithRed:0.95 green:0.42 blue:0.38 alpha:1.0]];
    label.numberOfLines = 0;
    [self.diagnosticResultsStack addArrangedSubview:label];
    if (!success && code.length > 0) TWINRecordError(code, detail);
}

- (void)setDiagnosticProgress:(float)value status:(NSString *)status {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.diagnosticProgressView.progress = value;
        self.diagnosticStatusLabel.text = status;
    });
}

- (void)startDiagnostics {
    if (self.diagnosticRunning) return;
    self.diagnosticRunning = YES;
    self.diagnosticGeneration += 1;
    NSUInteger generation = self.diagnosticGeneration;
    [self.diagnosticChatManager stop];
    self.diagnosticChatManager = nil;
    for (UIView *view in self.diagnosticResultsStack.arrangedSubviews.copy) {
        [self.diagnosticResultsStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    self.diagnosticProgressView.progress = 0.0;
    self.diagnosticStartButton.enabled = NO;
    [self.diagnosticStartButton setTitle:@"Выполняется проверка…" forState:UIControlStateNormal];

    self.diagnosticAccessToken = [[TWINOAuthManager sharedManager] storedAccessToken] ?: @"";
    self.diagnosticClientID = [self configuredTwitchClientID] ?: @"";
    if (self.diagnosticClientID.length == 0) {
        [self addDiagnosticResult:@"Client ID не настроен" detail:@"Добавь Twitch Client ID в Настройках." success:NO code:@"TWIN-D001"];
        [self finishDiagnostics:generation summary:@"Проверка остановлена: отсутствует Client ID."];
        return;
    }
    if (self.diagnosticAccessToken.length == 0) {
        [self addDiagnosticResult:@"Аккаунт не подключён" detail:@"Войди в Twitch на вкладке «Профиль»." success:NO code:@"TWIN-D002"];
        [self finishDiagnostics:generation summary:@"Проверка остановлена: нет авторизации."];
        return;
    }
    [self setDiagnosticProgress:0.1 status:@"1/4 · Проверяем авторизацию Twitch…"];
    NSURL *url = [NSURL URLWithString:@"https://id.twitch.tv/oauth2/validate"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15.0];
    [request setValue:[@"OAuth " stringByAppendingString:self.diagnosticAccessToken] forHTTPHeaderField:@"Authorization"];
    __weak typeof(self) weakSelf = self;
    [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.diagnosticGeneration != generation) return;
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        NSDictionary *json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (error || http.statusCode != 200 || ![json isKindOfClass:[NSDictionary class]]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [strongSelf addDiagnosticResult:@"Авторизация Twitch недоступна" detail:error.localizedDescription ?: [NSString stringWithFormat:@"HTTP %ld от OAuth validate.", (long)http.statusCode] success:NO code:@"TWIN-D003"];
                [strongSelf finishDiagnostics:generation summary:@"Не удалось проверить токен Twitch."];
            });
            return;
        }
        NSString *returnedClientID = [json[@"client_id"] isKindOfClass:[NSString class]] ? json[@"client_id"] : @"";
        NSString *login = [json[@"login"] isKindOfClass:[NSString class]] ? json[@"login"] : @"";
        NSArray *scopes = [json[@"scopes"] isKindOfClass:[NSArray class]] ? json[@"scopes"] : @[];
        strongSelf.diagnosticUsername = login.lowercaseString;
        strongSelf.diagnosticScopes = scopes;
        if (![returnedClientID isEqualToString:strongSelf.diagnosticClientID]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [strongSelf addDiagnosticResult:@"Client ID не совпадает" detail:@"Токен Twitch выдан другому приложению. Проверь Client ID в настройках." success:NO code:@"TWIN-D004"];
                [strongSelf finishDiagnostics:generation summary:@"Неверная пара Client ID и токена."];
            });
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [strongSelf addDiagnosticResult:@"Аккаунт Twitch подключён" detail:[NSString stringWithFormat:@"Вход выполнен как %@.", login.length ? login : @"неизвестный пользователь"] success:YES code:nil];
            [[TWINTwitchAPIClient sharedClient] configureWithClientID:strongSelf.diagnosticClientID accessToken:strongSelf.diagnosticAccessToken];
            [strongSelf setDiagnosticProgress:0.3 status:@"2/4 · Ищем случайную активную трансляцию…"];
            [strongSelf runStreamAPICheckForGeneration:generation];
        });
    }] resume];
}

- (void)runStreamAPICheckForGeneration:(NSUInteger)generation {
    __weak typeof(self) weakSelf = self;
    [[TWINTwitchAPIClient sharedClient] getTopStreamsWithCompletion:^(NSArray<NSDictionary *> *items, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.diagnosticGeneration != generation) return;
        if (error || items.count == 0) {
            [strongSelf addDiagnosticResult:@"Twitch API не вернул эфиры" detail:error.localizedDescription ?: @"Список активных трансляций пуст." success:NO code:@"TWIN-D006"];
            [strongSelf finishDiagnostics:generation summary:@"Не удалось получить активные эфиры Twitch."];
            return;
        }
        NSUInteger index = (NSUInteger)arc4random_uniform((uint32_t)items.count);
        NSDictionary *stream = items[index];
        NSString *login = [stream[@"user_login"] isKindOfClass:[NSString class]] ? [stream[@"user_login"] lowercaseString] : @"";
        NSString *name = [stream[@"user_name"] isKindOfClass:[NSString class]] ? stream[@"user_name"] : login;
        if (login.length == 0) {
            [strongSelf addDiagnosticResult:@"Некорректный ответ Twitch API" detail:@"У случайной трансляции отсутствует user_login." success:NO code:@"TWIN-D006"];
            [strongSelf finishDiagnostics:generation summary:@"Не удалось выбрать тестовый канал."];
            return;
        }
        strongSelf.diagnosticChannelLogin = login;
        [strongSelf addDiagnosticResult:@"Twitch API работает" detail:[NSString stringWithFormat:@"Найден активный эфир: %@. API подтвердил, что канал сейчас в эфире.", name] success:YES code:nil];
        [strongSelf setDiagnosticProgress:0.5 status:@"3/5 · Проверяем опубликованную страницу плеера…"];
        [strongSelf runHostedPlayerPageCheckForGeneration:generation channel:login];
    }];
}

- (void)runHostedPlayerPageCheckForGeneration:(NSUInteger)generation channel:(NSString *)channel {
    NSURL *url = [NSURL URLWithString:@"https://reng1n.github.io/TWIN/"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15.0];
    request.HTTPMethod = @"GET";
    __weak typeof(self) weakSelf = self;
    [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.diagnosticGeneration != generation) return;
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        BOOL available = !error && http.statusCode >= 200 && http.statusCode < 400 && data.length > 0;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (available) {
                [strongSelf addDiagnosticResult:@"Страница плеера TWIN опубликована" detail:@"GitHub Pages отвечает по HTTPS. Это проверяет страницу-оболочку, но не декодирование видео." success:YES code:nil];
            } else {
                [strongSelf addDiagnosticResult:@"Страница плеера TWIN недоступна" detail:error.localizedDescription ?: [NSString stringWithFormat:@"HTTP %ld. Проверь GitHub Pages → Source: GitHub Actions.", (long)http.statusCode] success:NO code:@"TWIN-D010"];
            }
            [strongSelf setDiagnosticProgress:0.65 status:@"4/5 · Проверяем узел Twitch Embed…"];
            [strongSelf runEmbedEndpointCheckForGeneration:generation channel:channel];
        });
    }] resume];
}

- (void)runEmbedEndpointCheckForGeneration:(NSUInteger)generation channel:(NSString *)channel {
    NSURLComponents *components = [NSURLComponents componentsWithString:@"https://player.twitch.tv/"];
    components.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"channel" value:channel],
        [NSURLQueryItem queryItemWithName:@"parent" value:@"reng1n.github.io"]
    ];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:components.URL cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15.0];
    request.HTTPMethod = @"GET";
    __weak typeof(self) weakSelf = self;
    [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.diagnosticGeneration != generation) return;
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        BOOL reachable = !error && http.statusCode >= 200 && http.statusCode < 400;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (reachable) {
                [strongSelf addDiagnosticResult:@"Узел Twitch Embed доступен" detail:@"HTTPS-запрос к player.twitch.tv прошёл. Это проверка адреса, не полноценное воспроизведение видео." success:YES code:nil];
            } else {
                [strongSelf addDiagnosticResult:@"Twitch Embed недоступен" detail:error.localizedDescription ?: [NSString stringWithFormat:@"HTTP %ld от player.twitch.tv.", (long)http.statusCode] success:NO code:@"TWIN-D007"];
            }
            [strongSelf setDiagnosticProgress:0.82 status:@"5/5 · Проверяем подключение к чату…"];
            [strongSelf runChatCheckForGeneration:generation];
        });
    }] resume];
}

- (void)runChatCheckForGeneration:(NSUInteger)generation {
    if (![self.diagnosticScopes containsObject:@"chat:read"]) {
        [self addDiagnosticResult:@"Нет разрешения на чтение чата" detail:@"Токен не содержит chat:read. Включи чат в настройках и повтори вход в Twitch." success:NO code:@"TWIN-D005"];
        [self finishDiagnostics:generation summary:@"Проверка завершена с ограничениями доступа к чату."];
        return;
    }
    if (self.diagnosticUsername.length == 0 || self.diagnosticChannelLogin.length == 0) {
        [self addDiagnosticResult:@"Нельзя проверить чат" detail:@"Не удалось определить имя аккаунта или тестовый канал." success:NO code:@"TWIN-D008"];
        [self finishDiagnostics:generation summary:@"Проверка чата не выполнена."];
        return;
    }
    self.diagnosticChatManager = [[TWINChatManager alloc] init];
    self.diagnosticChatManager.delegate = self;
    [self.diagnosticChatManager startWithChannel:self.diagnosticChannelLogin username:self.diagnosticUsername accessToken:self.diagnosticAccessToken];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(23.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.diagnosticGeneration != generation || !strongSelf.diagnosticRunning) return;
        [strongSelf addDiagnosticResult:@"Чат не подтвердил подключение" detail:@"Twitch не прислал подтверждение IRC JOIN за 23 секунды. Проверь сеть и разрешение chat:read." success:NO code:@"TWIN-D009"];
        [strongSelf.diagnosticChatManager stop];
        strongSelf.diagnosticChatManager.delegate = nil;
        strongSelf.diagnosticChatManager = nil;
        [strongSelf finishDiagnostics:generation summary:@"Проверка завершена: чат не подключился."];
    });
}

- (void)chatManager:(TWINChatManager *)manager didReceiveMessageFromUser:(NSString *)username displayName:(NSString *)displayName color:(NSString *)color badges:(NSArray<NSString *> *)badges text:(NSString *)text {
    // Diagnostic mode is read-only and intentionally does not display or send chat messages.
}

- (void)chatManager:(TWINChatManager *)manager didUpdateStatus:(NSString *)status {
    if (!self.diagnosticRunning || manager != self.diagnosticChatManager) return;
    if ([status hasPrefix:@"Чат подключён:"]) {
        [self addDiagnosticResult:@"Чат Twitch подключён" detail:[NSString stringWithFormat:@"Успешно выполнен вход в IRC и JOIN канала %@. Сообщения не отправлялись.", self.diagnosticChannelLogin] success:YES code:nil];
        [manager stop];
        manager.delegate = nil;
        self.diagnosticChatManager = nil;
        [self finishDiagnostics:self.diagnosticGeneration summary:@"Проверка завершена успешно."];
    } else if ([status containsString:@"не удалось"] || [status containsString:@"закрыто"] || [status containsString:@"завершил соединение"] || [status containsString:@"не ответил"] || [status containsString:@"отклонил вход"] || [status containsString:@"чата этого канала"]) {
        [self addDiagnosticResult:@"Ошибка подключения к чату" detail:status success:NO code:@"TWIN-D008"];
        [manager stop];
        manager.delegate = nil;
        self.diagnosticChatManager = nil;
        [self finishDiagnostics:self.diagnosticGeneration summary:@"Проверка завершена с ошибкой чата."];
    }
}

- (void)finishDiagnostics:(NSUInteger)generation summary:(NSString *)summary {
    if (self.diagnosticGeneration != generation) return;
    self.diagnosticRunning = NO;
    [self.diagnosticChatManager stop];
    self.diagnosticChatManager.delegate = nil;
    self.diagnosticChatManager = nil;
    self.diagnosticProgressView.progress = 1.0;
    self.diagnosticStatusLabel.text = summary;
    self.diagnosticStartButton.enabled = YES;
    [self.diagnosticStartButton setTitle:@"Проверить ещё раз" forState:UIControlStateNormal];
}

- (UIView *)buildTwitchClientIDCard {
    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = TWINColorSurface();
    card.layer.cornerRadius = 16.0;
    card.layer.masksToBounds = YES;

    UILabel *title = [self labelWithText:@"Подключение Twitch" size:16.0 weight:UIFontWeightSemibold color:TWINColorTextPrimary()];
    UILabel *detail = [self labelWithText:@"Client ID — публичный идентификатор приложения Twitch. Он не является Client Secret и может храниться в настройках." size:12.0 weight:UIFontWeightRegular color:TWINColorTextSecondary()];
    detail.numberOfLines = 0;

    UIButton *configure = [UIButton buttonWithType:UIButtonTypeSystem];
    configure.translatesAutoresizingMaskIntoConstraints = NO;
    configure.backgroundColor = TWINColorPurple();
    configure.layer.cornerRadius = 11.0;
    [configure setTitle:@"Настроить Client ID" forState:UIControlStateNormal];
    [configure setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    configure.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    [configure addTarget:self action:@selector(editTwitchClientID) forControlEvents:UIControlEventTouchUpInside];

    NSString *storedID = [[NSUserDefaults standardUserDefaults] stringForKey:@"TWINTwitchClientID"];
    BOOL hasClientID = [self configuredTwitchClientID].length > 0;
    NSString *status = storedID.length > 0 ? @"Client ID сохранён на устройстве."
        : (hasClientID ? @"Client ID задан в конфигурации приложения."
                       : @"Пока не настроен — приложение продолжит работать в гостевом режиме.");
    UILabel *statusLabel = [self labelWithText:status size:11.0 weight:UIFontWeightRegular color:TWINColorTextSecondary()];
    statusLabel.numberOfLines = 0;

    NSString *redirectURI = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"TWINOAuthRedirectURI"] ?: @"com.rengin.twin://oauth";
    UILabel *redirectHeading = [self labelWithText:@"Redirect URI для Twitch Developer Console" size:11.0 weight:UIFontWeightSemibold color:TWINColorTextSecondary()];
    UILabel *redirectValue = [self labelWithText:redirectURI size:12.0 weight:UIFontWeightMedium color:TWINColorTextPrimary()];
    redirectValue.numberOfLines = 0;

    UIButton *copyRedirect = [UIButton buttonWithType:UIButtonTypeSystem];
    copyRedirect.translatesAutoresizingMaskIntoConstraints = NO;
    [copyRedirect setTitle:@"Скопировать Redirect URI" forState:UIControlStateNormal];
    [copyRedirect setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
    copyRedirect.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    [copyRedirect addTarget:self action:@selector(copyTwitchRedirectURI) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title, detail, statusLabel, redirectHeading, redirectValue, copyRedirect, configure]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10.0;
    [card addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:16.0],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16.0],
        [copyRedirect.heightAnchor constraintEqualToConstant:34.0],
        [configure.heightAnchor constraintEqualToConstant:42.0]
    ]];
    return card;
}

- (void)copyTwitchRedirectURI {
    NSString *redirectURI = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"TWINOAuthRedirectURI"] ?: @"com.rengin.twin://oauth";
    [UIPasteboard generalPasteboard].string = redirectURI;

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Redirect URI скопирован"
        message:@"Вставь это значение в поле OAuth Redirect URL в Twitch Developer Console."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Готово" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)editTwitchClientID {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Twitch Client ID"
        message:@"Вставь Client ID из Twitch Developer Console. Не вставляй сюда Client Secret."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Client ID";
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.keyboardType = UIKeyboardTypeASCIICapable;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
        field.text = [[NSUserDefaults standardUserDefaults] stringForKey:@"TWINTwitchClientID"] ?: @"";
    }];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Сохранить" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *value = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (value.length == 0) {
            [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"TWINTwitchClientID"];
        } else {
            [[NSUserDefaults standardUserDefaults] setObject:value forKey:@"TWINTwitchClientID"];
        }
        NSString *token = [[TWINOAuthManager sharedManager] storedAccessToken] ?: @"";
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf) {
            [[TWINTwitchAPIClient sharedClient] configureWithClientID:[strongSelf configuredTwitchClientID] accessToken:token];
            [strongSelf rebuildCurrentScreen];
        }
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (UIView *)buildAppIconPicker {
    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = TWINColorSurface();
    card.layer.cornerRadius = 16.0;
    card.layer.masksToBounds = YES;

    UILabel *title = [self labelWithText:@"Иконка приложения" size:16.0 weight:UIFontWeightSemibold color:TWINColorTextPrimary()];
    UILabel *detail = [self labelWithText:@"Выбери одну из трёх иконок TWIN. iOS покажет системное подтверждение смены." size:12.0 weight:UIFontWeightRegular color:TWINColorTextSecondary()];
    UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[title, detail]];
    labels.translatesAutoresizingMaskIntoConstraints = NO;
    labels.axis = UILayoutConstraintAxisVertical;
    labels.spacing = 5.0;

    UIButton *starButton = [self appIconChoiceButtonWithTitle:@"Вариант 1" imageName:@"TWINIconStarPreview" tag:0];
    UIButton *frameButton = [self appIconChoiceButtonWithTitle:@"Вариант 2" imageName:@"TWINIconFramePreview" tag:1];
    UIButton *purpleStarButton = [self appIconChoiceButtonWithTitle:@"Вариант 3" imageName:@"TWINIconPurpleStarPreview" tag:2];
    self.appIconChoiceButtons = [NSMutableArray arrayWithObjects:starButton, frameButton, purpleStarButton, nil];

    UIStackView *choices = [[UIStackView alloc] initWithArrangedSubviews:@[starButton, frameButton, purpleStarButton]];
    choices.translatesAutoresizingMaskIntoConstraints = NO;
    choices.axis = UILayoutConstraintAxisHorizontal;
    choices.spacing = 12.0;
    choices.distribution = UIStackViewDistributionFillEqually;

    [card addSubview:labels];
    [card addSubview:choices];
    [NSLayoutConstraint activateConstraints:@[
        [labels.topAnchor constraintEqualToAnchor:card.topAnchor constant:16.0],
        [labels.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [labels.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],
        [choices.topAnchor constraintEqualToAnchor:labels.bottomAnchor constant:14.0],
        [choices.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14.0],
        [choices.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14.0],
        [choices.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14.0],
        [starButton.heightAnchor constraintEqualToConstant:112.0],
        [frameButton.heightAnchor constraintEqualToConstant:112.0],
        [purpleStarButton.heightAnchor constraintEqualToConstant:112.0]
    ]];
    [self updateAppIconChoiceButtons];
    return card;
}

- (UIButton *)appIconChoiceButtonWithTitle:(NSString *)title imageName:(NSString *)imageName tag:(NSInteger)tag {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.backgroundColor = TWINColorBackground();
    button.layer.cornerRadius = 13.0;
    button.layer.borderWidth = 1.0;
    button.tag = tag;
    button.accessibilityLabel = title;
    [button addTarget:self action:@selector(selectAppIcon:) forControlEvents:UIControlEventTouchUpInside];

    UIImageView *preview = [[UIImageView alloc] initWithImage:[UIImage imageNamed:imageName]];
    preview.translatesAutoresizingMaskIntoConstraints = NO;
    preview.contentMode = UIViewContentModeScaleAspectFit;
    preview.accessibilityIgnoresInvertColors = YES;
    [button addSubview:preview];

    UILabel *caption = [self labelWithText:title size:13.0 weight:UIFontWeightSemibold color:TWINColorTextPrimary()];
    caption.translatesAutoresizingMaskIntoConstraints = NO;
    caption.textAlignment = NSTextAlignmentCenter;
    [button addSubview:caption];

    [NSLayoutConstraint activateConstraints:@[
        [preview.topAnchor constraintEqualToAnchor:button.topAnchor constant:9.0],
        [preview.centerXAnchor constraintEqualToAnchor:button.centerXAnchor],
        [preview.widthAnchor constraintEqualToConstant:68.0],
        [preview.heightAnchor constraintEqualToConstant:68.0],
        [caption.topAnchor constraintEqualToAnchor:preview.bottomAnchor constant:4.0],
        [caption.leadingAnchor constraintEqualToAnchor:button.leadingAnchor constant:4.0],
        [caption.trailingAnchor constraintEqualToAnchor:button.trailingAnchor constant:-4.0],
        [caption.bottomAnchor constraintLessThanOrEqualToAnchor:button.bottomAnchor constant:-7.0]
    ]];
    return button;
}

- (void)updateAppIconChoiceButtons {
    if (self.appIconChoiceButtons.count == 0) {
        return;
    }
    NSString *activeAlternate = [UIApplication sharedApplication].alternateIconName;
    NSInteger selectedTag = [activeAlternate isEqualToString:@"AppIconFrame"] ? 1 : ([activeAlternate isEqualToString:@"AppIconPurpleStar"] ? 2 : 0);
    for (UIButton *button in self.appIconChoiceButtons) {
        BOOL selected = button.tag == selectedTag;
        button.layer.borderWidth = selected ? 2.0 : 1.0;
        button.layer.borderColor = (selected ? TWINColorPurple() : [UIColor colorWithWhite:1.0 alpha:0.14]).CGColor;
        button.accessibilityValue = selected ? @"Выбрано" : @"Не выбрано";
    }
}

- (void)selectAppIcon:(UIButton *)sender {
    UIApplication *application = [UIApplication sharedApplication];
    if (!application.supportsAlternateIcons) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Смена иконки недоступна"
            message:@"Эта сборка iOS не разрешает приложению менять иконку."
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Понятно" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }

    NSString *iconName = sender.tag == 1 ? @"AppIconFrame" : (sender.tag == 2 ? @"AppIconPurpleStar" : nil);
    NSString *currentIconName = application.alternateIconName;
    if ((iconName == nil && currentIconName == nil) || [iconName isEqualToString:currentIconName]) {
        [self updateAppIconChoiceButtons];
        return;
    }

    __weak typeof(self) weakSelf = self;
    [application setAlternateIconName:iconName completionHandler:^(NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            [strongSelf updateAppIconChoiceButtons];
            if (error) {
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Не удалось сменить иконку"
                    message:error.localizedDescription
                    preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [strongSelf presentViewController:alert animated:YES completion:nil];
            }
        });
    }];
}

- (void)addSettingRow:(NSString *)title detail:(NSString *)detail key:(NSString *)key defaultValue:(BOOL)defaultValue {
    UIView *row = [[UIView alloc] initWithFrame:CGRectZero];
    row.backgroundColor = TWINColorSurface();
    row.layer.cornerRadius = 14.0;

    UILabel *titleLabel = [self labelWithText:title size:15.0 weight:UIFontWeightSemibold color:TWINColorTextPrimary()];
    UILabel *detailLabel = [self labelWithText:detail size:12.0 weight:UIFontWeightRegular color:TWINColorTextSecondary()];
    UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[titleLabel, detailLabel]];
    labels.translatesAutoresizingMaskIntoConstraints = NO;
    labels.axis = UILayoutConstraintAxisVertical;
    labels.spacing = 5.0;

    UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
    toggle.onTintColor = TWINColorPurple();
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    toggle.on = [defaults objectForKey:key] ? [defaults boolForKey:key] : defaultValue;
    toggle.accessibilityLabel = title;
    NSArray<NSString *> *keys = @[@"TWINChatEnabled", @"TWINLegacyTwitchEmbedEnabled"];
    toggle.tag = (NSInteger)[keys indexOfObject:key] + 1;
    [toggle addTarget:self action:@selector(settingChanged:) forControlEvents:UIControlEventValueChanged];

    [row addSubview:labels];
    [row addSubview:toggle];
    toggle.translatesAutoresizingMaskIntoConstraints = NO;

    [NSLayoutConstraint activateConstraints:@[
        [labels.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:14.0],
        [labels.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [labels.trailingAnchor constraintLessThanOrEqualToAnchor:toggle.leadingAnchor constant:-10.0],
        [toggle.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-14.0],
        [toggle.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [row.heightAnchor constraintGreaterThanOrEqualToConstant:76.0]
    ]];
    [self.contentStack addArrangedSubview:row];
}

- (void)settingChanged:(UISwitch *)sender {
    NSArray<NSString *> *keys = @[@"TWINChatEnabled", @"TWINLegacyTwitchEmbedEnabled"];
    NSInteger index = sender.tag - 1;
    if (index < 0 || index >= (NSInteger)keys.count) return;

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *key = keys[(NSUInteger)index];
    [defaults setBool:sender.isOn forKey:key];
    if ([key isEqualToString:@"TWINLegacyTwitchEmbedEnabled"]) {
        UIAlertController *notice = [UIAlertController alertControllerWithTitle:@"Режим плеера изменён"
            message:sender.isOn
                ? @"Устаревший Twitch Embed будет использоваться при следующем открытии канала. Если он не работает на iOS 12, выключи эту настройку снова."
                : @"WebKit-плеер отключён. TWIN будет использовать нативную оболочку; прямое воспроизведение Twitch пока недоступно без поддерживаемого источника видео."
            preferredStyle:UIAlertControllerStyleAlert];
        [notice addAction:[UIAlertAction actionWithTitle:@"Понятно" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:notice animated:YES completion:nil];
        return;
    }
    if (![key isEqualToString:@"TWINChatEnabled"] || !sender.isOn) return;

    NSString *token = [[TWINOAuthManager sharedManager] storedAccessToken];
    NSArray<NSString *> *granted = [defaults arrayForKey:@"TWINGrantedOAuthScopes"] ?: @[];
    BOOL hasRead = [granted containsObject:@"chat:read"];
    BOOL hasWrite = [granted containsObject:@"chat:edit"];
    if (token.length == 0 || (hasRead && hasWrite)) return;

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Нужно обновить доступ Twitch"
        message:@"Текущая сессия не разрешает читать и отправлять сообщения. Переподключи Twitch по QR-коду — TWIN запросит chat:read и chat:edit."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Позже" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        [defaults setBool:NO forKey:@"TWINChatEnabled"];
        sender.on = NO;
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Войти по QR-коду" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [[TWINOAuthManager sharedManager] signOut];
        [self showDeviceCodeLogin];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)openPlayerPreview {
    TWINPlayerViewController *player = [[TWINPlayerViewController alloc] init];
    player.channelName = @"Предпросмотр TWIN";
    [self.navigationController pushViewController:player animated:YES];
}




+ (NSCache<NSString *, UIImage *> *)feedImageCache {
    static NSCache<NSString *, UIImage *> *imageCache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        imageCache = [[NSCache alloc] init];
        imageCache.countLimit = 48;
        imageCache.totalCostLimit = 8 * 1024 * 1024;
    });
    return imageCache;
}

- (void)handleFeedMemoryWarning:(NSNotification *)notification {
    [[TWINScreenViewController feedImageCache] removeAllObjects];
}

- (void)loadFeedImageFromURL:(NSString *)urlString intoImageView:(UIImageView *)imageView {
    [self loadFeedImageFromURL:urlString intoImageView:imageView completion:nil];
}

- (void)loadFeedImageFromURL:(NSString *)urlString
               intoImageView:(UIImageView *)imageView
                  completion:(void (^)(BOOL success))completion {
    if (!imageView) {
        if (completion) completion(NO);
        return;
    }

    // A reused image view should never keep downloading an obsolete thumbnail.
    TWINCancelImageTaskForView(imageView);
    imageView.accessibilityIdentifier = urlString ?: @"";

    if (urlString.length == 0) {
        if (completion) completion(NO);
        return;
    }
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url || ![url.scheme.lowercaseString isEqualToString:@"https"]) {
        if (completion) completion(NO);
        return;
    }

    NSCache<NSString *, UIImage *> *imageCache = [TWINScreenViewController feedImageCache];
    UIImage *cached = [imageCache objectForKey:urlString];
    if (cached) {
        imageView.image = cached;
        if (completion) completion(YES);
        return;
    }

    __weak UIImageView *weakImageView = imageView;
    NSString *requestIdentifier = NSUUID.UUID.UUIDString;
    objc_setAssociatedObject(imageView, &TWINFeedImageRequestAssociationKey, requestIdentifier, OBJC_ASSOCIATION_COPY_NONATOMIC);

    NSURLSessionDataTask *task = [TWINImageLoadingSession() dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *httpResponse = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        BOOL validResponse = httpResponse.statusCode >= 200 && httpResponse.statusCode < 300 &&
            [response.URL.scheme.lowercaseString isEqualToString:@"https"] &&
            [httpResponse.MIMEType.lowercaseString hasPrefix:@"image/"];
        if (error || !validResponse || data.length == 0 || data.length > 8 * 1024 * 1024) {
            dispatch_async(dispatch_get_main_queue(), ^{
                UIImageView *target = weakImageView;
                NSString *currentIdentifier = target ? objc_getAssociatedObject(target, &TWINFeedImageRequestAssociationKey) : nil;
                if (target && [currentIdentifier isEqualToString:requestIdentifier]) {
                    objc_setAssociatedObject(target, &TWINFeedImageTaskAssociationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(target, &TWINFeedImageRequestAssociationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    if (completion) completion(NO);
                }
            });
            return;
        }

        size_t maximumPixelSize = (weakImageView && weakImageView.tag == 9101) ? 128 : 640;
        UIImage *image = TWINDownsampleImage(data, maximumPixelSize);
        if (!image || !image.CGImage) {
            dispatch_async(dispatch_get_main_queue(), ^{
                UIImageView *target = weakImageView;
                NSString *currentIdentifier = target ? objc_getAssociatedObject(target, &TWINFeedImageRequestAssociationKey) : nil;
                if (target && [currentIdentifier isEqualToString:requestIdentifier]) {
                    objc_setAssociatedObject(target, &TWINFeedImageTaskAssociationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(target, &TWINFeedImageRequestAssociationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    if (completion) completion(NO);
                }
            });
            return;
        }

        NSUInteger cost = (NSUInteger)CGImageGetBytesPerRow(image.CGImage) * (NSUInteger)CGImageGetHeight(image.CGImage);
        [imageCache setObject:image forKey:urlString cost:cost];
        dispatch_async(dispatch_get_main_queue(), ^{
            UIImageView *target = weakImageView;
            NSString *currentIdentifier = target ? objc_getAssociatedObject(target, &TWINFeedImageRequestAssociationKey) : nil;
            if (target && [currentIdentifier isEqualToString:requestIdentifier]) {
                objc_setAssociatedObject(target, &TWINFeedImageTaskAssociationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(target, &TWINFeedImageRequestAssociationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                target.image = image;
                if (completion) completion(YES);
            }
        });
    }];

    objc_setAssociatedObject(imageView, &TWINFeedImageTaskAssociationKey, task, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [task resume];
}

- (NSString *)thumbnailURLForStream:(NSDictionary *)item {
    NSString *url = [item[@"thumbnail_url"] isKindOfClass:[NSString class]] ? item[@"thumbnail_url"] : @"";
    if (url.length == 0) return @"";
    url = [url stringByReplacingOccurrencesOfString:@"{width}" withString:@"640"];
    url = [url stringByReplacingOccurrencesOfString:@"{height}" withString:@"360"];
    return url;
}

- (void)applyUserAvatars:(NSArray<NSDictionary *> *)users {
    NSMutableDictionary<NSString *, NSString *> *avatarURLs = [NSMutableDictionary dictionary];
    for (NSDictionary *user in users) {
        NSString *userID = [user[@"id"] isKindOfClass:[NSString class]] ? user[@"id"] : @"";
        NSString *avatarURL = [user[@"profile_image_url"] isKindOfClass:[NSString class]] ? user[@"profile_image_url"] : @"";
        if (userID.length > 0 && avatarURL.length > 0) avatarURLs[userID] = avatarURL;
    }
    for (UIView *card in self.liveStreamViews) {
        NSString *userID = card.accessibilityIdentifier;
        NSString *avatarURL = avatarURLs[userID];
        UIImageView *avatar = (UIImageView *)[card viewWithTag:9101];
        if (avatarURL.length > 0 && [avatar isKindOfClass:[UIImageView class]]) {
            [self loadFeedImageFromURL:avatarURL intoImageView:avatar];
        }
    }
}

- (void)toggleFavoriteFromStream:(UIButton *)sender {
    NSInteger index = sender.tag;
    if (index < 0 || index >= (NSInteger)self.streamItems.count) return;
    NSDictionary *item = self.streamItems[(NSUInteger)index];
    NSString *login = [item[@"user_login"] isKindOfClass:[NSString class]] ? [item[@"user_login"] lowercaseString] : @"";
    if (![self isValidChannelLogin:login]) return;

    NSMutableArray<NSString *> *favorites = [[self savedFavoriteChannels] mutableCopy];
    if (![favorites containsObject:login]) [favorites addObject:login];
    [[NSUserDefaults standardUserDefaults] setObject:favorites forKey:@"TWINFavoriteChannels"];
    [sender setTitle:@"В избранном" forState:UIControlStateNormal];
    sender.enabled = NO;
    sender.backgroundColor = TWINColorSurface();
    [sender setTitleColor:TWINColorTextSecondary() forState:UIControlStateDisabled];
}


- (UIView *)streamButtonForItem:(NSDictionary *)item {
    NSString *name = [item[@"user_name"] isKindOfClass:[NSString class]] ? item[@"user_name"] : @"Twitch канал";
    NSString *title = [item[@"title"] isKindOfClass:[NSString class]] ? item[@"title"] : @"Прямой эфир";
    NSString *game = [item[@"game_name"] isKindOfClass:[NSString class]] ? item[@"game_name"] : @"Категория не указана";
    NSString *login = [item[@"user_login"] isKindOfClass:[NSString class]] ? item[@"user_login"] : @"";
    NSString *userID = [item[@"user_id"] isKindOfClass:[NSString class]] ? item[@"user_id"] : @"";
    NSNumber *viewers = [item[@"viewer_count"] isKindOfClass:[NSNumber class]] ? item[@"viewer_count"] : @0;

    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = TWINColorSurface();
    card.layer.cornerRadius = 16.0;
    card.layer.masksToBounds = YES;
    card.accessibilityIdentifier = userID;
    card.isAccessibilityElement = NO;
    card.tag = (NSInteger)self.streamItems.count;
    [self.streamItems addObject:item];

    UITapGestureRecognizer *openTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openStreamCard:)];
    openTap.delegate = self;
    openTap.cancelsTouchesInView = NO;
    [card addGestureRecognizer:openTap];
    card.userInteractionEnabled = YES;

    UIImageView *preview = [[UIImageView alloc] initWithFrame:CGRectZero];
    preview.translatesAutoresizingMaskIntoConstraints = NO;
    preview.backgroundColor = [UIColor colorWithWhite:0.10 alpha:1.0];
    preview.contentMode = UIViewContentModeScaleAspectFill;
    preview.clipsToBounds = YES;
    preview.accessibilityLabel = [NSString stringWithFormat:@"Предпросмотр эфира %@", name];
    [card addSubview:preview];

    UILabel *previewPlaceholder = [self labelWithText:@"Загрузка превью…" size:12.0 weight:UIFontWeightMedium color:[UIColor colorWithWhite:1.0 alpha:0.72]];
    previewPlaceholder.translatesAutoresizingMaskIntoConstraints = NO;
    previewPlaceholder.tag = 9102;
    previewPlaceholder.textAlignment = NSTextAlignmentCenter;
    [preview addSubview:previewPlaceholder];
    [NSLayoutConstraint activateConstraints:@[
        [previewPlaceholder.centerXAnchor constraintEqualToAnchor:preview.centerXAnchor],
        [previewPlaceholder.centerYAnchor constraintEqualToAnchor:preview.centerYAnchor]
    ]];

    UIView *viewerPill = [[UIView alloc] initWithFrame:CGRectZero];
    viewerPill.translatesAutoresizingMaskIntoConstraints = NO;
    viewerPill.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.72];
    viewerPill.layer.cornerRadius = 12.0;
    UILabel *viewerLabel = [self labelWithText:[NSString stringWithFormat:@"%@ зрителей", viewers] size:12.0 weight:UIFontWeightSemibold color:[UIColor whiteColor]];
    viewerLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [viewerPill addSubview:viewerLabel];
    [preview addSubview:viewerPill];

    UIView *livePill = [[UIView alloc] initWithFrame:CGRectZero];
    livePill.translatesAutoresizingMaskIntoConstraints = NO;
    livePill.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.72];
    livePill.layer.cornerRadius = 12.0;
    UIView *liveDot = [[UIView alloc] initWithFrame:CGRectZero];
    liveDot.translatesAutoresizingMaskIntoConstraints = NO;
    liveDot.backgroundColor = [UIColor colorWithRed:0.95 green:0.18 blue:0.24 alpha:1.0];
    liveDot.layer.cornerRadius = 4.0;
    UILabel *liveLabel = [self labelWithText:@"В эфире" size:12.0 weight:UIFontWeightSemibold color:[UIColor whiteColor]];
    liveLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [livePill addSubview:liveDot];
    [livePill addSubview:liveLabel];
    [preview addSubview:livePill];

    UIView *details = [[UIView alloc] initWithFrame:CGRectZero];
    details.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:details];

    UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectZero];
    avatar.translatesAutoresizingMaskIntoConstraints = NO;
    avatar.tag = 9101;
    avatar.backgroundColor = TWINColorPurple();
    avatar.contentMode = UIViewContentModeScaleAspectFill;
    avatar.clipsToBounds = YES;
    avatar.layer.cornerRadius = 23.0;
    UILabel *avatarInitial = [self labelWithText:(name.length > 0 ? [[name substringToIndex:1] uppercaseString] : @"T") size:18.0 weight:UIFontWeightBold color:[UIColor whiteColor]];
    avatarInitial.translatesAutoresizingMaskIntoConstraints = NO;
    avatarInitial.textAlignment = NSTextAlignmentCenter;
    [avatar addSubview:avatarInitial];
    [NSLayoutConstraint activateConstraints:@[
        [avatarInitial.centerXAnchor constraintEqualToAnchor:avatar.centerXAnchor],
        [avatarInitial.centerYAnchor constraintEqualToAnchor:avatar.centerYAnchor]
    ]];

    UILabel *nameLabel = [self labelWithText:name size:16.0 weight:UIFontWeightSemibold color:TWINColorTextPrimary()];
    nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    UILabel *titleLabel = [self labelWithText:title size:13.0 weight:UIFontWeightRegular color:TWINColorTextSecondary()];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    titleLabel.numberOfLines = 2;
    UILabel *gameLabel = [self labelWithText:game size:12.0 weight:UIFontWeightMedium color:TWINColorTextSecondary()];
    gameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    gameLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    UIButton *followButton = [UIButton buttonWithType:UIButtonTypeSystem];
    followButton.translatesAutoresizingMaskIntoConstraints = NO;
    followButton.backgroundColor = TWINColorPurple();
    followButton.layer.cornerRadius = 19.0;
    followButton.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    [followButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [followButton setTitle:@"В избранное" forState:UIControlStateNormal];
    followButton.tag = (NSInteger)self.streamItems.count - 1;
    [followButton addTarget:self action:@selector(toggleFavoriteFromStream:) forControlEvents:UIControlEventTouchUpInside];
    if ([[self savedFavoriteChannels] containsObject:login.lowercaseString]) {
        [followButton setTitle:@"В избранном" forState:UIControlStateNormal];
        followButton.enabled = NO;
        followButton.backgroundColor = TWINColorSurface();
        [followButton setTitleColor:TWINColorTextSecondary() forState:UIControlStateDisabled];
    }

    [details addSubview:avatar];
    [details addSubview:nameLabel];
    [details addSubview:titleLabel];
    [details addSubview:gameLabel];
    [details addSubview:followButton];

    [NSLayoutConstraint activateConstraints:@[
        [preview.topAnchor constraintEqualToAnchor:card.topAnchor],
        [preview.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [preview.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [preview.heightAnchor constraintEqualToAnchor:preview.widthAnchor multiplier:9.0 / 16.0],
        [viewerPill.leadingAnchor constraintEqualToAnchor:preview.leadingAnchor constant:10.0],
        [viewerPill.bottomAnchor constraintEqualToAnchor:preview.bottomAnchor constant:-10.0],
        [viewerLabel.topAnchor constraintEqualToAnchor:viewerPill.topAnchor constant:5.0],
        [viewerLabel.bottomAnchor constraintEqualToAnchor:viewerPill.bottomAnchor constant:-5.0],
        [viewerLabel.leadingAnchor constraintEqualToAnchor:viewerPill.leadingAnchor constant:9.0],
        [viewerLabel.trailingAnchor constraintEqualToAnchor:viewerPill.trailingAnchor constant:-9.0],
        [livePill.trailingAnchor constraintEqualToAnchor:preview.trailingAnchor constant:-10.0],
        [livePill.topAnchor constraintEqualToAnchor:preview.topAnchor constant:10.0],
        [liveDot.leadingAnchor constraintEqualToAnchor:livePill.leadingAnchor constant:9.0],
        [liveDot.centerYAnchor constraintEqualToAnchor:livePill.centerYAnchor],
        [liveDot.widthAnchor constraintEqualToConstant:8.0],
        [liveDot.heightAnchor constraintEqualToConstant:8.0],
        [liveLabel.leadingAnchor constraintEqualToAnchor:liveDot.trailingAnchor constant:6.0],
        [liveLabel.trailingAnchor constraintEqualToAnchor:livePill.trailingAnchor constant:-9.0],
        [liveLabel.topAnchor constraintEqualToAnchor:livePill.topAnchor constant:5.0],
        [liveLabel.bottomAnchor constraintEqualToAnchor:livePill.bottomAnchor constant:-5.0],
        [details.topAnchor constraintEqualToAnchor:preview.bottomAnchor constant:12.0],
        [details.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12.0],
        [details.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12.0],
        [details.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12.0],
        [avatar.leadingAnchor constraintEqualToAnchor:details.leadingAnchor],
        [avatar.topAnchor constraintEqualToAnchor:details.topAnchor],
        [avatar.widthAnchor constraintEqualToConstant:46.0],
        [avatar.heightAnchor constraintEqualToConstant:46.0],
        [nameLabel.leadingAnchor constraintEqualToAnchor:avatar.trailingAnchor constant:10.0],
        [nameLabel.topAnchor constraintEqualToAnchor:details.topAnchor],
        [nameLabel.trailingAnchor constraintLessThanOrEqualToAnchor:followButton.leadingAnchor constant:-8.0],
        [nameLabel.heightAnchor constraintGreaterThanOrEqualToConstant:20.0],
        [titleLabel.leadingAnchor constraintEqualToAnchor:nameLabel.leadingAnchor],
        [titleLabel.topAnchor constraintEqualToAnchor:nameLabel.bottomAnchor constant:2.0],
        [titleLabel.trailingAnchor constraintEqualToAnchor:details.trailingAnchor],
        [gameLabel.leadingAnchor constraintEqualToAnchor:nameLabel.leadingAnchor],
        [gameLabel.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:2.0],
        [gameLabel.trailingAnchor constraintEqualToAnchor:details.trailingAnchor],
        [gameLabel.bottomAnchor constraintEqualToAnchor:details.bottomAnchor],
        [followButton.trailingAnchor constraintEqualToAnchor:details.trailingAnchor],
        [followButton.centerYAnchor constraintEqualToAnchor:avatar.centerYAnchor],
        [followButton.heightAnchor constraintEqualToConstant:38.0],
        [followButton.widthAnchor constraintGreaterThanOrEqualToConstant:112.0]
    ]];

    NSString *previewURL = [self thumbnailURLForStream:item];
    if (previewURL.length == 0) {
        previewPlaceholder.text = @"Превью недоступно";
    } else {
        [self loadFeedImageFromURL:previewURL intoImageView:preview completion:^(BOOL success) {
            previewPlaceholder.hidden = success;
            if (!success) previewPlaceholder.text = @"Превью недоступно";
        }];
    }
    return card;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    UIView *view = touch.view;
    while (view && view != gestureRecognizer.view) {
        if ([view isKindOfClass:[UIControl class]]) return NO;
        view = view.superview;
    }
    return ![view isKindOfClass:[UIControl class]];
}

- (void)openStreamCard:(UITapGestureRecognizer *)recognizer {
    UIView *card = recognizer.view;
    if (!card) return;
    NSInteger index = card.tag;
    if (index < 0 || index >= (NSInteger)self.streamItems.count) return;
    NSDictionary *item = self.streamItems[(NSUInteger)index];
    TWINPlayerViewController *player = [[TWINPlayerViewController alloc] init];
    player.channelName = item[@"user_name"] ?: @"Twitch";
    player.channelLogin = item[@"user_login"] ?: @"";
    [self.navigationController pushViewController:player animated:YES];
}

- (void)cancelFeedImageTasksInView:(UIView *)view {
    if (!view) return;
    if ([view isKindOfClass:[UIImageView class]]) {
        TWINCancelImageTaskForView((UIImageView *)view);
    }
    for (UIView *subview in view.subviews) {
        [self cancelFeedImageTasksInView:subview];
    }
}

- (void)removeLiveStreamViews {
    self.streamRequestGeneration += 1;
    for (UIView *view in self.liveStreamViews) {
        [self cancelFeedImageTasksInView:view];
        [self.contentStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    [self.liveStreamViews removeAllObjects];
    [self.streamItems removeAllObjects];
    self.followedLiveStreamItems = @[];
    self.visibleFollowedStreamCount = 0;
    self.loadMoreFollowedStreamsButton = nil;
}

- (void)finishFeedRefreshIfIdle {
    if (!self.streamRequestInProgress && !self.followedChannelRequestInProgress) {
        [self.feedRefreshControl endRefreshing];
    }
}

- (void)refreshVisibleStreams {
    if (self.screenType == TWINScreenTypeHome || self.screenType == TWINScreenTypeFollowing) {
        NSString *clientID = [self configuredTwitchClientID];
        NSString *token = [[TWINOAuthManager sharedManager] storedAccessToken];
        if (clientID.length == 0 || token.length == 0) {
            [self.feedRefreshControl endRefreshing];
            return;
        }
    }

    if (self.screenType == TWINScreenTypeHome) {
        if (!self.streamRequestInProgress) [self loadTopStreams];
        else [self.feedRefreshControl endRefreshing];
    } else if (self.screenType == TWINScreenTypeFollowing) {
        if (!self.followedChannelRequestInProgress) [self loadFollowedChannels];
        if (!self.streamRequestInProgress) [self loadFollowedStreams];
        else [self.feedRefreshControl endRefreshing];
    }
}


- (void)loadTopStreams {
    if (self.streamRequestInProgress) return;
    NSString *clientID = [self configuredTwitchClientID];
    NSString *token = [[TWINOAuthManager sharedManager] storedAccessToken];
    if (clientID.length == 0 || token.length == 0) {
        [self.feedRefreshControl endRefreshing];
        if (!self.liveStreamViews) self.liveStreamViews = [NSMutableArray array];
        if (!self.streamItems) self.streamItems = [NSMutableArray array];
        [self removeLiveStreamViews];
        UIView *card = [self cardWithTitle:@"Подключи Twitch" detail:@"Для загрузки списка прямых эфиров нужен Client ID и вход через Twitch. После подключения эфиры появятся здесь."];
        [self.contentStack addArrangedSubview:card];
        [self.liveStreamViews addObject:card];
        return;
    }

    // Always configure the Helix client before requesting streams. Previously this
    // happened only after opening the Profile tab, leaving Home with an empty feed.
    [[TWINTwitchAPIClient sharedClient] configureWithClientID:clientID accessToken:token];

    if (!self.liveStreamViews) self.liveStreamViews = [NSMutableArray array];
    if (!self.streamItems) self.streamItems = [NSMutableArray array];
    [self removeLiveStreamViews];
    UIView *loadingCard = [self cardWithTitle:@"Загружаем эфиры…" detail:@"Получаем актуальные трансляции Twitch и их обложки."];
    [self.contentStack addArrangedSubview:loadingCard];
    [self.liveStreamViews addObject:loadingCard];
    self.streamRequestInProgress = YES;
    NSUInteger requestGeneration = self.streamRequestGeneration;

    __weak typeof(self) weakSelf = self;
    [[TWINTwitchAPIClient sharedClient] getTopStreamsWithCompletion:^(NSArray<NSDictionary *> * _Nullable items, NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.screenType != TWINScreenTypeHome || !strongSelf.isViewLoaded ||
                strongSelf.streamRequestGeneration != requestGeneration) return;
            strongSelf.streamRequestInProgress = NO;
            [strongSelf finishFeedRefreshIfIdle];
            // Remove the loading placeholder before rendering the result state.
            [strongSelf.contentStack removeArrangedSubview:loadingCard];
            [loadingCard removeFromSuperview];
            [strongSelf.liveStreamViews removeObjectIdenticalTo:loadingCard];

            if (error) {
                NSString *detail = error.localizedDescription ?: @"Проверь подключение к интернету и авторизацию Twitch.";
                if (error.code == 401) detail = @"Сессия Twitch истекла или Client ID не совпадает. Открой профиль и войди снова.";
                else if (error.code == 403) detail = @"Twitch отклонил запрос. Проверь разрешения приложения и Client ID.";
                else if (error.code == 429) detail = @"Twitch временно ограничил частоту запросов. Подожди немного и попробуй снова.";
                UIView *card = [strongSelf cardWithTitle:@"Не удалось загрузить эфиры" detail:detail];
                [strongSelf.contentStack addArrangedSubview:card];
                [strongSelf.liveStreamViews addObject:card];
                UIButton *retry = [UIButton buttonWithType:UIButtonTypeSystem];
                [retry setTitle:@"Повторить загрузку" forState:UIControlStateNormal];
                [retry setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
                retry.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
                [retry addTarget:strongSelf action:@selector(refreshVisibleStreams) forControlEvents:UIControlEventTouchUpInside];
                [strongSelf.contentStack addArrangedSubview:retry];
                [strongSelf.liveStreamViews addObject:retry];
                return;
            }

            if (items.count == 0) {
                UIView *card = [strongSelf cardWithTitle:@"Сейчас нет активных эфиров" detail:@"Twitch не вернул текущие трансляции. Обнови ленту позже."];
                [strongSelf.contentStack addArrangedSubview:card];
                [strongSelf.liveStreamViews addObject:card];
                return;
            }

            NSMutableArray<NSString *> *userIDs = [NSMutableArray array];
            for (NSDictionary *item in items) {
                if (![item isKindOfClass:[NSDictionary class]]) continue;
                UIView *card = [strongSelf streamButtonForItem:item];
                [strongSelf.contentStack addArrangedSubview:card];
                [strongSelf.liveStreamViews addObject:card];
                NSString *userID = [item[@"user_id"] isKindOfClass:[NSString class]] ? item[@"user_id"] : @"";
                if (userID.length > 0) [userIDs addObject:userID];
            }

            [[TWINTwitchAPIClient sharedClient] getUsersForIDs:userIDs completion:^(NSArray<NSDictionary *> * _Nullable users, NSError * _Nullable avatarError) {
                if (avatarError || strongSelf.streamRequestGeneration != requestGeneration) return;
                [strongSelf applyUserAvatars:users ?: @[]];
            }];
        });
    }];
}

- (void)openSelectedStream:(UIButton *)sender {
    NSInteger index = sender.tag;
    if (index < 0 || index >= (NSInteger)self.streamItems.count) {
        return;
    }
    NSDictionary *item = self.streamItems[(NSUInteger)index];
    TWINPlayerViewController *player = [[TWINPlayerViewController alloc] init];
    player.channelName = item[@"user_name"] ?: @"Twitch";
    player.channelLogin = item[@"user_login"] ?: @"";
    [self.navigationController pushViewController:player animated:YES];
}

- (void)clearFollowedChannelStack {
    for (UIView *view in self.followedChannelStack.arrangedSubviews.copy) {
        [self cancelFeedImageTasksInView:view];
        [self.followedChannelStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    self.loadMoreFollowedChannelsButton = nil;
    self.followedChannelTransientViews = [NSMutableArray array];
    self.followedChannelButtons = [NSMutableArray array];
}

- (void)loadFollowedChannels {
    if (self.followedChannelRequestInProgress) return;
    self.followedChannelItems = [NSMutableArray array];
    self.followedChannelButtons = [NSMutableArray array];
    self.followedChannelPreviewViews = [NSMutableArray array];
    self.followedChannelLiveLabels = [NSMutableArray array];
    self.followedChannelStreamTitleLabels = [NSMutableArray array];
    self.followedChannelStreamDetailLabels = [NSMutableArray array];
    self.loadedFollowedChannelLogins = [NSMutableSet set];
    self.seenFollowedChannelCursors = [NSMutableSet set];
    self.followedChannelsCursor = nil;
    [self clearFollowedChannelStack];
    [self.followedChannelStack addArrangedSubview:[self cardWithTitle:@"Загружаем подписки…" detail:@"Получаем список каналов Twitch."]];
    [self requestFollowedChannelsAfterCursor:nil];
}

- (void)loadMoreFollowedChannels {
    if (self.followedChannelRequestInProgress || self.followedChannelsCursor.length == 0) return;
    [self requestFollowedChannelsAfterCursor:self.followedChannelsCursor];
}

- (void)retryFollowedChannels {
    if (self.followedChannelsCursor.length > 0) {
        [self loadMoreFollowedChannels];
    } else {
        [self loadFollowedChannels];
    }
}

- (void)requestFollowedChannelsAfterCursor:(NSString *)cursor {
    if (self.followedChannelRequestInProgress || !self.followedChannelStack) return;
    self.followedChannelRequestInProgress = YES;
    if (cursor.length > 0) [self.seenFollowedChannelCursors addObject:cursor];
    NSUInteger generation = ++self.followedChannelRequestGeneration;

    for (UIView *view in self.followedChannelTransientViews.copy) {
        [self.followedChannelStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    [self.followedChannelTransientViews removeAllObjects];

    if (self.loadMoreFollowedChannelsButton) {
        [self.followedChannelStack removeArrangedSubview:self.loadMoreFollowedChannelsButton];
        [self.loadMoreFollowedChannelsButton removeFromSuperview];
        self.loadMoreFollowedChannelsButton = nil;
    }

    __weak typeof(self) weakSelf = self;
    [[TWINTwitchAPIClient sharedClient] getFollowedChannelsAfterCursor:cursor completion:^(NSArray<NSDictionary *> * _Nullable items, NSString * _Nullable nextCursor, NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.isViewLoaded || strongSelf.screenType != TWINScreenTypeFollowing ||
            strongSelf.followedChannelRequestGeneration != generation) return;

        strongSelf.followedChannelRequestInProgress = NO;
        [strongSelf finishFeedRefreshIfIdle];
        if (error) {
            if (cursor.length == 0) [strongSelf clearFollowedChannelStack];
            NSString *detail = error.localizedDescription ?: @"Не удалось загрузить список подписок.";
            UIView *errorCard = [strongSelf cardWithTitle:@"Ошибка загрузки подписок" detail:detail];
            [strongSelf.followedChannelStack addArrangedSubview:errorCard];
            [strongSelf.followedChannelTransientViews addObject:errorCard];
            UIButton *retry = [UIButton buttonWithType:UIButtonTypeSystem];
            [retry setTitle:@"Повторить загрузку" forState:UIControlStateNormal];
            [retry setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
            retry.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
            [retry addTarget:strongSelf action:@selector(retryFollowedChannels) forControlEvents:UIControlEventTouchUpInside];
            [strongSelf.followedChannelStack addArrangedSubview:retry];
            [strongSelf.followedChannelTransientViews addObject:retry];
            return;
        }

        // Remove the initial loading placeholder only on the first page.
        // Subsequent pages preserve all previously loaded channel cards.
        if (cursor.length == 0) [strongSelf clearFollowedChannelStack];

        NSISO8601DateFormatter *isoFormatter = [[NSISO8601DateFormatter alloc] init];
        NSDateFormatter *displayFormatter = [[NSDateFormatter alloc] init];
        displayFormatter.dateStyle = NSDateFormatterMediumStyle;
        displayFormatter.timeStyle = NSDateFormatterNoStyle;

        for (NSDictionary *item in items) {
            if (![item isKindOfClass:[NSDictionary class]]) continue;
            NSString *login = [item[@"broadcaster_login"] isKindOfClass:[NSString class]] ? item[@"broadcaster_login"] : @"";
            if (![strongSelf isValidChannelLogin:login]) continue;
            NSString *normalizedLogin = login.lowercaseString;
            if ([strongSelf.loadedFollowedChannelLogins containsObject:normalizedLogin]) continue;
            [strongSelf.loadedFollowedChannelLogins addObject:normalizedLogin];
            [strongSelf.followedChannelItems addObject:item];

            NSString *name = [item[@"broadcaster_name"] isKindOfClass:[NSString class]] ? item[@"broadcaster_name"] : login;
            NSString *followedAt = [item[@"followed_at"] isKindOfClass:[NSString class]] ? item[@"followed_at"] : @"";
            NSString *dateLabel = @"Канал Twitch";
            if (followedAt.length > 0) {
                NSDate *followDate = [isoFormatter dateFromString:followedAt];
                if (followDate) {
                    dateLabel = [NSString stringWithFormat:@"Подписка с %@", [displayFormatter stringFromDate:followDate]];
                }
            }

            UIButton *channelButton = [UIButton buttonWithType:UIButtonTypeCustom];
            channelButton.translatesAutoresizingMaskIntoConstraints = NO;
            channelButton.backgroundColor = TWINColorSurface();
            channelButton.layer.cornerRadius = 13.0;
            channelButton.clipsToBounds = YES;
            channelButton.accessibilityLabel = [NSString stringWithFormat:@"Открыть канал %@, @%@", name, login];
            channelButton.tag = (NSInteger)strongSelf.followedChannelItems.count - 1;
            [channelButton addTarget:strongSelf action:@selector(openSelectedFollowedChannel:) forControlEvents:UIControlEventTouchUpInside];

            UIImageView *preview = [[UIImageView alloc] initWithFrame:CGRectZero];
            preview.translatesAutoresizingMaskIntoConstraints = NO;
            preview.tag = 9100;
            preview.backgroundColor = [UIColor colorWithWhite:0.10 alpha:1.0];
            preview.contentMode = UIViewContentModeScaleAspectFill;
            preview.clipsToBounds = YES;
            preview.layer.cornerRadius = 8.0;
            preview.accessibilityLabel = [NSString stringWithFormat:@"Предпросмотр эфира канала %@", name];

            UILabel *channelNameLabel = [strongSelf labelWithText:[NSString stringWithFormat:@"%@ · @%@", name, login] size:13.0 weight:UIFontWeightSemibold color:TWINColorTextPrimary()];
            channelNameLabel.translatesAutoresizingMaskIntoConstraints = NO;
            channelNameLabel.numberOfLines = 1;
            channelNameLabel.lineBreakMode = NSLineBreakByTruncatingTail;

            UILabel *loginLabel = [strongSelf labelWithText:@"Загрузка эфира…" size:11.0 weight:UIFontWeightMedium color:TWINColorTextSecondary()];
            loginLabel.translatesAutoresizingMaskIntoConstraints = NO;

            UILabel *dateDetailLabel = [strongSelf labelWithText:dateLabel size:10.0 weight:UIFontWeightRegular color:TWINColorTextSecondary()];
            dateDetailLabel.translatesAutoresizingMaskIntoConstraints = NO;
            dateDetailLabel.numberOfLines = 1;
            dateDetailLabel.lineBreakMode = NSLineBreakByTruncatingTail;

            UILabel *liveBadge = [strongSelf labelWithText:@"● В ЭФИРЕ" size:10.0 weight:UIFontWeightBold color:[UIColor whiteColor]];
            liveBadge.translatesAutoresizingMaskIntoConstraints = NO;
            liveBadge.backgroundColor = [UIColor colorWithRed:0.78 green:0.12 blue:0.20 alpha:1.0];
            liveBadge.layer.cornerRadius = 7.0;
            liveBadge.clipsToBounds = YES;
            liveBadge.textAlignment = NSTextAlignmentCenter;
            liveBadge.hidden = YES;

            [channelButton addSubview:preview];
            [channelButton addSubview:channelNameLabel];
            [channelButton addSubview:loginLabel];
            [channelButton addSubview:dateDetailLabel];
            [channelButton addSubview:liveBadge];
            [NSLayoutConstraint activateConstraints:@[
                [channelButton.heightAnchor constraintEqualToConstant:88.0],
                [preview.leadingAnchor constraintEqualToAnchor:channelButton.leadingAnchor constant:10.0],
                [preview.centerYAnchor constraintEqualToAnchor:channelButton.centerYAnchor],
                [preview.widthAnchor constraintEqualToConstant:112.0],
                [preview.heightAnchor constraintEqualToConstant:63.0],
                [channelNameLabel.leadingAnchor constraintEqualToAnchor:preview.trailingAnchor constant:11.0],
                [channelNameLabel.topAnchor constraintEqualToAnchor:channelButton.topAnchor constant:12.0],
                [channelNameLabel.trailingAnchor constraintLessThanOrEqualToAnchor:liveBadge.leadingAnchor constant:-6.0],
                [loginLabel.leadingAnchor constraintEqualToAnchor:channelNameLabel.leadingAnchor],
                [loginLabel.topAnchor constraintEqualToAnchor:channelNameLabel.bottomAnchor constant:3.0],
                [loginLabel.trailingAnchor constraintEqualToAnchor:channelButton.trailingAnchor constant:-10.0],
                [dateDetailLabel.leadingAnchor constraintEqualToAnchor:channelNameLabel.leadingAnchor],
                [dateDetailLabel.topAnchor constraintEqualToAnchor:loginLabel.bottomAnchor constant:3.0],
                [dateDetailLabel.trailingAnchor constraintEqualToAnchor:channelButton.trailingAnchor constant:-10.0],
                [liveBadge.trailingAnchor constraintEqualToAnchor:channelButton.trailingAnchor constant:-9.0],
                [liveBadge.topAnchor constraintEqualToAnchor:channelButton.topAnchor constant:9.0],
                [liveBadge.widthAnchor constraintEqualToConstant:76.0],
                [liveBadge.heightAnchor constraintEqualToConstant:18.0]
            ]];
            [strongSelf.followedChannelStack addArrangedSubview:channelButton];
            if (!strongSelf.followedChannelButtons) strongSelf.followedChannelButtons = [NSMutableArray array];
            if (!strongSelf.followedChannelPreviewViews) strongSelf.followedChannelPreviewViews = [NSMutableArray array];
            if (!strongSelf.followedChannelLiveLabels) strongSelf.followedChannelLiveLabels = [NSMutableArray array];
            if (!strongSelf.followedChannelStreamTitleLabels) strongSelf.followedChannelStreamTitleLabels = [NSMutableArray array];
            if (!strongSelf.followedChannelStreamDetailLabels) strongSelf.followedChannelStreamDetailLabels = [NSMutableArray array];
            [strongSelf.followedChannelButtons addObject:channelButton];
            [strongSelf.followedChannelPreviewViews addObject:preview];
            [strongSelf.followedChannelLiveLabels addObject:liveBadge];
            [strongSelf.followedChannelStreamTitleLabels addObject:loginLabel];
            [strongSelf.followedChannelStreamDetailLabels addObject:dateDetailLabel];
            [strongSelf updateFollowedChannelLiveBadges];
        }

        BOOL hasAnotherPage = nextCursor.length > 0 && ![strongSelf.seenFollowedChannelCursors containsObject:nextCursor];
        if (hasAnotherPage) [strongSelf.seenFollowedChannelCursors addObject:nextCursor];
        strongSelf.followedChannelsCursor = hasAnotherPage ? nextCursor : nil;
        if (strongSelf.followedChannelItems.count == 0) {
            [strongSelf.followedChannelStack addArrangedSubview:[strongSelf cardWithTitle:@"Подписок пока нет" detail:@"Каналы, на которые ты подпишешься в Twitch, появятся здесь."]];
        }
        if (hasAnotherPage) {
            UIButton *more = [UIButton buttonWithType:UIButtonTypeSystem];
            [more setTitle:@"Загрузить ещё каналы" forState:UIControlStateNormal];
            [more setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
            more.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
            more.contentEdgeInsets = UIEdgeInsetsMake(10.0, 12.0, 10.0, 12.0);
            [more addTarget:strongSelf action:@selector(loadMoreFollowedChannels) forControlEvents:UIControlEventTouchUpInside];
            strongSelf.loadMoreFollowedChannelsButton = more;
            [strongSelf.followedChannelStack addArrangedSubview:more];
        }
    }];
}

- (void)openSelectedFollowedChannel:(UIButton *)sender {
    NSInteger index = sender.tag;
    if (index < 0 || index >= (NSInteger)self.followedChannelItems.count) return;
    NSDictionary *item = self.followedChannelItems[(NSUInteger)index];
    NSString *login = [item[@"broadcaster_login"] isKindOfClass:[NSString class]] ? item[@"broadcaster_login"] : @"";
    [self openChannelLogin:login];
}

- (void)loadFollowedStreams {
    if (self.streamRequestInProgress) return;
    if ([[TWINOAuthManager sharedManager] storedAccessToken].length == 0) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Нужен вход в Twitch"
                                                                       message:@"Подключи аккаунт Twitch, чтобы получить список своих подписок."
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Понятно" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }

    NSString *clientID = [self configuredTwitchClientID];
    NSString *token = [[TWINOAuthManager sharedManager] storedAccessToken];
    if (clientID.length == 0 || token.length == 0) {
        [self finishFeedRefreshIfIdle];
        return;
    }
    [[TWINTwitchAPIClient sharedClient] configureWithClientID:clientID accessToken:token];

    if (!self.liveStreamViews) self.liveStreamViews = [NSMutableArray array];
    if (!self.streamItems) self.streamItems = [NSMutableArray array];
    [self removeLiveStreamViews];
    self.liveFollowedChannelLogins = [NSMutableSet set];
    self.followedStreamsByLogin = @{};
    [self updateFollowedChannelLiveBadges];
    self.streamRequestInProgress = YES;
    NSUInteger requestGeneration = self.streamRequestGeneration;
    __weak typeof(self) weakSelf = self;
    [[TWINTwitchAPIClient sharedClient] getFollowedStreamsWithCompletion:^(NSArray<NSDictionary *> * _Nullable items, NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !strongSelf.isViewLoaded || strongSelf.screenType != TWINScreenTypeFollowing || strongSelf.streamRequestGeneration != requestGeneration) return;
            strongSelf.streamRequestInProgress = NO;
            [strongSelf finishFeedRefreshIfIdle];
            [strongSelf removeLiveStreamViews];
            if (error) {
                UIView *errorCard = [strongSelf cardWithTitle:@"Не удалось загрузить эфиры" detail:error.localizedDescription];
                [strongSelf.contentStack addArrangedSubview:errorCard];
                [strongSelf.liveStreamViews addObject:errorCard];
                return;
            }
            strongSelf.liveFollowedChannelLogins = [NSMutableSet set];
            NSMutableDictionary<NSString *, NSDictionary *> *streamsByLogin = [NSMutableDictionary dictionary];
            for (NSDictionary *liveItem in items ?: @[]) {
                NSString *liveLogin = [liveItem[@"user_login"] isKindOfClass:[NSString class]] ? [liveItem[@"user_login"] lowercaseString] : @"";
                if (liveLogin.length > 0) {
                    [strongSelf.liveFollowedChannelLogins addObject:liveLogin];
                    streamsByLogin[liveLogin] = liveItem;
                }
            }
            strongSelf.followedStreamsByLogin = [streamsByLogin copy];
            [strongSelf applyFollowedStreamPreviews];
            if (items.count == 0) {
                UIView *emptyCard = [strongSelf cardWithTitle:@"Сейчас никто не в эфире" detail:@"Среди каналов, на которые ты подписан, нет активных трансляций."];
                [strongSelf.contentStack addArrangedSubview:emptyCard];
                [strongSelf.liveStreamViews addObject:emptyCard];
                return;
            }
            strongSelf.followedLiveStreamItems = [items copy];
            strongSelf.visibleFollowedStreamCount = 0;
            [strongSelf appendNextFollowedStreamBatch];
        });
    }];
}

- (void)appendNextFollowedStreamBatch {
    NSArray<NSDictionary *> *items = self.followedLiveStreamItems;
    if (items.count == 0) return;

    if (self.loadMoreFollowedStreamsButton) {
        [self.contentStack removeArrangedSubview:self.loadMoreFollowedStreamsButton];
        [self.loadMoreFollowedStreamsButton removeFromSuperview];
        [self.liveStreamViews removeObjectIdenticalTo:self.loadMoreFollowedStreamsButton];
        self.loadMoreFollowedStreamsButton = nil;
    }

    NSUInteger batchSize = 30;
    NSUInteger endIndex = MIN(items.count, self.visibleFollowedStreamCount + batchSize);
    for (NSUInteger index = self.visibleFollowedStreamCount; index < endIndex; index++) {
        UIView *card = [self streamButtonForItem:items[index]];
        [self.contentStack addArrangedSubview:card];
        [self.liveStreamViews addObject:card];
    }
    self.visibleFollowedStreamCount = endIndex;

    NSUInteger remaining = items.count - self.visibleFollowedStreamCount;
    if (remaining > 0) {
        UIButton *moreButton = [UIButton buttonWithType:UIButtonTypeSystem];
        moreButton.translatesAutoresizingMaskIntoConstraints = NO;
        moreButton.backgroundColor = TWINColorSurface();
        moreButton.layer.cornerRadius = 13.0;
        moreButton.contentEdgeInsets = UIEdgeInsetsMake(12.0, 16.0, 12.0, 16.0);
        moreButton.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
        [moreButton setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
        [moreButton setTitle:[NSString stringWithFormat:@"Показать ещё (%lu)", (unsigned long)remaining] forState:UIControlStateNormal];
        moreButton.accessibilityLabel = [NSString stringWithFormat:@"Показать ещё %lu активных эфиров", (unsigned long)remaining];
        [moreButton addTarget:self action:@selector(showMoreFollowedStreams) forControlEvents:UIControlEventTouchUpInside];
        [self.contentStack addArrangedSubview:moreButton];
        [NSLayoutConstraint activateConstraints:@[
            [moreButton.heightAnchor constraintGreaterThanOrEqualToConstant:44.0]
        ]];
        self.loadMoreFollowedStreamsButton = moreButton;
        [self.liveStreamViews addObject:moreButton];
    }
}

- (void)showMoreFollowedStreams {
    if (self.visibleFollowedStreamCount >= self.followedLiveStreamItems.count) return;
    [self appendNextFollowedStreamBatch];
}

- (void)signOutFromTwitch {
    [[TWINOAuthManager sharedManager] signOut];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Выход выполнен"
                                                                   message:@"Токены Twitch удалены из защищённого хранилища этого устройства."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self rebuildCurrentScreen];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}


- (void)showDeviceCodeLogin {
    TWINDeviceCodeViewController *deviceController = [[TWINDeviceCodeViewController alloc] init];
    deviceController.modalPresentationStyle = UIModalPresentationFullScreen;
    __weak TWINDeviceCodeViewController *weakController = deviceController;
    deviceController.cancelHandler = ^{
        [[TWINOAuthManager sharedManager] cancelDeviceAuthorization];
    };
    [self presentViewController:deviceController animated:YES completion:nil];

    [[TWINOAuthManager sharedManager] authorizeWithDeviceCode:^(NSString *verificationURL, NSString *userCode, NSTimeInterval expiresIn) {
        [weakController setAuthorizationURL:verificationURL userCode:userCode];
    } completion:^(BOOL success, NSError * _Nullable error) {
        TWINDeviceCodeViewController *controller = weakController;
        if (!controller || !controller.presentingViewController) return;
        if (success) {
            controller.statusLabel.text = @"Готово! Аккаунт Twitch подключён.";
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [controller dismissViewControllerAnimated:YES completion:^{
                    [self rebuildCurrentScreen];
                }];
            });
        } else if (error.code != 23) {
            controller.statusLabel.text = error.localizedDescription ?: @"Не удалось завершить вход. Попробуй ещё раз.";
        }
    }];
}

- (void)showOAuthNotice {
    [[TWINOAuthManager sharedManager] authorizeFromViewController:self completion:^(BOOL success, NSError * _Nullable error) {
        NSString *title = success ? @"Twitch подключён" : @"Не удалось войти";
        NSString *message = success ? @"Авторизация завершена. Токены сохранены в Keychain." : (error.localizedDescription ?: @"Авторизация отменена.");
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            if (success) {
                [self rebuildCurrentScreen];
            }
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    }];
}

- (void)rebuildCurrentScreen {
    // Invalidate callbacks that belong to the screen before its current state.
    self.streamRequestGeneration += 1;
    self.searchRequestGeneration += 1;
    self.profileRequestGeneration += 1;
    self.streamRequestInProgress = NO;
    self.followedChannelRequestGeneration += 1;
    self.followedChannelRequestInProgress = NO;
    self.followedChannelsCursor = nil;

    for (UIView *view in self.contentStack.arrangedSubviews.copy) {
        [self cancelFeedImageTasksInView:view];
        [self.contentStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }

    self.followedStreamCards = nil;
    self.streamItems = nil;
    self.liveStreamViews = nil;
    self.followedLiveStreamItems = @[];
    self.visibleFollowedStreamCount = 0;
    self.loadMoreFollowedStreamsButton = nil;
    self.searchTypeControl = nil;
    self.searchItems = nil;
    self.searchResultViews = nil;
    self.profileAvatarView = nil;
    self.profileNameLabel = nil;
    self.profileDetailLabel = nil;
    self.followedChannelItems = nil;
    self.followedChannelButtons = nil;
    self.followedChannelPreviewViews = nil;
    self.followedChannelLiveLabels = nil;
    self.followedChannelStreamTitleLabels = nil;
    self.followedChannelStreamDetailLabels = nil;
    self.liveFollowedChannelLogins = nil;
    self.followedStreamsByLogin = nil;
    self.loadedFollowedChannelLogins = nil;
    self.seenFollowedChannelCursors = nil;
    self.followedChannelTransientViews = nil;
    self.followedChannelStack = nil;
    self.loadMoreFollowedChannelsButton = nil;

    [self buildScreenContent];
    self.screenStateSignature = [self currentScreenStateSignature];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
    [self performChannelSearch:searchBar.text ?: @""];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end
