// CodaDurationTweak — 波2：NCBL 上报 + QQ 身份修复 + 日志降噪
//
// 目标：给 Coda 注入后实现 Cyanic 同款网易云 NCBL + QQ 听歌时长上报（一期同平台双报）。
//   1. swizzle -[MPNowPlayingInfoCenter setNowPlayingInfo:] 拿切歌/播放/暂停边沿；
//   2. 监听 Application Support/Coda/player-state.json 拿准确歌曲 id/平台/进度；
//   3. 读 Keychain music.savedAccounts.v1，凭证现读现用，日志绝不记录凭证值；
//   4. 只在设置页左上角贴「时长上报」按钮看状态/日志（设置页为 SwiftUI
//      hosting controller，类名/标题判断不可靠，改扫 accessibilityLabel 判定）；
//   5. 网易云曲目走 NCBL `_plv`/`_pld` 上报（线缆层移植 Cyanic NeteaseNCBL.swift，
//      段会计口径同 Cyanic：暂停/切歌结算、误触 <5s 不报、每日 24h 上限、
//      失败进待补队列落盘补发）。QQ 上报波3，本波只修身份解析。
//
// 设计依据（Coda 0.1.7 源码核查 + 波1 真机日志）：
//   - PlayerService 纯 Swift 无 @objc，不直 hook；
//   - player-state.json 的 session 是 Snapshot 形态：tracks[] 为曲目表，
//     currentTrack 是表内下标（Int），progress 为进度秒；
//   - Track{id,name,ar,dt,fee,platformSong?}，platformSong 为 nil 即网易云原生；
//   - QQ 曲目实际由插件供数（波1 真机 qq:0 实证）：platformSong.source="qq"，
//     mid 不在扁平 qqMid，而在 platformSong.pluginData 里（qqMid / _id，
//     见 Coda AMLLyricsAPI、CustomAudioSource 对 pluginData["qqMid"] 的读取）；
//     内置 QQ 路径则为扁平 qqMid/qqMediaMid。两种形态都认；
//   - 凭证正本 Keychain：service = <namespace>.music-accounts（namespace = wow.caicai.coda，
//     dev 包为 wow.caicai.coda.dev），account = music.savedAccounts.v1，
//     value = [MusicAccount{provider,userID,nickname,credentials:[String:String]}] JSON；
//     网易云 credentials 含 MUSIC_U/__csrf/userid（波1 枚举实证）。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import <Security/Security.h>
#import <objc/runtime.h>
#import <os/log.h>

static NSString *const CDTVersion = @"0.2.0-wave2";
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

// ---------------------------------------------------------------- NCBL 加密层
//
// 移植 Cyanic NeteaseNCBL.swift 的 NeteaseNCBLCrypto（其 payload 已与 JS 参考
// 实现逐字节对齐、Zstd raw 帧经独立解码器验证）：ChaCha20 流加密、RSA-256
// 密钥包裹（256 位模数低于 SecKey 支持下限，直接 32 位 limb 模幂）、
// Zstd stored-block 帧（Compression 框架无 Zstd 压缩器，raw 块帧为合法帧）。

static uint32_t CDTReadLE32(const uint8_t *bytes, NSUInteger offset) {
    return (uint32_t)bytes[offset]
        | ((uint32_t)bytes[offset + 1] << 8)
        | ((uint32_t)bytes[offset + 2] << 16)
        | ((uint32_t)bytes[offset + 3] << 24);
}

static void CDTAppendLE16(NSMutableData *data, uint16_t value) {
    uint8_t bytes[2] = {(uint8_t)(value & 0xFF), (uint8_t)((value >> 8) & 0xFF)};
    [data appendBytes:bytes length:2];
}

static void CDTAppendLE32(NSMutableData *data, uint32_t value) {
    uint8_t bytes[4] = {(uint8_t)(value & 0xFF), (uint8_t)((value >> 8) & 0xFF),
                        (uint8_t)((value >> 16) & 0xFF), (uint8_t)((value >> 24) & 0xFF)};
    [data appendBytes:bytes length:4];
}

static void CDTWriteLE16(NSMutableData *data, NSUInteger offset, uint16_t value) {
    uint8_t *bytes = data.mutableBytes;
    bytes[offset] = (uint8_t)(value & 0xFF);
    bytes[offset + 1] = (uint8_t)((value >> 8) & 0xFF);
}

static void CDTWriteLE32(NSMutableData *data, NSUInteger offset, uint32_t value) {
    uint8_t *bytes = data.mutableBytes;
    bytes[offset] = (uint8_t)(value & 0xFF);
    bytes[offset + 1] = (uint8_t)((value >> 8) & 0xFF);
    bytes[offset + 2] = (uint8_t)((value >> 16) & 0xFF);
    bytes[offset + 3] = (uint8_t)((value >> 24) & 0xFF);
}

static void CDTQuarterRound(uint32_t state[16], int a, int b, int c, int d) {
    state[a] += state[b]; state[d] ^= state[a];
    state[d] = (state[d] << 16) | (state[d] >> 16);
    state[c] += state[d]; state[b] ^= state[c];
    state[b] = (state[b] << 12) | (state[b] >> 20);
    state[a] += state[b]; state[d] ^= state[a];
    state[d] = (state[d] << 8) | (state[d] >> 24);
    state[c] += state[d]; state[b] ^= state[c];
    state[b] = (state[b] << 7) | (state[b] >> 25);
}

static NSData *CDTChaCha20(NSData *key, uint32_t counter, NSData *nonce, NSData *data) {
    const uint8_t *keyBytes = key.bytes;
    const uint8_t *nonceBytes = nonce.bytes;
    const uint8_t *input = data.bytes;
    NSMutableData *out = [NSMutableData dataWithLength:data.length];
    uint8_t *output = out.mutableBytes;
    for (NSUInteger offset = 0; offset < data.length; offset += 64) {
        uint32_t state[16] = {
            0x61707865, 0x3320646E, 0x79622D32, 0x6B206574,
            CDTReadLE32(keyBytes, 0), CDTReadLE32(keyBytes, 4),
            CDTReadLE32(keyBytes, 8), CDTReadLE32(keyBytes, 12),
            CDTReadLE32(keyBytes, 16), CDTReadLE32(keyBytes, 20),
            CDTReadLE32(keyBytes, 24), CDTReadLE32(keyBytes, 28),
            counter + (uint32_t)(offset >> 6),
            CDTReadLE32(nonceBytes, 0), CDTReadLE32(nonceBytes, 4),
            CDTReadLE32(nonceBytes, 8),
        };
        uint32_t work[16];
        memcpy(work, state, sizeof(state));
        for (int round = 0; round < 10; round++) {
            CDTQuarterRound(work, 0, 4, 8, 12);
            CDTQuarterRound(work, 1, 5, 9, 13);
            CDTQuarterRound(work, 2, 6, 10, 14);
            CDTQuarterRound(work, 3, 7, 11, 15);
            CDTQuarterRound(work, 0, 5, 10, 15);
            CDTQuarterRound(work, 1, 6, 11, 12);
            CDTQuarterRound(work, 2, 7, 8, 13);
            CDTQuarterRound(work, 3, 4, 9, 14);
        }
        NSUInteger end = MIN(offset + 64, data.length);
        for (NSUInteger i = offset; i < end; i++) {
            NSUInteger j = i - offset;
            uint32_t word = work[j / 4] + state[j / 4];
            output[i] = input[i] ^ (uint8_t)((word >> ((j % 4) * 8)) & 0xFF);
        }
    }
    return out;
}

// 256 位无符号算术（小端 32 位 limb），只供 RSA 包裹：keyA^65537 mod N。
typedef struct { uint32_t limbs[8]; } CDTBigUInt;

static CDTBigUInt CDTBigFromBE(const uint8_t *bytes) {
    CDTBigUInt value = {{0}};
    for (int i = 0; i < 32; i++) {
        value.limbs[i / 4] |= (uint32_t)bytes[31 - i] << ((i % 4) * 8);
    }
    return value;
}

static void CDTBigToBE(CDTBigUInt value, uint8_t *bytes) {
    for (int i = 0; i < 32; i++) {
        bytes[31 - i] = (uint8_t)((value.limbs[i / 4] >> ((i % 4) * 8)) & 0xFF);
    }
}

static BOOL CDTBigLess(const uint32_t *a, const uint32_t *b, int count) {
    for (int i = count - 1; i >= 0; i--) {
        if (a[i] != b[i]) return a[i] < b[i];
    }
    return NO;
}

static void CDTBigSubtract(uint32_t *a, const uint32_t *b, int count) {
    int64_t borrow = 0;
    for (int i = 0; i < count; i++) {
        int64_t diff = (int64_t)a[i] - (int64_t)b[i] - borrow;
        if (diff < 0) { a[i] = (uint32_t)(diff + 0x100000000LL); borrow = 1; }
        else { a[i] = (uint32_t)diff; borrow = 0; }
    }
}

// 16-limb 值对 8-limb 模数长除取余（bit 串行，512 步，此规模可忽略）。
static CDTBigUInt CDTBigReduce(const uint32_t value[16], CDTBigUInt modulus) {
    uint32_t remainder[9] = {0};
    uint32_t modulusLimbs[9] = {0};
    memcpy(modulusLimbs, modulus.limbs, sizeof(modulus.limbs));
    for (int bit = 511; bit >= 0; bit--) {
        uint32_t carry = 0;
        for (int i = 0; i < 9; i++) {
            uint32_t next = remainder[i] >> 31;
            remainder[i] = (remainder[i] << 1) | carry;
            carry = next;
        }
        if ((value[bit / 32] >> (bit % 32)) & 1) remainder[0] |= 1;
        if (!CDTBigLess(remainder, modulusLimbs, 9)) {
            CDTBigSubtract(remainder, modulusLimbs, 9);
        }
    }
    CDTBigUInt result;
    memcpy(result.limbs, remainder, sizeof(result.limbs));
    return result;
}

static CDTBigUInt CDTBigModulo(CDTBigUInt value, CDTBigUInt modulus) {
    uint32_t wide[16] = {0};
    memcpy(wide, value.limbs, sizeof(value.limbs));
    return CDTBigReduce(wide, modulus);
}

static CDTBigUInt CDTBigMulMod(CDTBigUInt a, CDTBigUInt b, CDTBigUInt modulus) {
    uint32_t product[16] = {0};
    for (int i = 0; i < 8; i++) {
        uint64_t carry = 0;
        for (int j = 0; j < 8; j++) {
            uint64_t sum = (uint64_t)product[i + j]
                + (uint64_t)a.limbs[i] * (uint64_t)b.limbs[j] + carry;
            product[i + j] = (uint32_t)(sum & 0xFFFFFFFF);
            carry = sum >> 32;
        }
        product[i + 8] = (uint32_t)carry;
    }
    return CDTBigReduce(product, modulus);
}

static NSData *CDTRSAWrap(NSData *keyA) {
    static const uint8_t modulusBytes[32] = {
        0xFD, 0x90, 0xBD, 0x46, 0x6F, 0xF9, 0xBC, 0x8A,
        0x3F, 0xEC, 0x2F, 0xBC, 0xF2, 0x63, 0xB9, 0x0D,
        0x5C, 0x56, 0x48, 0x79, 0xFA, 0x5D, 0x7A, 0xAB,
        0x89, 0xB3, 0x1C, 0x1D, 0x5C, 0xB4, 0x13, 0x9D,
    };
    CDTBigUInt modulus = CDTBigFromBE(modulusBytes);
    CDTBigUInt base = CDTBigModulo(CDTBigFromBE(keyA.bytes), modulus);
    CDTBigUInt result = {{1, 0, 0, 0, 0, 0, 0, 0}};
    uint32_t exponent = 65537;
    while (exponent > 0) {
        if (exponent & 1) result = CDTBigMulMod(result, base, modulus);
        exponent >>= 1;
        if (exponent > 0) base = CDTBigMulMod(base, base, modulus);
    }
    NSMutableData *out = [NSMutableData dataWithLength:32];
    CDTBigToBE(result, out.mutableBytes);
    return out;
}

static void CDTAppendZstdBlockHeader(NSMutableData *out, BOOL last, NSUInteger size) {
    uint32_t header = (last ? 1 : 0) | ((uint32_t)size << 3);
    uint8_t bytes[3] = {(uint8_t)(header & 0xFF), (uint8_t)((header >> 8) & 0xFF),
                        (uint8_t)((header >> 16) & 0xFF)};
    [out appendBytes:bytes length:3];
}

static NSData *CDTZstdRawFrame(NSData *data) {
    NSMutableData *out = [NSMutableData data];
    const uint8_t magic[4] = {0x28, 0xB5, 0x2F, 0xFD};
    [out appendBytes:magic length:4];
    uint8_t descriptor = 0xA0; // FCS 4 字节 + Single_Segment
    [out appendBytes:&descriptor length:1];
    CDTAppendLE32(out, (uint32_t)data.length);
    if (data.length == 0) {
        CDTAppendZstdBlockHeader(out, YES, 0);
        return out;
    }
    for (NSUInteger offset = 0; offset < data.length; offset += 131072) {
        NSUInteger end = MIN(offset + 131072, data.length);
        CDTAppendZstdBlockHeader(out, end == data.length, end - offset);
        [out appendData:[data subdataWithRange:NSMakeRange(offset, end - offset)]];
    }
    return out;
}

static NSData *CDTRandomData(NSUInteger length) {
    NSMutableData *data = [NSMutableData dataWithLength:length];
    SecRandomCopyBytes(kSecRandomDefault, length, data.mutableBytes);
    return data;
}

// NCBL v3 payload 组装，与 Cyanic NeteaseNCBLCrypto.encrypt 逐字段一致。
static NSData *CDTNCBLEncrypt(NSData *meta, NSData *body) {
    NSMutableData *keyA = [CDTRandomData(32) mutableCopy];
    if (((uint8_t *)keyA.mutableBytes)[0] >= 0xA3) {
        ((uint8_t *)keyA.mutableBytes)[0] = 0xA2;
    }
    NSData *keyB = CDTRSAWrap(keyA);
    NSMutableData *uuid = [CDTRandomData(16) mutableCopy];
    uint8_t *uuidBytes = uuid.mutableBytes;
    uuidBytes[6] = (uuidBytes[6] & 0x0F) | 0x40;
    uuidBytes[8] = (uuidBytes[8] & 0x3F) | 0x80;
    NSData *nonce = [uuid subdataWithRange:NSMakeRange(0, 12)];
    uint32_t counter = CDTReadLE32(uuidBytes, 12) >> 2;
    uint16_t baseSeqRandom = 0;
    SecRandomCopyBytes(kSecRandomDefault, sizeof(baseSeqRandom), &baseSeqRandom);
    uint32_t baseSeq = baseSeqRandom;

    NSData *metaCipher = CDTChaCha20(keyB, counter, nonce, meta);
    NSMutableData *metaBlock = [NSMutableData data];
    CDTAppendLE16(metaBlock, 0x4343);
    CDTAppendLE16(metaBlock, (uint16_t)metaCipher.length);
    [metaBlock appendData:metaCipher];
    NSUInteger headerLength = 70 + metaBlock.length;

    NSData *compressed = CDTZstdRawFrame(body);
    NSMutableData *trailing = [NSMutableData data];
    uint32_t seq = baseSeq;
    NSUInteger offset = 0;
    while (YES) {
        NSUInteger end = MIN(offset + 0x8000, compressed.length);
        NSData *slice = [compressed subdataWithRange:NSMakeRange(offset, end - offset)];
        NSData *cipher = CDTChaCha20(keyA, counter, nonce, slice);
        CDTAppendLE16(trailing, (uint16_t)cipher.length);
        CDTAppendLE32(trailing, seq);
        [trailing appendData:cipher];
        seq += 1;
        if (compressed.length == 0) break;
        offset += 0x8000;
        if (offset >= compressed.length) break;
    }
    uint32_t frameCount = seq - baseSeq;

    NSMutableData *header = [NSMutableData dataWithLength:70];
    memcpy(header.mutableBytes, "NCBL", 4);
    CDTWriteLE32(header, 4, 3);
    CDTWriteLE16(header, 8, (uint16_t)headerLength);
    memcpy((uint8_t *)header.mutableBytes + 10, uuidBytes, 16);
    memcpy((uint8_t *)header.mutableBytes + 26, keyB.bytes, 32);
    CDTWriteLE32(header, 58, baseSeq);
    CDTWriteLE32(header, 62, baseSeq + frameCount - 1);
    CDTWriteLE32(header, 66, (uint32_t)trailing.length);

    NSMutableData *payload = [NSMutableData data];
    [payload appendData:header];
    [payload appendData:metaBlock];
    [payload appendData:trailing];
    return payload;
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
// NCBL 段会计（口径同 Cyanic PlayerService scrobble 段）：
// accumulatedSeconds 为当前曲目实际收听累计（锚点差分），reportedSeconds
// 为已结算上报部分，暂停结算只报增量、切歌结算余量，同一会话不重复计数。
@property (nonatomic, assign) long long neteaseTrackID;
@property (nonatomic, assign) long long neteaseAlbumID;
@property (nonatomic, assign) NSInteger trackFee;
@property (nonatomic, assign) NSTimeInterval accumulatedSeconds;
@property (nonatomic, assign) NSInteger reportedSeconds;
@property (nonatomic, assign) NSTimeInterval anchorUptime; // 0 = 无锚点（暂停/未播）
@property (nonatomic, assign) BOOL startReported;          // 本曲 _plv 已发
@property (nonatomic, assign) BOOL sessionClosed;          // 本曲已终结算
@property (nonatomic, strong) NSString *lastNPKey;         // nowPlaying 去重键
@property (nonatomic, strong) NSString *lastNCBLResult;
@property (nonatomic, assign) BOOL flushingPending;
+ (instancetype)shared;
- (void)start;
- (NSString *)statusSummary;
@end

@interface CDTObserver ()
- (NSString *)stringValue:(id)value;
- (void)maybeReportStart;
- (void)settleCurrentSegmentFinal:(BOOL)final completed:(BOOL)completed;
- (void)flushPendingSegments;
- (NSMutableArray<NSDictionary *> *)pendingSegments;
- (void)pollStateFile;
- (void)nowPlayingInfoChanged:(NSDictionary *)info;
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
        @"版本 %@\n当前歌曲：%@ — %@\n平台：%@（%@）\n时长 %.0fs，状态文件进度 %.0fs\n播放中：%@\nNCBL：待补 %lu 段，最近结果 %@\n凭证枚举：\n%@",
        CDTVersion,
        self.trackName ?: @"（无）", self.artistName ?: @"",
        self.platform ?: @"（未知）", self.identityKey ?: @"（无）",
        self.duration, self.stateProgress,
        self.playing ? @"是" : @"否",
        (unsigned long)[self pendingSegments].count,
        self.lastNCBLResult ?: @"（暂无）",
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
    NSDictionary *pluginData = [platformSong[@"pluginData"] isKindOfClass:[NSDictionary class]]
        ? platformSong[@"pluginData"] : nil;

    // 字段名清单兜底定位：每种结构签名只记一次，只记名不记值（凭证不在此文件）。
    static NSMutableSet<NSString *> *loggedFieldSignatures;
    static dispatch_once_t fieldOnce;
    dispatch_once(&fieldOnce, ^{ loggedFieldSignatures = [NSMutableSet set]; });
    NSString *fieldSignature = [NSString stringWithFormat:@"%@|%@|%@|%@",
        [[rootDict.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","],
        [[session.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","],
        [[track.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","],
        platformSong ? [[platformSong.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","] : @"-"];
    if (![loggedFieldSignatures containsObject:fieldSignature] && loggedFieldSignatures.count < 20) {
        [loggedFieldSignatures addObject:fieldSignature];
        CDTLog(@"[state] 字段名 root=[%@] session=[%@] track=[%@] platformSong=[%@] pluginData=[%@]",
               [[rootDict.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","],
               [[session.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","],
               [[track.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","],
               platformSong ? [[platformSong.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","] : @"（无）",
               pluginData ? [[pluginData.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","] : @"（无）");
    }

    // 身份解析：内置路径扁平字段，插件供数走 pluginData（波1 真机 qq:0 根因）。
    // QQ mid 候选顺序与 Coda 自身读取一致：qq.qqMid → pluginData.qqMid → pluginData._id。
    NSString *platform;
    NSString *identity;
    long long neteaseTrackID = 0;
    if (!platformSong) {
        platform = @"netease";
        neteaseTrackID = [track[@"id"] isKindOfClass:[NSNumber class]] ? [track[@"id"] longLongValue] : 0;
        identity = [NSString stringWithFormat:@"netease:%lld", neteaseTrackID];
    } else {
        platform = [platformSong[@"source"] isKindOfClass:[NSString class]] ? platformSong[@"source"] : @"unknown";
        id handle = nil;
        if ([platform isEqualToString:@"qq"]) {
            handle = [self stringValue:platformSong[@"qqMid"]]
                ?: [self stringValue:pluginData[@"qqMid"]]
                ?: [self stringValue:pluginData[@"songmid"]]
                ?: [self stringValue:pluginData[@"_id"]];
        } else if ([platform isEqualToString:@"netease"]) {
            NSNumber *pid = [platformSong[@"id"] isKindOfClass:[NSNumber class]] ? platformSong[@"id"] : nil;
            NSNumber *tid = [track[@"id"] isKindOfClass:[NSNumber class]] ? track[@"id"] : nil;
            NSString *pluginID = [self stringValue:pluginData[@"_id"]];
            neteaseTrackID = pid.longLongValue > 0 ? pid.longLongValue
                : (tid.longLongValue > 0 ? tid.longLongValue : pluginID.longLongValue);
            handle = neteaseTrackID > 0 ? @(neteaseTrackID) : nil;
        }
        if (!handle) {
            NSNumber *pid = [platformSong[@"id"] isKindOfClass:[NSNumber class]] ? platformSong[@"id"] : nil;
            NSNumber *tid = [track[@"id"] isKindOfClass:[NSNumber class]] ? track[@"id"] : nil;
            handle = [self stringValue:pluginData[@"_id"]]
                ?: (pid.longLongValue > 0 ? pid : (tid.longLongValue > 0 ? tid : nil));
        }
        identity = [NSString stringWithFormat:@"%@:%@", platform, handle ?: @"?"];
    }
    NSDictionary *album = [track[@"al"] isKindOfClass:[NSDictionary class]] ? track[@"al"]
        : ([track[@"album"] isKindOfClass:[NSDictionary class]] ? track[@"album"] : nil);
    long long albumID = [album[@"id"] isKindOfClass:[NSNumber class]] ? [album[@"id"] longLongValue] : 0;
    NSInteger fee = [track[@"fee"] isKindOfClass:[NSNumber class]] ? [track[@"fee"] integerValue] : 0;
    NSString *qqMediaMid = [self stringValue:platformSong[@"qqMediaMid"]]
        ?: [self stringValue:pluginData[@"qqMediaMid"]]
        ?: [self stringValue:pluginData[@"mediaMid"]];

    BOOL changed = ![identity isEqualToString:self.identityKey];
    if (changed && self.identityKey) {
        // 切歌先结算上一曲（实际收听接近全长按 playend，否则 interrupt；
        // stateProgress 已是新曲进度，不能拿来判上一曲）。
        NSTimeInterval heard = self.accumulatedSeconds
            + (self.anchorUptime > 0
                ? MAX(0, NSProcessInfo.processInfo.systemUptime - self.anchorUptime) : 0);
        BOOL completed = self.duration > 0 && heard >= self.duration - 2;
        [self settleCurrentSegmentFinal:YES completed:completed];
    }
    self.identityKey = identity;
    self.platform = platform;
    self.trackName = name;
    self.artistName = [artists componentsJoinedByString:@" / "];
    if (dt) self.duration = dt.doubleValue / 1000.0;
    if (changed) {
        self.neteaseTrackID = neteaseTrackID;
        self.neteaseAlbumID = albumID;
        self.trackFee = fee;
        self.accumulatedSeconds = 0;
        self.reportedSeconds = 0;
        self.startReported = NO;
        self.sessionClosed = NO;
        self.anchorUptime = self.playing ? NSProcessInfo.processInfo.systemUptime : 0;
        CDTLog(@"[state] 切歌 %@ — %@ 平台=%@ id=%@ 时长=%.0fs 进度=%.0fs fee=%ld qqMediaMid=%@",
               name, self.artistName, platform, identity,
               self.duration, self.stateProgress, (long)fee,
               qqMediaMid ? @"有" : @"无");
        [self maybeReportStart];
    } else if (self.duration > 0 && self.accumulatedSeconds >= self.duration - 2
               && self.stateProgress < self.duration / 2) {
        // 单曲循环重播：身份不变但进度回落且上一遍已听满，结算并开新会话。
        [self settleCurrentSegmentFinal:YES completed:YES];
        self.accumulatedSeconds = 0;
        self.reportedSeconds = 0;
        self.startReported = NO;
        self.sessionClosed = NO;
        self.anchorUptime = self.playing ? NSProcessInfo.processInfo.systemUptime : 0;
        CDTLog(@"[state] 单曲循环重播 %@ id=%@", name, identity);
        [self maybeReportStart];
    }
}

// JSON 值转非空字符串：字符串原样，数字转十进制，其余 nil。
- (NSString *)stringValue:(id)value {
    if ([value isKindOfClass:[NSString class]] && [(NSString *)value length] > 0) return value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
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

#pragma mark - 凭证现读（值只进请求，绝不进日志）

- (NSString *)keychainService {
    NSString *bundleID = NSBundle.mainBundle.bundleIdentifier ?: @"";
    NSString *namespace = [bundleID hasPrefix:@"wow.caicai.coda.dev"]
        ? @"wow.caicai.coda.dev" : @"wow.caicai.coda";
    return [namespace stringByAppendingString:@".music-accounts"];
}

// 每次上报现读宿主 Keychain，宿主续期回写后自动跟上；读不到返回 nil。
- (NSDictionary<NSString *, NSString *> *)credentialsForProvider:(NSString *)provider {
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: [self keychainService],
        (__bridge id)kSecAttrAccount: @"music.savedAccounts.v1",
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
    };
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status != errSecSuccess || !result) return nil;
    NSData *data = (__bridge_transfer NSData *)result;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![parsed isKindOfClass:[NSArray class]]) return nil;
    for (id entry in (NSArray *)parsed) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *account = entry;
        if (![account[@"provider"] isEqual:provider]) continue;
        NSDictionary *credentials = [account[@"credentials"] isKindOfClass:[NSDictionary class]]
            ? account[@"credentials"] : nil;
        if (!credentials) return nil;
        NSMutableDictionary<NSString *, NSString *> *strings = [NSMutableDictionary dictionary];
        for (id key in credentials) {
            NSString *value = [self stringValue:credentials[key]];
            if ([key isKindOfClass:[NSString class]] && value) strings[key] = value;
        }
        return strings;
    }
    return nil;
}

#pragma mark - NCBL 段会计

- (void)accumulateListening {
    if (self.anchorUptime > 0) {
        self.accumulatedSeconds += MAX(0, NSProcessInfo.processInfo.systemUptime - self.anchorUptime);
        self.anchorUptime = self.playing ? NSProcessInfo.processInfo.systemUptime : 0;
    }
}

// 播放中且当前曲为网易云原生身份时发 _plv（每曲一次；失败不重试，
// 与 Cyanic 一致：传输失败可能已落服务端，_pld 仍照发）。
- (void)maybeReportStart {
    if (!self.playing || self.startReported || self.sessionClosed) return;
    if (![self.platform isEqualToString:@"netease"] || self.neteaseTrackID <= 0) return;
    self.startReported = YES;
    NSDictionary *song = [self currentSongPayload];
    [self uploadNCBLAction:@"_plv" song:song playedSeconds:-1 interrupted:NO
                completion:^(BOOL accepted, NSString *reason) {
        CDTLog(@"[ncbl] _plv %@ trackID=%@ %@",
               accepted ? @"已接收" : @"失败", song[@"trackID"], reason ?: @"");
        self.lastNCBLResult = [NSString stringWithFormat:@"_plv %@",
                               accepted ? @"已接收" : (reason ?: @"失败")];
    }];
}

- (NSDictionary *)currentSongPayload {
    return @{
        @"trackID": @(self.neteaseTrackID),
        @"sourceID": @(self.neteaseAlbumID),
        @"duration": @(MAX(0, (NSInteger)llround(self.duration))),
        @"fee": @(self.trackFee),
    };
}

// 结算当前曲未报段：final=切歌/终局，completed=播完（playend）。
// 口径同 Cyanic：interrupt 段 <5s 不报（误触），播完尾段 ≥1s 报；
// 累计以曲长封顶；每日 24h 上限截断。结算段先入待补队列落盘再发，
// 发送成功才出队，进程被杀/断网不丢段。
- (void)settleCurrentSegmentFinal:(BOOL)final completed:(BOOL)completed {
    [self accumulateListening];
    if (self.sessionClosed) return;
    if (![self.platform isEqualToString:@"netease"] || self.neteaseTrackID <= 0) {
        if (final) self.sessionClosed = YES;
        return;
    }
    NSInteger cap = self.duration > 0 ? (NSInteger)llround(self.duration) : NSIntegerMax;
    NSInteger cappedPlayed = MIN((NSInteger)self.accumulatedSeconds, cap);
    NSInteger segment = cappedPlayed - self.reportedSeconds;
    NSInteger minimum = completed ? 1 : 5;
    if (segment < minimum || cappedPlayed >= 3 * 3600) {
        if (final) self.sessionClosed = YES;
        return;
    }
    NSInteger allowance = 24 * 3600 - [self dailyReportedSeconds];
    if (allowance <= 0) {
        CDTLog(@"[ncbl] 今日上报已达 24 小时上限，跳过本段 trackID=%lld segment=%ld",
               self.neteaseTrackID, (long)segment);
        self.reportedSeconds += segment;
        if (final) self.sessionClosed = YES;
        return;
    }
    NSInteger reportSegment = MIN(segment, allowance);
    NSMutableDictionary *pending = [[self currentSongPayload] mutableCopy];
    pending[@"seconds"] = @(reportSegment);
    pending[@"interrupted"] = @(!completed);
    pending[@"queuedAt"] = @((long long)NSDate.date.timeIntervalSince1970);
    [self enqueuePendingSegment:pending];
    CDTLog(@"[ncbl] 结算入队 trackID=%lld 本段=%lds 此前已报=%lds 曲长=%.0fs %@",
           self.neteaseTrackID, (long)reportSegment, (long)self.reportedSeconds,
           self.duration, completed ? @"playend" : @"interrupt");
    self.reportedSeconds += segment;
    if (final) self.sessionClosed = YES;
    [self flushPendingSegments];
}

- (NSString *)dailyDateKey {
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateFormat = @"yyyy-M-d";
    formatter.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    return [formatter stringFromDate:[NSDate date]];
}

- (NSInteger)dailyReportedSeconds {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![[defaults stringForKey:@"cdt.ncblDailyDate"] isEqualToString:[self dailyDateKey]]) return 0;
    return [defaults integerForKey:@"cdt.ncblDailySeconds"];
}

- (void)addDailyReportedSeconds:(NSInteger)seconds {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:[self dailyDateKey] forKey:@"cdt.ncblDailyDate"];
    [defaults setInteger:[self dailyReportedSeconds] + seconds forKey:@"cdt.ncblDailySeconds"];
}

#pragma mark - NCBL 待补队列（落盘）

- (NSString *)pendingPath {
    return [CDTLogDirectory() stringByAppendingPathComponent:@"pending-ncbl.json"];
}

- (NSMutableArray<NSDictionary *> *)pendingSegments {
    NSData *data = [NSData dataWithContentsOfFile:[self pendingPath]];
    if (!data.length) return [NSMutableArray array];
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![parsed isKindOfClass:[NSArray class]]) return [NSMutableArray array];
    NSMutableArray<NSDictionary *> *segments = [NSMutableArray array];
    for (id entry in (NSArray *)parsed) {
        if ([entry isKindOfClass:[NSDictionary class]]) [segments addObject:entry];
    }
    return segments;
}

- (void)savePendingSegments:(NSArray<NSDictionary *> *)segments {
    NSData *data = [NSJSONSerialization dataWithJSONObject:segments options:0 error:nil];
    [data writeToFile:[self pendingPath] atomically:YES];
}

- (void)enqueuePendingSegment:(NSDictionary *)segment {
    NSMutableArray<NSDictionary *> *segments = [self pendingSegments];
    [segments addObject:segment];
    if (segments.count > 50) { // 长断网封顶，丢最旧（与 Cyanic 队列封顶同理）
        [segments removeObjectsInRange:NSMakeRange(0, segments.count - 50)];
    }
    [self savePendingSegments:segments];
}

// 串行补发：成功出队并计入今日额度；失败停在本段，下次触发再试
// （结算/boot/回前台触发），不盲目连环重试。
- (void)flushPendingSegments {
    if (self.flushingPending) return;
    NSMutableArray<NSDictionary *> *segments = [self pendingSegments];
    if (!segments.count) return;
    self.flushingPending = YES;
    NSDictionary *segment = segments.firstObject;
    [self uploadNCBLAction:@"_pld" song:segment
             playedSeconds:[segment[@"seconds"] integerValue]
               interrupted:[segment[@"interrupted"] boolValue]
                completion:^(BOOL accepted, NSString *reason) {
        self.flushingPending = NO;
        if (accepted) {
            NSMutableArray<NSDictionary *> *rest = [self pendingSegments];
            if (rest.count) [rest removeObjectAtIndex:0];
            [self savePendingSegments:rest];
            [self addDailyReportedSeconds:[segment[@"seconds"] integerValue]];
            CDTLog(@"[ncbl] _pld 已接收 trackID=%@ seconds=%@ 待补剩 %lu",
                   segment[@"trackID"], segment[@"seconds"], (unsigned long)rest.count);
            self.lastNCBLResult = [NSString stringWithFormat:@"_pld 已接收 %@s", segment[@"seconds"]];
            [self flushPendingSegments];
        } else {
            CDTLog(@"[ncbl] _pld 失败留队 trackID=%@ seconds=%@ 原因=%@",
                   segment[@"trackID"], segment[@"seconds"], reason ?: @"未知");
            self.lastNCBLResult = [NSString stringWithFormat:@"_pld 失败：%@", reason ?: @"未知"];
        }
    }];
}

#pragma mark - NCBL 线缆层（移植 Cyanic NeteaseNCBL.swift）

// 桌面端画像常量与 Cyanic DesktopProfile 一致；合成设备身份持久化，
// 与 Cyanic 同理：每次冷启动换 deviceId 本身就是风控信号。
- (NSString *)persistedSyntheticValueForKey:(NSString *)key generator:(NSString * (^)(void))generator {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *existing = [defaults stringForKey:key];
    if (existing.length) return existing;
    NSString *value = generator();
    [defaults setObject:value forKey:key];
    return value;
}

- (NSString *)randomHex:(NSUInteger)byteCount uppercase:(BOOL)uppercase {
    NSData *data = CDTRandomData(byteCount);
    const uint8_t *bytes = data.bytes;
    NSMutableString *hex = [NSMutableString stringWithCapacity:byteCount * 2];
    for (NSUInteger i = 0; i < byteCount; i++) {
        [hex appendFormat:uppercase ? @"%02X" : @"%02x", bytes[i]];
    }
    return hex;
}

// 有序桌面 cookie 对；无 MUSIC_U（未登录）返回 nil。宿主凭证只有
// MUSIC_U/__csrf/userid，设备字段走合成身份（Cyanic jar 缺字段时同款兜底）。
- (NSArray<NSArray<NSString *> *> *)desktopCookiePairs {
    NSDictionary<NSString *, NSString *> *credentials = [self credentialsForProvider:@"netease"];
    NSString *musicU = credentials[@"MUSIC_U"];
    if (!musicU.length) return nil;
    NSString *deviceID = [self persistedSyntheticValueForKey:@"cdt.ncblDeviceID" generator:^NSString * {
        return [self randomHex:26 uppercase:YES];
    }];
    NSString *wnmcid = [self persistedSyntheticValueForKey:@"cdt.ncblWNMCID" generator:^NSString * {
        NSMutableString *prefix = [NSMutableString string];
        const char *letters = "abcdefghijklmnopqrstuvwxyz";
        NSData *random = CDTRandomData(6);
        const uint8_t *bytes = random.bytes;
        for (int i = 0; i < 6; i++) [prefix appendFormat:@"%c", letters[bytes[i] % 26]];
        long long ms = (long long)(NSDate.date.timeIntervalSince1970 * 1000);
        return [NSString stringWithFormat:@"%@.%lld.01.0", prefix, ms];
    }];
    NSString *nmtid = [self persistedSyntheticValueForKey:@"cdt.ncblNMTID" generator:^NSString * {
        return [self randomHex:16 uppercase:NO];
    }];
    NSString *nuid = [self persistedSyntheticValueForKey:@"cdt.ncblNuid" generator:^NSString * {
        return [self randomHex:32 uppercase:NO];
    }];
    long long ms = (long long)(NSDate.date.timeIntervalSince1970 * 1000);
    return @[
        @[@"JSESSIONID-WYYY", @""],
        @[@"MUSIC_U", musicU],
        @[@"NMTID", nmtid],
        @[@"WEVNSM", @"1.0.0"],
        @[@"WNMCID", wnmcid],
        @[@"__csrf", credentials[@"__csrf"] ?: @""],
        @[@"__remember_me", @"true"],
        @[@"_iuqxldmzr_", @"33"],
        @[@"_ntes_nnid", [NSString stringWithFormat:@"%@,%lld", nuid, ms]],
        @[@"_ntes_nuid", nuid],
        @[@"appver", @"3.1.35.205293"],
        @[@"channel", @"netease"],
        @[@"clientSign", @"18:C0:4D:B9:8F:FE@@@453832335F384641365F424635335F303030315F303031425F343434415F343643365F333638332@@@@@@6ff673ef74955b38bce2fa8562d95c976ed4758b1227c4e9ee345987cee17bc9"],
        @[@"deviceId", deviceID],
        @[@"mode", @""],
        @[@"ntes_kaola_ad", @"1"],
        @[@"os", @"pc"],
        @[@"osver", @"Microsoft-Windows-10-Professional-build-19045-64bit"],
    ];
}

- (NSDictionary *)ncblRecordDataForAction:(NSString *)action
                                     song:(NSDictionary *)song
                            playedSeconds:(NSInteger)playedSeconds
                              interrupted:(BOOL)interrupted {
    long long now = (long long)(NSDate.date.timeIntervalSince1970 * 1000);
    NSString *trackID = [song[@"trackID"] stringValue];
    NSString *sourceID = [song[@"sourceID"] stringValue];
    NSInteger duration = [song[@"duration"] integerValue];
    NSInteger fee = [song[@"fee"] integerValue];
    // 实际流音质在状态文件里没有，固定 exhigh/320（Cyanic 用实际档；
    // 此处为已知近似，时长入账不依赖该字段，波4 对数时复核）。
    if ([action isEqualToString:@"_plv"]) {
        NSString *addRefer = [NSString stringWithFormat:
            @"[F:63][%lld#933#3.1.35#205293#c9156c3][e][2][23][cell_pc_songlist_song:2|page_pc_songlist_songflow|page_mine_like_music][%@:song:x:x|:::|%@:list::]",
            now, trackID, sourceID];
        return @{
            @"mode": @"circulation", @"download": @0, @"alg": @"", @"status": @"front",
            @"id": trackID, @"bitrate": @320, @"type": @"song", @"is_listentogether": @0,
            @"source": @"list", @"is_heart": @0, @"resource_ratio": @"",
            @"resource_time": @(duration), @"musiceffect_id": @"", @"app_mode": @2,
            @"bitrate_level": @"exhigh", @"_addrefer": addRefer,
            @"_multirefers": @[
                @"[F:26][s][18][_ai]", @"[F:26][s][12][_ai]",
                [NSString stringWithFormat:@"[F:63][%lld#933#3.1.35#205293#c9156c3][e][2][8][cell_pc_main_tab_entrance:6|page_pc_main_tab][我喜欢的音乐:spm::|:::]", now],
                @"[F:26][s][5][_ai]", @"[F:26][s][0][_ai]",
            ],
            @"vipType": @"0", @"fee": @(fee), @"file": @4, @"rightSource": @0,
            @"sourceId": sourceID, @"sourcetype": @"track", @"libra_abt": @"",
            @"channel": @"netease", @"curStartChannel": @"",
        };
    }
    NSInteger played = MAX(0, MIN(playedSeconds, MAX(duration, 0)));
    NSString *addRefer = [NSString stringWithFormat:
        @"[F:63][%lld#616#3.1.35#205293#c9156c3][e][2][92][btn_pc_cover_play|cell_pc_songlist_song:6|page_pc_songlist_songflow|page_mine_like_music][:::|%@:song:x:x|:::|%@:list::]",
        now, trackID, sourceID];
    return @{
        @"mode": @"circulation", @"download": @0, @"alg": @"", @"status": @"front",
        @"id": trackID, @"time": @(played), @"type": @"song", @"is_listentogether": @0,
        @"source": @"list", @"is_heart": @0, @"realtime": @(played),
        @"resource_ratio": @"", @"resource_time": @(duration),
        @"musiceffect_id": @"1001", @"app_mode": @1, @"lyriceffect": @"default",
        @"displayMode": @"classic", @"bitrate": @320, @"bitrate_level": @"exhigh",
        @"_addrefer": addRefer,
        @"_multirefers": @[
            @"[F:26][s][87][_ai]", @"[F:26][s][81][_ai]", @"[F:26][s][75][_ai]",
            @"[F:26][s][69][_ai]", @"[F:26][s][63][_ai]",
        ],
        @"vipType": @"0", @"fee": @(fee), @"file": @4, @"rightSource": @0,
        @"sourceId": sourceID, @"sourcetype": @"track",
        @"end": interrupted ? @"interrupt" : @"playend", @"libra_abt": @"",
        @"channel": @"netease", @"curStartChannel": @"",
    };
}

- (void)uploadNCBLAction:(NSString *)action
                    song:(NSDictionary *)song
           playedSeconds:(NSInteger)playedSeconds
             interrupted:(BOOL)interrupted
              completion:(void (^)(BOOL accepted, NSString *reason))completion {
    NSArray<NSArray<NSString *> *> *pairs = [self desktopCookiePairs];
    if (!pairs) {
        completion(NO, @"未登录（无 MUSIC_U）");
        return;
    }
    NSMutableDictionary *metaObject = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *cookieParts = [NSMutableArray array];
    for (NSArray<NSString *> *pair in pairs) {
        [cookieParts addObject:[NSString stringWithFormat:@"%@=%@", pair[0], pair[1]]];
        if (![pair[0] isEqualToString:@"__remember_me"]) metaObject[pair[0]] = pair[1];
    }
    NSData *meta = [NSJSONSerialization dataWithJSONObject:metaObject options:0 error:nil];
    if (!meta || meta.length >= 60000) {
        completion(NO, @"meta 组装失败");
        return;
    }
    NSDictionary *recordData = [self ncblRecordDataForAction:action song:song
                                               playedSeconds:playedSeconds
                                                 interrupted:interrupted];
    NSData *recordJSON = [NSJSONSerialization dataWithJSONObject:recordData options:0 error:nil];
    NSString *record = [NSString stringWithFormat:@"%lld\001%@\001%@",
        (long long)NSDate.date.timeIntervalSince1970, action,
        [[NSString alloc] initWithData:recordJSON encoding:NSUTF8StringEncoding] ?: @"{}"];
    NSData *payload = CDTNCBLEncrypt(meta, [record dataUsingEncoding:NSUTF8StringEncoding]);

    NSString *boundary = [NSUUID.UUID.UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""];
    uint32_t randomSuffix = 0;
    SecRandomCopyBytes(kSecRandomDefault, sizeof(randomSuffix), &randomSuffix);
    NSString *fileName = [NSString stringWithFormat:@"op_%u_0_%u",
        10000 + (randomSuffix % 90000), randomSuffix ? randomSuffix : 1];
    NSMutableData *body = [NSMutableData data];
    [body appendData:[[NSString stringWithFormat:@"--%@\r\n", boundary] dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:[[NSString stringWithFormat:
        @"Content-Disposition: form-data; name=\"file\"; filename=\"%@\"\r\n", fileName]
        dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:[@"Content-Type: multipart/form-data\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:payload];
    [body appendData:[[NSString stringWithFormat:@"\r\n--%@--\r\n", boundary] dataUsingEncoding:NSUTF8StringEncoding]];

    [self postNCBLBody:body boundary:boundary cookieHeader:[cookieParts componentsJoinedByString:@"; "]
              fileName:fileName hostIndex:0 completion:completion];
}

// 主机顺序与 Cyanic 一致：clientlog3 主、music.163.com 兜底；只有连接
// 建立期失败（TLS/DNS/连不上）才切兜底，中途失败可能已送达，不重发。
- (void)postNCBLBody:(NSData *)body
            boundary:(NSString *)boundary
        cookieHeader:(NSString *)cookieHeader
            fileName:(NSString *)fileName
           hostIndex:(NSUInteger)hostIndex
          completion:(void (^)(BOOL accepted, NSString *reason))completion {
    NSArray<NSString *> *hosts = @[@"https://clientlog3.music.163.com", @"https://music.163.com"];
    NSURL *url = [NSURL URLWithString:
        [NSString stringWithFormat:@"%@/api/clientlog/encrypt/upload?multiupload=true", hosts[hostIndex]]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    request.HTTPShouldHandleCookies = NO;
    [request setValue:[NSString stringWithFormat:@"multipart/form-data; boundary=%@", boundary]
        forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"https://music.163.com/di" forHTTPHeaderField:@"Referer"];
    [request setValue:@"Mozilla/5.0 (Windows NT 10.0; WOW64) AppleWebKit/537.36 (KHTML, like Gecko) Safari/537.36 Chrome/91.0.4472.164 NeteaseMusicDesktop/3.1.35"
        forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"gzip,deflate" forHTTPHeaderField:@"Accept-Encoding"];
    [request setValue:@"zh-CN,zh;q=0.8" forHTTPHeaderField:@"Accept-Language"];
    [request setValue:cookieHeader forHTTPHeaderField:@"Cookie"];
    request.HTTPBody = body;

    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.HTTPCookieStorage = nil;
    config.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
    config.timeoutIntervalForRequest = 15;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config];
    __weak CDTObserver *weakSelf = self;
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [session finishTasksAndInvalidate];
            if (error) {
                BOOL connectFailure = [error.domain isEqualToString:NSURLErrorDomain] &&
                    (error.code == NSURLErrorSecureConnectionFailed ||
                     error.code == NSURLErrorCannotConnectToHost ||
                     error.code == NSURLErrorCannotFindHost ||
                     error.code == NSURLErrorDNSLookupFailed ||
                     error.code == NSURLErrorNotConnectedToInternet);
                if (connectFailure && hostIndex + 1 < hosts.count) {
                    [weakSelf postNCBLBody:body boundary:boundary cookieHeader:cookieHeader
                                  fileName:fileName hostIndex:hostIndex + 1 completion:completion];
                    return;
                }
                completion(NO, [NSString stringWithFormat:@"网络错误 %ld", (long)error.code]);
                return;
            }
            NSInteger status = [(NSHTTPURLResponse *)response statusCode];
            if (status < 200 || status >= 300) {
                completion(NO, [NSString stringWithFormat:@"HTTP %ld", (long)status]);
                return;
            }
            id parsed = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            BOOL accepted = NO;
            if ([parsed isKindOfClass:[NSDictionary class]]) {
                NSDictionary *root = parsed;
                NSDictionary *payloadDict = [root[@"data"] isKindOfClass:[NSDictionary class]]
                    ? root[@"data"] : nil;
                NSArray *files = [payloadDict[@"successfiles"] isKindOfClass:[NSArray class]]
                    ? payloadDict[@"successfiles"] : nil;
                accepted = [root[@"code"] isKindOfClass:[NSNumber class]]
                    && [root[@"code"] integerValue] == 200
                    && [files containsObject:fileName];
            }
            completion(accepted, accepted ? nil : @"服务端未确认接收（successfiles 无此文件）");
        });
    }];
    [task resume];
}

#pragma mark - NowPlaying 边沿

- (void)nowPlayingInfoChanged:(NSDictionary *)info {
    if (!info) {
        if (self.playing) {
            CDTLog(@"[np] nowPlaying 清空");
            self.playing = NO;
            [self accumulateListening];
            [self settleCurrentSegmentFinal:NO completed:NO];
        }
        self.lastNPKey = nil;
        return;
    }
    NSString *title = info[MPMediaItemPropertyTitle];
    NSString *artist = info[MPMediaItemPropertyArtist];
    NSNumber *duration = info[MPMediaItemPropertyPlaybackDuration];
    NSNumber *elapsed = info[MPNowPlayingInfoPropertyElapsedPlaybackTime];
    NSNumber *rate = info[MPNowPlayingInfoPropertyPlaybackRate];
    BOOL playing = rate.doubleValue > 0;
    // 宿主每 0.5s 推一次 nowPlaying（波1 实证刷屏）；只认边沿：
    // 播放/暂停翻转或标题变化才记日志与驱动会计，其余直接丢弃。
    NSString *npKey = [NSString stringWithFormat:@"%@|%@|%d",
                       title ?: @"", artist ?: @"", playing];
    BOOL edge = playing != self.playing;
    BOOL titleChanged = ![npKey isEqualToString:self.lastNPKey];
    if (!edge && !titleChanged) return;
    self.lastNPKey = npKey;
    if (edge && !playing) {
        self.playing = NO;
        [self accumulateListening];
        CDTLog(@"[np] 暂停 %@ — %@ 进度=%.0f", title ?: @"?", artist ?: @"?", elapsed.doubleValue);
        // 暂停结算增量段（会话保持打开，续播继续累计，口径同 Cyanic）。
        [self settleCurrentSegmentFinal:NO completed:NO];
    } else if (edge && playing) {
        self.playing = YES;
        self.anchorUptime = NSProcessInfo.processInfo.systemUptime;
        CDTLog(@"[np] 播放 %@ — %@ 时长=%.0f 进度=%.0f",
               title ?: @"?", artist ?: @"?", duration.doubleValue, elapsed.doubleValue);
        [self maybeReportStart];
    } else if (titleChanged && playing) {
        CDTLog(@"[np] 切歌信号 %@ — %@ 时长=%.0f", title ?: @"?", artist ?: @"?", duration.doubleValue);
    }
    // 切歌后状态文件通常紧随写入；主动 poll 一次对齐身份（身份翻转
    // 时在 parse 里结算上一曲并为新曲发 _plv）。
    [self pollStateFile];
    [self maybeReportStart];
}

#pragma mark - 启动

- (void)start {
    CDTLog(@"[boot] CodaDurationTweak %@ 注入，宿主 %@ %@",
           CDTVersion, NSBundle.mainBundle.bundleIdentifier ?: @"?",
           NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"?");
    [self enumerateCredentials]; // 只 boot 枚举一次（波1 回前台全量枚举刷屏）
    [self pollStateFile];
    [self flushPendingSegments]; // 上次进程留下的待补段先补发
    self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                        target:self
                                                      selector:@selector(pollStateFile)
                                                      userInfo:nil
                                                       repeats:YES];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil
                    usingBlock:^(NSNotification *note) {
                        [[CDTObserver shared] pollStateFile];
                        [[CDTObserver shared] flushPendingSegments];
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
