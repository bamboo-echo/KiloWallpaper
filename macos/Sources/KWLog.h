#import <Foundation/Foundation.h>

static inline void KWLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    fprintf(stderr, "[KiloWallpaper] %s\n", message.UTF8String);
    fflush(stderr);
}
