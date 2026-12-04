// Rétrova — version minimale des classes SwiftUI d'ARMSX2 (voir ARMSX2iOS-Swift.h).
// Le menu, les liens et le suivi de session sont gérés par Rétrova lui-même.
#import "ARMSX2iOS-Swift.h"

@implementation SwiftUIHost
+ (BOOL)handleControllerPressesEvent:(UIPressesEvent *)event { return NO; }
+ (void)suppressAutomaticGameStartup {}
+ (UIViewController *)createMenuController { return [UIViewController new]; }
+ (nullable UIViewController *)createControllerEventHostWithContentController:(UIViewController *)contentController { return nil; }
+ (UIViewController *)createExternalDisplayController { return [UIViewController new]; }
+ (void)setExternalDisplayConnected:(BOOL)connected {}
+ (void)triggerDeviceHapticWithLarge:(NSUInteger)large small:(NSUInteger)small
{
    if (large == 0 && small == 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIImpactFeedbackGenerator *generator = [[UIImpactFeedbackGenerator alloc]
            initWithStyle:large > 0 ? UIImpactFeedbackStyleHeavy : UIImpactFeedbackStyleLight];
        [generator impactOccurred];
    });
}
@end

@implementation DeepLinkBridge
+ (void)handle:(NSURL *)url {}
@end

@implementation SessionLaunch
+ (void)begin {}
@end
