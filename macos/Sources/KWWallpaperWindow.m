#import "KWWallpaperWindow.h"
#import "KWLog.h"

@interface KWWallpaperWindow ()
@property (nonatomic, strong, nullable) CALayer *mediaLayer;
@end

@implementation KWWallpaperWindow

- (instancetype)initWithScreen:(NSScreen *)screen {
    self = [super initWithContentRect:screen.frame
                            styleMask:NSWindowStyleMaskBorderless
                              backing:NSBackingStoreBuffered
                                defer:NO
                               screen:screen];
    if (!self) return nil;

    // 系统壁纸在 desktop 层，Finder 图标在 desktopIcon 层；夹在两者之间，
    // 既能覆盖系统壁纸，又不会遮住桌面图标或抢走桌面交互。
    self.level = kCGDesktopIconWindowLevel - 1;
    self.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                              NSWindowCollectionBehaviorStationary |
                              NSWindowCollectionBehaviorIgnoresCycle;
    self.tabbingMode = NSWindowTabbingModeDisallowed;
    self.animationBehavior = NSWindowAnimationBehaviorNone;
    self.opaque = NO;
    self.backgroundColor = NSColor.clearColor;
    self.hasShadow = NO;
    self.ignoresMouseEvents = YES;
    self.hidesOnDeactivate = NO;
    self.displaysWhenScreenProfileChanges = YES;
    self.releasedWhenClosed = NO;

    NSView *content = [[NSView alloc] initWithFrame:self.frame];
    content.wantsLayer = YES;
    content.layer = [CALayer layer];
    content.layer.frame = content.bounds;
    content.layer.backgroundColor = NSColor.clearColor.CGColor;
    self.contentView = content;

    KWLog(@"[embed] level=%ld (desktop=%ld icons=%ld), frame=%@",
          (long)self.level, (long)kCGDesktopWindowLevel,
          (long)kCGDesktopIconWindowLevel, NSStringFromRect(screen.frame));
    return self;
}

- (void)updateScreen:(NSScreen *)screen {
    [self setFrame:screen.frame display:YES];
    self.contentView.layer.frame = self.contentView.bounds;
    self.mediaLayer.frame = self.contentView.bounds;
    [self orderFrontRegardless];
    KWLog(@"[embed] screen changed: %@", NSStringFromRect(screen.frame));
}

- (void)attachLayer:(CALayer *)layer {
    [self detachLayer];
    self.mediaLayer = layer;
    layer.frame = self.contentView.bounds;
    layer.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
    [self.contentView.layer addSublayer:layer];
    [self orderFrontRegardless];
}

- (void)detachLayer {
    [self.mediaLayer removeFromSuperlayer];
    self.mediaLayer = nil;
}

@end
