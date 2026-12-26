// CodaDurationTweak — 波1：工程骨架 + 状态观察 + 凭证枚举
//
// 目标：给 Coda 注入后实现 Cyanic 同款网易云 NCBL + QQ 听歌时长上报（一期同平台双报）。
// 波1 只观察、不上报：
//   1. swizzle -[MPNowPlayingInfoCenter setNowPlayingInfo:] 拿切歌/播放/暂停边沿；
//   2. 监听 Application Support/Coda/player-state.json 拿准确歌曲 id/平台/进度；
//   3. 读 Keychain music.savedAccounts.v1，只枚举 provider 与凭证 key 名写日志，绝不记录凭证值；
//   4. 只在设置页左上角贴「时长上报」按钮看状态/日志（设置页为 SwiftUI
//      hosting controller，类名/标题判断不可靠，改扫 accessibilityLabel 判定）。
//
// 设计依据（Coda 0.1.7 源码核查）：
//   - PlayerService 纯 Swift 无 @objc，不直 hook；
//   - player-state.json = PlaybackState{session: PlaybackSession{tracks[], currentTrack:Int(index), progress}}，
//     Track{id,name,ar,dt,fee,platformSong?}，platformSong 为 nil 即网易云原生曲目，
//     否则 platformSong.source 为平台 id，QQ 曲目带 qqMid/qqMediaMid；
//   - 凭证正本 Keychain：service = <namespace>.music-accounts（namespace = wow.caicai.coda，
//     dev 包为 wow.caicai.coda.dev），account = music.savedAccounts.v1，
//     value = [MusicAccount{provider,userID,nickname,credentials:[String:String]}] JSON。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import <Security/Security.h>
#import <objc/runtime.h>
#import <os/log.h>

static NSString *const CDTVersion = @"0.1.0-wave1";
static const NSInteger CDTButtonTag = 0xCD7;

// ---------------------------------------------------------------- 日志

static dispatch_queue_t CDTLogQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("wow.caicai.coda.durationtweak.log", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

static NSString *CDTLogDirectory(void) {
    NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dir = [support stringByAppendingPathComponent:@"CodaDurationTweak"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

static NSString *CDTLogPath(void) {
    return [CDTLogDirectory() stringByAppendingPathComponent:@"log.txt"];
}

static void CDTLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void CDTLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    });
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [formatter stringFromDate:[NSDate date]], message];
    os_log(OS_LOG_DEFAULT, "[CodaDurationTweak] %{public}s", line.UTF8String);
    dispatch_async(CDTLogQueue(), ^{
        NSString *path = CDTLogPath();
        NSFileManager *fm = NSFileManager.defaultManager;
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
        if (attrs.fileSize > 512 * 1024) { // 轮转一份旧日志
            NSString *old = [path stringByAppendingString:@".old"];
            [fm removeItemAtPath:old error:nil];
            [fm moveItemAtPath:path toPath:old error:nil];
        }
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!handle) {
            [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
            return;
        }
        [handle seekToEndOfFile];
        [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [handle closeFile];
    });
}

// ---------------------------------------------------------------- 状态

@interface CDTObserver : NSObject
@property (nonatomic, strong) NSString *identityKey;   // netease:<id> / qq:<mid> / <platform>:<id>
@property (nonatomic, strong) NSString *platform;
@property (nonatomic, strong) NSString *trackName;
@property (nonatomic, strong) NSString *artistName;
@property (nonatomic, assign) NSTimeInterval duration;
@property (nonatomic, assign) NSTimeInterval stateProgress;
@property (nonatomic, assign) BOOL playing;
@property (nonatomic, strong) NSDate *lastStateFileChange;
@property (nonatomic, strong) NSArray<NSString *> *credentialSummary;
@property (nonatomic, strong) NSTimer *pollTimer;
@property (nonatomic, strong) NSDate *lastStateMtime;
@property (nonatomic, assign) unsigned long long lastStateSize;
+ (instancetype)shared;
- (void)start;
- (NSString *)statusSummary;
@end

@implementation CDTObserver

+ (instancetype)shared {
    static CDTObserver *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [[CDTObserver alloc] init]; });
    return instance;
}

- (NSString *)statusSummary {
    return [NSString stringWithFormat:
        @"版本 %@\n当前歌曲：%@ — %@\n平台：%@（%@）\n时长 %.0fs，状态文件进度 %.0fs\n播放中：%@\n凭证枚举：\n%@",
        CDTVersion,
        self.trackName ?: @"（无）", self.artistName ?: @"",
        self.platform ?: @"（未知）", self.identityKey ?: @"（无）",
        self.duration, self.stateProgress,
        self.playing ? @"是" : @"否",
        self.credentialSummary.count ? [self.credentialSummary componentsJoinedByString:@"\n"] : @"（未枚举到）"];
}

#pragma mark - player-state.json

- (NSArray<NSString *> *)stateFileCandidates {
    NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    return @[[support stringByAppendingPathComponent:@"Coda/player-state.json"],
             [support stringByAppendingPathComponent:@"Coda Dev/player-state.json"]];
}

- (void)pollStateFile {
    for (NSString *path in [self stateFileCandidates]) {
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
        if (!attrs) continue;
        NSDate *mtime = attrs.fileModificationDate;
        unsigned long long size = attrs.fileSize;
        if ([mtime isEqualToDate:self.lastStateMtime] && size == self.lastStateSize) return;
        self.lastStateMtime = mtime;
        self.lastStateSize = size;
        self.lastStateFileChange = [NSDate date];
        [self parseStateFileAtPath:path];
        return;
    }
}

// 容错解析：字段缺失/类型漂移只降级记日志，不崩。
- (void)parseStateFileAtPath:(NSString *)path {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data.length) return;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![root isKindOfClass:[NSDictionary class]]) {
        CDTLog(@"[state] 根节点不是字典，跳过");
        return;
    }
    NSDictionary *rootDict = (NSDictionary *)root;
    NSDictionary *session = [rootDict[@"session"] isKindOfClass:[NSDictionary class]] ? rootDict[@"session"] : nil;
    if (!session) {
        CDTLog(@"[state] 无 session（队列为空或格式漂移），keys=%@", [rootDict.allKeys componentsJoinedByString:@","]);
        return;
    }
    NSArray *tracks = [session[@"tracks"] isKindOfClass:[NSArray class]] ? session[@"tracks"] : nil;
    NSNumber *currentIndex = [session[@"currentTrack"] isKindOfClass:[NSNumber class]] ? session[@"currentTrack"] : nil;
    NSNumber *progress = [session[@"progress"] isKindOfClass:[NSNumber class]] ? session[@"progress"] : nil;
    if (progress) self.stateProgress = progress.doubleValue;
    if (!tracks || !currentIndex || currentIndex.integerValue < 0 || currentIndex.integerValue >= (NSInteger)tracks.count) {
        CDTLog(@"[state] tracks/currentTrack 不可用 tracks=%lu current=%@", (unsigned long)tracks.count, currentIndex);
        return;
    }
    NSDictionary *track = [tracks[currentIndex.integerValue] isKindOfClass:[NSDictionary class]] ? tracks[currentIndex.integerValue] : nil;
    if (!track) return;

    NSString *name = [track[@"name"] isKindOfClass:[NSString class]] ? track[@"name"] : @"";
    NSMutableArray<NSString *> *artists = [NSMutableArray array];
    NSArray *ar = [track[@"ar"] isKindOfClass:[NSArray class]] ? track[@"ar"] : track[@"artists"];
    if ([ar isKindOfClass:[NSArray class]]) {
        for (id entry in ar) {
            if ([entry isKindOfClass:[NSDictionary class]] && [((NSDictionary *)entry)[@"name"] isKindOfClass:[NSString class]]) {
                [artists addObject:((NSDictionary *)entry)[@"name"]];
            }
        }
    }
    NSNumber *dt = [track[@"dt"] isKindOfClass:[NSNumber class]] ? track[@"dt"] : nil;
    NSDictionary *platformSong = [track[@"platformSong"] isKindOfClass:[NSDictionary class]] ? track[@"platformSong"] : nil;

    NSString *platform;
    NSString *identity;
    if (!platformSong) {
        platform = @"netease";
        identity = [NSString stringWithFormat:@"netease:%@", track[@"id"] ?: @"?"];
    } else {
        platform = [platformSong[@"source"] isKindOfClass:[NSString class]] ? platformSong[@"source"] : @"unknown";
        NSString *handle = platformSong[@"qqMid"] ?: platformSong[@"id"] ?: track[@"id"];
        identity = [NSString stringWithFormat:@"%@:%@", platform, handle ?: @"?"];
    }

    BOOL changed = ![identity isEqualToString:self.identityKey];
    self.identityKey = identity;
    self.platform = platform;
    self.trackName = name;
    self.artistName = [artists componentsJoinedByString:@" / "];
    if (dt) self.duration = dt.doubleValue / 1000.0;
    CDTLog(@"[state] %@ %@ — %@ 平台=%@ id=%@ 时长=%.0fs 进度=%.0fs fee=%@ qqMid=%@ qqMediaMid=%@",
           changed ? @"切歌" : @"更新", name, self.artistName, platform, identity,
           self.duration, self.stateProgress, track[@"fee"] ?: @"-",
           platformSong[@"qqMid"] ? @"有" : @"无", platformSong[@"qqMediaMid"] ? @"有" : @"无");
}

#pragma mark - 凭证枚举（只记 key 名，绝不记值）

- (void)enumerateCredentials {
    NSString *bundleID = NSBundle.mainBundle.bundleIdentifier ?: @"";
    NSString *namespace = [bundleID hasPrefix:@"wow.caicai.coda.dev"] ? @"wow.caicai.coda.dev" : @"wow.caicai.coda";
    NSString *service = [namespace stringByAppendingString:@".music-accounts"];

    // 先列 service 下全部 account 名（只是键名，无值）。
    NSDictionary *listQuery = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: service,
        (__bridge id)kSecReturnAttributes: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitAll,
    };
    CFTypeRef listResult = NULL;
    OSStatus listStatus = SecItemCopyMatching((__bridge CFDictionaryRef)listQuery, &listResult);
    if (listStatus == errSecSuccess && listResult) {
        NSArray *items = (__bridge_transfer NSArray *)listResult;
        NSMutableArray<NSString *> *accounts = [NSMutableArray array];
        for (NSDictionary *item in items) {
            NSString *account = item[(__bridge id)kSecAttrAccount];
            if (account) [accounts addObject:account];
        }
        CDTLog(@"[cred] service=%@ account 名 %lu 个：%@", service, (unsigned long)accounts.count,
               [accounts componentsJoinedByString:@", "]);
    } else {
        CDTLog(@"[cred] 列 account 失败 status=%d service=%@", (int)listStatus, service);
    }

    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: service,
        (__bridge id)kSecAttrAccount: @"music.savedAccounts.v1",
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
    };
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status != errSecSuccess || !result) {
        CDTLog(@"[cred] 读 music.savedAccounts.v1 失败 status=%d（未登录或重签换组）", (int)status);
        self.credentialSummary = @[[NSString stringWithFormat:@"读取失败 status=%d", (int)status]];
        return;
    }
    NSData *data = (__bridge_transfer NSData *)result;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![parsed isKindOfClass:[NSArray class]]) {
        CDTLog(@"[cred] savedAccounts 不是数组，类型=%@", NSStringFromClass([parsed class]));
        return;
    }
    NSMutableArray<NSString *> *summary = [NSMutableArray array];
    for (id entry in (NSArray *)parsed) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *account = entry;
        NSString *provider = [account[@"provider"] isKindOfClass:[NSString class]] ? account[@"provider"] : @"?";
        NSDictionary *credentials = [account[@"credentials"] isKindOfClass:[NSDictionary class]] ? account[@"credentials"] : @{};
        NSArray<NSString *> *keys = [credentials.allKeys sortedArrayUsingSelector:@selector(compare:)];
        // 只记 provider 与 key 名；userID/nickname/凭证值一律不记。
        NSString *line = [NSString stringWithFormat:@"%@：凭证 key %lu 个 [%@]",
                          provider, (unsigned long)keys.count, [keys componentsJoinedByString:@", "]];
        [summary addObject:line];
        CDTLog(@"[cred] %@", line);
    }
    self.credentialSummary = summary;
}

#pragma mark - NowPlaying 边沿

- (void)nowPlayingInfoChanged:(NSDictionary *)info {
    if (!info) {
        if (self.playing) CDTLog(@"[np] nowPlaying 清空");
        self.playing = NO;
        return;
    }
    NSString *title = info[MPMediaItemPropertyTitle];
    NSString *artist = info[MPMediaItemPropertyArtist];
    NSNumber *duration = info[MPMediaItemPropertyPlaybackDuration];
    NSNumber *elapsed = info[MPNowPlayingInfoPropertyElapsedPlaybackTime];
    NSNumber *rate = info[MPNowPlayingInfoPropertyPlaybackRate];
    BOOL playing = rate.doubleValue > 0;
    BOOL edge = playing != self.playing;
    self.playing = playing;
    CDTLog(@"[np] %@%@ — %@ 时长=%.0f 进度=%.0f rate=%.2f",
           edge ? (playing ? @"播放 " : @"暂停 ") : @"更新 ",
           title ?: @"?", artist ?: @"?", duration.doubleValue, elapsed.doubleValue, rate.doubleValue);
    // 切歌后状态文件通常紧随写入；主动 poll 一次对齐身份。
    [self pollStateFile];
}

#pragma mark - 启动

- (void)start {
    CDTLog(@"[boot] CodaDurationTweak %@ 注入，宿主 %@ %@",
           CDTVersion, NSBundle.mainBundle.bundleIdentifier ?: @"?",
           NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"?");
    [self enumerateCredentials];
    [self pollStateFile];
    self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                        target:self
                                                      selector:@selector(pollStateFile)
                                                      userInfo:nil
                                                       repeats:YES];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil
                    usingBlock:^(NSNotification *note) {
                        CDTLog(@"[app] 回前台");
                        [[CDTObserver shared] enumerateCredentials];
                        [[CDTObserver shared] pollStateFile];
                    }];
    [center addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil
                    usingBlock:^(NSNotification *note) { CDTLog(@"[app] 进后台"); }];
}

@end

// ---------------------------------------------------------------- swizzle

static void CDTSwizzle(Class cls, SEL original, SEL replacement) {
    Method originalMethod = class_getInstanceMethod(cls, original);
    Method replacementMethod = class_getInstanceMethod(cls, replacement);
    if (!originalMethod || !replacementMethod) {
        CDTLog(@"[swizzle] 找不到方法 %@ %@", NSStringFromClass(cls), NSStringFromSelector(original));
        return;
    }
    method_exchangeImplementations(originalMethod, replacementMethod);
}

@interface MPNowPlayingInfoCenter (CDT)
- (void)cdt_setNowPlayingInfo:(NSDictionary *)info;
@end

@implementation MPNowPlayingInfoCenter (CDT)
- (void)cdt_setNowPlayingInfo:(NSDictionary *)info {
    [self cdt_setNowPlayingInfo:info]; // 交换后即原实现
    NSDictionary *copy = [info copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[CDTObserver shared] nowPlayingInfoChanged:copy];
    });
}
@end

// ---------------------------------------------------------------- 设置页入口

@interface CDTLogViewController : UIViewController
@end

@implementation CDTLogViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"时长上报插件";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    UITextView *textView = [[UITextView alloc] initWithFrame:self.view.bounds];
    textView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    textView.editable = NO;
    textView.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    NSString *log = [NSString stringWithContentsOfFile:CDTLogPath() encoding:NSUTF8StringEncoding error:nil] ?: @"（暂无日志）";
    textView.text = [NSString stringWithFormat:@"%@\n\n—— 日志 ——\n%@", [CDTObserver shared].statusSummary, log];
    [self.view addSubview:textView];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"复制" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(copyLog)];
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                      target:self action:@selector(dismiss)];
}
- (void)copyLog {
    NSString *log = [NSString stringWithContentsOfFile:CDTLogPath() encoding:NSUTF8StringEncoding error:nil] ?: @"";
    UIPasteboard.generalPasteboard.string =
        [NSString stringWithFormat:@"%@\n\n%@", [CDTObserver shared].statusSummary, log];
}
- (void)dismiss { [self dismissViewControllerAnimated:YES completion:nil]; }
@end

static UIWindow *CDTKeyWindow(void) {
    UIWindow *fallback = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow) return window;
            if (!fallback) fallback = window;
        }
    }
    return fallback;
}

// 按钮 target 用常驻单例，避免贴按钮的 VC 释放后 target 悬空。
@interface CDTOpenPanelTarget : NSObject
+ (instancetype)shared;
- (void)openPanel;
@end

@implementation CDTOpenPanelTarget
+ (instancetype)shared {
    static CDTOpenPanelTarget *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [[CDTOpenPanelTarget alloc] init]; });
    return instance;
}
- (void)openPanel {
    UIViewController *top = CDTKeyWindow().rootViewController;
    if (!top) {
        CDTLog(@"[ui] 无 rootViewController，无法打开日志页");
        return;
    }
    while (top.presentedViewController) {
        top = top.presentedViewController;
        if ([top isKindOfClass:[UINavigationController class]] &&
            [((UINavigationController *)top).topViewController isKindOfClass:[CDTLogViewController class]]) {
            return; // 日志页已在顶层，不重复 present
        }
    }
    CDTLogViewController *panel = [[CDTLogViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:panel];
    [top presentViewController:nav animated:YES completion:nil];
}
@end

// 递归收集子树 accessibilityLabel（含 accessibilityElements 里的无障碍元素）。
static void CDTCollectLabels(UIView *view, NSMutableArray<NSString *> *labels, NSInteger *budget) {
    if (!view || *budget <= 0) return;
    (*budget)--;
    NSString *label = view.accessibilityLabel;
    if (label.length && ![labels containsObject:label]) [labels addObject:label];
    for (id element in view.accessibilityElements) {
        if ([element respondsToSelector:@selector(accessibilityLabel)]) {
            NSString *elementLabel = [(NSObject *)element accessibilityLabel];
            if (elementLabel.length && ![labels containsObject:elementLabel]) {
                [labels addObject:elementLabel];
            }
        }
    }
    for (UIView *subview in view.subviews) {
        CDTCollectLabels(subview, labels, budget);
        if (*budget <= 0) return;
    }
}

@interface UIViewController (CDT)
- (void)cdt_viewDidAppear:(BOOL)animated;
- (void)cdt_scanForSettingsPage;
@end

@implementation UIViewController (CDT)
- (void)cdt_viewDidAppear:(BOOL)animated {
    [self cdt_viewDidAppear:animated]; // 交换后即原实现
    NSString *className = NSStringFromClass([self class]);
    static NSMutableSet<NSString *> *seenClasses;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ seenClasses = [NSMutableSet set]; });
    if (![seenClasses containsObject:className] && seenClasses.count < 60) {
        [seenClasses addObject:className];
        CDTLog(@"[vc] %@", className);
    }
    // 设置页是 SwiftUI hosting controller，类名/标题判断失效；
    // 延迟 0.3s 等 SwiftUI 内容上树后扫 accessibilityLabel 判定，
    // 只在设置页左上角贴按钮，不做全局悬浮。
    __weak UIViewController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf cdt_scanForSettingsPage];
    });
}

- (void)cdt_scanForSettingsPage {
    if (!self.view.window) return; // 已离开，不贴
    UIView *existing = [self.view viewWithTag:CDTButtonTag];
    if (existing) {
        [self.view bringSubviewToFront:existing];
        return;
    }
    NSMutableArray<NSString *> *labels = [NSMutableArray array];
    NSInteger budget = 2000;
    CDTCollectLabels(self.view, labels, &budget);
    BOOL hasAccount = NO;
    BOOL hasGeneral = NO;
    BOOL hasPlugins = NO;
    for (NSString *label in labels) {
        if ([label containsString:@"账号管理"]) hasAccount = YES;
        if ([label containsString:@"通用"]) hasGeneral = YES;
        if ([label containsString:@"插件"]) hasPlugins = YES;
    }
    BOOL isSettings = hasAccount || (hasGeneral && hasPlugins);
    NSArray<NSString *> *sample = labels.count > 20
        ? [labels subarrayWithRange:NSMakeRange(0, 20)] : labels;
    // 同一页面签名只记一次判定日志，避免每次 appear 刷屏；
    // SwiftUI 各页同为 hosting controller，按 label 签名区分。
    static NSMutableSet<NSString *> *loggedSignatures;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ loggedSignatures = [NSMutableSet set]; });
    NSString *signature = [sample componentsJoinedByString:@"|"];
    if (![loggedSignatures containsObject:signature] && loggedSignatures.count < 60) {
        [loggedSignatures addObject:signature];
        CDTLog(@"[ui] 设置页判定%@（VC %@，label 共 %lu 个，前 %lu 个：%@）",
               isSettings ? @"命中" : @"未命中",
               NSStringFromClass([self class]),
               (unsigned long)labels.count, (unsigned long)sample.count,
               [sample componentsJoinedByString:@", "]);
    }
    if (!isSettings) return;
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.tag = CDTButtonTag;
    [button setTitle:@"时长上报" forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    button.backgroundColor = [UIColor.systemBlueColor colorWithAlphaComponent:0.9];
    button.layer.cornerRadius = 14;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button addTarget:[CDTOpenPanelTarget shared] action:@selector(openPanel)
     forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:button];
    [NSLayoutConstraint activateConstraints:@[
        [button.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:8],
        [button.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:16],
        [button.heightAnchor constraintEqualToConstant:28],
        [button.widthAnchor constraintEqualToConstant:76],
    ]];
    CDTLog(@"[ui] 设置页左上角按钮已贴（VC %@）", NSStringFromClass([self class]));
}
@end

// ---------------------------------------------------------------- 入口

__attribute__((constructor))
static void CDTInit(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        CDTSwizzle([MPNowPlayingInfoCenter class],
                   @selector(setNowPlayingInfo:),
                   @selector(cdt_setNowPlayingInfo:));
        CDTSwizzle([UIViewController class],
                   @selector(viewDidAppear:),
                   @selector(cdt_viewDidAppear:));
        [[CDTObserver shared] start];
    });
}
