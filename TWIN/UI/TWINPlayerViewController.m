#import "TWINPlayerViewController.h"
#import "TWINTheme.h"

@implementation TWINPlayerViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = TWINColorBackground();
    [self buildPlayerPreview];
}

- (void)buildPlayerPreview {
    UILabel *heading = [[UILabel alloc] initWithFrame:CGRectZero];
    heading.translatesAutoresizingMaskIntoConstraints = NO;
    heading.text = self.channelName.length > 0 ? self.channelName : @"Плеер";
    heading.font = [UIFont systemFontOfSize:22.0 weight:UIFontWeightBold];
    heading.textColor = TWINColorTextPrimary();

    UIButton *backButton = [UIButton buttonWithType:UIButtonTypeSystem];
    backButton.translatesAutoresizingMaskIntoConstraints = NO;
    [backButton setTitle:@"‹  Назад" forState:UIControlStateNormal];
    [backButton setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
    backButton.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    [backButton addTarget:self action:@selector(goBack) forControlEvents:UIControlEventTouchUpInside];

    UIView *videoSurface = [[UIView alloc] initWithFrame:CGRectZero];
    videoSurface.translatesAutoresizingMaskIntoConstraints = NO;
    videoSurface.backgroundColor = [UIColor blackColor];
    videoSurface.layer.cornerRadius = 14.0;
    videoSurface.layer.masksToBounds = YES;

    UILabel *videoTitle = [[UILabel alloc] initWithFrame:CGRectZero];
    videoTitle.translatesAutoresizingMaskIntoConstraints = NO;
    videoTitle.text = @"TWIN PLAYER";
    videoTitle.textColor = [UIColor colorWithWhite:0.85 alpha:1.0];
    videoTitle.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightBold];
    videoTitle.textAlignment = NSTextAlignmentCenter;

    UILabel *videoSubtitle = [[UILabel alloc] initWithFrame:CGRectZero];
    videoSubtitle.translatesAutoresizingMaskIntoConstraints = NO;
    videoSubtitle.text = @"Предпросмотр интерфейса";
    videoSubtitle.textColor = [UIColor colorWithWhite:0.52 alpha:1.0];
    videoSubtitle.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular];
    videoSubtitle.textAlignment = NSTextAlignmentCenter;

    UIStackView *videoLabels = [[UIStackView alloc] initWithArrangedSubviews:@[videoTitle, videoSubtitle]];
    videoLabels.translatesAutoresizingMaskIntoConstraints = NO;
    videoLabels.axis = UILayoutConstraintAxisVertical;
    videoLabels.spacing = 8.0;
    videoLabels.alignment = UIStackViewAlignmentCenter;

    [videoSurface addSubview:videoLabels];
    [self.view addSubview:heading];
    [self.view addSubview:backButton];
    [self.view addSubview:videoSurface];

    UILabel *status = [[UILabel alloc] initWithFrame:CGRectZero];
    status.translatesAutoresizingMaskIntoConstraints = NO;
    status.numberOfLines = 0;
    status.text = @"Реальное воспроизведение будет подключено отдельно после проверки поддерживаемого Twitch способа получения видео. Этот экран пока показывает только компоновку плеера.";
    status.textColor = TWINColorTextSecondary();
    status.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightRegular];
    [self.view addSubview:status];

    [NSLayoutConstraint activateConstraints:@[
        [backButton.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:12.0],
        [backButton.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:18.0],
        [heading.centerYAnchor constraintEqualToAnchor:backButton.centerYAnchor],
        [heading.leadingAnchor constraintEqualToAnchor:backButton.trailingAnchor constant:12.0],
        [videoSurface.topAnchor constraintEqualToAnchor:backButton.bottomAnchor constant:22.0],
        [videoSurface.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16.0],
        [videoSurface.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0],
        [videoSurface.heightAnchor constraintEqualToAnchor:videoSurface.widthAnchor multiplier:0.5625],
        [videoLabels.centerXAnchor constraintEqualToAnchor:videoSurface.centerXAnchor],
        [videoLabels.centerYAnchor constraintEqualToAnchor:videoSurface.centerYAnchor],
        [status.topAnchor constraintEqualToAnchor:videoSurface.bottomAnchor constant:18.0],
        [status.leadingAnchor constraintEqualToAnchor:videoSurface.leadingAnchor],
        [status.trailingAnchor constraintEqualToAnchor:videoSurface.trailingAnchor]
    ]];
}

- (void)goBack {
    [self.navigationController popViewControllerAnimated:YES];
}

@end
