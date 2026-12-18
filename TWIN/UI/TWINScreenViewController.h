#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, TWINScreenType) {
    TWINScreenTypeHome = 0,
    TWINScreenTypeFollowing = 1,
    TWINScreenTypeSearch = 2,
    TWINScreenTypeProfile = 3,
    TWINScreenTypeSettings = 4,
    TWINScreenTypeAccessibility = 5
};

@interface TWINScreenViewController : UIViewController <UISearchBarDelegate>
@property (nonatomic, assign) TWINScreenType screenType;
@end
