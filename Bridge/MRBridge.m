// Tiny MediaRemote bridge. Since macOS 15.4 only Apple-signed processes may read
// system Now Playing, so this dylib is loaded into /usr/bin/perl (see NowPlaying.swift).
// stdout: one JSON object per change. stdin: "cmd <n>" (MRMediaRemoteCommand) or "seek <seconds>".
#import <Foundation/Foundation.h>
#import <dlfcn.h>

static void (*GetInfo)(dispatch_queue_t, void (^)(NSDictionary *));
static void (*GetPlaying)(dispatch_queue_t, void (^)(BOOL));
static void (*Register)(dispatch_queue_t);
static Boolean (*SendCmd)(int, NSDictionary *);
static void (*SetElapsed)(double);
static dispatch_queue_t q;
static NSData *lastArt;

#define K(x) @"kMRMediaRemoteNowPlayingInfo" x

static void emit(void) {
    GetInfo(q, ^(NSDictionary *info) {
        GetPlaying(q, ^(BOOL playing) {
            NSMutableDictionary *o = [NSMutableDictionary dictionary];
            o[@"playing"] = @(playing);
            if (info) {
                NSDictionary *map = @{K(@"Title"): @"title", K(@"Artist"): @"artist", K(@"Album"): @"album",
                                      K(@"Duration"): @"duration", K(@"ElapsedTime"): @"elapsed",
                                      K(@"PlaybackRate"): @"rate"};
                for (NSString *k in map) if (info[k]) o[map[k]] = info[k];
                NSDate *ts = info[K(@"Timestamp")];
                if ([ts isKindOfClass:NSDate.class]) o[@"ts"] = @(ts.timeIntervalSince1970);
                NSData *art = info[K(@"ArtworkData")];
                if ([art isKindOfClass:NSData.class] && art.length && ![art isEqualToData:lastArt]) {
                    lastArt = art;
                    o[@"artwork"] = [art base64EncodedStringWithOptions:0];
                }
            }
            NSData *j = [NSJSONSerialization dataWithJSONObject:o options:0 error:nil];
            if (!j) return;
            fwrite(j.bytes, 1, j.length, stdout);
            fputc('\n', stdout);
            fflush(stdout);
        });
    });
}

// Signature matches a Perl XSUB (pTHX_ CV*); both args are ignored.
void mr_run(void *interp, void *cv) {
    void *h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (!h) { fprintf(stderr, "MediaRemote unavailable\n"); exit(1); }
    GetInfo = dlsym(h, "MRMediaRemoteGetNowPlayingInfo");
    GetPlaying = dlsym(h, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    Register = dlsym(h, "MRMediaRemoteRegisterForNowPlayingNotifications");
    SendCmd = dlsym(h, "MRMediaRemoteSendCommand");
    SetElapsed = dlsym(h, "MRMediaRemoteSetElapsedTime");
    if (!GetInfo || !GetPlaying || !Register || !SendCmd || !SetElapsed) { fprintf(stderr, "MediaRemote symbols missing\n"); exit(1); }

    q = dispatch_queue_create("mrbridge", DISPATCH_QUEUE_SERIAL);
    Register(q);
    for (NSString *n in @[@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                          @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
                          @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification"])
        [NSNotificationCenter.defaultCenter addObserverForName:n object:nil queue:nil usingBlock:^(NSNotification *_) { emit(); }];
    emit();

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        char line[128];
        double x;
        while (fgets(line, sizeof line, stdin)) {
            if (sscanf(line, "seek %lf", &x) == 1) SetElapsed(x);
            else if (sscanf(line, "cmd %lf", &x) == 1) SendCmd((int)x, nil);
            else if (!strncmp(line, "poll", 4)) emit();
        }
        exit(0); // stdin closed: parent app quit
    });
    CFRunLoopRun();
}
