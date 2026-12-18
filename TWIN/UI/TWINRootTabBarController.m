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

static UIImage *TWINCreateTabIcon(NSInteger index) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(26.0, 26.0), NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (!context) { UIGraphicsEndImageContext(); return nil; }
    CGContextSetLineWidth(context, 1.8);
    CGContextSetLineCap(context, kCGLineCapRound);
    CGContextSetLineJoin(context, kCGLineJoinRound);
    UIColor *color = [UIColor whiteColor];
    [color setStroke];
    [color setFill];

    UIBezierPath *path = [UIBezierPath bezierPath];
    path.lineWidth = 1.8;
    path.lineCapStyle = kCGLineCapRound;
    path.lineJoinStyle = kCGLineJoinRound;

    switch (index) {
        case 0: { // Home
            [path moveToPoint:CGPointMake(3.5, 12.0)];
            [path addLineToPoint:CGPointMake(13.0, 4.0)];
            [path addLineToPoint:CGPointMake(22.5, 12.0)];
            [path moveToPoint:CGPointMake(6.5, 10.0)];
            [path addLineToPoint:CGPointMake(6.5, 21.5)];
            [path addLineToPoint:CGPointMake(19.5, 21.5)];
            [path addLineToPoint:CGPointMake(19.5, 10.0)];
            [path moveToPoint:CGPointMake(10.5, 21.5)];
            [path addLineToPoint:CGPointMake(10.5, 15.0)];
            [path addLineToPoint:CGPointMake(15.5, 15.0)];
            [path addLineToPoint:CGPointMake(15.5, 21.5)];
            break;
        }
        case 1: { // Following / heart
            [path moveToPoint:CGPointMake(13.0, 22.0)];
            [path addCurveToPoint:CGPointMake(3.5, 11.0) controlPoint1:CGPointMake(8.0, 19.0) controlPoint2:CGPointMake(3.5, 15.0)];
            [path addCurveToPoint:CGPointMake(13.0, 6.5) controlPoint1:CGPointMake(3.5, 3.5) controlPoint2:CGPointMake(9.0, 3.5)];
            [path addCurveToPoint:CGPointMake(22.5, 11.0) controlPoint1:CGPointMake(17.0, 3.5) controlPoint2:CGPointMake(22.5, 3.5)];
            [path addCurveToPoint:CGPointMake(13.0, 22.0) controlPoint1:CGPointMake(22.5, 15.0) controlPoint2:CGPointMake(18.0, 19.0)];
            break;
        }
        case 2: { // Search
            [path appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(3.5, 3.5, 13.5, 13.5)]];
            [path moveToPoint:CGPointMake(16.5, 16.5)];
            [path addLineToPoint:CGPointMake(22.5, 22.5)];
            break;
        }
        case 3: { // Profile
            [path appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(9.0, 3.0, 8.0, 8.0)]];
            [path moveToPoint:CGPointMake(4.0, 22.0)];
            [path addCurveToPoint:CGPointMake(22.0, 22.0) controlPoint1:CGPointMake(4.0, 14.0) controlPoint2:CGPointMake(22.0, 14.0)];
            break;
        }
        case 4: { // Settings
            [path appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(8.0, 8.0, 10.0, 10.0)]];
            for (NSInteger tooth = 0; tooth < 8; tooth++) {
                CGFloat angle = (CGFloat)tooth * (CGFloat)M_PI / 4.0;
                CGPoint a = CGPointMake(13.0 + cos(angle) * 7.0, 13.0 + sin(angle) * 7.0);
                CGPoint b = CGPointMake(13.0 + cos(angle) * 10.0, 13.0 + sin(angle) * 10.0);
                [path moveToPoint:a]; [path addLineToPoint:b];
            }
            break;
        }
        default: { // Accessibility / more
            for (NSInteger dot = 0; dot < 3; dot++) {
                CGFloat y = 6.0 + dot * 7.0;
                [path moveToPoint:CGPointMake(4.0, y)];
                [path addLineToPoint:CGPointMake(22.0, y)];
                [path appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(8.0 + dot * 2.0, y - 2.0, 4.0, 4.0)]];
            }
            break;
        }
    }
    [path stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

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

    NSArray<NSString *> *titles = @[@"Главная", @"Подписки", @"Поиск", @"Профиль", @"Настройки", @"Спец. возм."];
    NSMutableArray<UIViewController *> *controllers = [NSMutableArray array];

    for (NSInteger index = 0; index < titles.count; index++) {
        TWINScreenViewController *screen = [[TWINScreenViewController alloc] init];
        screen.screenType = index;
        screen.title = titles[index];

        UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:screen];
        navigation.navigationBarHidden = YES;
        navigation.view.backgroundColor = TWINColorBackground();

        UIImage *tabIcon = TWINCreateTabIcon(index);\n        UITabBarItem *item = [[UITabBarItem alloc] initWithTitle:titles[index] image:tabIcon selectedImage:tabIcon];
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
