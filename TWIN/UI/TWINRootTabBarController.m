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

        UITabBarItem *item = [[UITabBarItem alloc] initWithTitle:titles[index] image:nil selectedImage:nil];
        item.titlePositionAdjustment = UIOffsetMake(0, -2);
        [item setTitleTextAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:10.0 weight:UIFontWeightMedium]} forState:UIControlStateNormal];
        [item setTitleTextAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:10.0 weight:UIFontWeightSemibold]} forState:UIControlStateSelected];
        navigation.tabBarItem = item;
        navigation.tabBarItem.accessibilityLabel = [NSString stringWithFormat:@"%@ %@", glyphs[index], titles[index]];

        [controllers addObject:navigation];
    }

    self.viewControllers = controllers;
}

@end
