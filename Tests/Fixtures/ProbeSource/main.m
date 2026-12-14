#import <UIKit/UIKit.h>

@interface OrchardCatalog : NSObject
@property(nonatomic, copy) NSString *pebbleLabel;
- (NSInteger)countOrchardPebbles:(NSInteger)amount;
@end

@implementation OrchardCatalog
- (NSInteger)countOrchardPebbles:(NSInteger)amount {
    return amount + self.pebbleLabel.length;
}
@end

@interface OrchardDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation OrchardDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    OrchardCatalog *catalog = [[OrchardCatalog alloc] init];
    catalog.pebbleLabel = @"STONE_LABEL_TEST";
    UIViewController *controller = [[UIViewController alloc] init];
    controller.title = [NSString stringWithFormat:@"%ld", (long)[catalog countOrchardPebbles:7]];
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = controller;
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([OrchardDelegate class]));
    }
}
