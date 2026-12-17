#import "TWINRootTabBarController.h"
#import "TWINScreenViewController.h"
#import "TWINTheme.h"

@implementation TWINRootTabBarController

- (void)viewDidLoad {
    [super viewDidLoad];

    self.view.backgroundColor = TWINColorBackground();
    self.tabBar.barTintColor = TWINColorSurface();
    self.tabBar.backgroundColor = TWINColorSurface();
    self.tabBar.translucent = NO;
    self.tabBar.tintColor = TWINColorPurple();
    self.tabBar.unselectedItemTintColor = TWINColorTextSecondary();

    NSArray<NSString *> *titles = @[@"Главная", @"Подписки", @"Поиск", @"Профиль", @"Настройки"];
    NSArray<NSString *> *glyphs = @[@"⌂", @"▣", @"⌕", @"◉", @"⚙"];
    NSMutableArray<UIViewController *> *controllers = [NSMutableArray array];

    for (NSInteger index = 0; index < titles.count; index++) {
        TWINScreenViewController *screen = [[TWINScreenViewController alloc] init];
        screen.screenType = index;
        screen.title = titles[index];

        UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:screen];
        navigation.navigationBarHidden = YES;
        navigation.view.backgroundColor = TWINColorBackground();

        UIImage *tabImage = [self imageForGlyph:glyphs[index]];
        UITabBarItem *item = [[UITabBarItem alloc] initWithTitle:titles[index] image:tabImage selectedImage:tabImage];
        item.titlePositionAdjustment = UIOffsetMake(0, -2);
        [item setTitleTextAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:10.0 weight:UIFontWeightMedium]} forState:UIControlStateNormal];
        [item setTitleTextAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:10.0 weight:UIFontWeightSemibold]} forState:UIControlStateSelected];
        navigation.tabBarItem = item;
        navigation.tabBarItem.accessibilityLabel = [NSString stringWithFormat:@"%@ %@", glyphs[index], titles[index]];

        [controllers addObject:navigation];
    }

    self.viewControllers = controllers;
}

- (UIImage *)imageForGlyph:(NSString *)glyph {
    CGSize size = CGSizeMake(26.0, 26.0);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0.0);
    NSDictionary *attributes = @{
        NSFontAttributeName: [UIFont systemFontOfSize:21.0 weight:UIFontWeightMedium],
        NSForegroundColorAttributeName: [UIColor whiteColor]
    };
    [glyph drawAtPoint:CGPointMake(2.0, 0.0) withAttributes:attributes];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

@end
