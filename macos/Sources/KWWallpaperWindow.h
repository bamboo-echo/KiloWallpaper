#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

@interface KWWallpaperWindow : NSWindow

- (instancetype)initWithScreen:(NSScreen *)screen;
- (void)updateScreen:(NSScreen *)screen;
- (void)attachLayer:(CALayer *)layer;
- (void)detachLayer;

@end

NS_ASSUME_NONNULL_END
