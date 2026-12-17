#import "AppDelegate.h"
#import "UI/TWINRootTabBarController.h"
#import "UI/TWINTheme.h"
#import "Services/TWINOAuthManager.h"

@interface AppDelegate ()
@property (nonatomic, strong) NSTimer *oauthValidationTimer;
- (void)applicationDidBecomeActive:(UIApplication *)application {
    [[TWINOAuthManager sharedManager] validateStoredSessionIfNeeded];
    [self.oauthValidationTimer invalidate];
    self.oauthValidationTimer = [NSTimer scheduledTimerWithTimeInterval:3600.0
                                                                 target:[TWINOAuthManager sharedManager]
                                                               selector:@selector(validateStoredSessionIfNeeded)
                                                               userInfo:nil
                                                                repeats:YES];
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

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.backgroundColor = TWINColorBackground();
    self.window.rootViewController = [[TWINRootTabBarController alloc] init];
    [self.window makeKeyAndVisible];
    return YES;
}

@end
