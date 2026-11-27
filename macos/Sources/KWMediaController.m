#import "KWMediaController.h"
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#import "KWLog.h"

static NSSet<NSString *> *KWVideoExtensions(void) {
    static NSSet<NSString *> *extensions;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        extensions = [NSSet setWithArray:@[@"mp4", @"mov", @"m4v", @"avi", @"mkv", @"webm"]];
    });
    return extensions;
}

static void *KWPlayerItemStatusContext = &KWPlayerItemStatusContext;

@interface KWMediaController ()
@property (nonatomic, strong) KWWallpaperWindow *wallpaperWindow;
@property (nonatomic, strong, nullable) NSURL *currentURL;
@property (nonatomic, strong, nullable) NSURL *failedURL;
@property (nonatomic, strong, nullable) NSURL *requestedURL;

@property (nonatomic, strong, nullable) AVPlayer *player;
@property (nonatomic, strong, nullable) AVPlayerLayer *playerLayer;
@property (nonatomic, strong, nullable) AVPlayerItem *pendingItem;
@property (nonatomic, strong, nullable) AVPlayer *pendingPlayer;
@property (nonatomic) BOOL observingStatus;
@property (nonatomic, strong, nullable) id endObserver;
@property (nonatomic) NSUInteger loopCount;

@property (nonatomic, strong, nullable) CALayer *imageLayer;
@property (nonatomic, copy, nullable) NSArray *imageFrames;
@property (nonatomic, copy, nullable) NSArray<NSNumber *> *frameDurations;
@property (nonatomic, strong, nullable) NSTimer *imageTimer;
@property (nonatomic) NSUInteger generation;
@end

@implementation KWMediaController

- (instancetype)initWithWindow:(KWWallpaperWindow *)window {
    self = [super init];
    if (self) _wallpaperWindow = window;
    return self;
}

- (BOOL)hasMedia {
    return self.playerLayer != nil || self.imageLayer != nil;
}

- (void)loadURL:(NSURL *)url {
    url = url.URLByStandardizingPath;
    if ([self.currentURL isEqual:url]) {
        // 异步加载期间用户改回当前素材：取消待切换项，不能让旧请求稍后覆盖新配置。
        if (self.requestedURL) {
            [self cancelPending];
            self.generation += 1;
            self.requestedURL = nil;
            self.failedURL = nil;
            KWLog(@"[media] pending reload cancelled; keeping %@", url.lastPathComponent);
        }
        return;
    }
    if ([self.requestedURL isEqual:url]) return;

    [self cancelPending];
    self.generation += 1;
    NSUInteger ticket = self.generation;
    self.failedURL = nil;
    self.requestedURL = url;
    KWLog(@"[media] loading %@", url.path);

    if ([KWVideoExtensions() containsObject:url.pathExtension.lowercaseString]) {
        [self loadVideoURL:url ticket:ticket];
    } else {
        [self loadImageURL:url ticket:ticket];
    }
}

- (void)loadVideoURL:(NSURL *)url ticket:(NSUInteger)ticket {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
    __weak typeof(self) weakSelf = self;
    [asset loadValuesAsynchronouslyForKeys:@[@"playable"] completionHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || ticket != self.generation || ![self.requestedURL isEqual:url]) return;

            NSError *error = nil;
            AVKeyValueStatus status = [asset statusOfValueForKey:@"playable" error:&error];
            KWLog(@"[video] asset playable status=%ld playable=%d", (long)status, asset.playable);
            if (status != AVKeyValueStatusLoaded || !asset.playable) {
                [self failRequest:url ticket:ticket
                            error:error ?: [NSError errorWithDomain:@"KiloWallpaper" code:1
                            userInfo:@{NSLocalizedDescriptionKey: @"AVFoundation 无法播放此视频"}]];
                return;
            }

            AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:asset];
            self.pendingItem = item;
            self.pendingPlayer = [AVPlayer playerWithPlayerItem:item];
            self.pendingPlayer.muted = YES;
            [item addObserver:self forKeyPath:@"status"
                      options:NSKeyValueObservingOptionNew
                      context:KWPlayerItemStatusContext];
            self.observingStatus = YES;
            [self pendingItemStatusDidChange:item ticket:ticket];
        });
    }];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                        change:(NSDictionary *)change context:(void *)context {
    (void)keyPath;
    (void)change;
    if (context != KWPlayerItemStatusContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    AVPlayerItem *item = (AVPlayerItem *)object;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        [self pendingItemStatusDidChange:item ticket:self.generation];
    });
}

- (void)pendingItemStatusDidChange:(AVPlayerItem *)item ticket:(NSUInteger)ticket {
    if (ticket != self.generation || item != self.pendingItem) return;
    KWLog(@"[video] item status=%ld", (long)item.status);
    if (item.status == AVPlayerItemStatusFailed) {
        [self failRequest:self.requestedURL ticket:ticket error:item.error];
    } else if (item.status == AVPlayerItemStatusReadyToPlay) {
        [self installVideoItem:item ticket:ticket];
    }
}

- (void)installVideoItem:(AVPlayerItem *)item ticket:(NSUInteger)ticket {
    NSURL *url = self.requestedURL;
    AVPlayer *player = self.pendingPlayer;
    [self cancelPending];
    [self stopCurrent];

    player.muted = YES;
    player.actionAtItemEnd = AVPlayerActionAtItemEndNone;
    player.preventsDisplaySleepDuringVideoPlayback = NO;

    AVPlayerLayer *layer = [AVPlayerLayer playerLayerWithPlayer:player];
    layer.videoGravity = AVLayerVideoGravityResizeAspectFill;
    layer.needsDisplayOnBoundsChange = YES;
    self.player = player;
    self.playerLayer = layer;
    self.loopCount = 0;
    [self.wallpaperWindow attachLayer:layer];

    __weak typeof(self) weakSelf = self;
    self.endObserver = [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification
        object:item queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || ticket != self.generation || notification.object != self.player.currentItem) return;
            [self.player seekToTime:kCMTimeZero toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
            [self.player play];
            self.loopCount += 1;
            if (self.loopCount == 1 || self.loopCount % 500 == 0) {
                KWLog(@"[video] loop=%lu", (unsigned long)self.loopCount);
            }
        }];

    self.currentURL = url;
    self.requestedURL = nil;
    [player play];
    KWLog(@"[video] ready %@", url.lastPathComponent);
}

- (void)loadImageURL:(NSURL *)url ticket:(NSUInteger)ticket {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!source) {
        [self failRequest:url ticket:ticket error:nil];
        return;
    }

    size_t count = CGImageSourceGetCount(source);
    NSMutableArray *frames = [NSMutableArray arrayWithCapacity:count];
    NSMutableArray<NSNumber *> *durations = [NSMutableArray arrayWithCapacity:count];
    BOOL animated = [url.pathExtension.lowercaseString isEqualToString:@"gif"] && count > 1;

    for (size_t index = 0; index < count; index++) {
        CGImageRef image = CGImageSourceCreateImageAtIndex(source, index, NULL);
        if (!image) continue;
        [frames addObject:CFBridgingRelease(image)];

        NSTimeInterval duration = 0.1;
        if (animated) {
            NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, index, NULL));
            NSDictionary *gif = properties[(NSString *)kCGImagePropertyGIFDictionary];
            NSNumber *value = gif[(NSString *)kCGImagePropertyGIFUnclampedDelayTime];
            if (!value) value = gif[(NSString *)kCGImagePropertyGIFDelayTime];
            if (value) duration = value.doubleValue;
            if (duration <= 0) duration = 0.1;
            if (duration < 0.02) duration = 0.02;
        }
        [durations addObject:@(duration)];
    }
    CFRelease(source);

    if (frames.count == 0) {
        [self failRequest:url ticket:ticket error:nil];
        return;
    }
    [self installImageFrames:frames durations:durations ticket:ticket];
}

- (void)installImageFrames:(NSArray *)frames durations:(NSArray<NSNumber *> *)durations
                   ticket:(NSUInteger)ticket {
    if (ticket != self.generation) return;
    NSURL *url = self.requestedURL;
    [self stopCurrent];

    CALayer *layer = [CALayer layer];
    layer.contentsGravity = kCAGravityResizeAspectFill;
    layer.contentsScale = self.wallpaperWindow.screen.backingScaleFactor ?: 1.0;
    self.imageFrames = frames;
    self.frameDurations = durations;
    self.imageLayer = layer;
    [self.wallpaperWindow attachLayer:layer];

    self.currentURL = url;
    self.requestedURL = nil;
    [self showImageFrameAtIndex:0 ticket:ticket];
    KWLog(@"[image] ready %@ (%lu frame%s)", url.lastPathComponent,
          (unsigned long)frames.count, frames.count == 1 ? "" : "s");
}

- (void)showImageFrameAtIndex:(NSUInteger)index ticket:(NSUInteger)ticket {
    if (ticket != self.generation || index >= self.imageFrames.count) return;
    self.imageLayer.contents = self.imageFrames[index];
    if (self.imageFrames.count <= 1) return;

    NSTimeInterval delay = self.frameDurations[index].doubleValue;
    NSUInteger next = (index + 1) % self.imageFrames.count;
    __weak typeof(self) weakSelf = self;
    self.imageTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer *timer) {
        (void)timer;
        [weakSelf showImageFrameAtIndex:next ticket:ticket];
    }];
}

- (void)failRequest:(NSURL *)url ticket:(NSUInteger)ticket error:(NSError *)error {
    if (ticket != self.generation) return;
    [self cancelPending];
    self.failedURL = url;
    self.requestedURL = nil;
    KWLog(@"[media] load failed %@%s%s", url.path,
          error ? ": " : "", error ? error.localizedDescription.UTF8String : "unsupported image");
}

- (void)cancelPending {
    if (self.observingStatus && self.pendingItem) {
        [self.pendingItem removeObserver:self forKeyPath:@"status" context:KWPlayerItemStatusContext];
    }
    self.observingStatus = NO;
    self.pendingItem = nil;
    [self.pendingPlayer pause];
    self.pendingPlayer = nil;
}

- (void)stopCurrent {
    if (self.endObserver) {
        [NSNotificationCenter.defaultCenter removeObserver:self.endObserver];
        self.endObserver = nil;
    }
    [self.player pause];
    self.player = nil;
    self.playerLayer = nil;
    [self.imageTimer invalidate];
    self.imageTimer = nil;
    self.imageLayer = nil;
    self.imageFrames = nil;
    self.frameDurations = nil;
    [self.wallpaperWindow detachLayer];
    self.currentURL = nil;
}

- (void)invalidate {
    self.generation += 1;
    [self cancelPending];
    [self stopCurrent];
    self.requestedURL = nil;
    self.failedURL = nil;
}

- (void)dealloc {
    [self invalidate];
}

@end
