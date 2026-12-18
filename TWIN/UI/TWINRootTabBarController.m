#import "TWINRootTabBarController.h"
#import "TWINScreenViewController.h"
#import "TWINTheme.h"
#import "TWINPlayerViewController.h"
#import <WebKit/WebKit.h>

@interface TWINRootTabBarController ()
@property (nonatomic, strong) UIView *miniPlayerContainer;
@property (nonatomic, strong) WKWebView *miniPlayerWebView;
@property (nonatomic, strong) WKNavigation *miniPlayerNavigation;
@property (nonatomic, assign) NSUInteger miniPlayerGeneration;
@property (nonatomic, copy) NSString *miniPlayerVideoID;
@property (nonatomic, copy) NSString *miniPlayerChannelName;
@property (nonatomic, copy) NSString *miniPlayerChannelLogin;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *miniPlayerConstraints;
@end

@implementation TWINRootTabBarController

- (void)viewDidLoad {
    [super viewDidLoad];

    self.view.backgroundColor = TWINColorBackground();
    self.tabBar.barTintColor = TWINColorSurface();
    self.tabBar.itemPositioning = UITabBarItemPositioningFill;
    self.tabBar.backgroundColor = TWINColorSurface();
    self.tabBar.translucent = NO;
    self.tabBar.tintColor = TWINColorPurple();
    self.tabBar.unselectedItemTintColor = TWINColorTextSecondary();

    NSArray<NSString *> *titles = @[@"Главная", @"Подписки", @"Поиск", @"Профиль", @"Настройки", @"Спец. возможности"];
    NSMutableArray<UIViewController *> *controllers = [NSMutableArray array];

    for (NSInteger index = 0; index < titles.count; index++) {
        TWINScreenViewController *screen = [[TWINScreenViewController alloc] init];
        screen.screenType = index;
        screen.title = titles[index];

        UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:screen];
        navigation.navigationBarHidden = YES;
        navigation.view.backgroundColor = TWINColorBackground();

        UITabBarItem *item = [[UITabBarItem alloc] initWithTitle:titles[index] image:nil selectedImage:nil];
        item.titlePositionAdjustment = UIOffsetMake(0, -1);
        [item setTitleTextAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:9.0 weight:UIFontWeightMedium]} forState:UIControlStateNormal];
        [item setTitleTextAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:9.0 weight:UIFontWeightSemibold]} forState:UIControlStateSelected];
        navigation.tabBarItem = item;
        navigation.tabBarItem.accessibilityLabel = titles[index];
        if (index == 5) navigation.tabBarItem.accessibilityLabel = @"Специальные возможности";

        [controllers addObject:navigation];
    }

    self.viewControllers = controllers;
}

- (void)showMiniPlayerWithWebView:(WKWebView *)webView navigation:(WKNavigation *)navigation generation:(NSUInteger)generation videoID:(NSString *)videoID channelName:(NSString *)channelName channelLogin:(NSString *)channelLogin {
    if (!webView) return;
    [NSLayoutConstraint deactivateConstraints:self.miniPlayerConstraints];
    self.miniPlayerConstraints = nil;
    if (self.miniPlayerWebView && self.miniPlayerWebView != webView) {
        [self.miniPlayerWebView stopLoading];
        [self.miniPlayerWebView removeFromSuperview];
        self.miniPlayerNavigation = nil;
    }
    self.miniPlayerWebView = webView;
    self.miniPlayerNavigation = navigation;
    self.miniPlayerGeneration = generation;
    self.miniPlayerVideoID = [videoID copy];
    self.miniPlayerChannelName = [channelName copy] ?: @"Twitch";
    self.miniPlayerChannelLogin = [channelLogin copy] ?: @"";

    [self.miniPlayerContainer removeFromSuperview];
    self.miniPlayerContainer = [[UIView alloc] initWithFrame:CGRectZero];
    self.miniPlayerContainer.translatesAutoresizingMaskIntoConstraints = NO;
    self.miniPlayerContainer.backgroundColor = TWINColorSurface();
    self.miniPlayerContainer.layer.cornerRadius = 13.0;
    self.miniPlayerContainer.layer.masksToBounds = YES;

    UIView *preview = [[UIView alloc] initWithFrame:CGRectZero];
    preview.translatesAutoresizingMaskIntoConstraints = NO;
    preview.backgroundColor = [UIColor blackColor];
    [self.miniPlayerContainer addSubview:preview];
    webView.translatesAutoresizingMaskIntoConstraints = NO;
    webView.scrollView.scrollEnabled = NO;
    webView.userInteractionEnabled = NO;
    webView.accessibilityElementsHidden = YES;
    [preview addSubview:webView];

    UILabel *name = [[UILabel alloc] initWithFrame:CGRectZero];
    name.translatesAutoresizingMaskIntoConstraints = NO;
    name.text = self.miniPlayerChannelName;
    name.textColor = TWINColorTextPrimary();
    name.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    name.numberOfLines = 1;

    UILabel *subtitle = [[UILabel alloc] initWithFrame:CGRectZero];
    subtitle.translatesAutoresizingMaskIntoConstraints = NO;
    subtitle.text = @"Продолжить просмотр";
    subtitle.textColor = TWINColorTextSecondary();
    subtitle.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightRegular];

    UIButton *expand = [UIButton buttonWithType:UIButtonTypeSystem];
    expand.translatesAutoresizingMaskIntoConstraints = NO;
    [expand setTitle:@"Развернуть" forState:UIControlStateNormal];
    expand.accessibilityLabel = @"Развернуть мини-плеер";
    expand.accessibilityHint = @"Возвращает просмотр к полному плееру Twitch";
    [expand setTitleColor:TWINColorPurple() forState:UIControlStateNormal];
    expand.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    [expand addTarget:self action:@selector(openMiniPlayer) forControlEvents:UIControlEventTouchUpInside];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [close setTitle:@"×" forState:UIControlStateNormal];
    close.accessibilityLabel = @"Закрыть мини-плеер";
    close.accessibilityHint = @"Останавливает мини-плеер и закрывает трансляцию";
    [close setTitleColor:TWINColorTextSecondary() forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:23.0 weight:UIFontWeightRegular];
    [close addTarget:self action:@selector(closeMiniPlayer) forControlEvents:UIControlEventTouchUpInside];

    [self.miniPlayerContainer addSubview:name];
    [self.miniPlayerContainer addSubview:subtitle];
    [self.miniPlayerContainer addSubview:expand];
    [self.miniPlayerContainer addSubview:close];
    [self.view addSubview:self.miniPlayerContainer];

    self.miniPlayerConstraints = @[
        [self.miniPlayerContainer.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:10.0],
        [self.miniPlayerContainer.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-10.0],
        [self.miniPlayerContainer.bottomAnchor constraintEqualToAnchor:self.tabBar.topAnchor constant:-7.0],
        [self.miniPlayerContainer.heightAnchor constraintEqualToConstant:78.0],
        [preview.leadingAnchor constraintEqualToAnchor:self.miniPlayerContainer.leadingAnchor constant:8.0],
        [preview.centerYAnchor constraintEqualToAnchor:self.miniPlayerContainer.centerYAnchor],
        [preview.widthAnchor constraintEqualToConstant:110.0],
        [preview.heightAnchor constraintEqualToConstant:62.0],
        [webView.topAnchor constraintEqualToAnchor:preview.topAnchor],
        [webView.leadingAnchor constraintEqualToAnchor:preview.leadingAnchor],
        [webView.trailingAnchor constraintEqualToAnchor:preview.trailingAnchor],
        [webView.bottomAnchor constraintEqualToAnchor:preview.bottomAnchor],
        [name.leadingAnchor constraintEqualToAnchor:preview.trailingAnchor constant:10.0],
        [name.trailingAnchor constraintLessThanOrEqualToAnchor:close.leadingAnchor constant:-6.0],
        [name.topAnchor constraintEqualToAnchor:preview.topAnchor constant:2.0],
        [subtitle.leadingAnchor constraintEqualToAnchor:name.leadingAnchor],
        [subtitle.topAnchor constraintEqualToAnchor:name.bottomAnchor constant:4.0],
        [expand.leadingAnchor constraintEqualToAnchor:name.leadingAnchor],
        [expand.bottomAnchor constraintEqualToAnchor:preview.bottomAnchor],
        [close.trailingAnchor constraintEqualToAnchor:self.miniPlayerContainer.trailingAnchor constant:-8.0],
        [close.topAnchor constraintEqualToAnchor:self.miniPlayerContainer.topAnchor constant:4.0],
        [close.widthAnchor constraintEqualToConstant:30.0],
        [close.heightAnchor constraintEqualToConstant:30.0]
    ];
    [NSLayoutConstraint activateConstraints:self.miniPlayerConstraints];
}

- (void)openMiniPlayer {
    if (!self.miniPlayerWebView) return;
    UINavigationController *navigation = [self.selectedViewController isKindOfClass:[UINavigationController class]] ? (UINavigationController *)self.selectedViewController : nil;
    if (!navigation) return;

    TWINPlayerViewController *player = [[TWINPlayerViewController alloc] init];
    player.channelName = self.miniPlayerChannelName;
    player.channelLogin = self.miniPlayerChannelLogin;
    [NSLayoutConstraint deactivateConstraints:self.miniPlayerConstraints];
    self.miniPlayerConstraints = nil;
    [player adoptWebView:self.miniPlayerWebView navigation:self.miniPlayerNavigation generation:self.miniPlayerGeneration videoID:self.miniPlayerVideoID];

    [self.miniPlayerContainer removeFromSuperview];
    self.miniPlayerContainer = nil;
    self.miniPlayerWebView = nil;
    self.miniPlayerNavigation = nil;
    self.miniPlayerGeneration = 0;
    self.miniPlayerVideoID = nil;
    self.miniPlayerChannelName = nil;
    self.miniPlayerChannelLogin = nil;
    [navigation pushViewController:player animated:YES];
}

- (void)closeMiniPlayer {
    [NSLayoutConstraint deactivateConstraints:self.miniPlayerConstraints];
    self.miniPlayerConstraints = nil;
    [self.miniPlayerWebView stopLoading];
    self.miniPlayerWebView.navigationDelegate = nil;
    self.miniPlayerWebView.UIDelegate = nil;
    [self.miniPlayerWebView removeFromSuperview];
    self.miniPlayerWebView = nil;
    self.miniPlayerNavigation = nil;
    self.miniPlayerGeneration = 0;
    self.miniPlayerVideoID = nil;
    self.miniPlayerChannelName = nil;
    self.miniPlayerChannelLogin = nil;
    [self.miniPlayerContainer removeFromSuperview];
    self.miniPlayerContainer = nil;
}

@end
