// CodaDurationTweak — 网易云 + QQ + 汽水三平台时长同步 + 同步开关 + 简易日志
// 0.4.1：汽水最近播放成功判定放宽（code/status_code/err_code 数值或字符串
//        0、success 布尔），失败日志带脱敏响应前 200 字定位返回字段
// 0.4.0：新增汽水音乐时长同步（applog + 最近播放），删汽水探针
//
// 目标：给 Coda 注入后实现同平台听歌时长同步：网易云 NCBL、QQ、汽水。
//   1. swizzle -[MPNowPlayingInfoCenter setNowPlayingInfo:] 拿切歌/播放/暂停边沿；
//   2. 监听 Application Support/Coda/player-state.json 拿准确歌曲 id/平台/进度；
//   3. 读 Keychain music.savedAccounts.v1，凭证现读现用，日志绝不记录凭证值；
//   4. 双指长按（0.8s）任意页面打开状态/日志页（设置页为 SwiftUI hosting
//      controller，类名/标题/无障碍标签判定均不可靠，改手势入口）；
//   5. 网易云曲目走 NCBL `_plv`/`_pld` 上报，QQ 曲目走 imusic_tj 上报
//      （线缆层移植 Cyanic NeteaseNCBL.swift / QQDurationReporter.swift 上报子集，
//      段会计口径同 Cyanic：暂停/切歌结算、误触 <5s 不报、每日 24h 上限、
//      发送前失败进待补队列落盘补发，可能已达服务端者永不重发）；
//   6. 汽水曲目走字节 applog（audio_play / player_metrics progressed /
//      audio_over / audio_finish，协议字段对照 libresoda report.rs 与
//      SodaM play_report.rs 自己实现）+ 最近播放写入；汽水按周结算，
//      applog 实时发、服务端聚合，官方是否计入以周结算对数为准；
//   7. 日志页三开关（网易云/QQ/汽水时长同步，默认开，关则不结算不上报、待补保留）
//      与简易日志模式（默认简易，只显 boot/同步/上报结果/待补）。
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
#import <CommonCrypto/CommonCrypto.h>
#import <CommonCrypto/CommonDigest.h>
#import <compression.h>

static NSString *const CDTVersion = @"0.4.4";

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

// 同步开关与简易日志（NSUserDefaults 持久化，默认开/简易）。
static BOOL CDTBoolDefault(NSString *key, BOOL fallback) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:key];
    return value ? [value boolValue] : fallback;
}
static BOOL CDTNetEaseSyncEnabled(void) { return CDTBoolDefault(@"cdt.neteaseSync", YES); }
static BOOL CDTQQSyncEnabled(void) { return CDTBoolDefault(@"cdt.qqSync", YES); }
static BOOL CDTQishuiSyncEnabled(void) { return CDTBoolDefault(@"cdt.qishuiSync", YES); }
static BOOL CDTSimpleLogEnabled(void) { return CDTBoolDefault(@"cdt.simpleLog", YES); }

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
// QQ 身份与上报状态（mid/mediaMid/songId 来自 pluginData，波2 真机实证）
@property (nonatomic, strong) NSString *qqMid;
@property (nonatomic, strong) NSString *qqMediaMid;
@property (nonatomic, assign) long long qqSongID;
@property (nonatomic, assign) BOOL qqReportedAny; // 本曲已结算过段（首段回写最近播放）
@property (nonatomic, strong) NSString *lastQQResult;
@property (nonatomic, assign) BOOL flushingQQPending;
// 汽水身份与上报状态（trackID 来自 pluginData._id，真机实证）
@property (nonatomic, strong) NSString *qishuiTrackID;
@property (nonatomic, assign) BOOL qishuiProgressReported; // 本曲首次进度已报
@property (nonatomic, strong) NSString *lastQishuiResult;
@property (nonatomic, assign) BOOL flushingQishuiPending;
+ (instancetype)shared;
- (void)start;
- (NSString *)statusSummary;
- (void)recordStatsPlatform:(NSString *)platform seconds:(NSInteger)seconds trackKey:(NSString *)trackKey;
- (NSDictionary *)statsForPlatform:(NSString *)platform;
@end

@interface CDTObserver ()
- (NSString *)stringValue:(id)value;
- (void)maybeReportStart;
- (void)settleCurrentSegmentFinal:(BOOL)final completed:(BOOL)completed;
- (void)flushPendingSegments;
- (NSMutableArray<NSDictionary *> *)pendingSegments;
- (void)settleQQSegmentFinal:(BOOL)final completed:(BOOL)completed;
- (void)flushQQPendingSegments;
- (NSMutableArray<NSDictionary *> *)qqPendingSegments;
- (NSDictionary *)sendQQSegment:(NSDictionary *)segment;
- (void)settleQishuiSegmentFinal:(BOOL)final completed:(BOOL)completed;
- (void)flushQishuiPendingSegments;
- (NSMutableArray<NSDictionary *> *)qishuiPendingSegments;
- (NSDictionary *)sendQishuiSegment:(NSDictionary *)segment;
- (void)enqueueQishuiSegment:(NSDictionary *)segment;
- (NSDictionary *)qqHTTP:(NSURLRequest *)request;
- (NSString *)qqPersisted:(NSString *)key generator:(NSString * (^)(void))generator;
- (NSString *)randomHex:(NSUInteger)byteCount uppercase:(BOOL)uppercase;
- (NSString *)persistedSyntheticValueForKey:(NSString *)key generator:(NSString * (^)(void))generator;
- (NSString *)dailyDateKey;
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
        @"版本 %@\n当前歌曲：%@ — %@\n平台：%@（%@）\n时长 %.0fs，状态文件进度 %.0fs\n播放中：%@\n网易云同步：%@，NCBL 待补 %lu 段，最近结果 %@\nQQ 同步：%@，QQ 待补 %lu 段，最近结果 %@\n汽水同步：%@，汽水待补 %lu 段，最近结果 %@\n凭证枚举：\n%@",
        CDTVersion,
        self.trackName ?: @"（无）", self.artistName ?: @"",
        self.platform ?: @"（未知）", self.identityKey ?: @"（无）",
        self.duration, self.stateProgress,
        self.playing ? @"是" : @"否",
        CDTNetEaseSyncEnabled() ? @"开" : @"关",
        (unsigned long)[self pendingSegments].count,
        self.lastNCBLResult ?: @"（暂无）",
        CDTQQSyncEnabled() ? @"开" : @"关",
        (unsigned long)[self qqPendingSegments].count,
        self.lastQQResult ?: @"（暂无）",
        CDTQishuiSyncEnabled() ? @"开" : @"关",
        (unsigned long)[self qishuiPendingSegments].count,
        self.lastQishuiResult ?: @"（暂无）",
        self.credentialSummary.count ? [self.credentialSummary componentsJoinedByString:@"\n"] : @"（未枚举到）"];
}

// 本机累计统计（0.4.2 起记，旧数据没有不编）：每平台累计秒数/歌曲数
// （按 trackKey 去重）/最近上报时间，落 NSUserDefaults。
- (void)recordStatsPlatform:(NSString *)platform seconds:(NSInteger)seconds trackKey:(NSString *)trackKey {
    if (seconds <= 0) return;
    @synchronized (self) {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        NSString *prefix = [NSString stringWithFormat:@"cdt.stats.%@.", platform];
        [defaults setInteger:[defaults integerForKey:[prefix stringByAppendingString:@"seconds"]] + seconds
                      forKey:[prefix stringByAppendingString:@"seconds"]];
        if (trackKey.length) {
            NSMutableArray<NSString *> *seen = [[defaults arrayForKey:[prefix stringByAppendingString:@"seen"]] mutableCopy]
                ?: [NSMutableArray array];
            if (![seen containsObject:trackKey]) {
                [seen addObject:trackKey];
                if (seen.count > 5000) [seen removeObjectsInRange:NSMakeRange(0, seen.count - 5000)];
                [defaults setObject:seen forKey:[prefix stringByAppendingString:@"seen"]];
                [defaults setInteger:[defaults integerForKey:[prefix stringByAppendingString:@"songs"]] + 1
                              forKey:[prefix stringByAppendingString:@"songs"]];
            }
        }
        NSString *today = [self dailyDateKey];
        BOOL sameDay = [[defaults stringForKey:[prefix stringByAppendingString:@"todayDate"]] isEqualToString:today];
        [defaults setObject:today forKey:[prefix stringByAppendingString:@"todayDate"]];
        [defaults setInteger:(sameDay ? [defaults integerForKey:[prefix stringByAppendingString:@"todaySeconds"]] : 0) + seconds
                      forKey:[prefix stringByAppendingString:@"todaySeconds"]];
        [defaults setDouble:NSDate.date.timeIntervalSince1970
                     forKey:[prefix stringByAppendingString:@"lastAt"]];
    }
}

- (NSDictionary *)statsForPlatform:(NSString *)platform {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *prefix = [NSString stringWithFormat:@"cdt.stats.%@.", platform];
    BOOL sameDay = [[defaults stringForKey:[prefix stringByAppendingString:@"todayDate"]] isEqualToString:[self dailyDateKey]];
    return @{@"seconds": @([defaults integerForKey:[prefix stringByAppendingString:@"seconds"]]),
             @"todaySeconds": @(sameDay ? [defaults integerForKey:[prefix stringByAppendingString:@"todaySeconds"]] : 0),
             @"songs": @([defaults integerForKey:[prefix stringByAppendingString:@"songs"]]),
             @"lastAt": @([defaults doubleForKey:[prefix stringByAppendingString:@"lastAt"]])};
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
    id handle = nil;
    long long neteaseTrackID = 0;
    if (!platformSong) {
        platform = @"netease";
        neteaseTrackID = [track[@"id"] isKindOfClass:[NSNumber class]] ? [track[@"id"] longLongValue] : 0;
        identity = [NSString stringWithFormat:@"netease:%lld", neteaseTrackID];
    } else {
        platform = [platformSong[@"source"] isKindOfClass:[NSString class]] ? platformSong[@"source"] : @"unknown";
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
    NSString *qqMid = [platform isEqualToString:@"qq"] ? [self stringValue:handle] : nil;
    long long qqSongID = [[self stringValue:pluginData[@"qqSongId"]] longLongValue];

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
        self.qqMid = qqMid;
        self.qqMediaMid = qqMediaMid;
        self.qqSongID = qqSongID;
        self.qqReportedAny = NO;
        self.qishuiTrackID = [platform isEqualToString:@"qishui"]
            ? [self stringValue:handle] : nil;
        self.qishuiProgressReported = NO;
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
        self.qqReportedAny = NO;
        self.qishuiProgressReported = NO;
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
    if (!self.playing || self.sessionClosed) return;
    if ([self.platform isEqualToString:@"qishui"]) {
        if (!CDTQishuiSyncEnabled() || !self.qishuiTrackID.length) return;
        if (!self.startReported) {
            self.startReported = YES;
            [self enqueueQishuiSegment:@{
                @"kind": @"start", @"trackID": self.qishuiTrackID,
                @"duration": @(MAX(0, (NSInteger)llround(self.duration))),
            }];
            CDTLog(@"[qishui] 开播入队 trackID=%@", self.qishuiTrackID);
        }
        // 首次进度（官方 progressed，进度 >0.5s 只报一次）。
        if (!self.qishuiProgressReported && self.stateProgress > 0.5) {
            self.qishuiProgressReported = YES;
            [self enqueueQishuiSegment:@{
                @"kind": @"progress", @"trackID": self.qishuiTrackID,
                @"progress": @(self.stateProgress),
                @"duration": @(MAX(0, (NSInteger)llround(self.duration))),
            }];
        }
        [self flushQishuiPendingSegments];
        return;
    }
    if (self.startReported) return;
    if (!CDTNetEaseSyncEnabled()) return;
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
    if ([self.platform isEqualToString:@"qq"]) {
        [self settleQQSegmentFinal:final completed:completed];
        return;
    }
    if ([self.platform isEqualToString:@"qishui"]) {
        [self settleQishuiSegmentFinal:final completed:completed];
        return;
    }
    if (!CDTNetEaseSyncEnabled()) { // 关同步：不结算不上报，已入队待补保留
        if (final) self.sessionClosed = YES;
        return;
    }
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
    if (!CDTNetEaseSyncEnabled()) return; // 关同步暂停补发，待补保留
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
            [self recordStatsPlatform:@"netease" seconds:[segment[@"seconds"] integerValue]
                             trackKey:[NSString stringWithFormat:@"%@", segment[@"trackID"]]];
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

#pragma mark - QQ 段会计与待补队列（移植 Cyanic QQDurationReporter 上报子集）
//
// 口径与 NCBL 段会计一致（暂停结算增量、切歌结算余量、interrupt <5s 不报、
// 曲长封顶、每日 24h 上限）。发送链：凭证现读 → QIMEI 设备引导 → 会话过期
// 探针 → GetSession → 身份解析（mid→数字 songId/mediaMid）→ vkey 补取 →
// imusic_tj XML 上报 → 首段回写最近播放。不可重发原则同 Cyanic：只有发送前
// 失败（凭证不可用/探针过期/GetSession/身份解析）进待补；可能已达服务端
// （rejected/uncertain/accepted）与无 vkey（skipped）终局丢弃。attempted 先
// 落盘后发送，进程发送中死亡的段重启直接丢弃。插件不能强制续期：探针过期
// 拦住入待补，等宿主续期后补发（与 Cyanic 唯一能力差）。

- (NSString *)qqPendingPath {
    return [CDTLogDirectory() stringByAppendingPathComponent:@"pending-qq.json"];
}

- (NSMutableArray<NSDictionary *> *)qqPendingSegments {
    NSData *data = [NSData dataWithContentsOfFile:[self qqPendingPath]];
    if (!data.length) return [NSMutableArray array];
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![parsed isKindOfClass:[NSArray class]]) return [NSMutableArray array];
    NSMutableArray<NSDictionary *> *segments = [NSMutableArray array];
    for (id entry in (NSArray *)parsed) {
        if ([entry isKindOfClass:[NSDictionary class]]) [segments addObject:entry];
    }
    return segments;
}

- (void)saveQQPendingSegments:(NSArray<NSDictionary *> *)segments {
    NSData *data = [NSJSONSerialization dataWithJSONObject:segments options:0 error:nil];
    [data writeToFile:[self qqPendingPath] atomically:YES];
}

- (NSInteger)qqDailyReportedSeconds {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![[defaults stringForKey:@"cdt.qqDailyDate"] isEqualToString:[self dailyDateKey]]) return 0;
    return [defaults integerForKey:@"cdt.qqDailySeconds"];
}

- (void)addQQDailyReportedSeconds:(NSInteger)seconds {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:[self dailyDateKey] forKey:@"cdt.qqDailyDate"];
    [defaults setInteger:[self qqDailyReportedSeconds] + seconds forKey:@"cdt.qqDailySeconds"];
}

- (void)settleQQSegmentFinal:(BOOL)final completed:(BOOL)completed {
    if (!CDTQQSyncEnabled()) { // 关同步：不结算不上报，已入队待补保留
        if (final) self.sessionClosed = YES;
        return;
    }
    if (!self.qqMid.length) {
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
    NSInteger allowance = 24 * 3600 - [self qqDailyReportedSeconds];
    if (allowance <= 0) {
        CDTLog(@"[qq] 今日上报已达 24 小时上限，跳过本段 mid=%@ segment=%ld",
               self.qqMid, (long)segment);
        self.reportedSeconds += segment;
        if (final) self.sessionClosed = YES;
        return;
    }
    NSInteger reportSegment = MIN(segment, allowance);
    NSMutableDictionary *pending = [@{
        @"songMid": self.qqMid,
        @"mediaMid": self.qqMediaMid ?: @"",
        @"songID": @(self.qqSongID),
        @"title": self.trackName ?: @"",
        @"artists": self.artistName ?: @"",
        @"durationMS": @(MAX(0, (NSInteger)llround(self.duration * 1000))),
        @"seconds": @(reportSegment),
        @"interrupted": @(!completed),
        @"first": @(!self.qqReportedAny),
        @"queuedAt": @((long long)NSDate.date.timeIntervalSince1970),
        @"attemptCount": @0,
        @"nextAttemptAt": @0,
        @"attempted": @NO,
    } mutableCopy];
    NSMutableArray<NSDictionary *> *segments = [self qqPendingSegments];
    [segments addObject:pending];
    if (segments.count > 100) {
        [segments removeObjectsInRange:NSMakeRange(0, segments.count - 100)];
    }
    [self saveQQPendingSegments:segments];
    CDTLog(@"[qq] 结算入队 mid=%@ 本段=%lds 此前已报=%lds 曲长=%.0fs %@ 待补 %lu 段",
           self.qqMid, (long)reportSegment, (long)self.reportedSeconds,
           self.duration, completed ? @"playend" : @"interrupt",
           (unsigned long)segments.count);
    self.qqReportedAny = YES;
    self.reportedSeconds += segment;
    if (final) self.sessionClosed = YES;
    [self flushQQPendingSegments];
}

// 串行补发（专用队列同步跑发送链）：每轮最多尝试到期前 3 段；
// attempted 先落盘，发送后按结果出队或退避重入队（60s 起翻倍封顶 30min）。
- (void)flushQQPendingSegments {
    if (!CDTQQSyncEnabled()) return; // 关同步暂停补发，待补保留
    if (self.flushingQQPending) return;
    self.flushingQQPending = YES;
    static dispatch_queue_t qqQueue;
    static dispatch_once_t qqOnce;
    dispatch_once(&qqOnce, ^{
        qqQueue = dispatch_queue_create("wow.caicai.coda.durationtweak.qq", DISPATCH_QUEUE_SERIAL);
    });
    dispatch_async(qqQueue, ^{
        // 清理：attempted（发送中死亡）与超 7 天的段直接丢弃永不重发。
        NSMutableArray<NSDictionary *> *segments = [self qqPendingSegments];
        long long now = (long long)NSDate.date.timeIntervalSince1970;
        NSMutableArray<NSDictionary *> *kept = [NSMutableArray array];
        for (NSDictionary *segment in segments) {
            if ([segment[@"attempted"] boolValue]) continue;
            if (now - [segment[@"queuedAt"] longLongValue] > 7 * 24 * 3600) continue;
            [kept addObject:segment];
        }
        if (kept.count != segments.count) [self saveQQPendingSegments:kept];
        NSInteger tried = 0;
        while (tried < 3) {
            if (!CDTQQSyncEnabled()) break;
            segments = [self qqPendingSegments];
            NSInteger index = -1;
            for (NSInteger i = 0; i < (NSInteger)segments.count; i++) {
                if ([segments[i][@"nextAttemptAt"] longLongValue] <= now) { index = i; break; }
            }
            if (index < 0) break;
            NSMutableDictionary *segment = [segments[index] mutableCopy];
            segment[@"attempted"] = @YES;
            segments[index] = segment;
            [self saveQQPendingSegments:segments]; // 先落盘后发送
            tried++;
            NSDictionary *result = [self sendQQSegment:segment];
            NSInteger outcome = [result[@"outcome"] integerValue];
            NSString *reason = result[@"reason"] ?: @"";
            segments = [self qqPendingSegments];
            // 按 queuedAt+songMid+seconds 定位本段（队列可能被新结算追加）
            NSInteger found = -1;
            for (NSInteger i = 0; i < (NSInteger)segments.count; i++) {
                NSDictionary *candidate = segments[i];
                if ([candidate[@"attempted"] boolValue]
                    && [candidate[@"queuedAt"] longLongValue] == [segment[@"queuedAt"] longLongValue]
                    && [candidate[@"songMid"] isEqual:segment[@"songMid"]]
                    && [candidate[@"seconds"] integerValue] == [segment[@"seconds"] integerValue]) {
                    found = i;
                    break;
                }
            }
            if (outcome == 1) { // preSendFailed：退避重入队
                NSInteger attempts = [segment[@"attemptCount"] integerValue] + 1;
                NSInteger delay = MIN(60 * (1 << MIN(attempts - 1, 5)), 1800);
                segment[@"attempted"] = @NO;
                segment[@"attemptCount"] = @(attempts);
                segment[@"nextAttemptAt"] = @(now + delay);
                segment[@"queuedAt"] = @(now);
                if (found >= 0) segments[found] = segment;
                [self saveQQPendingSegments:segments];
                CDTLog(@"[qq] 发送前失败留队 mid=%@ seconds=%@ 原因=%@ 待补剩 %lu，%lds 后重试",
                       segment[@"songMid"], segment[@"seconds"], reason,
                       (unsigned long)segments.count, (long)delay);
                self.lastQQResult = [NSString stringWithFormat:@"待补：%@", reason];
                break; // 本轮停，下次触发再试
            }
            if (found >= 0) [segments removeObjectAtIndex:found];
            [self saveQQPendingSegments:segments];
            if (outcome == 0) {
                [self recordStatsPlatform:@"qq" seconds:[segment[@"seconds"] integerValue]
                                 trackKey:segment[@"songMid"]];
                CDTLog(@"[qq] 已入账确认 mid=%@ seconds=%@ 待补剩 %lu",
                       segment[@"songMid"], segment[@"seconds"], (unsigned long)segments.count);
                self.lastQQResult = [NSString stringWithFormat:@"已入账 %@s", segment[@"seconds"]];
            } else {
                CDTLog(@"[qq] 终局丢弃 mid=%@ seconds=%@ 原因=%@ 待补剩 %lu",
                       segment[@"songMid"], segment[@"seconds"], reason,
                       (unsigned long)segments.count);
                self.lastQQResult = [NSString stringWithFormat:@"丢弃：%@", reason];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ self.flushingQQPending = NO; });
    });
}

#pragma mark - QQ 凭证派生（移植 credentials()，值只进请求不进日志）

- (NSString *)qqUsableID:(NSString *)value {
    NSString *trimmed = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!trimmed.length) return nil;
    if ([trimmed hasPrefix:@"o"]) trimmed = [trimmed substringFromIndex:1];
    if (!trimmed.length) return nil;
    for (NSUInteger i = 0; i < trimmed.length; i++) {
        unichar c = [trimmed characterAtIndex:i];
        if (c < '0' || c > '9') return nil;
    }
    while (trimmed.length > 1 && [trimmed hasPrefix:@"0"]) trimmed = [trimmed substringFromIndex:1];
    return [trimmed isEqualToString:@"0"] ? nil : trimmed;
}

- (NSString *)qqFirstValue:(NSDictionary<NSString *, NSString *> *)map keys:(NSArray<NSString *> *)keys {
    for (NSString *key in keys) {
        NSString *value = map[key];
        if (value.length) return value;
    }
    return nil;
}

// 现读 Keychain qq 凭证并派生 musicID/authst/loginKey/gtkKey/loginType/cookie。
- (NSDictionary *)qqCredentials {
    NSDictionary<NSString *, NSString *> *raw = [self credentialsForProvider:@"qq"];
    if (!raw.count) return nil;
    NSMutableDictionary<NSString *, NSString *> *map = [NSMutableDictionary dictionary];
    for (NSString *key in raw) {
        map[key.lowercaseString] = [raw[key] stringByTrimmingCharactersInSet:
                                    NSCharacterSet.whitespaceCharacterSet];
    }
    NSString *musicID = nil;
    for (NSString *key in @[@"str_musicid", @"qqmusic_uin", @"uin", @"wxuin",
                            @"pt2gguin", @"p_uin", @"loginuin"]) {
        musicID = [self qqUsableID:map[key]];
        if (musicID) break;
    }
    NSString *authst = [self qqFirstValue:map keys:@[@"musickey", @"qqmusic_key", @"qm_keyst",
                                                     @"music_key", @"wxskey", @"wx_skey"]];
    if (!musicID || !authst) return nil;
    NSString *loginKey = [self qqFirstValue:map keys:@[@"qm_keyst", @"qqmusic_key", @"music_key",
                                                       @"wxskey", @"musickey", @"p_skey"]] ?: authst;
    NSString *gtkKey = [self qqFirstValue:map keys:@[@"qqmusic_key", @"qm_keyst", @"wxskey",
                                                     @"p_skey", @"skey"]] ?: @"";
    BOOL wechat = [self qqUsableID:map[@"wxuin"]] != nil || map[@"wxopenid"].length > 0;
    NSInteger loginType = map[@"music_login_type"].integerValue;
    if (!loginType) loginType = map[@"tmelogintype"].integerValue;
    if (!loginType) loginType = wechat ? 1 : 2;
    NSMutableArray<NSString *> *pairs = [NSMutableArray array];
    if (![self qqUsableID:map[@"uin"]] && map[@"wxuin"].length) {
        [pairs addObject:[NSString stringWithFormat:@"uin=%@", map[@"wxuin"]]];
    }
    for (NSString *key in @[@"uin", @"wxuin", @"p_uin", @"wxopenid", @"qm_keyst", @"qqmusic_key",
                            @"music_key", @"wxskey", @"wx_skey", @"musickey", @"p_skey", @"skey",
                            @"pt4_token", @"str_musicid"]) {
        if (map[key].length) [pairs addObject:[NSString stringWithFormat:@"%@=%@", key, map[key]]];
    }
    [pairs addObject:[NSString stringWithFormat:@"tmeLoginType=%ld", (long)loginType]];
    return @{
        @"musicID": musicID, @"authst": authst, @"loginKey": loginKey,
        @"gtkKey": gtkKey, @"loginType": @(loginType),
        @"cookie": [pairs componentsJoinedByString:@"; "],
    };
}

#pragma mark - QQ 设备身份与 QIMEI 引导

- (NSString *)qqPersisted:(NSString *)key generator:(NSString * (^)(void))generator {
    return [self persistedSyntheticValueForKey:[@"cdt.qq." stringByAppendingString:key]
                                     generator:generator];
}

- (NSString *)qqOpenUDID {
    return [self qqPersisted:@"openUDID" generator:^NSString *{
        return [NSUUID.UUID.UUIDString.lowercaseString stringByReplacingOccurrencesOfString:@"-" withString:@""];
    }];
}
- (NSString *)qqAndroidID {
    return [self qqPersisted:@"androidID" generator:^NSString *{ return [self randomHex:8 uppercase:NO]; }];
}
- (NSString *)qqGUID {
    return [self qqPersisted:@"guid" generator:^NSString *{
        return [NSString stringWithFormat:@"%u", 100000000 + arc4random_uniform(900000000)];
    }];
}
- (NSString *)qqROM {
    return [self qqPersisted:@"rom" generator:^NSString *{
        return [NSString stringWithFormat:@"xiaomi/iarim/sagit:10/eomam.200122.001/%u:user/release-keys",
                1000000 + arc4random_uniform(9000000)];
    }];
}
- (NSString *)qqQIMEI {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults doubleForKey:@"cdt.qq.qimeiExpiry"] > NSDate.date.timeIntervalSince1970) {
        return [defaults stringForKey:@"cdt.qq.qimei"] ?: @"";
    }
    return @"";
}
- (NSString *)qqQIMEI36 {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults doubleForKey:@"cdt.qq.qimeiExpiry"] > NSDate.date.timeIntervalSince1970) {
        return [defaults stringForKey:@"cdt.qq.qimei36"] ?: @"";
    }
    return @"";
}

- (NSString *)qqMD5Hex:(NSString *)input uppercase:(BOOL)uppercase {
    NSData *data = [input dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_MD5_DIGEST_LENGTH];
    CC_MD5(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString string];
    for (int i = 0; i < CC_MD5_DIGEST_LENGTH; i++) {
        [hex appendFormat:uppercase ? @"%02X" : @"%02x", digest[i]];
    }
    return hex;
}

// QIMEI 获取失败不阻断上报（comm 中为空串降级，同 Cyanic）。
- (void)qqEnsureQIMEI {
    if ([self qqQIMEI].length) return;
    NSString *appKey = @"0AND0HD6FE4HY80F";
    NSString *key = [self randomHex:8 uppercase:NO];
    NSString *nonce = [self randomHex:8 uppercase:NO];
    long long ts = (long long)NSDate.date.timeIntervalSince1970;
    NSString *imei = [self qqPersisted:@"imei" generator:^NSString *{
        NSMutableString *digits = [NSMutableString string];
        for (int i = 0; i < 15; i++) [digits appendFormat:@"%u", arc4random_uniform(10)];
        return digits;
    }];
    NSString *kernel = [self qqPersisted:@"kernel" generator:^NSString *{
        return [NSString stringWithFormat:@"Linux 5.4.0-54-generic-%@ (android-build@google.com)",
                [self randomHex:4 uppercase:NO]];
    }];
    NSDateFormatter *utc = [[NSDateFormatter alloc] init];
    utc.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    utc.timeZone = [NSTimeZone timeZoneWithName:@"UTC"];
    utc.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    NSString *uptimes = [utc stringFromDate:[NSDate dateWithTimeIntervalSinceNow:-arc4random_uniform(14400)]];
    NSDictionary *reserved = @{
        @"harmony": @"0", @"clone": @"0", @"containe": @"",
        @"oz": @"UhYmelwouA+V2nPWbOvLTgN2/m8jwGB+yUB5v9tysQg=",
        @"oo": @"Xecjt+9S1+f8Pz2VLSxgpw==", @"kelong": @"0", @"uptimes": uptimes,
        @"multiUser": @"0", @"bod": @"Xiaomi", @"dv": @"sagit", @"firstLevel": @"",
        @"manufact": @"Xiaomi", @"name": @"MI 6", @"host": @"se.infra", @"kernel": kernel,
    };
    NSString *reservedJSON = [[NSString alloc] initWithData:
        [NSJSONSerialization dataWithJSONObject:reserved options:0 error:nil]
        encoding:NSUTF8StringEncoding];
    NSDateFormatter *month = [[NSDateFormatter alloc] init];
    month.dateFormat = @"yyyy-MM";
    month.timeZone = [NSTimeZone timeZoneWithName:@"UTC"];
    month.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    NSString *monthPrefix = [month stringFromDate:[NSDate date]];
    NSMutableString *beacon = [NSMutableString string];
    NSSet *dated = [NSSet setWithArray:@[@1, @2, @13, @14, @17, @18, @21, @22,
                                         @25, @26, @29, @30, @33, @34, @37, @38]];
    for (int i = 1; i <= 40; i++) {
        NSString *value;
        if (i == 3) value = @"0000000000000000";
        else if (i == 4) value = [[self randomHex:8 uppercase:NO]
                                  stringByReplacingOccurrencesOfString:@"0" withString:@"1"];
        else if ([dated containsObject:@(i)]) {
            value = [NSString stringWithFormat:@"%@-01%06u.%09u", monthPrefix,
                     arc4random_uniform(1000000), arc4random_uniform(1000000000)];
        } else value = [NSString stringWithFormat:@"%u", arc4random_uniform(10000)];
        [beacon appendFormat:@"k%d:%@;", i, value];
    }
    NSDictionary *payload = @{
        @"androidId": [self qqAndroidID], @"platformId": @1, @"appKey": appKey,
        @"appVersion": @"14.9.0.8", @"beaconIdSrc": beacon, @"brand": @"Xiaomi",
        @"channelId": @"10003505", @"cid": @"", @"imei": imei, @"imsi": @"", @"mac": @"",
        @"model": @"MI 6", @"networkType": @"unknown", @"oaid": @"",
        @"osVersion": @"Android 10,level 29", @"qimei": @"", @"qimei36": @"",
        @"sdkVersion": @"1.2.13.6", @"targetSdkVersion": @"33", @"audit": @"",
        @"userId": @"{}", @"packageId": @"com.tencent.qqmusic", @"deviceType": @"Phone",
        @"sdkName": @"", @"reserved": reservedJSON ?: @"{}",
    };
    NSData *payloadData = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
    NSData *keyData = [key dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *cipher = [NSMutableData dataWithLength:payloadData.length + kCCBlockSizeAES128];
    size_t moved = 0;
    CCCryptorStatus cryptStatus = CCCrypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding,
        keyData.bytes, kCCKeySizeAES128, keyData.bytes,
        payloadData.bytes, payloadData.length, cipher.mutableBytes, cipher.length, &moved);
    if (cryptStatus != kCCSuccess) return;
    cipher.length = moved;
    NSString *params = [cipher base64EncodedStringWithOptions:0];
    // RSA-PKCS1v1.5 包裹 key（公钥为 Cyanic 写死 DER）
    NSData *pubDER = [[NSData alloc] initWithBase64EncodedString:
        @"MIGJAoGBAMQjGDCi61/CgnFwZB552A/sUb2poi5LSrN9HyBaSuRNkozaJYefZqNCkFFmMxKhJ/r4oka9qvY5GEF+kNfJW1kIqmotD4UuSmdwKUpUisHC/o8fJS+4JvSshquaAOfOR9ACpW58S1HriJrMYMpq28n3LoH00xsd10ZIBSZFMKsdAgMBAAE="
        options:0];
    NSDictionary *keyAttrs = @{
        (__bridge id)kSecAttrKeyType: (__bridge id)kSecAttrKeyTypeRSA,
        (__bridge id)kSecAttrKeyClass: (__bridge id)kSecAttrKeyClassPublic,
        (__bridge id)kSecAttrKeySizeInBits: @1024,
    };
    SecKeyRef pubKey = SecKeyCreateWithData((__bridge CFDataRef)pubDER,
                                            (__bridge CFDictionaryRef)keyAttrs, NULL);
    if (!pubKey) return;
    size_t wrappedLength = SecKeyGetBlockSize(pubKey);
    NSMutableData *wrapped = [NSMutableData dataWithLength:wrappedLength];
    OSStatus rsaStatus = SecKeyEncrypt(pubKey, kSecPaddingPKCS1,
                                       keyData.bytes, keyData.length,
                                       wrapped.mutableBytes, &wrappedLength);
    CFRelease(pubKey);
    if (rsaStatus != errSecSuccess) return;
    wrapped.length = wrappedLength;
    NSString *wrappedKey = [wrapped base64EncodedStringWithOptions:0];
    NSString *extra = @"{\"appKey\":\"0AND0HD6FE4HY80F\"}";
    NSString *sign = [self qqMD5Hex:[NSString stringWithFormat:@"%@%@%lld%@ZdJqM15EeO2zWc08%@",
                                     wrappedKey, params, ts * 1000, nonce, extra] uppercase:NO];
    NSDictionary *body = @{@"app": @0, @"os": @1, @"qimeiParams": @{
        @"key": wrappedKey, @"params": params,
        @"time": [NSString stringWithFormat:@"%lld", ts],
        @"nonce": nonce, @"sign": sign, @"extra": extra,
    }};
    NSMutableURLRequest *request = [NSMutableURLRequest
        requestWithURL:[NSURL URLWithString:@"https://api.tencentmusic.com/tme/trpc/proxy"]];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = 20;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"GetQimei" forHTTPHeaderField:@"method"];
    [request setValue:@"trpc.tme_datasvr.qimeiproxy.QimeiProxy" forHTTPHeaderField:@"service"];
    [request setValue:@"qimei_qq_android" forHTTPHeaderField:@"appid"];
    [request setValue:@"QQMusic" forHTTPHeaderField:@"User-Agent"];
    [request setValue:[NSString stringWithFormat:@"%lld", ts] forHTTPHeaderField:@"timestamp"];
    [request setValue:[self qqMD5Hex:[NSString stringWithFormat:
        @"qimei_qq_androidpzAuCmaFAaFaHrdakPjLIEqKrGnSOOvH%lld", ts] uppercase:NO]
        forHTTPHeaderField:@"sign"];
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    NSDictionary *response = [self qqHTTP:request];
    if ([response[@"status"] integerValue] != 200) return;
    id root = [NSJSONSerialization JSONObjectWithData:response[@"data"] options:0 error:nil];
    if (![root isKindOfClass:[NSDictionary class]]) return;
    id dataNode = ((NSDictionary *)root)[@"data"];
    if ([dataNode isKindOfClass:[NSString class]]) {
        dataNode = [NSJSONSerialization JSONObjectWithData:
            [(NSString *)dataNode dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    }
    if ([dataNode isKindOfClass:[NSDictionary class]]
        && [((NSDictionary *)dataNode)[@"data"] isKindOfClass:[NSDictionary class]]) {
        dataNode = ((NSDictionary *)dataNode)[@"data"];
    }
    if (![dataNode isKindOfClass:[NSDictionary class]]) return;
    NSString *q16 = [self stringValue:((NSDictionary *)dataNode)[@"q16"]];
    NSString *q36 = [self stringValue:((NSDictionary *)dataNode)[@"q36"]];
    if (!q16.length || !q36.length) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:q16 forKey:@"cdt.qq.qimei"];
    [defaults setObject:q36 forKey:@"cdt.qq.qimei36"];
    [defaults setDouble:NSDate.date.timeIntervalSince1970 + 86400 forKey:@"cdt.qq.qimeiExpiry"];
    CDTLog(@"[qq] QIMEI 设备引导完成");
}

#pragma mark - QQ HTTP / musicu 通道（同步跑在 QQ 串行队列）

- (NSDictionary *)qqHTTP:(NSURLRequest *)request {
    __block NSData *resultData = nil;
    __block NSInteger status = 0;
    __block NSError *resultError = nil;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    NSURLSessionDataTask *task = [NSURLSession.sharedSession dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            resultData = data;
            status = [(NSHTTPURLResponse *)response statusCode];
            resultError = error;
            dispatch_semaphore_signal(semaphore);
        }];
    [task resume];
    dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, 35 * NSEC_PER_SEC));
    NSMutableDictionary *result = [@{@"status": @(status)} mutableCopy];
    if (resultData) result[@"data"] = resultData;
    if (resultError) result[@"error"] = resultError.localizedDescription ?: @"网络错误";
    return result;
}

- (NSMutableDictionary *)qqDeviceComm {
    NSMutableDictionary *comm = [@{
        @"ct": @11, @"cv": @14090008, @"v": @14090008, @"chid": @"10003505",
        @"tmeAppID": @"qqmusic", @"QIMEI": [self qqQIMEI], @"QIMEI36": [self qqQIMEI36],
        @"OpenUDID": [self qqOpenUDID], @"udid": [self qqOpenUDID], @"OpenUDID2": [self qqOpenUDID],
        @"aid": [self qqAndroidID], @"os_ver": @"10", @"phonetype": @"MI 6",
        @"devicelevel": @29, @"newdevicelevel": @29, @"rom": [self qqROM],
    } mutableCopy];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *uid = [defaults stringForKey:@"cdt.qq.sessionUID"];
    NSString *sid = [defaults stringForKey:@"cdt.qq.sessionSID"];
    if (uid.length) comm[@"uid"] = uid;
    if (sid.length) comm[@"sid"] = sid;
    return comm;
}

// 返回 @{data:字典} 或 @{code:数字, reason:字符串}。
- (NSDictionary *)qqMusicu:(NSString *)module method:(NSString *)method
                     param:(NSDictionary *)param credentials:(NSDictionary *)cred
               includeAuth:(BOOL)includeAuth {
    NSMutableDictionary *comm = [self qqDeviceComm];
    if (includeAuth && cred) {
        comm[@"qq"] = cred[@"musicID"];
        comm[@"authst"] = cred[@"authst"];
        comm[@"tmeLoginType"] = cred[@"loginType"];
    }
    NSDictionary *body = @{@"comm": comm, @"req_0": @{
        @"module": module, @"method": method, @"param": param ?: @{},
    }};
    NSMutableURLRequest *request = [NSMutableURLRequest
        requestWithURL:[NSURL URLWithString:@"https://u.y.qq.com/cgi-bin/musicu.fcg"]];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = 25;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"QQMusic 14090008(android 10)" forHTTPHeaderField:@"User-Agent"];
    if (cred) [request setValue:cred[@"cookie"] forHTTPHeaderField:@"Cookie"];
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    NSDictionary *response = [self qqHTTP:request];
    if (response[@"error"] || ![response[@"data"] length]) {
        return @{@"code": @-1, @"reason": response[@"error"] ?: @"无响应"};
    }
    id root = [NSJSONSerialization JSONObjectWithData:response[@"data"] options:0 error:nil];
    if (![root isKindOfClass:[NSDictionary class]]) return @{@"code": @-2, @"reason": @"响应非 JSON"};
    NSDictionary *rootDict = (NSDictionary *)root;
    NSInteger topCode = [rootDict[@"code"] integerValue];
    if (topCode != 0) return @{@"code": @(topCode), @"reason": @"musicu 顶层 code"};
    NSDictionary *req = [rootDict[@"req_0"] isKindOfClass:[NSDictionary class]] ? rootDict[@"req_0"] : nil;
    if (!req) return @{@"code": @-3, @"reason": @"缺 req_0"};
    NSInteger code = [req[@"code"] integerValue];
    if (code != 0) return @{@"code": @(code), @"reason": @"req_0 code"};
    NSInteger subcode = [req[@"subcode"] integerValue];
    if (subcode != 0) return @{@"code": @(subcode), @"reason": @"req_0 subcode"};
    NSDictionary *data = [req[@"data"] isKindOfClass:[NSDictionary class]] ? req[@"data"] : nil;
    if (!data) return @{@"code": @-4, @"reason": @"缺 data"};
    return @{@"data": data};
}

- (BOOL)qqIsExpiredCode:(NSInteger)code {
    return code == 1000 || code == 4000 || code == 104400 || code == 104401;
}

// GetSession（不带 Cookie）：当日已存 uid/sid 直接复用。
- (NSDictionary *)qqEnsureSession:(NSDictionary *)cred {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *uid = [defaults stringForKey:@"cdt.qq.sessionUID"] ?: @"";
    NSString *sid = [defaults stringForKey:@"cdt.qq.sessionSID"] ?: @"";
    if (uid.length && sid.length
        && [[defaults stringForKey:@"cdt.qq.sessionDay"] isEqualToString:[self dailyDateKey]]) {
        return @{@"uid": uid, @"sid": sid};
    }
    NSDictionary *result = [self qqMusicu:@"music.getSession.session" method:@"GetSession"
        param:@{@"uid": uid, @"vkey": @0, @"caller": uid.length ? @1 : @2}
        credentials:nil includeAuth:NO];
    NSDictionary *sessionData = [result[@"data"] isKindOfClass:[NSDictionary class]]
        ? result[@"data"] : nil;
    NSDictionary *session = [sessionData[@"session"] isKindOfClass:[NSDictionary class]]
        ? sessionData[@"session"] : nil;
    NSString *newUID = [self stringValue:session[@"uid"]];
    NSString *newSID = [self stringValue:session[@"sid"]];
    if (!newUID.length || !newSID.length) return nil;
    [defaults setObject:newUID forKey:@"cdt.qq.sessionUID"];
    [defaults setObject:newSID forKey:@"cdt.qq.sessionSID"];
    [defaults setObject:[self dailyDateKey] forKey:@"cdt.qq.sessionDay"];
    return @{@"uid": newUID, @"sid": newSID};
}

#pragma mark - QQ 身份解析与 vkey

- (void)qqCacheMap:(NSString *)key mapKey:(NSString *)mapKey value:(id)value {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *map = [[defaults dictionaryForKey:key] mutableCopy] ?: [NSMutableDictionary dictionary];
    map[mapKey] = value;
    while (map.count > 200) [map removeObjectForKey:map.allKeys.firstObject];
    [defaults setObject:map forKey:key];
}

// 返回 @{songID, mediaMid} 或 nil（发送前失败）。
- (NSDictionary *)qqResolveIdentity:(NSDictionary *)segment credentials:(NSDictionary *)cred {
    NSString *songMid = segment[@"songMid"];
    long long songID = [segment[@"songID"] longLongValue];
    NSString *mediaMid = segment[@"mediaMid"];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (!songID) {
        songID = [[[defaults dictionaryForKey:@"cdt.qq.songIDs"] objectForKey:songMid] longLongValue];
    }
    if (!mediaMid.length) {
        mediaMid = [[defaults dictionaryForKey:@"cdt.qq.mediaMids"] objectForKey:songMid] ?: @"";
    }
    if (songID > 0 && mediaMid.length) return @{@"songID": @(songID), @"mediaMid": mediaMid};
    NSDictionary *result = [self qqMusicu:@"music.pf_song_detail_svr" method:@"get_song_detail_yqq"
        param:@{@"song_type": @0, @"song_mid": songMid} credentials:cred includeAuth:YES];
    NSDictionary *detailData = [result[@"data"] isKindOfClass:[NSDictionary class]]
        ? result[@"data"] : nil;
    NSDictionary *trackInfo = [detailData[@"track_info"] isKindOfClass:[NSDictionary class]]
        ? detailData[@"track_info"] : nil;
    if (trackInfo) {
        NSString *mid = [self stringValue:trackInfo[@"mid"]];
        if (mid.length && ![mid isEqualToString:songMid]) return nil;
        if (!songID) songID = [trackInfo[@"id"] longLongValue];
        if (!mediaMid.length) {
            NSDictionary *file = [trackInfo[@"file"] isKindOfClass:[NSDictionary class]]
                ? trackInfo[@"file"] : nil;
            mediaMid = [self stringValue:file[@"media_mid"]]
                ?: [self stringValue:file[@"strMediaMid"]]
                ?: [self stringValue:file[@"mediaMid"]]
                ?: [self stringValue:trackInfo[@"strMediaMid"]]
                ?: [self stringValue:trackInfo[@"media_mid"]]
                ?: [self stringValue:trackInfo[@"mediaMid"]] ?: @"";
        }
    }
    if (songID <= 0) return nil;
    [self qqCacheMap:@"cdt.qq.songIDs" mapKey:songMid value:@(songID)];
    if (mediaMid.length) [self qqCacheMap:@"cdt.qq.mediaMids" mapKey:songMid value:mediaMid];
    return @{@"songID": @(songID), @"mediaMid": mediaMid ?: @""};
}

- (NSString *)qqExtractVKey:(NSDictionary *)data {
    NSArray *infos = [data[@"midurlinfo"] isKindOfClass:[NSArray class]] ? data[@"midurlinfo"] : nil;
    for (id entry in infos) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *info = (NSDictionary *)entry;
        NSString *vkey = [self stringValue:info[@"vkey"]];
        if (vkey.length) return vkey;
        NSString *purl = [self stringValue:info[@"purl"]];
        NSRange range = [purl rangeOfString:@"vkey="];
        if (range.location != NSNotFound) {
            NSString *rest = [purl substringFromIndex:range.location + range.length];
            NSString *value = [rest componentsSeparatedByString:@"&"].firstObject;
            if (value.length) return value;
        }
    }
    return nil;
}

// vkey 补取：Web 通道优先，失败走 Android musicu 兜底；无 vkey 返回 nil（段丢弃）。
- (NSString *)qqFetchVKey:(NSString *)songMid mediaMid:(NSString *)mediaMid
              credentials:(NSDictionary *)cred {
    static NSMutableDictionary<NSString *, NSDictionary *> *cache;
    static NSMutableDictionary<NSString *, NSNumber *> *cooldown;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSMutableDictionary dictionary];
        cooldown = [NSMutableDictionary dictionary];
    });
    NSString *cacheKey = [NSString stringWithFormat:@"%@|%@", songMid, mediaMid];
    NSDictionary *cached = cache[cacheKey];
    if (cached && NSDate.date.timeIntervalSince1970 - [cached[@"at"] doubleValue] < 900) {
        return cached[@"vkey"];
    }
    if ([cooldown[cacheKey] doubleValue] > NSDate.date.timeIntervalSince1970) return nil;
    NSString *pref = mediaMid.length ? mediaMid : songMid;
    NSMutableArray<NSString *> *filenames = [NSMutableArray array];
    for (NSArray<NSString *> *pair in @[@[@"M500", @"mp3"], @[@"M800", @"mp3"],
                                        @[@"C400", @"m4a"], @[@"RS02", @"mp3"]]) {
        for (NSString *name in @[
            [NSString stringWithFormat:@"%@%@%@.%@", pair[0], songMid, pref, pair[1]],
            [NSString stringWithFormat:@"%@%@.%@", pair[0], pref, pair[1]],
            [NSString stringWithFormat:@"%@%@%@.%@", pair[0], songMid, songMid, pair[1]],
            [NSString stringWithFormat:@"%@%@.%@", pair[0], songMid, pair[1]],
        ]) {
            if (![filenames containsObject:name]) [filenames addObject:name];
        }
    }
    NSMutableArray<NSString *> *mids = [NSMutableArray array];
    NSMutableArray<NSNumber *> *types = [NSMutableArray array];
    for (NSUInteger i = 0; i < filenames.count; i++) { [mids addObject:songMid]; [types addObject:@0]; }
    NSDictionary *vkeyParam = @{
        @"filename": filenames, @"guid": [self qqGUID], @"songmid": mids,
        @"songtype": types, @"uin": cred[@"musicID"], @"loginflag": @1, @"platform": @"20",
    };
    // g_tk：h=5381; h=h*33+b（回绕）; & 0x7FFFFFFF
    uint32_t hash = 5381;
    NSData *gtkData = [cred[@"gtkKey"] dataUsingEncoding:NSUTF8StringEncoding];
    const uint8_t *bytes = gtkData.bytes;
    for (NSUInteger i = 0; i < gtkData.length; i++) hash = hash * 33 + bytes[i];
    NSInteger gtk = hash & 0x7FFFFFFF;
    NSDictionary *webBody = @{
        @"comm": @{@"uin": @([cred[@"musicID"] longLongValue]), @"format": @"json",
                   @"ct": @19, @"cv": @0, @"g_tk": @(gtk), @"authst": cred[@"loginKey"]},
        @"req": @{@"module": @"CDN.SrfCdnDispatchServer", @"method": @"GetCdnDispatch",
                  @"param": @{@"guid": [self qqGUID], @"calltype": @0, @"userip": @""}},
        @"req_0": @{@"module": @"vkey.GetVkeyServer", @"method": @"CgiGetVkey",
                    @"param": vkeyParam},
    };
    NSString *json = [[NSString alloc] initWithData:
        [NSJSONSerialization dataWithJSONObject:webBody options:0 error:nil]
        encoding:NSUTF8StringEncoding];
    NSString *encoded = [json stringByAddingPercentEncodingWithAllowedCharacters:
                         NSCharacterSet.alphanumericCharacterSet];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:
        @"https://u.y.qq.com/cgi-bin/musicu.fcg?format=json&data=%@", encoded]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 15;
    [request setValue:@"Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:80.0) Gecko/20100101 Firefox/80.0"
        forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"https://y.qq.com/" forHTTPHeaderField:@"Referer"];
    [request setValue:@"https://y.qq.com" forHTTPHeaderField:@"Origin"];
    [request setValue:cred[@"cookie"] forHTTPHeaderField:@"Cookie"];
    NSString *vkey = nil;
    NSDictionary *response = [self qqHTTP:request];
    BOOL transportFailure = response[@"error"] != nil
        || [response[@"status"] integerValue] != 200;
    if (!transportFailure) {
        id root = [NSJSONSerialization JSONObjectWithData:response[@"data"] options:0 error:nil];
        if ([root isKindOfClass:[NSDictionary class]]
            && [((NSDictionary *)root)[@"code"] integerValue] == 0) {
            NSDictionary *req = [((NSDictionary *)root)[@"req_0"] isKindOfClass:[NSDictionary class]]
                ? ((NSDictionary *)root)[@"req_0"] : nil;
            if ([req[@"code"] integerValue] == 0
                && [req[@"data"] isKindOfClass:[NSDictionary class]]) {
                vkey = [self qqExtractVKey:req[@"data"]];
            }
        } else transportFailure = YES;
    }
    if (!vkey) { // Android musicu 兜底
        NSDictionary *result = [self qqMusicu:@"vkey.GetVkeyServer" method:@"CgiGetVkey"
            param:vkeyParam credentials:cred includeAuth:YES];
        if (result[@"data"]) vkey = [self qqExtractVKey:result[@"data"]];
    }
    if (vkey) {
        cache[cacheKey] = @{@"vkey": vkey, @"at": @(NSDate.date.timeIntervalSince1970)};
        if (cache.count > 64) [cache removeAllObjects];
    } else {
        cooldown[cacheKey] = @(NSDate.date.timeIntervalSince1970 + (transportFailure ? 300 : 3600));
    }
    return vkey;
}

#pragma mark - QQ imusic_tj 上报

- (NSString *)qqXMLEscape:(NSString *)value {
    NSString *result = value ?: @"";
    result = [result stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
    result = [result stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
    result = [result stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];
    result = [result stringByReplacingOccurrencesOfString:@"\"" withString:@"&quot;"];
    result = [result stringByReplacingOccurrencesOfString:@"'" withString:@"&apos;"];
    return result;
}

// stored-block gzip（与 Cyanic 手写封装逐字节一致）。
- (NSData *)qqGzipStored:(NSData *)data {
    NSMutableData *out = [NSMutableData data];
    uint8_t header[10] = {0x1f, 0x8b, 0x08, 0, 0, 0, 0, 0, 0, 0x03};
    [out appendBytes:header length:10];
    NSUInteger offset = 0;
    do {
        NSUInteger chunk = MIN(data.length - offset, (NSUInteger)65535);
        BOOL last = offset + chunk >= data.length;
        uint8_t flag = last ? 0x01 : 0x00;
        uint16_t len = (uint16_t)chunk;
        uint16_t nlen = ~len;
        [out appendBytes:&flag length:1];
        [out appendBytes:&len length:2];
        [out appendBytes:&nlen length:2];
        [out appendData:[data subdataWithRange:NSMakeRange(offset, chunk)]];
        offset += chunk;
    } while (offset < data.length);
    uint32_t crc = 0xFFFFFFFF;
    const uint8_t *bytes = data.bytes;
    for (NSUInteger i = 0; i < data.length; i++) {
        crc ^= bytes[i];
        for (int bit = 0; bit < 8; bit++) {
            crc = (crc >> 1) ^ (0xEDB88320 & (uint32_t)(-(int32_t)(crc & 1)));
        }
    }
    crc ^= 0xFFFFFFFF;
    uint32_t size = (uint32_t)(data.length & 0xFFFFFFFF);
    [out appendBytes:&crc length:4];
    [out appendBytes:&size length:4];
    return out;
}

// raw DEFLATE 解压（COMPRESSION_ZLIB 即裸 deflate 流，与 Cyanic inflate 一致）。
- (NSData *)qqInflate:(NSData *)data {
    if (!data.length) return nil;
    NSUInteger capacity = MAX((NSUInteger)65536, data.length * 4);
    for (int attempt = 0; attempt < 4; attempt++) {
        NSMutableData *destination = [NSMutableData dataWithLength:capacity];
        size_t written = compression_decode_buffer(
            destination.mutableBytes, capacity,
            data.bytes, data.length, NULL, COMPRESSION_ZLIB);
        if (written > 0) {
            destination.length = written;
            return destination;
        }
        capacity *= 4;
    }
    return nil;
}

- (NSNumber *)qqJSONCode:(NSData *)data {
    if (!data.length) return nil;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if ([root isKindOfClass:[NSDictionary class]] && ((NSDictionary *)root)[@"code"]) {
        return @([((NSDictionary *)root)[@"code"] integerValue]);
    }
    return nil;
}

// 回执 code 解析（与 Cyanic parseReportCode 逐路一致）：imusic_tj 回执是
// JSON，有时带五字节零前缀 + zlib 包裹。依次试原文/去前导零/首个 { 截取，
// 再试 inflate(去零后) 与 inflate(去零后跳过 2 字节 zlib 头)。
// 波3 真机首段即栽在漏了 inflate 两路（回执不可判读被终局丢弃）。
- (NSNumber *)qqParseReportCode:(NSData *)data {
    if (!data.length) return nil;
    const uint8_t *bytes = data.bytes;
    NSUInteger start = 0;
    while (start < data.length && bytes[start] == 0) start++;
    NSData *stripped = start > 0 && start < data.length
        ? [data subdataWithRange:NSMakeRange(start, data.length - start)] : data;
    NSMutableArray<NSData *> *candidates = [NSMutableArray arrayWithObject:data];
    if (stripped != data) [candidates addObject:stripped];
    const uint8_t *strippedBytes = stripped.bytes;
    for (NSUInteger i = 0; i < stripped.length; i++) {
        if (strippedBytes[i] == '{') {
            [candidates addObject:[stripped subdataWithRange:NSMakeRange(i, stripped.length - i)]];
            break;
        }
    }
    for (NSData *candidate in candidates) {
        NSNumber *code = [self qqJSONCode:candidate];
        if (code) return code;
    }
    NSMutableArray<NSData *> *inflateInputs = [NSMutableArray arrayWithObject:stripped];
    if (stripped.length > 2) {
        [inflateInputs addObject:[stripped subdataWithRange:NSMakeRange(2, stripped.length - 2)]];
    }
    for (NSData *input in inflateInputs) {
        NSNumber *code = [self qqJSONCode:[self qqInflate:input]];
        if (code) return code;
    }
    return nil;
}

// 回执前 64 字节 hex（只回执字节，不含凭证），判读失败时进日志定位形态。
- (NSString *)qqReceiptHex:(NSData *)data {
    NSUInteger count = MIN(data.length, (NSUInteger)64);
    const uint8_t *bytes = data.bytes;
    NSMutableString *hex = [NSMutableString stringWithCapacity:count * 2];
    for (NSUInteger i = 0; i < count; i++) [hex appendFormat:@"%02x", bytes[i]];
    return hex;
}

// outcome: 0 accepted / 1 preSendFailed / 2 rejected / 3 uncertain / 4 skipped
- (NSDictionary *)sendQQSegment:(NSDictionary *)segment {
    NSInteger seconds = [segment[@"seconds"] integerValue];
    if (seconds <= 0) return @{@"outcome": @4, @"reason": @"零秒段"};
    NSInteger allowance = 24 * 3600 - [self qqDailyReportedSeconds];
    if (allowance <= 0) return @{@"outcome": @4, @"reason": @"今日已达 24 小时上限"};
    seconds = MIN(seconds, allowance);
    NSDictionary *cred = [self qqCredentials];
    if (!cred) return @{@"outcome": @1, @"reason": @"QQ 凭证不可用（未登录或 key 缺失）"};
    [self qqEnsureQIMEI];
    // 会话过期探针：过期码拦住入待补（过期时 imusic_tj 回 code=0 却不入账，
    // 2026-12-24 Cyanic 事故）；其他探针失败照常发送。插件不能强制续期。
    NSDictionary *probe = [self qqMusicu:@"music.soundPower.SoundPowerSvr"
        method:@"QueryLevelDetailPage" param:@{} credentials:cred includeAuth:YES];
    if (probe[@"code"] && [self qqIsExpiredCode:[probe[@"code"] integerValue]]) {
        return @{@"outcome": @1, @"reason": @"QQ 会话过期探针拦截，等宿主续期"};
    }
    NSDictionary *session = [self qqEnsureSession:cred];
    if (!session) return @{@"outcome": @1, @"reason": @"GetSession 失败"};
    NSDictionary *identity = [self qqResolveIdentity:segment credentials:cred];
    if (!identity) return @{@"outcome": @1, @"reason": @"歌曲身份解析失败"};
    NSString *songMid = segment[@"songMid"];
    NSString *vkey = [self qqFetchVKey:songMid mediaMid:identity[@"mediaMid"] credentials:cred];
    if (!vkey) return @{@"outcome": @4, @"reason": @"无 vkey"};
    long long optime = (long long)NSDate.date.timeIntervalSince1970;
    NSString *timekey = [self qqMD5Hex:[NSString stringWithFormat:@"%lld%ld%@gk2$Lh-&l4#!4iow",
                                        optime, (long)seconds, cred[@"musicID"]] uppercase:YES];
    NSDictionary *scene = @{
        @"screen_on": @1, @"app_in": @1, @"app_time": @(seconds),
        @"playpage_time": @((NSInteger)(seconds * 0.4)),
        @"tag_id": @10001, @"tag_type": @15, @"start_playtype": @0, @"start_playtime": @0,
    };
    NSString *sceneBase64 = [[NSJSONSerialization dataWithJSONObject:scene options:0 error:nil]
                             base64EncodedStringWithOptions:0];
    NSArray<NSArray<NSString *> *> *commPairs = @[
        @[@"ct", @"11"], @[@"cv", @"14090008"], @[@"v", @"14090008"],
        @[@"chid", @"10003505"], @[@"tmeAppID", @"qqmusic"],
        @[@"QIMEI", [self qqQIMEI]], @[@"QIMEI36", [self qqQIMEI36]],
        @[@"OpenUDID", [self qqOpenUDID]], @[@"udid", [self qqOpenUDID]],
        @[@"OpenUDID2", [self qqOpenUDID]], @[@"aid", [self qqAndroidID]],
        @[@"os_ver", @"10"], @[@"phonetype", @"MI 6"],
        @[@"devicelevel", @"29"], @[@"newdevicelevel", @"29"], @[@"rom", [self qqROM]],
        @[@"guid", [self qqGUID]], @[@"qq", cred[@"musicID"]], @[@"authst", cred[@"authst"]],
        @[@"tmeLoginType", [NSString stringWithFormat:@"%@", cred[@"loginType"]]],
        @[@"uid", session[@"uid"]], @[@"sid", session[@"sid"]],
    ];
    NSString *artists = [segment[@"artists"] stringByReplacingOccurrencesOfString:@" / " withString:@","];
    NSArray<NSArray<NSString *> *> *attrs = @[
        @[@"cmd", @"1"], @[@"optime", [NSString stringWithFormat:@"%lld", optime]],
        @[@"nettype", @"1030"], @[@"QQ", cred[@"musicID"]], @[@"uid", session[@"uid"]],
        @[@"os", @"10"], @[@"model", @"MI 6"], @[@"version", @"14.9.0.8"],
        @[@"songtype", @"1"], @[@"playtype", @"5"], @[@"from", @"8,"],
        @[@"openstore", @"0"], @[@"crytype", @"2"], @[@"paytype", @"1"],
        @[@"hijackflag", @"1001"], @[@"desktoplyric", @"0"], @[@"playdevice", @"0"],
        @[@"playlist_mode", @"0"], @[@"outdev", @"0"], @[@"url", @"16"],
        @[@"playmode", @"1"], @[@"repeat_times", @"-1"], @[@"string25", @"free"],
        @[@"string26", @"n"], @[@"string29", @"0"], @[@"supersound", @"5"],
        @[@"cdn", @""], @[@"cdnip", @""], @[@"hasFirstBuffer", @"3"],
        @[@"filetype", @"4"], @[@"err", @"0"], @[@"time2", @"161"],
        @[@"issoftdecode", @"1"], @[@"component_type", @"-1"], @[@"wait_time", @"325"],
        @[@"player_retry", @"0"],
        @[@"audiotime", [NSString stringWithFormat:@"%@", segment[@"durationMS"]]],
        @[@"timekey", timekey], @[@"co_singer", artists], @[@"vkey", vkey],
        @[@"time", [NSString stringWithFormat:@"%ld", (long)seconds]],
        @[@"play_duration_mi", [NSString stringWithFormat:@"%ld", (long)seconds * 1000]],
        @[@"errcode", @""], @[@"play_speed", @"1.0"], @[@"vip_level", @"69632"],
        @[@"audio_effect", @"0:0"], @[@"string27", sceneBase64],
        @[@"songid", [NSString stringWithFormat:@"%@", identity[@"songID"]]],
        @[@"singerid", @"0"], @[@"fversion", @"0"], @[@"buildver", @"1"],
    ];
    NSMutableString *xml = [NSMutableString stringWithString:
        @"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\r\n<root>\r\n"];
    for (NSArray<NSString *> *pair in commPairs) {
        [xml appendFormat:@"    <%@>%@</%@>\r\n", pair[0], [self qqXMLEscape:pair[1]], pair[0]];
    }
    [xml appendString:@"    <cid>228</cid>\r\n    <item"];
    for (NSArray<NSString *> *pair in attrs) {
        [xml appendFormat:@" %@=\"%@\"", pair[0], [self qqXMLEscape:pair[1]]];
    }
    [xml appendString:@"/>\r\n</root>"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:@"https://stat6.y.qq.com/android/fcgi-bin/imusic_tj"]];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = 20;
    [request setValue:@"application/octet-stream" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"gzip" forHTTPHeaderField:@"Content-Encoding"];
    [request setValue:@"QQMusic 14090008(android 10)" forHTTPHeaderField:@"User-Agent"];
    [request setValue:cred[@"cookie"] forHTTPHeaderField:@"Cookie"];
    request.HTTPBody = [self qqGzipStored:[xml dataUsingEncoding:NSUTF8StringEncoding]];
    NSDictionary *response = [self qqHTTP:request];
    NSInteger status = [response[@"status"] integerValue];
    if (response[@"error"]) {
        return @{@"outcome": @3, @"reason": [NSString stringWithFormat:@"网络错误 %@", response[@"error"]]};
    }
    if (status != 200) {
        return @{@"outcome": status >= 500 ? @3 : @2,
                 @"reason": [NSString stringWithFormat:@"HTTP %ld", (long)status]};
    }
    NSData *receipt = response[@"data"];
    NSNumber *code = [self qqParseReportCode:receipt];
    if (!code) {
        return @{@"outcome": @3, @"reason": [NSString stringWithFormat:
            @"回执不可判读 len=%lu hex=%@",
            (unsigned long)receipt.length, [self qqReceiptHex:receipt]]};
    }
    if (code.integerValue != 0) {
        return @{@"outcome": @2, @"reason": [NSString stringWithFormat:@"服务端 code=%@", code]};
    }
    [self addQQDailyReportedSeconds:seconds];
    if ([segment[@"first"] boolValue]) { // 首段回写最近播放，失败不影响上报结果
        [self qqMusicu:@"music.musicasset.PlayRecentlyWrite" method:@"ReportPlayRecentlyInfo"
            param:@{@"data": @[@{
                @"id": [NSString stringWithFormat:@"%@", identity[@"songID"]],
                @"type": @2,
                @"lastTime": @((long long)NSDate.date.timeIntervalSince1970),
                @"listenCnt": @1, @"auxillaryID": songMid,
            }]} credentials:cred includeAuth:YES];
    }
    return @{@"outcome": @0, @"reason": @"", @"seconds": @(seconds)};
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

#pragma mark - 汽水段会计与待补队列
//
// 口径与 NCBL/QQ 一致（暂停结算增量、切歌结算余量、interrupt <5s 不报、
// 曲长封顶、每日 24h 上限）。事件形态对照 libresoda report.rs / SodaM
// play_report.rs 自己实现：开播 audio_play + 最近播放写入，首次进度
// player_metrics(progressed)，暂停 audio_over(pause)，切歌/播完
// audio_over(next/finished) + audio_finish + player_metrics(finish)。
// 汽水按周结算：applog 实时发、服务端聚合，本机不攒周。
// 不可重发原则同 QQ：attempted 先落盘，发送中死亡重启丢弃；只有发送前
// 失败（凭证不可用/网络未送达）退避留队，可能已达服务端者终局丢弃。

- (NSString *)qishuiPendingPath {
    return [CDTLogDirectory() stringByAppendingPathComponent:@"pending-qishui.json"];
}

- (NSMutableArray<NSDictionary *> *)qishuiPendingSegments {
    NSData *data = [NSData dataWithContentsOfFile:[self qishuiPendingPath]];
    if (!data.length) return [NSMutableArray array];
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![parsed isKindOfClass:[NSArray class]]) return [NSMutableArray array];
    NSMutableArray<NSDictionary *> *segments = [NSMutableArray array];
    for (id entry in (NSArray *)parsed) {
        if ([entry isKindOfClass:[NSDictionary class]]) [segments addObject:entry];
    }
    return segments;
}

- (void)saveQishuiPendingSegments:(NSArray<NSDictionary *> *)segments {
    NSData *data = [NSJSONSerialization dataWithJSONObject:segments options:0 error:nil];
    [data writeToFile:[self qishuiPendingPath] atomically:YES];
}

// 待补文件读-改-写必须串行：结算/开播在主线程入队、补发在汽水队列
// 改 attempted，两边无锁并发会把 attempted 覆盖回 NO 致同段重复发送
// （0.4.1 真机 280s 发两次）。所有 RMW 段进同一把锁，发送本身在锁外。
static NSLock *CDTQishuiPendingLock(void) {
    static NSLock *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [[NSLock alloc] init]; });
    return lock;
}

- (void)enqueueQishuiSegment:(NSDictionary *)segment {
    NSMutableDictionary *pending = [segment mutableCopy];
    pending[@"id"] = NSUUID.UUID.UUIDString;
    pending[@"queuedAt"] = @((long long)NSDate.date.timeIntervalSince1970);
    pending[@"attemptCount"] = @0;
    pending[@"nextAttemptAt"] = @0;
    pending[@"attempted"] = @NO;
    [CDTQishuiPendingLock() lock];
    NSMutableArray<NSDictionary *> *segments = [self qishuiPendingSegments];
    [segments addObject:pending];
    if (segments.count > 100) {
        [segments removeObjectsInRange:NSMakeRange(0, segments.count - 100)];
    }
    [self saveQishuiPendingSegments:segments];
    [CDTQishuiPendingLock() unlock];
}

- (NSInteger)qishuiDailyReportedSeconds {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![[defaults stringForKey:@"cdt.qishuiDailyDate"] isEqualToString:[self dailyDateKey]]) return 0;
    return [defaults integerForKey:@"cdt.qishuiDailySeconds"];
}

- (void)addQishuiDailyReportedSeconds:(NSInteger)seconds {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:[self dailyDateKey] forKey:@"cdt.qishuiDailyDate"];
    [defaults setInteger:[self qishuiDailyReportedSeconds] + seconds
                  forKey:@"cdt.qishuiDailySeconds"];
}

- (void)settleQishuiSegmentFinal:(BOOL)final completed:(BOOL)completed {
    if (!CDTQishuiSyncEnabled()) { // 关同步：不结算不上报，已入队待补保留
        if (final) self.sessionClosed = YES;
        return;
    }
    if (!self.qishuiTrackID.length) {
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
    NSInteger allowance = 24 * 3600 - [self qishuiDailyReportedSeconds];
    if (allowance <= 0) {
        CDTLog(@"[qishui] 今日上报已达 24 小时上限，跳过本段 trackID=%@ segment=%ld",
               self.qishuiTrackID, (long)segment);
        self.reportedSeconds += segment;
        if (final) self.sessionClosed = YES;
        return;
    }
    NSInteger reportSegment = MIN(segment, allowance);
    [self enqueueQishuiSegment:@{
        @"kind": @"duration",
        @"trackID": self.qishuiTrackID,
        @"seconds": @(reportSegment),
        @"duration": @(MAX(0, (NSInteger)llround(self.duration))),
        @"final": @(final),
        @"completed": @(completed),
    }];
    CDTLog(@"[qishui] 结算入队 trackID=%@ 本段=%lds 此前已报=%lds 曲长=%.0fs %@ 待补 %lu 段",
           self.qishuiTrackID, (long)reportSegment, (long)self.reportedSeconds,
           self.duration, completed ? @"finished" : (final ? @"next" : @"pause"),
           (unsigned long)[self qishuiPendingSegments].count);
    self.reportedSeconds += segment;
    if (final) self.sessionClosed = YES;
    [self flushQishuiPendingSegments];
}

// 串行补发（专用队列同步跑发送链）：每轮最多尝试到期前 3 段，
// 发送前失败退避 60s 起翻倍封顶 30min。
- (void)flushQishuiPendingSegments {
    if (!CDTQishuiSyncEnabled()) return; // 关同步暂停补发，待补保留
    if (self.flushingQishuiPending) return;
    self.flushingQishuiPending = YES;
    static dispatch_queue_t qishuiQueue;
    static dispatch_once_t qishuiOnce;
    dispatch_once(&qishuiOnce, ^{
        qishuiQueue = dispatch_queue_create("wow.caicai.coda.durationtweak.qishui",
                                            DISPATCH_QUEUE_SERIAL);
    });
    dispatch_async(qishuiQueue, ^{
        [CDTQishuiPendingLock() lock];
        NSMutableArray<NSDictionary *> *segments = [self qishuiPendingSegments];
        long long now = (long long)NSDate.date.timeIntervalSince1970;
        NSMutableArray<NSDictionary *> *kept = [NSMutableArray array];
        for (NSDictionary *segment in segments) {
            if ([segment[@"attempted"] boolValue]) continue; // 发送中死亡，丢弃
            if (now - [segment[@"queuedAt"] longLongValue] > 7 * 24 * 3600) continue;
            [kept addObject:segment];
        }
        if (kept.count != segments.count) [self saveQishuiPendingSegments:kept];
        [CDTQishuiPendingLock() unlock];
        NSInteger tried = 0;
        while (tried < 3) {
            if (!CDTQishuiSyncEnabled()) break;
            [CDTQishuiPendingLock() lock];
            segments = [self qishuiPendingSegments];
            NSInteger index = -1;
            for (NSInteger i = 0; i < (NSInteger)segments.count; i++) {
                if (![segments[i][@"attempted"] boolValue]
                    && [segments[i][@"nextAttemptAt"] longLongValue] <= now) { index = i; break; }
            }
            if (index < 0) { [CDTQishuiPendingLock() unlock]; break; }
            NSMutableDictionary *segment = [segments[index] mutableCopy];
            if (!segment[@"id"]) segment[@"id"] = NSUUID.UUID.UUIDString;
            segment[@"attempted"] = @YES;
            segments[index] = segment;
            [self saveQishuiPendingSegments:segments]; // 先落盘后发送
            [CDTQishuiPendingLock() unlock];
            tried++;
            NSDictionary *result = [self sendQishuiSegment:segment];
            NSInteger outcome = [result[@"outcome"] integerValue];
            NSString *reason = result[@"reason"] ?: @"";
            [CDTQishuiPendingLock() lock];
            segments = [self qishuiPendingSegments];
            NSInteger found = -1;
            for (NSInteger i = 0; i < (NSInteger)segments.count; i++) {
                NSDictionary *candidate = segments[i];
                if ([candidate[@"id"] isEqual:segment[@"id"]]) { found = i; break; }
            }
            if (outcome == 1) { // 发送前失败：退避留队
                NSInteger attempts = [segment[@"attemptCount"] integerValue] + 1;
                NSInteger delay = MIN(60 * (1 << MIN(attempts - 1, 5)), 1800);
                segment[@"attempted"] = @NO;
                segment[@"attemptCount"] = @(attempts);
                segment[@"nextAttemptAt"] = @(now + delay);
                segment[@"queuedAt"] = @(now);
                if (found >= 0) segments[found] = segment;
                [self saveQishuiPendingSegments:segments];
                [CDTQishuiPendingLock() unlock];
                CDTLog(@"[qishui] 发送前失败留队 kind=%@ trackID=%@ 原因=%@ 待补剩 %lu，%lds 后重试",
                       segment[@"kind"], segment[@"trackID"], reason,
                       (unsigned long)segments.count, (long)delay);
                self.lastQishuiResult = [NSString stringWithFormat:@"待补：%@", reason];
                break;
            }
            if (found >= 0) [segments removeObjectAtIndex:found];
            [self saveQishuiPendingSegments:segments];
            [CDTQishuiPendingLock() unlock];
            if (outcome == 0) {
                if ([segment[@"kind"] isEqualToString:@"duration"]) {
                    [self addQishuiDailyReportedSeconds:[segment[@"seconds"] integerValue]];
                    [self recordStatsPlatform:@"qishui" seconds:[segment[@"seconds"] integerValue]
                                     trackKey:segment[@"trackID"]];
                }
                CDTLog(@"[qishui] 已发送 kind=%@ trackID=%@%@ 待补剩 %lu",
                       segment[@"kind"], segment[@"trackID"],
                       [segment[@"kind"] isEqualToString:@"duration"]
                           ? [NSString stringWithFormat:@" seconds=%@", segment[@"seconds"]] : @"",
                       (unsigned long)segments.count);
                self.lastQishuiResult = [segment[@"kind"] isEqualToString:@"duration"]
                    ? [NSString stringWithFormat:@"已发送 %@s", segment[@"seconds"]]
                    : @"已发送";
            } else {
                CDTLog(@"[qishui] 失败丢弃 kind=%@ trackID=%@ 原因=%@ 待补剩 %lu",
                       segment[@"kind"], segment[@"trackID"], reason,
                       (unsigned long)segments.count);
                self.lastQishuiResult = [NSString stringWithFormat:@"失败：%@", reason];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ self.flushingQishuiPending = NO; });
    });
}

#pragma mark - 汽水 applog / 最近播放（同步跑在汽水串行队列）

// 合成持久 device_id：官方 fallback 形状 100000 + 13 位数字，
// 持久化保证跨会话归同一设备（userid 归账号）。
- (NSString *)qishuiDeviceID {
    return [self persistedSyntheticValueForKey:@"cdt.qishuiDeviceID" generator:^NSString * {
        NSData *random = CDTRandomData(8);
        uint64_t value = 0;
        memcpy(&value, random.bytes, sizeof(value));
        return [NSString stringWithFormat:@"100000%013llu",
                (unsigned long long)(value % 10000000000000ULL)];
    }];
}

- (NSDictionary *)qishuiApplogEvent:(NSString *)event params:(NSDictionary *)params {
    NSData *json = [NSJSONSerialization dataWithJSONObject:params options:0 error:nil];
    return @{
        @"event": event,
        @"params": json ? [[NSString alloc] initWithData:json
                                                encoding:NSUTF8StringEncoding] : @"{}",
        @"time": @((long long)NSDate.date.timeIntervalSince1970),
    };
}

- (NSDictionary *)qishuiMediaParams:(NSString *)trackID {
    return @{@"group_type": @"track", @"group_id": trackID, @"media_type": @"track"};
}

// 一段对应的 applog 事件组（字段对照 libresoda report.rs）。
- (NSArray<NSDictionary *> *)qishuiEventsForSegment:(NSDictionary *)segment {
    NSString *kind = segment[@"kind"];
    NSString *trackID = segment[@"trackID"];
    NSTimeInterval duration = [segment[@"duration"] doubleValue];
    if ([kind isEqualToString:@"start"]) {
        return @[[self qishuiApplogEvent:@"audio_play"
                                  params:[self qishuiMediaParams:trackID]]];
    }
    if ([kind isEqualToString:@"progress"]) {
        NSMutableDictionary *params = [[self qishuiMediaParams:trackID] mutableCopy];
        params[@"type"] = @"progressed";
        params[@"extra_data"] = [NSString stringWithFormat:@"%@",
                                 segment[@"progress"] ?: @0];
        params[@"duration"] = @(MAX(0, duration));
        return @[[self qishuiApplogEvent:@"player_metrics" params:params]];
    }
    // duration：暂停只发 audio_over；切歌/播完补 audio_finish + finish 指标。
    NSInteger seconds = [segment[@"seconds"] integerValue];
    BOOL final = [segment[@"final"] boolValue];
    BOOL completed = [segment[@"completed"] boolValue];
    NSString *status = completed ? @"finished" : (final ? @"next" : @"pause");
    long long playedMS = MAX(0, seconds) * 1000;
    double totalMS = MAX(duration * 1000.0, 1.0);
    double pct = MIN(MAX(playedMS / totalMS, 0.0), 1.0);
    NSMutableDictionary *over = [[self qishuiMediaParams:trackID] mutableCopy];
    over[@"duration"] = @(playedMS);
    over[@"duration_pct"] = @(pct);
    over[@"audio_over_status"] = status;
    NSMutableArray<NSDictionary *> *events = [NSMutableArray arrayWithObject:
        [self qishuiApplogEvent:@"audio_over" params:over]];
    if (final) {
        NSMutableDictionary *finish = [[self qishuiMediaParams:trackID] mutableCopy];
        finish[@"duration"] = @(playedMS);
        finish[@"duration_pct"] = @(pct);
        finish[@"audio_finish_status"] = status;
        finish[@"foreground_dur"] = @(playedMS);
        finish[@"background_dur"] = @0;
        finish[@"is_lyrics_move"] = @0;
        finish[@"is_progress_bar_move"] = @0;
        [events addObject:[self qishuiApplogEvent:@"audio_finish" params:finish]];
        NSMutableDictionary *metric = [[self qishuiMediaParams:trackID] mutableCopy];
        metric[@"type"] = @"finish";
        metric[@"engine_version"] = @"v4";
        metric[@"cost"] = @(playedMS);
        metric[@"duration"] = @(MAX(0, duration));
        metric[@"extra_data"] = @"";
        [events addObject:[self qishuiApplogEvent:@"player_metrics" params:metric]];
    }
    return events;
}

// 同步 HTTP（汽水队列内）：返回 @{status, data?, error?}，
// error 只带错误码不带凭证。HTTPShouldHandleCookies 关，cookie 手动带。
- (NSDictionary *)qishuiHTTP:(NSMutableURLRequest *)request {
    request.HTTPShouldHandleCookies = NO;
    request.timeoutInterval = 20;
    __block NSData *resultData = nil;
    __block NSInteger status = 0;
    __block NSError *resultError = nil;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.HTTPCookieStorage = nil;
    config.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config];
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            resultData = data;
            status = [(NSHTTPURLResponse *)response statusCode];
            resultError = error;
            dispatch_semaphore_signal(semaphore);
        }];
    [task resume];
    dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, 25 * NSEC_PER_SEC));
    [session finishTasksAndInvalidate];
    NSMutableDictionary *result = [@{@"status": @(status)} mutableCopy];
    if (resultData) result[@"data"] = resultData;
    if (resultError) result[@"error"] = @(resultError.code);
    return result;
}

// 发送一段：outcome 0=已发送 1=发送前失败留队 2=终局丢弃。
// applog envelope 用官方 caller/user/header/events 形态带 userid+device_id
// 归属账号（libresoda legacy_applog_body 同字段）；最近播放只在开播段写，
// 失败不拖累 applog 结果，日志单独记。
- (NSDictionary *)sendQishuiSegment:(NSDictionary *)segment {
    NSDictionary<NSString *, NSString *> *credentials =
        [self credentialsForProvider:@"qishui"];
    NSString *cookie = credentials[@"cookie"];
    NSString *userID = credentials[@"userid"] ?: @"";
    if (!cookie.length && !userID.length) {
        return @{@"outcome": @1, @"reason": @"汽水凭证不可用（未登录）"};
    }
    NSString *deviceID = [self qishuiDeviceID];
    BOOL isPlaying = ![segment[@"kind"] isEqualToString:@"duration"];
    NSDictionary *custom = @{
        @"pc_channel": @"official",
        @"is_playing": isPlaying ? @1 : @0,
        @"background_type": @"foreground",
        @"user_login_status": userID.length ? @1 : @0,
    };
    NSData *customJSON = [NSJSONSerialization dataWithJSONObject:custom options:0 error:nil];
    NSDictionary *body = @{
        @"caller": @"luna.desktop.client",
        @"user": @{
            @"user_unique_id": deviceID,
            @"user_type": @12,
            @"user_id": userID,
            @"user_is_auth": @(userID.length > 0),
            @"user_is_login": @(userID.length > 0),
            @"device_id": deviceID,
        },
        @"header": @{
            @"app_id": @"386088",
            @"app_channel": @"official",
            @"channel": @"official",
            @"pc_channel": @"official",
            @"app_version": @"3.8.0",
            @"os_name": @"ios",
            @"os_version": UIDevice.currentDevice.systemVersion ?: @"",
            @"ab_version": @"",
            @"resolution": @"",
            @"custom": customJSON
                ? [[NSString alloc] initWithData:customJSON encoding:NSUTF8StringEncoding]
                : @"{}",
        },
        @"events": [self qishuiEventsForSegment:segment],
    };
    NSData *bodyData = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    if (!bodyData) return @{@"outcome": @2, @"reason": @"applog 组装失败"};
    NSMutableURLRequest *request = [NSMutableURLRequest
        requestWithURL:[NSURL URLWithString:@"https://mcs.zijieapi.com/v1/json"]];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    unsigned char digest[CC_MD5_DIGEST_LENGTH];
    CC_MD5(bodyData.bytes, (CC_LONG)bodyData.length, digest);
    NSMutableString *stub = [NSMutableString stringWithCapacity:CC_MD5_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_MD5_DIGEST_LENGTH; i++) [stub appendFormat:@"%02X", digest[i]];
    [request setValue:stub forHTTPHeaderField:@"X-SS-STUB"];
    if (cookie.length) [request setValue:cookie forHTTPHeaderField:@"Cookie"];
    request.HTTPBody = bodyData;
    NSDictionary *response = [self qishuiHTTP:request];
    if (response[@"error"]) {
        NSInteger code = [response[@"error"] integerValue];
        BOOL connectFailure = code == NSURLErrorSecureConnectionFailed
            || code == NSURLErrorCannotConnectToHost
            || code == NSURLErrorCannotFindHost
            || code == NSURLErrorDNSLookupFailed
            || code == NSURLErrorNotConnectedToInternet;
        return @{@"outcome": connectFailure ? @1 : @2,
                 @"reason": [NSString stringWithFormat:@"applog 网络错误 %ld", (long)code]};
    }
    NSInteger status = [response[@"status"] integerValue];
    if (status < 200 || status >= 300) {
        return @{@"outcome": @2,
                 @"reason": [NSString stringWithFormat:@"applog HTTP %ld", (long)status]};
    }
    // 开播段顺带写最近播放（带手机登录 cookie，可回读验证）。
    if ([segment[@"kind"] isEqualToString:@"start"] && (cookie.length || credentials[@"sessionid"].length)) {
        // 0.4.1 真机回 1000006 ERR_REQUEST_FORBIDDEN：qishui-api 实测口径
        // 请求带 TT 公共 query（aid/app_name/device_id/iid/version/channel/
        // device_platform 等）+ LunaPC UA + X-SS-STUB，0.4.0/0.4.1 三样全缺。
        // device_id/iid 用本机合成持久身份（与 applog 同 device_id）。
        NSString *installID = [self persistedSyntheticValueForKey:@"cdt.qishuiInstallID" generator:^NSString * {
            NSData *random = CDTRandomData(8);
            uint64_t value = 0;
            memcpy(&value, random.bytes, sizeof(value));
            return [NSString stringWithFormat:@"%llu",
                    (unsigned long long)(1000000000000000ULL + value % 9000000000000000ULL)];
        }];
        NSDictionary<NSString *, NSString *> *common = @{
            @"aid": @"386088", @"app_name": @"luna_pc", @"region": @"cn",
            @"geo_region": @"cn", @"os_region": @"cn", @"sim_region": @"",
            @"device_id": deviceID, @"cdid": @"", @"iid": installID,
            @"version_name": @"3.7.0", @"version_code": @"3.7.0",
            @"channel": @"official", @"build_mode": @"master",
            @"network_carrier": @"", @"ac": @"wifi",
            @"tz_name": NSTimeZone.localTimeZone.name ?: @"Asia/Shanghai",
            @"resolution": @"", @"device_platform": @"windows",
            @"device_type": @"Windows", @"os_version": @"Windows 10 Pro",
            @"fp": deviceID,
        };
        NSMutableArray<NSString *> *pairs = [NSMutableArray array];
        for (NSString *key in common) {
            [pairs addObject:[NSString stringWithFormat:@"%@=%@", key,
                [common[key] stringByAddingPercentEncodingWithAllowedCharacters:
                    NSCharacterSet.URLQueryAllowedCharacterSet]]];
        }
        NSString *recentURL = [NSString stringWithFormat:
            @"https://api.qishui.com/luna/me/recently-played?%@",
            [pairs componentsJoinedByString:@"&"]];
        NSDictionary *recentBody = @{@"track_ids": @[segment[@"trackID"]]};
        NSData *recentBodyData = [NSJSONSerialization dataWithJSONObject:recentBody
                                                                 options:0 error:nil];
        NSMutableURLRequest *recent = [NSMutableURLRequest requestWithURL:
            [NSURL URLWithString:recentURL]];
        recent.HTTPMethod = @"POST";
        [recent setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        [recent setValue:@"LunaPC/3.7.0(official)" forHTTPHeaderField:@"User-Agent"];
        [recent setValue:@"https://www.qishui.com/" forHTTPHeaderField:@"Referer"];
        unsigned char recentDigest[CC_MD5_DIGEST_LENGTH];
        CC_MD5(recentBodyData.bytes, (CC_LONG)recentBodyData.length, recentDigest);
        NSMutableString *recentStub = [NSMutableString stringWithCapacity:CC_MD5_DIGEST_LENGTH * 2];
        for (int i = 0; i < CC_MD5_DIGEST_LENGTH; i++) {
            [recentStub appendFormat:@"%02X", recentDigest[i]];
        }
        [recent setValue:recentStub forHTTPHeaderField:@"X-SS-STUB"];
        // cookie 拼法：凭证 cookie 若已是 name=value 串原样带；缺 sessionid
        // 时用 sessionid 凭证补拼（只拼不记日志）。
        NSString *cookieHeader = cookie ?: @"";
        NSString *sessionID = credentials[@"sessionid"] ?: @"";
        if (sessionID.length && ![cookieHeader containsString:@"sessionid="]) {
            NSString *pair = [NSString stringWithFormat:@"sessionid=%@", sessionID];
            cookieHeader = cookieHeader.length
                ? [NSString stringWithFormat:@"%@; %@", cookieHeader, pair] : pair;
        }
        if (cookieHeader.length && ![cookieHeader containsString:@"="]) {
            cookieHeader = [NSString stringWithFormat:@"sessionid=%@", cookieHeader];
        }
        [recent setValue:cookieHeader forHTTPHeaderField:@"Cookie"];
        recent.HTTPBody = recentBodyData;
        NSDictionary *recentResponse = [self qishuiHTTP:recent];
        NSInteger recentStatus = [recentResponse[@"status"] integerValue];
        BOOL recentOK = !recentResponse[@"error"] && recentStatus >= 200 && recentStatus < 300;
        NSString *responseBody = @"";
        if ([recentResponse[@"data"] length]) {
            responseBody = [[NSString alloc] initWithData:recentResponse[@"data"]
                                               encoding:NSUTF8StringEncoding] ?: @"";
            // 脱敏：响应里若回显 cookie/session/token 类字段，值一律抹掉再进日志。
            NSRegularExpression *secret = [NSRegularExpression
                regularExpressionWithPattern:
                    @"(?i)\"(cookie|sessionid|session_id|token|access_token|refresh_token)\"\\s*:\\s*\"[^\"]*\""
                options:0 error:nil];
            responseBody = [secret stringByReplacingMatchesInString:responseBody options:0
                range:NSMakeRange(0, responseBody.length) withTemplate:@"\"$1\":\"***\""];
            responseBody = [[responseBody componentsSeparatedByCharactersInSet:
                NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@" "];
            if (responseBody.length > 200) responseBody = [responseBody substringToIndex:200];
        }
        if (recentOK && [recentResponse[@"data"] length]) {
            id parsed = [NSJSONSerialization JSONObjectWithData:recentResponse[@"data"]
                                                          options:0 error:nil];
            if ([parsed isKindOfClass:[NSDictionary class]]) {
                NSDictionary *dict = (NSDictionary *)parsed;
                // 成功码字段形态未实测（0.4.0 只认数值 status_code==0，
                // 真机 HTTP 200 却判失败）：code/status_code/err_code
                // 数值或字符串 0、success 布尔 true 都算成功；
                // 任一码字段存在且非 0 才判失败，无码字段按 HTTP 成功。
                BOOL sawCode = NO;
                BOOL codeOK = YES;
                for (NSString *key in @[@"status_code", @"code", @"err_code"]) {
                    id value = dict[key];
                    if ([value isKindOfClass:[NSNumber class]]
                        || [value isKindOfClass:[NSString class]]) {
                        sawCode = YES;
                        if ([value integerValue] != 0) codeOK = NO;
                    }
                }
                id success = dict[@"success"];
                if ([success isKindOfClass:[NSNumber class]]) {
                    sawCode = YES;
                    if (![success boolValue]) codeOK = NO;
                }
                if (sawCode) recentOK = codeOK;
            }
        }
        CDTLog(@"[qishui] 最近播放%@ trackID=%@%@",
               recentOK ? @"已写入" : @"写入失败", segment[@"trackID"],
               recentOK ? @"" : [NSString stringWithFormat:@" HTTP %ld body=%@",
                                   (long)recentStatus, responseBody]);
    }
    return @{@"outcome": @0, @"reason": @""};
}

#pragma mark - 启动

- (void)start {
    CDTLog(@"[boot] CodaDurationTweak %@ 注入，宿主 %@ %@",
           CDTVersion, NSBundle.mainBundle.bundleIdentifier ?: @"?",
           NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"?");
    [self enumerateCredentials]; // 只 boot 枚举一次（波1 回前台全量枚举刷屏）
    CDTLog(@"[sync] 网易云时长同步%@，QQ时长同步%@，汽水时长同步%@，简易日志%@",
           CDTNetEaseSyncEnabled() ? @"开" : @"关",
           CDTQQSyncEnabled() ? @"开" : @"关",
           CDTQishuiSyncEnabled() ? @"开" : @"关",
           CDTSimpleLogEnabled() ? @"开" : @"关");
    [self pollStateFile];
    [self flushPendingSegments]; // 上次进程留下的待补段先补发
    [self flushQQPendingSegments];
    [self flushQishuiPendingSegments];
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
                        [[CDTObserver shared] flushQQPendingSegments];
                        [[CDTObserver shared] flushQishuiPendingSegments];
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
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UISwitch *simpleSwitch;
@end

@implementation CDTLogViewController

// 简易模式只显 boot/同步开关/上报结果/待补，隐藏 np/state/cred/ui 细节。
- (NSString *)displayedLog {
    NSString *log = [NSString stringWithContentsOfFile:CDTLogPath()
                                              encoding:NSUTF8StringEncoding error:nil] ?: @"（暂无日志）";
    if (!CDTSimpleLogEnabled()) return log;
    NSMutableArray<NSString *> *kept = [NSMutableArray array];
    for (NSString *line in [log componentsSeparatedByString:@"\n"]) {
        if ([line containsString:@"[boot]"] || [line containsString:@"[sync]"]
            || [line containsString:@"[ncbl]"] || [line containsString:@"[qq]"]
            || [line containsString:@"[qishui]"]
            || [line containsString:@"待补"]) {
            [kept addObject:line];
        }
    }
    return kept.count ? [kept componentsJoinedByString:@"\n"] : @"（简易日志暂无上报记录）";
}

- (void)refreshText {
    self.textView.text = [NSString stringWithFormat:@"%@\n\n—— 日志%@ ——\n%@",
        [CDTObserver shared].statusSummary,
        CDTSimpleLogEnabled() ? @"（简易）" : @"（详细）",
        [self displayedLog]];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"日志";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(16, 100, 220, 31)];
    label.text = @"简易日志";
    label.font = [UIFont systemFontOfSize:15];
    [self.view addSubview:label];
    self.simpleSwitch = [[UISwitch alloc] init];
    self.simpleSwitch.on = CDTSimpleLogEnabled();
    self.simpleSwitch.frame = CGRectMake(self.view.bounds.size.width - 67, 100, 51, 31);
    self.simpleSwitch.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [self.simpleSwitch addTarget:self action:@selector(simpleSwitchChanged)
                forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:self.simpleSwitch];
    self.textView = [[UITextView alloc] initWithFrame:
        CGRectMake(0, 144, self.view.bounds.size.width,
                   self.view.bounds.size.height - 144)];
    self.textView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.textView.editable = NO;
    self.textView.backgroundColor = UIColor.systemBackgroundColor;
    self.textView.textColor = UIColor.labelColor;
    self.textView.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    [self.view addSubview:self.textView];
    [self refreshText];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"复制" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(copyLog)];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:NO animated:animated];
}

- (void)simpleSwitchChanged {
    [NSUserDefaults.standardUserDefaults setBool:self.simpleSwitch.on forKey:@"cdt.simpleLog"];
    CDTLog(@"[sync] 简易日志%@", self.simpleSwitch.on ? @"开" : @"关");
    [self refreshText];
}

- (void)copyLog {
    UIPasteboard.generalPasteboard.string =
        [NSString stringWithFormat:@"%@\n\n%@", [CDTObserver shared].statusSummary,
         [self displayedLog]];
}
@end

// 主面板严格照 Cyanic 听歌同步页截图（0.4.3）：蓝色柱状图标+大标题左对齐，
// 深灰大圆角卡片大内边距，平台图标+粗体名，三列大号数值+灰色标签，
// 云端行/说明段落/最近上报相对时间；开关保留卡内右上，日志入口保留。
// 数值用本机累计统计（0.4.2 起记，今日已上报 0.4.3 起按日记），
// 云端数取不到显示 — 不编。
@interface CDTSyncPanelViewController : UIViewController
@property (nonatomic, strong) UISwitch *neteaseSwitch;
@property (nonatomic, strong) UISwitch *qqSwitch;
@property (nonatomic, strong) UISwitch *qishuiSwitch;
@end

@implementation CDTSyncPanelViewController

- (NSString *)durationText:(NSInteger)seconds {
    NSInteger hours = seconds / 3600;
    NSInteger minutes = (seconds % 3600) / 60;
    if (hours > 0) return [NSString stringWithFormat:@"%ld 小时 %ld 分钟", (long)hours, (long)minutes];
    return [NSString stringWithFormat:@"%ld 分钟", (long)minutes];
}

- (NSString *)lastReportText:(double)lastAt {
    if (lastAt <= 0) return @"最近上报 暂无";
    NSTimeInterval delta = NSDate.date.timeIntervalSince1970 - lastAt;
    if (delta < 60) return @"最近上报 刚刚";
    if (delta < 3600) return [NSString stringWithFormat:@"最近上报 %ld 分钟前", (long)(delta / 60)];
    if (delta < 86400) return [NSString stringWithFormat:@"最近上报 %ld 小时前", (long)(delta / 3600)];
    return [NSString stringWithFormat:@"最近上报 %ld 天前", (long)(delta / 86400)];
}

- (BOOL)hasCredentials:(NSString *)platform {
    for (NSString *line in [CDTObserver shared].credentialSummary ?: @[]) {
        if ([line hasPrefix:[platform stringByAppendingString:@"："]]) return YES;
    }
    return NO;
}

- (UILabel *)label:(NSString *)text font:(UIFont *)font color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = font;
    label.textColor = color;
    label.numberOfLines = 0;
    return label;
}

- (UIImageView *)icon:(NSString *)symbol size:(CGFloat)size color:(UIColor *)color {
    UIImageSymbolConfiguration *config =
        [UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightSemibold];
    UIImageView *view = [[UIImageView alloc] initWithImage:
        [[UIImage systemImageNamed:symbol withConfiguration:config]
            imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal]];
    view.contentMode = UIViewContentModeScaleAspectFit;
    [view.widthAnchor constraintEqualToConstant:size + 6].active = YES;
    [view.heightAnchor constraintEqualToConstant:size + 6].active = YES;
    return view;
}


- (UIImageView *)platformIcon:(NSString *)platform {
    static NSDictionary *icons = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        icons = @{
            @"netease": @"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",
            @"qq": @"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",
            @"qishui": @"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",
        };
    });
    NSData *data = [[NSData alloc] initWithBase64EncodedString:icons[platform] ?: @""
                                                       options:0];
    UIImage *image = [[UIImage imageWithData:data]
        imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    UIImageView *view = [[UIImageView alloc] initWithImage:image];
    view.tintColor = UIColor.labelColor;
    view.contentMode = UIViewContentModeScaleAspectFit;
    [view.widthAnchor constraintEqualToConstant:22].active = YES;
    [view.heightAnchor constraintEqualToConstant:22].active = YES;
    return view;
}

// 一列指标：大号粗体数值 + 下方灰色小标签（照截图三列）。
- (UIStackView *)metricValue:(NSString *)value label:(NSString *)label {
    UILabel *valueLabel = [self label:value
                                 font:[UIFont systemFontOfSize:(value.length > 7 ? 14 : 18)
                                                         weight:UIFontWeightBold]
                                color:UIColor.labelColor];
    valueLabel.numberOfLines = 1;
    valueLabel.adjustsFontSizeToFitWidth = YES;
    valueLabel.minimumScaleFactor = 0.6;
    UILabel *caption = [self label:label font:[UIFont systemFontOfSize:12]
                             color:UIColor.secondaryLabelColor];
    UIStackView *column = [[UIStackView alloc] initWithArrangedSubviews:@[valueLabel, caption]];
    column.axis = UILayoutConstraintAxisVertical;
    column.spacing = 3;
    column.alignment = UIStackViewAlignmentLeading;
    return column;
}

- (UIView *)cardTitle:(NSString *)title symbol:(NSString *)symbol
             platform:(NSString *)platform
           metric1:(NSString *)metric1 caption1:(NSString *)caption1
           metric2:(NSString *)metric2 caption2:(NSString *)caption2
                cloud:(NSString *)cloud desc:(NSString *)desc
              pending:(NSUInteger)pending on:(BOOL)on action:(SEL)action
               toggle:(UISwitch **)toggleOut {
    NSDictionary *stats = [[CDTObserver shared] statsForPlatform:platform];
    NSString *status = !on ? @"已关闭"
        : (pending > 0 ? @"等待同步"
           : ([self hasCredentials:platform] ? @"已连接" : @"等待同步"));
    if ([platform isEqualToString:@"netease"] && ![status isEqualToString:@"已连接"])
        status = [NSString stringWithFormat:@"网易云音乐 · %@", status];

    UIView *card = [[UIView alloc] init];
    card.backgroundColor = UIColor.secondarySystemBackgroundColor;
    card.layer.cornerRadius = 22;

    UILabel *name = [self label:title font:[UIFont systemFontOfSize:17 weight:UIFontWeightSemibold]
                          color:UIColor.labelColor];
    UISwitch *toggle = [[UISwitch alloc] init];
    toggle.on = on;
    [toggle addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    *toggleOut = toggle;
    UIStackView *titleRow = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self platformIcon:platform], name,
        [[UIView alloc] init], toggle]];
    titleRow.axis = UILayoutConstraintAxisHorizontal;
    titleRow.spacing = 8;
    titleRow.alignment = UIStackViewAlignmentCenter;

    UIStackView *metrics = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self metricValue:metric1 label:caption1],
        [self metricValue:metric2 label:caption2],
        [self metricValue:status label:@"状态"]]];
    metrics.axis = UILayoutConstraintAxisHorizontal;
    metrics.distribution = UIStackViewDistributionFillEqually;
    metrics.spacing = 10;
    metrics.alignment = UIStackViewAlignmentTop;

    UILabel *cloudLabel = [self label:cloud font:[UIFont systemFontOfSize:13]
                                color:UIColor.secondaryLabelColor];
    UILabel *descLabel = [self label:desc font:[UIFont systemFontOfSize:13]
                               color:UIColor.secondaryLabelColor];
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.lineSpacing = 4;
    descLabel.attributedText = [[NSAttributedString alloc] initWithString:desc
        attributes:@{NSFontAttributeName: descLabel.font,
                     NSForegroundColorAttributeName: descLabel.textColor,
                     NSParagraphStyleAttributeName: style}];
    UILabel *last = [self label:[self lastReportText:[stats[@"lastAt"] doubleValue]]
                           font:[UIFont systemFontOfSize:12]
                          color:UIColor.tertiaryLabelColor];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        titleRow, metrics, cloudLabel, descLabel, last]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    [stack setCustomSpacing:14 afterView:titleRow];
    [stack setCustomSpacing:12 afterView:metrics];
    [stack setCustomSpacing:12 afterView:descLabel];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:16],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16],
    ]];
    return card;
}

- (void)rebuild {
    for (UIView *subview in [self.view.subviews copy]) [subview removeFromSuperview];
    CDTObserver *observer = [CDTObserver shared];
    NSDictionary *netease = [observer statsForPlatform:@"netease"];
    NSDictionary *qq = [observer statsForPlatform:@"qq"];
    NSDictionary *qishui = [observer statsForPlatform:@"qishui"];
    UISwitch *toggle = nil;

    UILabel *heading = [self label:@"听歌同步"
                              font:[UIFont systemFontOfSize:26 weight:UIFontWeightBold]
                             color:UIColor.labelColor];
    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setImage:[UIImage systemImageNamed:@"xmark.circle.fill"] forState:UIControlStateNormal];
    close.tintColor = UIColor.secondaryLabelColor;
    [close addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *titleStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self icon:@"chart.bar.fill" size:24
             color:[UIColor colorWithRed:0.20 green:0.55 blue:1.0 alpha:1]],
        heading]];
    titleStack.axis = UILayoutConstraintAxisHorizontal;
    titleStack.spacing = 12;
    titleStack.alignment = UIStackViewAlignmentCenter;
    titleStack.translatesAutoresizingMaskIntoConstraints = NO;
    close.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *header = [[UIView alloc] init];
    [header addSubview:titleStack];
    [header addSubview:close];
    [NSLayoutConstraint activateConstraints:@[
        [titleStack.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],
        [titleStack.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
        [header.heightAnchor constraintEqualToConstant:44],
        [close.trailingAnchor constraintEqualToAnchor:header.trailingAnchor],
        [close.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
    ]];

    UIView *neteaseCard = [self cardTitle:@"网易云音乐" symbol:@"waveform.circle.fill"
        platform:@"netease"
        metric1:[self durationText:[netease[@"seconds"] integerValue]] caption1:@"本机已提交"
        metric2:[NSString stringWithFormat:@"%@", netease[@"songs"]] caption2:@"歌曲数"
        cloud:@"网易云云端播放次数：—"
        desc:@"播放歌曲达到有效时长后，插件会提交实际收听时长。这里显示本机已提交的累计量，网易云听歌足迹的入账结果以官方统计为准。"
        pending:[observer pendingSegments].count
        on:CDTNetEaseSyncEnabled() action:@selector(neteaseSwitchChanged) toggle:&toggle];
    self.neteaseSwitch = toggle;
    UIView *qqCard = [self cardTitle:@"QQ 音乐" symbol:@"music.note"
        platform:@"qq"
        metric1:[self durationText:[qq[@"todaySeconds"] integerValue]] caption1:@"今日已上报"
        metric2:@"—" caption2:@"云端累计"
        cloud:@"QQ 音乐本周云端听歌：—"
        desc:@"播放 QQ 音乐曲目达到有效时长后，插件会通过官方时长接口自动上报实际收听秒数，云端累计以 QQ 音乐官方返回为准。"
        pending:[observer qqPendingSegments].count
        on:CDTQQSyncEnabled() action:@selector(qqSwitchChanged) toggle:&toggle];
    self.qqSwitch = toggle;
    UIView *qishuiCard = [self cardTitle:@"汽水音乐" symbol:@"drop.fill"
        platform:@"qishui"
        metric1:[self durationText:[qishui[@"seconds"] integerValue]] caption1:@"本机已提交"
        metric2:[NSString stringWithFormat:@"%@", qishui[@"songs"]] caption2:@"歌曲数"
        cloud:@"汽水音乐本周云端听歌：—"
        desc:@"播放汽水音乐曲目达到有效时长后，插件会提交实际收听时长。汽水按周结算，官方统计有延迟，入账结果以官方统计为准。"
        pending:[observer qishuiPendingSegments].count
        on:CDTQishuiSyncEnabled() action:@selector(qishuiSwitchChanged) toggle:&toggle];
    self.qishuiSwitch = toggle;

    UIButton *logButton = [UIButton buttonWithType:UIButtonTypeSystem];
    logButton.backgroundColor = UIColor.secondarySystemBackgroundColor;
    logButton.layer.cornerRadius = 16;
    [logButton setTitle:@"查看日志" forState:UIControlStateNormal];
    [logButton setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
    logButton.titleLabel.font = [UIFont systemFontOfSize:15];
    [logButton.heightAnchor constraintEqualToConstant:46].active = YES;
    [logButton addTarget:self action:@selector(openLog)
        forControlEvents:UIControlEventTouchUpInside];

    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[
        header, neteaseCard, qqCard, qishuiCard, logButton]];
    content.axis = UILayoutConstraintAxisVertical;
    content.spacing = 12;
    [content setCustomSpacing:16 afterView:header];
    content.translatesAutoresizingMaskIntoConstraints = NO;

    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.alwaysBounceVertical = YES;
    [self.view addSubview:scroll];
    [scroll addSubview:content];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [content.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:18],
        [content.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:20],
        [content.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-20],
        [content.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-32],
        [content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-40],
    ]];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"听歌同步";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    [self rebuild];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previous])
        [self rebuild];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:YES animated:animated];
    [self rebuild]; // 回主面板刷新累计/状态/最近上报
}

- (void)openLog {
    [self.navigationController pushViewController:[[CDTLogViewController alloc] init]
                                         animated:YES];
}

- (void)neteaseSwitchChanged {
    [NSUserDefaults.standardUserDefaults setBool:self.neteaseSwitch.on forKey:@"cdt.neteaseSync"];
    CDTLog(@"[sync] 网易云时长同步%@", self.neteaseSwitch.on ? @"开" : @"关");
    if (self.neteaseSwitch.on) [[CDTObserver shared] flushPendingSegments];
    [self rebuild];
}

- (void)qqSwitchChanged {
    [NSUserDefaults.standardUserDefaults setBool:self.qqSwitch.on forKey:@"cdt.qqSync"];
    CDTLog(@"[sync] QQ时长同步%@", self.qqSwitch.on ? @"开" : @"关");
    if (self.qqSwitch.on) [[CDTObserver shared] flushQQPendingSegments];
    [self rebuild];
}

- (void)qishuiSwitchChanged {
    [NSUserDefaults.standardUserDefaults setBool:self.qishuiSwitch.on forKey:@"cdt.qishuiSync"];
    CDTLog(@"[sync] 汽水时长同步%@", self.qishuiSwitch.on ? @"开" : @"关");
    if (self.qishuiSwitch.on) [[CDTObserver shared] flushQishuiPendingSegments];
    [self rebuild];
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

// 手势 target/delegate 用常驻单例，避免 VC 释放后悬空。
@interface CDTOpenPanelTarget : NSObject <UIGestureRecognizerDelegate>
+ (instancetype)shared;
- (void)openPanel;
- (void)handleTwoFingerLongPress:(UILongPressGestureRecognizer *)gesture;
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
            [((UINavigationController *)top).topViewController isKindOfClass:[CDTSyncPanelViewController class]]) {
            return; // 日志页已在顶层，不重复 present
        }
    }
    CDTSyncPanelViewController *panel = [[CDTSyncPanelViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:panel];
    [top presentViewController:nav animated:YES completion:nil];
}
- (void)handleTwoFingerLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    CDTLog(@"[ui] 双指长按，打开日志页");
    [self openPanel];
}
// 与宿主手势同时识别，不抢触摸：双指长按不影响页面自身操作。
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}
@end

// 给 window 挂双指长按（每 window 只挂一次，关联对象打标）。
static void CDTInstallGestureIfNeeded(UIWindow *window) {
    if (!window) return;
    static const void *kCDTGestureKey = &kCDTGestureKey;
    if (objc_getAssociatedObject(window, kCDTGestureKey)) return;
    UILongPressGestureRecognizer *gesture =
        [[UILongPressGestureRecognizer alloc] initWithTarget:[CDTOpenPanelTarget shared]
                                                      action:@selector(handleTwoFingerLongPress:)];
    gesture.numberOfTouchesRequired = 2;
    gesture.minimumPressDuration = 0.8;
    gesture.cancelsTouchesInView = NO;
    gesture.delegate = [CDTOpenPanelTarget shared];
    [window addGestureRecognizer:gesture];
    objc_setAssociatedObject(window, kCDTGestureKey, gesture, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CDTLog(@"[ui] 双指长按手势已挂 window");
}

@interface UIViewController (CDT)
- (void)cdt_viewDidAppear:(BOOL)animated;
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
    // window 可能新建/更换，每次 appear 检查补挂双指长按。
    CDTInstallGestureIfNeeded(self.view.window ?: CDTKeyWindow());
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
