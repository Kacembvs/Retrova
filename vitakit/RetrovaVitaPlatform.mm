// SPDX-License-Identifier: GPL-2.0-or-later
#include "RetrovaVitaPlatform.h"

#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/CAMetalLayer.h>
#import <UIKit/UIKit.h>
#import <Metal/Metal.h>

#include <util/app_activity.h>
#include <util/gpu_memory.h>
#include <util/thermal.h>

#include <algorithm>
#include <atomic>

namespace {
std::atomic<int> gWidth{0}, gHeight{0}, gRotation{1};
std::atomic<retrova::TouchHandler> gTouch{nullptr};
}

@interface RetrovaVitaView : UIView
@end

@implementation RetrovaVitaView
+ (Class)layerClass { return CAMetalLayer.class; }

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.multipleTouchEnabled = YES;
        self.backgroundColor = UIColor.blackColor;
        self.contentScaleFactor = UIScreen.mainScreen.nativeScale;
        CAMetalLayer *layer = (CAMetalLayer *)self.layer;
        layer.device = MTLCreateSystemDefaultDevice();
        layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
        layer.framebufferOnly = NO;
        layer.opaque = YES;
        layer.contentsScale = self.contentScaleFactor;
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    const CGFloat scale = self.contentScaleFactor;
    const int width = (int)lround(self.bounds.size.width * scale), height = (int)lround(self.bounds.size.height * scale);
    if (width > 0 && height > 0) {
        gWidth = width;
        gHeight = height;
    }
    switch (self.window.windowScene.interfaceOrientation) {
        case UIInterfaceOrientationPortrait: gRotation = 0; break;
        case UIInterfaceOrientationLandscapeRight: gRotation = 1; break;
        case UIInterfaceOrientationPortraitUpsideDown: gRotation = 2; break;
        case UIInterfaceOrientationLandscapeLeft: gRotation = 3; break;
        default: break;
    }
}

- (void)send:(NSSet<UITouch *> *)touches phase:(int)phase {
    retrova::TouchHandler handler = gTouch;
    const CGSize size = self.bounds.size;
    if (!handler || size.width <= 0 || size.height <= 0) return;
    for (UITouch *touch in touches) {
        const CGPoint point = [touch locationInView:self];
        handler(phase, (uint64_t)(uintptr_t)(__bridge void *)touch, (float)std::clamp<CGFloat>(point.x / size.width, 0, 1),
            (float)std::clamp<CGFloat>(point.y / size.height, 0, 1));
    }
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self send:touches phase:0]; }
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self send:touches phase:1]; }
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self send:touches phase:2]; }
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self send:touches phase:2]; }
@end

@interface RetrovaVitaAnchor : NSObject
@end
@implementation RetrovaVitaAnchor
@end

namespace retrova {

static RetrovaVitaView *gView;
static CAMetalLayer *gLayer;
static __weak UIAlertController *gPrompt;

std::string documents_path() {
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject.fileSystemRepresentation;
}

std::string resources_path() {
    return [NSBundle bundleForClass:RetrovaVitaAnchor.class].bundlePath.fileSystemRepresentation;
}

std::string system_description() {
    return [NSString stringWithFormat:@"iOS %@, %llu Mo", UIDevice.currentDevice.systemVersion,
        NSProcessInfo.processInfo.physicalMemory / (1024 * 1024)].UTF8String;
}

void *game_view() {
    if (!NSThread.isMainThread) return nullptr;
    if (!gView) {
        const CGSize screen = UIScreen.mainScreen.bounds.size;
        gView = [[RetrovaVitaView alloc] initWithFrame:CGRectMake(0, 0, std::max(screen.width, screen.height), std::min(screen.width, screen.height))];
        gLayer = (CAMetalLayer *)gView.layer;
        [gView layoutIfNeeded];
    }
    return (__bridge void *)gView;
}

void *metal_layer() { return (__bridge void *)gLayer; }
int drawable_width() { return gWidth; }
int drawable_height() { return gHeight; }
int screen_rotation() { return gRotation; }
void set_touch_handler(TouchHandler handler) { gTouch = handler; }

static void update_heat() {
    const NSProcessInfoThermalState state = NSProcessInfo.processInfo.thermalState;
    thermal::phone_is_hot() = state >= NSProcessInfoThermalStateSerious;
    thermal::low_power_mode() = NSProcessInfo.processInfo.lowPowerModeEnabled;
}

void observe_app(void (*handler)(bool active)) {
    static void (*gHandler)(bool);
    gHandler = handler;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        update_heat();
        [center addObserverForName:NSProcessInfoThermalStateDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *) { update_heat(); }];
        [center addObserverForName:NSProcessInfoPowerStateDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *) { update_heat(); }];
        [center addObserverForName:UIApplicationDidReceiveMemoryWarningNotification object:nil queue:nil usingBlock:^(NSNotification *) { gpu_memory::pressure()++; }];
        [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *) {
            if (app_activity::gpu_allowed().exchange(false)) gHandler(false);
        }];
        [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *) {
            if (!app_activity::gpu_allowed().exchange(true)) gHandler(true);
        }];
    });
}

void restore_audio_session() {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        AVAudioSession *session = AVAudioSession.sharedInstance;
        [session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault options:AVAudioSessionCategoryOptionMixWithOthers error:nil];
        [session setActive:YES error:nil];
    });
}

void ask_text(const std::string &title, const std::string &initial, uint32_t max_length, std::function<void(bool, const std::string &)> done) {
    NSString *heading = title.empty() ? @"Le jeu demande un texte" : @(title.c_str());
    NSString *text = @(initial.c_str()) ?: @"";
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top = gView.window.rootViewController;
        while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) top = top.presentedViewController;
        if (!top) { done(false, ""); return; }
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:heading
            message:max_length ? [NSString stringWithFormat:@"%u caractères au plus", max_length] : nil preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.text = text;
            field.clearButtonMode = UITextFieldViewModeAlways;
        }];
        __weak UIAlertController *weak = alert;
        [alert addAction:[UIAlertAction actionWithTitle:@"Annuler" style:UIAlertActionStyleCancel handler:^(UIAlertAction *) { done(false, ""); }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"Valider" style:UIAlertActionStyleDefault handler:^(UIAlertAction *) {
            NSString *typed = weak.textFields.firstObject.text ?: @"";
            done(true, typed.UTF8String ?: "");
        }]];
        gPrompt = alert;
        [top presentViewController:alert animated:YES completion:nil];
    });
}

void close_text_prompt() {
    dispatch_async(dispatch_get_main_queue(), ^{ [gPrompt dismissViewControllerAnimated:NO completion:nil]; });
}

std::vector<uint8_t> png_from_rgba(const std::vector<uint32_t> &pixels, uint32_t width, uint32_t height) {
    std::vector<uint8_t> out;
    if (!width || !height || pixels.size() < size_t(width) * height) return out;
    @autoreleasepool {
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGContextRef bitmap = CGBitmapContextCreate(const_cast<uint32_t *>(pixels.data()), width, height, 8, size_t(width) * 4, space,
            uint32_t(kCGImageAlphaNoneSkipLast) | uint32_t(kCGBitmapByteOrder32Big));
        if (CGImageRef image = bitmap ? CGBitmapContextCreateImage(bitmap) : nullptr) {
            NSData *png = UIImagePNGRepresentation([UIImage imageWithCGImage:image]);
            const auto *bytes = static_cast<const uint8_t *>(png.bytes);
            out.assign(bytes, bytes + png.length);
            CGImageRelease(image);
        }
        if (bitmap) CGContextRelease(bitmap);
        CGColorSpaceRelease(space);
    }
    return out;
}

void log(const std::string &line) { NSLog(@"[Retrova Vita] %s", line.c_str()); }

} // namespace retrova
