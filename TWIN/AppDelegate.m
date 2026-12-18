#import "AppDelegate.h"
#import "UI/TWINRootTabBarController.h"
#import "UI/TWINTheme.h"
#import "Services/TWINOAuthManager.h"

@interface AppDelegate ()
@property (nonatomic, strong) NSTimer *oauthValidationTimer;
@end

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.backgroundColor = TWINColorBackground();
    self.window.rootViewController = [[TWINRootTabBarController alloc] init];
    [self.window makeKeyAndVisible];
    return YES;
}

- (void)applicationDidBecomeActive:(UIApplication *)application {
    [[TWINOAuthManager sharedManager] validateStoredSessionIfNeeded];
    [self.oauthValidationTimer invalidate];
    __weak TWINOAuthManager *weakOAuthManager = [TWINOAuthManager sharedManager];
    self.oauthValidationTimer = [NSTimer scheduledTimerWithTimeInterval:3600.0
                                                                repeats:YES
                                                                  block:^(NSTimer *timer) {
        [weakOAuthManager validateStoredSessionIfNeeded];
    }];
}

- (void)applicationWillResignActive:(UIApplication *)application {
    [self.oauthValidationTimer invalidate];
    self.oauthValidationTimer = nil;
}

- (void)applicationWillTerminate:(UIApplication *)application {
    [self.oauthValidationTimer invalidate];
    self.oauthValidationTimer = nil;
}

@end
