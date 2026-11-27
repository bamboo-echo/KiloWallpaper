#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <mach-o/dyld.h>
#import <sys/file.h>
#import <fcntl.h>
#import <limits.h>
#import <errno.h>
#import <string.h>
#import <signal.h>
#import <unistd.h>
#import "KWLog.h"
#import "KWWallpaperWindow.h"
#import "KWMediaController.h"

typedef NS_ENUM(NSInteger, KWInstanceStatus) {
    KWInstanceStatusOK = 0,
    KWInstanceStatusBusy = 2,   // 已有实例：另一个进程持有着锁
    KWInstanceStatusError = 3,  // 锁文件本身打不开 / 加锁出错
};

static NSURL *KWExecutableDirectory(void) {
    char path[PATH_MAX];
    uint32_t size = (uint32_t)sizeof(path);
    if (_NSGetExecutablePath(path, &size) == 0) {
        NSURL *url = [NSURL fileURLWithFileSystemRepresentation:path isDirectory:NO relativeToURL:nil];
        return url.URLByResolvingSymlinksInPath.URLByDeletingLastPathComponent;
    }
    return NSBundle.mainBundle.executableURL.URLByDeletingLastPathComponent;
}

static NSScreen *KWPrimaryScreen(void) {
    CGDirectDisplayID primary = CGMainDisplayID();
    for (NSScreen *screen in NSScreen.screens) {
        NSNumber *displayID = screen.deviceDescription[@"NSScreenNumber"];
        if (displayID.unsignedIntValue == primary) return screen;
    }
    return NSScreen.screens.firstObject;
}

static NSURL *KWResolvePath(NSString *path, NSURL *baseDirectory) {
    path = [path stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (path.length == 0) return nil;
    path = path.stringByExpandingTildeInPath;

    NSURL *url;
    if (path.absolutePath) {
        url = [NSURL fileURLWithPath:path];
    } else {
        url = [NSURL fileURLWithPath:path relativeToURL:baseDirectory];
    }
    url = url.URLByStandardizingPath;

    BOOL directory = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:url.path isDirectory:&directory] || directory) return nil;
    return url;
}

static NSURL *KWReadConfiguredURL(NSURL *directory) {
    NSURL *config = [directory URLByAppendingPathComponent:@"wallpaper.txt"];
    NSData *data = [NSData dataWithContentsOfURL:config];
    if (data.length == 0) return nil;

    if (data.length >= 3) {
        const unsigned char *bytes = data.bytes;
        if (bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) {
            data = [data subdataWithRange:NSMakeRange(3, data.length - 3)];
        }
    }
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!text) return nil;

    NSRange newline = [text rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet];
    if (newline.location != NSNotFound) text = [text substringToIndex:newline.location];
    NSMutableCharacterSet *trim = NSCharacterSet.whitespaceCharacterSet.mutableCopy;
    [trim addCharactersInString:@"\""];
    text = [text stringByTrimmingCharactersInSet:trim];
    return KWResolvePath(text, directory);
}

@interface KWAppDelegate : NSObject <NSApplicationDelegate>
- (instancetype)initWithDirectory:(NSURL *)directory
                      overrideURL:(nullable NSURL *)overrideURL
                         selfTest:(BOOL)selfTest;
@end

@interface KWAppDelegate ()
@property (nonatomic, strong) NSURL *directory;
@property (nonatomic, strong, nullable) NSURL *overrideURL;
@property (nonatomic) BOOL selfTest;
@property (nonatomic) BOOL stopped;
@property (nonatomic, strong) NSURL *quitURL;
@property (nonatomic, strong) NSURL *pidURL;
@property (nonatomic, strong) NSURL *lockURL;
@property (nonatomic) int lockFD;
@property (nonatomic, strong, nullable) KWWallpaperWindow *wallpaperWindow;
@property (nonatomic, strong, nullable) KWMediaController *media;
@property (nonatomic, strong, nullable) NSTimer *reloadTimer;
@property (nonatomic, strong, nullable) NSTimer *quitTimer;
@property (nonatomic, strong) NSMutableArray *signalSources;
@end

@implementation KWAppDelegate

- (instancetype)initWithDirectory:(NSURL *)directory overrideURL:(NSURL *)overrideURL selfTest:(BOOL)selfTest {
    self = [super init];
    if (self) {
        _directory = directory;
        _overrideURL = overrideURL;
        _selfTest = selfTest;
        _quitURL = [directory URLByAppendingPathComponent:@"wallpaper.quit"];
        _pidURL = [directory URLByAppendingPathComponent:@"wallpaper.main.pid"];
        _lockURL = [directory URLByAppendingPathComponent:@"wallpaper.lock"];
        _lockFD = -1;
        _signalSources = [NSMutableArray array];
    }
    return self;
}

- (KWInstanceStatus)acquireSingleInstance {
    // 锁文件与 PID 文件分离：锁文件 inode 必须稳定，否则外部覆盖 PID 会让第二实例绕过检查。
    const char *lockPath = self.lockURL.path.fileSystemRepresentation;
    self.lockFD = open(lockPath, O_CREAT | O_RDWR, 0600);
    if (self.lockFD < 0) {
        KWLog(@"[app] cannot open lock file %@: %s", self.lockURL.path, strerror(errno));
        return KWInstanceStatusError;
    }
    if (flock(self.lockFD, LOCK_EX | LOCK_NB) != 0) {
        int saved = errno;
        close(self.lockFD);
        self.lockFD = -1;
        if (saved == EWOULDBLOCK || saved == EAGAIN) {
            KWLog(@"[app] another instance is already running");
            return KWInstanceStatusBusy;
        }
        KWLog(@"[app] cannot lock %@: %s", self.lockURL.path, strerror(saved));
        return KWInstanceStatusError;
    }

    // PID 文件只是展示信息：关闭脚本以锁持有者为准，写失败不该阻止壁纸运行。
    NSString *pid = [NSString stringWithFormat:@"%d\n", getpid()];
    if (![pid writeToURL:self.pidURL atomically:YES encoding:NSUTF8StringEncoding error:NULL]) {
        KWLog(@"[app] warning: cannot write PID file: %@", self.pidURL.path);
    }
    return KWInstanceStatusOK;
}

- (void)releaseSingleInstance {
    if (self.lockFD < 0) return;
    unlink(self.pidURL.path.fileSystemRepresentation);
    close(self.lockFD);
    self.lockFD = -1;
}

- (void)installSignalHandler:(int)signalNumber {
    signal(signalNumber, SIG_IGN);
    dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL,
                                                       signalNumber, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(source, ^{
        KWLog(@"[app] termination signal");
        [NSApp terminate:nil];
    });
    dispatch_resume(source);
    [self.signalSources addObject:source];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    KWInstanceStatus instance = [self acquireSingleInstance];
    if (instance != KWInstanceStatusOK) exit(instance);
    [NSFileManager.defaultManager removeItemAtURL:self.quitURL error:nil];
    [self installSignalHandler:SIGTERM];
    [self installSignalHandler:SIGINT];

    NSScreen *screen = KWPrimaryScreen();
    if (!screen) {
        KWLog(@"[app] no screen available");
        exit(1);
    }
    self.wallpaperWindow = [[KWWallpaperWindow alloc] initWithScreen:screen];
    self.media = [[KWMediaController alloc] initWithWindow:self.wallpaperWindow];
    [NSNotificationCenter.defaultCenter addObserver:self
        selector:@selector(screenParametersDidChange:)
        name:NSApplicationDidChangeScreenParametersNotification object:NSApp];

    self.reloadTimer = [NSTimer scheduledTimerWithTimeInterval:3.0 target:self
        selector:@selector(loadConfiguredMedia) userInfo:nil repeats:YES];
    self.quitTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self
        selector:@selector(checkQuitMarker) userInfo:nil repeats:YES];
    [self loadConfiguredMedia];

    if (self.selfTest) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            BOOL ok = self.media.hasMedia;
            KWLog(@"[self-test] %@", ok ? @"OK" : @"FAILED");
            [self shutdown];
            exit(ok ? 0 : 1);
        });
    }
    KWLog(@"[app] started pid=%d%@", getpid(), self.overrideURL ? @" (command-line media)" : @"");
}

- (void)loadConfiguredMedia {
    if (self.stopped) return;
    NSURL *url = self.overrideURL ?: KWReadConfiguredURL(self.directory);
    if (!url || [url isEqual:self.media.failedURL]) return;
    [self.media loadURL:url];
}

- (void)checkQuitMarker {
    if (![NSFileManager.defaultManager fileExistsAtPath:self.quitURL.path]) return;
    [NSFileManager.defaultManager removeItemAtURL:self.quitURL error:nil];
    KWLog(@"[app] quit marker received");
    [NSApp terminate:nil];
}

- (void)screenParametersDidChange:(NSNotification *)notification {
    (void)notification;
    NSScreen *screen = KWPrimaryScreen();
    if (screen) [self.wallpaperWindow updateScreen:screen];
}

- (void)shutdown {
    if (self.stopped) return;
    self.stopped = YES;
    [self.reloadTimer invalidate];
    [self.quitTimer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self.media invalidate];
    [self.wallpaperWindow close];
    [self releaseSingleInstance];
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self shutdown];
    KWLog(@"[app] stopped");
}

@end

static void KWPrintUsage(void) {
    fprintf(stderr,
        "KiloWallpaper macOS\n"
        "  DynamicWallpaper [media-path]\n"
        "  DynamicWallpaper --self-test [media-path]\n"
        "\n"
        "Without media-path, reads the first line of wallpaper.txt beside the binary.\n"
        "A command-line media path overrides the file and disables hot reload.\n");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        BOOL selfTest = NO;
        NSString *mediaPath = nil;
        for (int index = 1; index < argc; index++) {
            NSString *argument = [NSString stringWithUTF8String:argv[index]];
            if ([argument isEqualToString:@"--self-test"]) {
                selfTest = YES;
            } else if ([argument isEqualToString:@"--help"] || [argument isEqualToString:@"-h"]) {
                KWPrintUsage();
                return 0;
            } else if ([argument hasPrefix:@"-"]) {
                fprintf(stderr, "Unknown option: %s\n", argument.UTF8String);
                KWPrintUsage();
                return 2;
            } else if (mediaPath) {
                fprintf(stderr, "Only one media path is allowed.\n");
                return 2;
            } else {
                mediaPath = argument;
            }
        }

        NSURL *directory = KWExecutableDirectory();
        NSURL *cwd = [NSURL fileURLWithPath:NSFileManager.defaultManager.currentDirectoryPath isDirectory:YES];
        NSURL *overrideURL = mediaPath ? KWResolvePath(mediaPath, cwd) : nil;
        if (mediaPath && !overrideURL) {
            fprintf(stderr, "Media does not exist or is a directory: %s\n", mediaPath.UTF8String);
            return 1;
        }

        NSApplication *application = NSApplication.sharedApplication;
        [application setActivationPolicy:NSApplicationActivationPolicyAccessory];
        KWAppDelegate *delegate = [[KWAppDelegate alloc] initWithDirectory:directory
            overrideURL:overrideURL selfTest:selfTest];
        application.delegate = delegate;
        [application run];
        return 0;
    }
}
