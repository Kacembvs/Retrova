// Rétrova — remplace l'en-tête Swift de l'app ARMSX2.
// La couche iOS d'ARMSX2 (Bridge/, Runtime/) appelle quelques classes de son interface SwiftUI.
// Rétrova a sa propre interface : ces classes existent ici en version minimale (voir RetrovaSwiftStubs.mm).
#pragma once
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SwiftUIHost : NSObject
+ (BOOL)handleControllerPressesEvent:(UIPressesEvent *)event;
+ (void)suppressAutomaticGameStartup;
+ (UIViewController *)createMenuController;
+ (nullable UIViewController *)createControllerEventHostWithContentController:(UIViewController *)contentController;
+ (UIViewController *)createExternalDisplayController;
+ (void)setExternalDisplayConnected:(BOOL)connected;
+ (void)triggerDeviceHapticWithLarge:(NSUInteger)large small:(NSUInteger)small;
@end

@interface DeepLinkBridge : NSObject
+ (void)handle:(NSURL *)url;
@end

@interface SessionLaunch : NSObject
+ (void)begin;
@end

NS_ASSUME_NONNULL_END
