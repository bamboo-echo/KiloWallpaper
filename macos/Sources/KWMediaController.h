#import <Foundation/Foundation.h>
#import "KWWallpaperWindow.h"

NS_ASSUME_NONNULL_BEGIN

@interface KWMediaController : NSObject

@property (nonatomic, strong, readonly, nullable) NSURL *currentURL;
@property (nonatomic, strong, readonly, nullable) NSURL *failedURL;
@property (nonatomic, readonly) BOOL hasMedia;

- (instancetype)initWithWindow:(KWWallpaperWindow *)window;
- (void)loadURL:(NSURL *)url;
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END
