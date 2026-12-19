#import "TWINEngineDemoViewController.h"
#import "TWINEngineVideoView.h"
#import "../Services/TWINEngine.h"
#import "../Services/TWINPlaybackSource.h"
#import "TWINTheme.h"
#import "TWINPlayerViewController.h"

static NSString * const TWINEngineErrorHistoryKey = @"TWINErrorHistory";

static NSString *TWINEngineFormattedTime(NSTimeInterval seconds) {
    if (!isfinite(seconds) || seconds < 0) seconds = 0;
    NSUInteger total = (NSUInteger)seconds;
    NSUInteger hours = total / 3600;
    NSUInteger minutes = (total % 3600) / 60;
    NSUInteger remainder = total % 60;
    if (hours > 0) {
        return [NSString stringWithFormat:@"%lu:%02lu:%02lu",
                (unsigned long)hours, (unsigned long)minutes, (unsigned long)remainder];
    }
    return [NSString stringWithFormat:@"%lu:%02lu",
            (unsigned long)minutes, (unsigned long)remainder];
}

static void TWINEngineRecordError(NSString *code, NSString *message) {
    if (code.length == 0) return;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableArray *history = [[defaults arrayForKey:TWINEngineErrorHistoryKey] mutableCopy] ?: [NSMutableArray array];
    [history insertObject:@{
        @"code": code,
        @"message": message ?: @"Ошибка воспроизведения.",
        @"date": @([[NSDate date] timeIntervalSince1970])
    } atIndex:0];
    if (history.count > 100) {
        [history removeObjectsInRange:NSMakeRange(100, history.count - 100)];
    }
    [defaults setObject:history forKey:TWINEngineErrorHistoryKey];
}

@interface TWINEngineFullscreenViewController : UIViewController
@property (nonatomic, strong) AVPlayer *player;
@end

@implementation TWINEngineFullscreenViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];

    TWINEngineVideoView *videoView = [[TWINEngineVideoView alloc] initWithFrame:CGRectZero];
    videoView.translatesAutoresizingMaskIntoConstraints = NO;
    videoView.player = self.player;
    videoView.backgroundColor = [UIColor blackColor];
    [self.view addSubview:videoView];

    UIButton *closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    closeButton.translatesAutoresizingMaskIntoConstraints = NO;
    [closeButton setTitle:@"Готово" forState:UIControlStateNormal];
    [closeButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    closeButton.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    closeButton.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.78];
    closeButton.layer.cornerRadius = 12.0;
    closeButton.contentEdgeInsets = UIEdgeInsetsMake(9.0, 14.0, 9.0, 14.0);
    closeButton.accessibilityLabel = @"Закрыть полноэкранный режим";
    [closeButton addTarget:self action:@selector(closeFullscreen) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:closeButton];

    [NSLayoutConstraint activateConstraints:@[
        [videoView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [videoView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [videoView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [videoView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [closeButton.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:10.0],
        [closeButton.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-12.0],
        [closeButton.heightAnchor constraintGreaterThanOrEqualToConstant:40.0]
    ]];
}

- (void)closeFullscreen {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskLandscape;
}

- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation {
    return UIInterfaceOrientationLandscapeRight;
}

@end

@interface TWINEngineDemoViewController () <TWINEngineDelegate, UITextFieldDelegate>
@property (nonatomic, strong) TWINEngine *engine;
@property (nonatomic, strong) TWINEngineVideoView *videoView;
@property (nonatomic, strong) UIActivityIndicatorView *loadingIndicator;
@property (nonatomic, strong) UITextField *URLField;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *currentTimeLabel;
@property (nonatomic, strong) UILabel *durationLabel;
@property (nonatomic, strong) UISlider *seekSlider;
@property (nonatomic, strong) UIButton *playPauseButton;
@property (nonatomic, strong) UIButton *stopButton;
@property (nonatomic, strong) UIButton *fullscreenButton;
@property (nonatomic, strong) UIButton *qualityButton;
@property (nonatomic, strong) UIButton *loadButton;
@property (nonatomic, strong) UIButton *retryButton;
@property (nonatomic, strong) UIButton *openUnifiedPlayerButton;
@property (nonatomic, strong) NSTimer *progressTimer;
@property (nonatomic, assign) BOOL isSeeking;
@end

@implementation TWINEngineDemoViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Тест TWIN Engine";
    self.hidesBottomBarWhenPushed = YES;
    self.view.backgroundColor = TWINColorBackground();

    self.engine = [[TWINEngine alloc] init];
    self.engine.delegate = self;

    [self buildInterface];
    [self updateControlsForState:TWINEngineStateIdle];
}

- (void)buildInterface {
    UIScrollView *scrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.alwaysBounceVertical = YES;
    scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    scrollView.showsVerticalScrollIndicator = NO;
    [self.view addSubview:scrollView];

    UIStackView *stack = [[UIStackView alloc] initWithFrame:CGRectZero];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 13.0;
    stack.alignment = UIStackViewAlignmentFill;
    [scrollView addSubview:stack];

    UIButton *backButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [backButton setTitle:@"‹  Назад к возможностям" forState:UIControlStateNormal];
    [backButton setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
    backButton.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    backButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [backButton addTarget:self action:@selector(closeScreen) forControlEvents:UIControlEventTouchUpInside];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectZero];
    title.text = @"TWIN Engine";
    title.textColor = TWINColorTextPrimary();
    title.font = [UIFont systemFontOfSize:25.0 weight:UIFontWeightBold];

    UILabel *description = [[UILabel alloc] initWithFrame:CGRectZero];
    description.text = @"Отдельный тестовый проигрыватель на AVFoundation. Вставь HTTPS-ссылку на HLS-плейлист, который тебе разрешено воспроизводить.";
    description.textColor = TWINColorTextSecondary();
    description.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightRegular];
    description.numberOfLines = 0;

    self.URLField = [[UITextField alloc] initWithFrame:CGRectZero];
    self.URLField.translatesAutoresizingMaskIntoConstraints = NO;
    self.URLField.backgroundColor = TWINColorSurface();
    self.URLField.textColor = TWINColorTextPrimary();
    self.URLField.tintColor = TWINColorPurple();
    self.URLField.font = [UIFont systemFontOfSize:13.0];
    self.URLField.placeholder = @"https://server.example/live/index.m3u8";
    self.URLField.keyboardType = UIKeyboardTypeURL;
    self.URLField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.URLField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.URLField.spellCheckingType = UITextSpellCheckingTypeNo;
    self.URLField.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.URLField.returnKeyType = UIReturnKeyGo;
    self.URLField.delegate = self;
    self.URLField.layer.cornerRadius = 11.0;
    self.URLField.layer.masksToBounds = YES;
    UIView *fieldPadding = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 1)];
    self.URLField.leftView = fieldPadding;
    self.URLField.leftViewMode = UITextFieldViewModeAlways;

    self.videoView = [[TWINEngineVideoView alloc] initWithFrame:CGRectZero];
    self.videoView.translatesAutoresizingMaskIntoConstraints = NO;
    self.videoView.backgroundColor = [UIColor blackColor];
    self.videoView.layer.cornerRadius = 14.0;
    self.videoView.layer.masksToBounds = YES;

    self.loadingIndicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    self.loadingIndicator.translatesAutoresizingMaskIntoConstraints = NO;
    self.loadingIndicator.hidesWhenStopped = YES;
    [self.videoView addSubview:self.loadingIndicator];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.statusLabel.textColor = TWINColorTextSecondary();
    self.statusLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.text = @"Вставь HLS-адрес и нажми «Загрузить поток».";

    self.loadButton = [self buttonWithTitle:@"Загрузить поток" primary:YES action:@selector(loadStream)];
    self.retryButton = [self buttonWithTitle:@"Повторить подключение" primary:NO action:@selector(retryStream)];
    self.retryButton.hidden = YES;
    self.openUnifiedPlayerButton = [self buttonWithTitle:@"Открыть в общем плеере TWIN" primary:NO action:@selector(openInUnifiedPlayer)];
    self.openUnifiedPlayerButton.hidden = YES;
    self.playPauseButton = [self buttonWithTitle:@"Play" primary:NO action:@selector(togglePlayback)];
    self.stopButton = [self buttonWithTitle:@"Stop" primary:NO action:@selector(stopPlayback)];
    self.fullscreenButton = [self buttonWithTitle:@"Экран" primary:NO action:@selector(openFullscreen)];
    self.qualityButton = [self buttonWithTitle:@"Качество" primary:NO action:@selector(showQualityOptions)];

    UIStackView *transport = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.playPauseButton, self.stopButton, self.qualityButton, self.fullscreenButton
    ]];
    transport.axis = UILayoutConstraintAxisHorizontal;
    transport.spacing = 8.0;
    transport.distribution = UIStackViewDistributionFillEqually;

    self.seekSlider = [[UISlider alloc] initWithFrame:CGRectZero];
    self.seekSlider.minimumValue = 0.0;
    self.seekSlider.maximumValue = 1.0;
    self.seekSlider.minimumTrackTintColor = TWINColorPurple();
    self.seekSlider.maximumTrackTintColor = TWINColorDivider();
    self.seekSlider.thumbTintColor = TWINColorTextPrimary();
    [self.seekSlider addTarget:self action:@selector(seekSliderDidChange:) forControlEvents:UIControlEventValueChanged];
    [self.seekSlider addTarget:self action:@selector(seekSliderDidEnd:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];

    self.currentTimeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.currentTimeLabel.text = @"0:00";
    self.currentTimeLabel.textColor = TWINColorTextSecondary();
    self.currentTimeLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.0 weight:UIFontWeightMedium];

    self.durationLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.durationLabel.text = @"0:00";
    self.durationLabel.textColor = TWINColorTextSecondary();
    self.durationLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.0 weight:UIFontWeightMedium];
    self.durationLabel.textAlignment = NSTextAlignmentRight;

    UIStackView *timeRow = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.currentTimeLabel, self.durationLabel
    ]];
    timeRow.axis = UILayoutConstraintAxisHorizontal;
    timeRow.distribution = UIStackViewDistributionEqualSpacing;

    UILabel *notice = [[UILabel alloc] initWithFrame:CGRectZero];
    notice.text = @"Важно: тестер не принимает ссылки на страницы Twitch. AVPlayer нужен для разрешённых HLS-источников; для Twitch остаётся официальный встроенный плеер.";
    notice.textColor = TWINColorTextSecondary();
    notice.font = [UIFont systemFontOfSize:11.0];
    notice.numberOfLines = 0;

    [stack addArrangedSubview:backButton];
    [stack addArrangedSubview:title];
    [stack addArrangedSubview:description];
    [stack addArrangedSubview:self.URLField];
    [stack addArrangedSubview:self.loadButton];
    [stack addArrangedSubview:self.retryButton];
    [stack addArrangedSubview:self.openUnifiedPlayerButton];
    [stack addArrangedSubview:self.videoView];
    [stack addArrangedSubview:self.statusLabel];
    [stack addArrangedSubview:transport];
    [stack addArrangedSubview:self.seekSlider];
    [stack addArrangedSubview:timeRow];
    [stack addArrangedSubview:notice];

    [NSLayoutConstraint activateConstraints:@[
        [scrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [stack.topAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.topAnchor constant:16.0],
        [stack.leadingAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.leadingAnchor constant:18.0],
        [stack.trailingAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.trailingAnchor constant:-18.0],
        [stack.bottomAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.bottomAnchor constant:-22.0],
        [backButton.heightAnchor constraintEqualToConstant:32.0],
        [self.URLField.heightAnchor constraintEqualToConstant:44.0],
        [self.loadButton.heightAnchor constraintEqualToConstant:44.0],
        [self.videoView.heightAnchor constraintEqualToAnchor:self.videoView.widthAnchor multiplier:(9.0 / 16.0)],
        [self.loadingIndicator.centerXAnchor constraintEqualToAnchor:self.videoView.centerXAnchor],
        [self.loadingIndicator.centerYAnchor constraintEqualToAnchor:self.videoView.centerYAnchor],
        [transport.heightAnchor constraintEqualToConstant:42.0],
        [self.seekSlider.heightAnchor constraintEqualToConstant:30.0]
    ]];
}

- (UIButton *)buttonWithTitle:(NSString *)title primary:(BOOL)primary action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:primary ? [UIColor whiteColor] : TWINColorTextPrimary() forState:UIControlStateNormal];
    button.backgroundColor = primary ? TWINColorPurple() : TWINColorSurface();
    button.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
    button.titleLabel.minimumScaleFactor = 0.8;
    button.layer.cornerRadius = 11.0;
    button.layer.masksToBounds = YES;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)closeScreen {
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)loadStream {
    [self.URLField resignFirstResponder];
    self.retryButton.hidden = YES;
    NSString *value = [self.URLField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSURLComponents *components = [NSURLComponents componentsWithString:value];
    NSURL *URL = components.URL;

    if (!URL || [URL.scheme caseInsensitiveCompare:@"https"] != NSOrderedSame ||
        URL.host.length == 0 || URL.user.length > 0 || URL.password.length > 0) {
        self.statusLabel.text = @"Некорректный адрес. Нужна HTTPS-ссылка на HLS-плейлист без логина и пароля в URL.";
        TWINEngineRecordError(@"TWIN-E001", @"Введён некорректный HTTPS-адрес видеопотока.");
        return;
    }

    self.videoView.player = nil;
    self.seekSlider.value = 0.0;
    self.currentTimeLabel.text = @"0:00";
    self.durationLabel.text = @"0:00";

    NSError *error = nil;
    TWINPlaybackSource *source = [TWINPlaybackSource authorizedHLSWithURL:URL
        title:@"TWIN HLS test" error:&error];
    if (!source) {
        self.statusLabel.text = error.localizedDescription ?: @"Источник не прошёл проверку.";
        BOOL blockedTwitchSource = [error.domain isEqualToString:TWINPlaybackSourceErrorDomain] &&
            error.code == TWINPlaybackSourceErrorTwitchMediaNotAllowed;
        TWINEngineRecordError(blockedTwitchSource ? @"TWIN-E005" : @"TWIN-E001",
            blockedTwitchSource ? @"Twitch-видео должно воспроизводиться через официальный Embed-плеер." :
                                  @"Адрес видеопотока не прошёл проверку источника.");
        [self updateControlsForState:self.engine.state];
        return;
    }

    [self.engine setNowPlayingTitle:@"TWIN HLS test"];
    if (![self.engine loadSource:source error:&error]) {
        self.statusLabel.text = error.localizedDescription ?: @"Не удалось загрузить источник.";
        BOOL blockedTwitchSource = [error.domain isEqualToString:@"com.rengin.twin.engine"] &&
            (error.code == 8 || error.code == 9);
        TWINEngineRecordError(blockedTwitchSource ? @"TWIN-E005" : @"TWIN-E001",
            blockedTwitchSource ? @"Twitch-видео должно воспроизводиться через официальный Embed-плеер." :
                                  @"Движок отклонил адрес видеопотока.");
        [self updateControlsForState:self.engine.state];
        return;
    }

    self.videoView.player = self.engine.player;
    self.openUnifiedPlayerButton.hidden = NO;
    self.statusLabel.text = @"Подготавливаем HLS-поток…";
    [self updateControlsForState:self.engine.state];
}

- (void)openInUnifiedPlayer {
    NSString *value = [self.URLField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSURL *URL = [NSURL URLWithString:value];
    NSError *error = nil;
    TWINPlaybackSource *source = [TWINPlaybackSource authorizedHLSWithURL:URL
        title:@"Разрешённый HLS" error:&error];
    TWINPlayerViewController *player = [[TWINPlayerViewController alloc] init];
    if (!source || ![player configureForPlaybackSource:source error:&error]) {
        self.statusLabel.text = error.localizedDescription ?: @"Не удалось подготовить общий плеер.";
        return;
    }
    [self.engine stop];
    self.videoView.player = nil;
    [self.navigationController pushViewController:player animated:YES];
}

- (void)retryStream {
    NSError *error = nil;
    if (![self.engine retryCurrentStream:&error]) {
        self.statusLabel.text = error.localizedDescription ?: @"Не удалось повторно загрузить источник.";
        TWINEngineRecordError(@"TWIN-E003", @"Не удалось повторно создать AVPlayerItem для сохранённого HLS-источника.");
        return;
    }
    self.videoView.player = self.engine.player;
    self.retryButton.hidden = YES;
    self.statusLabel.text = @"Повторно подключаемся к HLS-потоку…";
    [self updateControlsForState:self.engine.state];
}

- (void)togglePlayback {
    if (!self.engine.player) return;
    if (self.engine.state == TWINEngineStatePlaying ||
        self.engine.state == TWINEngineStateBuffering) {
        [self.engine pause];
    } else {
        [self.engine play];
    }
}

- (void)stopPlayback {
    [self.engine stop];
    self.retryButton.hidden = YES;
    self.videoView.player = nil;
    self.seekSlider.value = 0.0;
    self.currentTimeLabel.text = @"0:00";
    self.durationLabel.text = @"0:00";
}

- (void)showQualityOptions {
    if (!self.engine.player) {
        self.statusLabel.text = @"Сначала загрузи видеопоток.";
        return;
    }

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Ограничение битрейта"
        message:@"Это верхний предел качества. AVPlayer выберет доступный вариант HLS автоматически. Ноль — автоматический выбор без ограничения."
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
                if (![self.engine setPreferredPeakBitRate:rate error:&error]) {
                    self.statusLabel.text = error.localizedDescription ?: @"Не удалось изменить ограничение качества.";
                    return;
                }
                self.statusLabel.text = rate == 0.0f
                    ? @"Качество: автоматический выбор."
                    : [NSString stringWithFormat:@"Установлен предел: %@.", option[@"title"]];
            }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = self.qualityButton;
        sheet.popoverPresentationController.sourceRect = self.qualityButton.bounds;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)openFullscreen {
    if (!self.engine.player) {
        self.statusLabel.text = @"Сначала загрузи видеопоток.";
        return;
    }

    TWINEngineFullscreenViewController *fullscreen = [[TWINEngineFullscreenViewController alloc] init];
    fullscreen.player = self.engine.player;
    fullscreen.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:fullscreen animated:YES completion:nil];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self loadStream];
    return YES;
}

- (void)seekSliderDidChange:(UISlider *)slider {
    if (!self.engine.player || self.engine.duration <= 0) return;
    self.isSeeking = YES;
    NSTimeInterval previewTime = self.engine.duration * slider.value;
    self.currentTimeLabel.text = TWINEngineFormattedTime(previewTime);
}

- (void)seekSliderDidEnd:(UISlider *)slider {
    if (!self.engine.player || self.engine.duration <= 0) {
        self.isSeeking = NO;
        return;
    }
    NSTimeInterval target = self.engine.duration * slider.value;
    __weak typeof(self) weakSelf = self;
    [self.engine seekToTime:target completion:^(BOOL finished) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.isSeeking = NO;
        [strongSelf updatePlaybackProgress];
        if (!finished) {
            strongSelf.statusLabel.text = @"Источник не поддержал перемотку в выбранную позицию.";
        }
    }];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.progressTimer) {
        self.progressTimer = [NSTimer scheduledTimerWithTimeInterval:0.35
                                                               target:self
                                                             selector:@selector(updatePlaybackProgress)
                                                             userInfo:nil
                                                              repeats:YES];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.progressTimer invalidate];
    self.progressTimer = nil;
}

- (void)updatePlaybackProgress {
    NSTimeInterval duration = self.engine.duration;
    NSTimeInterval current = self.engine.currentTime;
    if (self.engine.isLive) {
        self.currentTimeLabel.text = @"LIVE";
        self.durationLabel.text = @"";
        self.seekSlider.enabled = NO;
        return;
    }
    self.currentTimeLabel.text = TWINEngineFormattedTime(current);
    self.durationLabel.text = TWINEngineFormattedTime(duration);
    self.seekSlider.enabled = duration > 0 && isfinite(duration);
    if (!self.isSeeking && duration > 0 && isfinite(duration)) {
        self.seekSlider.value = (float)MIN(1.0, MAX(0.0, current / duration));
    }
}

- (void)updateControlsForState:(TWINEngineState)state {
    BOOL hasPlayer = self.engine.player != nil;
    self.retryButton.hidden = (state != TWINEngineStateFailed);
    if (state == TWINEngineStatePreparing || state == TWINEngineStateBuffering) {
        [self.loadingIndicator startAnimating];
    } else {
        [self.loadingIndicator stopAnimating];
    }
    self.playPauseButton.enabled = hasPlayer && state != TWINEngineStateFailed;
    self.stopButton.enabled = hasPlayer;
    self.fullscreenButton.enabled = hasPlayer;
    self.qualityButton.enabled = hasPlayer;
    self.seekSlider.enabled = hasPlayer && !self.engine.isLive && self.engine.duration > 0;

    switch (state) {
        case TWINEngineStateIdle:
            self.playPauseButton.enabled = NO;
            self.stopButton.enabled = NO;
            self.fullscreenButton.enabled = NO;
            self.qualityButton.enabled = NO;
            self.statusLabel.text = @"Остановлено. Вставь HTTPS-ссылку на разрешённый HLS-поток.";
            [self.playPauseButton setTitle:@"Play" forState:UIControlStateNormal];
            break;
        case TWINEngineStatePreparing:
            self.statusLabel.text = @"Подготавливаем видеопоток…";
            [self.playPauseButton setTitle:@"Play" forState:UIControlStateNormal];
            break;
        case TWINEngineStateReady:
            self.statusLabel.text = self.engine.isLive
                ? @"Прямой эфир подготовлен. Можно начинать просмотр."
                : @"Поток подготовлен. Можно начинать просмотр.";
            [self.playPauseButton setTitle:@"Play" forState:UIControlStateNormal];
            break;
        case TWINEngineStateBuffering:
            self.statusLabel.text = @"Буферизация…";
            [self.playPauseButton setTitle:@"Пауза" forState:UIControlStateNormal];
            break;
        case TWINEngineStatePlaying:
            self.statusLabel.text = @"Воспроизведение";
            [self.playPauseButton setTitle:@"Пауза" forState:UIControlStateNormal];
            break;
        case TWINEngineStatePaused:
            self.statusLabel.text = @"Пауза";
            [self.playPauseButton setTitle:@"Play" forState:UIControlStateNormal];
            break;
        case TWINEngineStateEnded:
            self.statusLabel.text = @"Воспроизведение завершено. Нажми «Повтор», чтобы начать сначала.";
            [self.playPauseButton setTitle:@"Повтор" forState:UIControlStateNormal];
            break;
        case TWINEngineStateFailed:
            if (self.statusLabel.text.length == 0) {
                self.statusLabel.text = @"Не удалось воспроизвести поток. Проверь источник и нажми «Повторить подключение».";
            }
            [self.playPauseButton setTitle:@"Play" forState:UIControlStateNormal];
            break;
    }
}

- (void)twinEngine:(TWINEngine *)engine didChangeState:(TWINEngineState)state {
    [self updateControlsForState:state];
    [self updatePlaybackProgress];
}

- (void)twinEngine:(TWINEngine *)engine didFailWithError:(NSError *)error {
    NSString *message = error.localizedDescription ?: @"Не удалось воспроизвести HLS-поток.";
    self.statusLabel.text = message;
    BOOL bufferingTimeout = [error.domain isEqualToString:@"com.rengin.twin.engine"] && error.code == 7;
    TWINEngineRecordError(bufferingTimeout ? @"TWIN-E004" : @"TWIN-E002",
        bufferingTimeout
            ? @"Видеопоток не восстановился после продолжительной буферизации."
            : @"AVPlayer сообщил об ошибке подготовки или воспроизведения потока.");
    [self updateControlsForState:TWINEngineStateFailed];
}

- (void)dealloc {
    [self.progressTimer invalidate];
    self.engine.delegate = nil;
    [self.engine stop];
}

@end
