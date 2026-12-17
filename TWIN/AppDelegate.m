#import "AppDelegate.h"
#import "UI/TWINRootTabBarController.h"
#import "UI/TWINTheme.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.backgroundColor = TWINColorBackground();
    self.window.rootViewController = [[TWINRootTabBarController alloc] init];
    [self.window makeKeyAndVisible];
    return YES;
}

@end
