// CodaDurationTweak — 网易云 + QQ + 汽水 + 酷狗四平台时长同步 + 同步开关 + 简易日志
// 0.6.18：签名机主通道切 Serveo 固定子域名（免费隧道地址轮换、
//        寿命短，手机取签 HTTP 0 成串），白名单新增
//        .serveousercontent.com（校验不放松）；双地址兜底不变
//        （Serveo 主、Pinggy 备）。
// 0.6.17：签名机双地址兜底——signer-url.txt 可多行（第一行
//        localhost.run 主地址、第二行 Pinggy 备地址，末行可为轮换
//        token），白名单新增 .app.lhr.life（https、无 user/pass/
//        port/path 校验不放松）；取签按发布列表顺序逐个尝试，失败
//        自动切下一地址，不再一失败就覆盖成单一地址锁死。优先级：
//        发布列表为主、面板手动填的地址作兜底且自动更新不覆盖手动值
//        （手动地址可能是用户实测可达的通道，覆盖会重演 12-30 下午
//        手动 lhr 被自动更新回 Pinggy 后 HTTP 0 成串）。
// 0.6.16：四平台云端听歌数据接入——面板不再写死占位符，打开面板时异步
//        （各平台 60 秒节流）拉真实官方云端统计并回主线程更新 UILabel：
//        a) 网易云：eapi /v1/user/detail/{uid} 的 listenSongs（累计听歌数），
//           uid 取凭证 userid，缺失时 eapi /nuser/account/get 兜底；
//        b) QQ 音乐：musicu ListenReportSvr/GetBar（type=2 本周、type=4
//           + 当年 date 本年度累计，失败回退 GetOverview）的
//           listenTime.listenTimeSec，分别填 metric2 与本周云端行；
//        c) 汽水音乐：POST /luna/me/listen_stats 的 my_listen_duration
//           （week_duration 本周 / total_duration 累计，秒）；
//        d) 酷狗音乐：get_grade_info 查询模式返回的 data.d_sec（累计秒）。
//        未登录显示「未登录」，请求失败或字段缺失显示「—（获取失败）」并打
//        [平台] cloud_stat HTTP ... 日志；结果缓存到 NSUserDefaults，绝不编造。
// 0.6.15：签名机地址秒拉取 + 待补短退避——
//        a) 拉签名机配置前先向 GitHub API 取 main 最新 commit SHA
//           （Accept: application/vnd.github.sha，no-cache，12s 超时，校验
//           40 位十六进制），把不可变 SHA 路径的 raw / ghfast 源排到多源
//           最前，绕开 main 分支路径的 CDN 边缘缓存，隧道地址发布后秒级
//           生效；取 SHA 失败或非法则退回原 main 多源兜底，原有安全校验
//           （https、Pinggy 后缀、无 user/pass/port/path、长度、token
//           字符集与长度）全部保留；
//        b) 汽水待补发送前失败退避由 60s 起改为阶梯：首次 10s、再失败
//           30s、之后 60s 起翻倍封顶 30min，并在退避到期时自动调度下一轮
//           补发（不再干等下一条播放事件），撞在签名机推送前几秒失败也能
//           十几秒内自动重试、拉到新地址后当场重签。
// 0.6.14：修复汽水 audio_finish / player_metrics(finish) 漏发——
//        a) 新增 qishuiFinishReported：Coda 播完切歌前先发一次 rate=0，pause
//           结算把整首秒数按 pause 报掉并加满 reportedSeconds，0.5s 后切歌
//           final 结算 segment=0 被 minimum=1 拦下，audio_finish 从未发出；
//           切歌/单曲循环重播重置标记，final 且未报过 finish 时即使 segment=0
//           也入队最终结算段（cappedPlayed >= (completed ? 1 : 5)）；
//        b) audio_over / audio_finish / player_metrics(finish) 的 playedMS 用
//           整首累计秒数（cumulativeSeconds），usage_statistics tick、每日累计
//           与 played_media 仍按增量 seconds；增量 <=0 时跳过 played_media 和
//           每日累加，仅发 mcs 的 audio_over + audio_finish + player_metrics(finish)；
//        c) 开播段在 play action 前非阻塞尝试 POST /luna/pc/mcheck（PC 4.0.0
//           抓包 Entry 50/103），取签失败或非 2xx 只记一行日志并跳过，不影响
//           start 段 mcs / 最近播放 / play action。
// 0.6.13：诊断与参数对齐包 + 日志分类筛选——
//        a) 每进程首段打印一行无敏身份检查（user_id 位数/纯数字、device_id 位数，
//           不打值）；mcs.zijieapi.com/v1/json 回包加脱敏摘要日志（异常回包、
//           前 3 次或距上次 60 秒才打，避免刷屏）；
//        b) 对齐 PC 4.0.0 抓包字段：applog custom user_vip_status=1，
//           play action scene_name=track_reco / queue_type=daily_mix；
//        c) 切回 12-27 晚 PC 4.0.0 抓包已验证能涨时长的真机指纹
//           device_id=3515564171222387 / install_id=3515564171226483
//           （覆盖 NSUserDefaults 旧缓存），不再走 device_register；
//        d) 接入 /luna/me/music_wall 拉官方总时长（listen_duration
//           total_duration / week_duration）进日志，300 秒节流；
//        e) 日志页顶部加分类筛选（全部/汽水/网易云/QQ/酷狗/异常），复制支持
//           当前筛选或全部日志；[ui] 设置页检测在简易日志下只在结论变化时
//           记一行、签名/让位等高频日志去重，减少刷屏。
// 0.6.12：签名机配置多源兜底——按序尝试 GitHub API raw（带
//        Accept: application/vnd.github.raw+json 与 no-cache 头，避开
//        raw.githubusercontent.com 5 分钟 CDN 缓存）、raw CDN、
//        ghfast.top 国内免 VPN 直连代理，直到拿到 HTTP 200 且通过
//        hostOK 校验的地址为止；全部失败打一条日志并走内置 token 兜底。
// 0.6.11：签名机地址及时发布——地址源仍在本仓 main 的 signer-url.txt
//        （不借其他仓）；watchdog 30 秒巡检发现隧道轮换即发布新地址，
//        插件拉取带防缓存参数绕 raw CDN 缓存。
// 0.6.10：device_register 端点修正——0.6.9 用 log.zijieapi.com
//        /service/2/device_register/ 真机 404（TLB）；正确 host 为
//        log.snssdk.com（字节 applog UriConfig 经典端点，aid=386088
//        实测 200 返回 device_id_str/install_id_str）。query
//        device_id/iid/fp 全 0，补 X-SS-STUB（body MD5 大写）。
// 0.6.9：修回真机 0.6.3 参数——0.6.4 合入签名机时以 0.6.0 旧源码
//        为底，覆盖了 0.6.3 已改好的真机形态：device_id/install_id
//        是未注册的本地合成号（0.6.3 为真机注册号，字节后台丢弃
//        未注册设备时长）、applog user_type 退回 1（真机 12）、
//        header.custom 退回空 dict（真机为 13 键 JSON 字符串）、
//        applog 重新带 Cookie（真机不带）。本版逐项修回：首次
//        device_register 注册拿 device_id/install_id 持久化（每用户
//        本机注册，不写死共用）、user_type=12、custom 全量、
//        applog 不带 Cookie、events/mediaParams/session_id/
//        report_count/usage_statistics 全量对齐 0.6.3 反汇编。
// 0.6.8：汽水 device_id 16 位全链路对齐——旧合成 device_id 是
//        19 位（100000+13 位），签名机 worker 只认 16 位、被忽略后
//        用占位 deviceId 签名，签名绑的设备与请求 URL/applog 不一致，
//        服务端静默丢时长。改 16 位持久值，URL device_id/iid/fp、
//        applog device_id/install_id、签名 payload deviceId（签名机
//        据此/URL re-init）全链路同一值；旧 19 位存量自动迁移。
// 0.6.7：token 自动填入——登录汽水且汽水时长开关开时，内置默认
//        token 自动填入面板/存本机，不用手动填；signer-url.txt
//        第二行可发轮换后的新 token 覆盖（取签 401 强制刷新重试），
//        轮换不用重构建。内置/公开 token 等于公开：签名机只签
//        song-tab/action 两路径 + 限流，拿不到 Cookie/账号，
//        被滥用时轮换 token 即可（旧 token 服务端保留宽限期）。
// 0.6.6：签名机地址自动更新——固定位置 signer-url.txt 只发地址
//        不发 token，插件启动/取签失败拉取校验（https+Pinggy 后缀）
//        后自动填入，token 只填一次存本机。
// 0.6.5：汽水接外部签名机——song-tab/action 发前先向签名服务取
//        x-helios/x-medusa（URL 带 aid=386088，body 原文送签，
//        Cookie 不出手机）；签名地址/token 在面板汽水卡下填写存
//        NSUserDefaults，未填或取签失败整段留待补，不再无签名直发。
// 0.6.4：汽水仍不涨修复——移植真机 0.6.3 形态（LunaPC 4.0.0、applog
//        user/header/events 完整 envelope、/luna/pc/action play 计数），
//        并修成功判定：played_media/pc/action 看 body status_code，
//        非 0 不再当已发送、整段留待补重试；applog 带 user_id/device_id
//        归属（旧 ev_type batch 无身份，服务端无法归账号累计）。
// 0.6.0：新增酷狗音乐时长同步（grade_info 基线+增量，见酷狗段注释）
// 0.4.8：设置胶囊检测放宽（真机 score=3 只有设置标题命中、完成与特有
//        文本全空：标题/完成/特有文本任一强锚点 + presented 即判定），
//        [ui] 进简易日志，watcher 启动即扫，无完成锚点时胶囊纵坐标按标题行推算
// 0.4.7：汽水总时长没涨修复——applog 改官方 Slardar batch envelope
//        （{ev_type:batch,list:[...]}，旧带身份 {caller,user,header,events}
//        非官方形态）；另补真正计时长通道：结算段 played_media 回传
//        POST /luna/pc/feed/song-tab（libresoda media_ref.rs / SodaM
//        play_report.rs getMediaPlayed 口径，played_mills=本曲累计毫秒）
// 0.4.1：汽水最近播放成功判定放宽（code/status_code/err_code 数值或字符串
//        0、success 布尔），失败日志带脱敏响应前 200 字定位返回字段
// 0.4.0：新增汽水音乐时长同步（applog + 最近播放），删汽水探针
//
// 目标：给 Coda 注入后实现同平台听歌时长同步：网易云 NCBL、QQ、汽水。
//   1. swizzle -[MPNowPlayingInfoCenter setNowPlayingInfo:] 拿切歌/播放/暂停边沿；
//   2. 监听 Application Support/Coda/player-state.json 拿准确歌曲 id/平台/进度；
//   3. 读 Keychain music.savedAccounts.v1，凭证现读现用，日志绝不记录凭证值；
//   4. 入口：设置页左上角系统胶囊（时钟字形+「听歌时长上报」，锚点打分
//      检测设置页、左上已有其他插件元素自动让位）；双指长按（0.8s）任意
//      页面打开面板作兜底；
//   5. 网易云曲目走 NCBL `_plv`/`_pld` 上报，QQ 曲目走 imusic_tj 上报
//      （线缆层移植 Cyanic NeteaseNCBL.swift / QQDurationReporter.swift 上报子集，
//      段会计口径同 Cyanic：暂停/切歌结算、误触 <5s 不报、每日 24h 上限、
//      发送前失败进待补队列落盘补发，可能已达服务端者永不重发）；
//   6. 汽水曲目走字节 applog（audio_play / player_metrics progressed /
//      audio_over / audio_finish，协议字段对照 libresoda report.rs 与
//      SodaM play_report.rs 自己实现）+ 最近播放写入；汽水按周结算，
//      applog 实时发、服务端聚合，官方是否计入以周结算对数为准；
//   7. 日志页三开关（网易云/QQ/汽水时长同步，默认开，关则不结算不上报、待补保留）
//      与简易日志模式（默认简易，只显 boot/同步/上报结果/待补/ui 入口检测）。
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
#import <objc/message.h>
#import <os/log.h>
#import <CommonCrypto/CommonCrypto.h>
#import <CommonCrypto/CommonDigest.h>
#import <compression.h>

static NSString *const CDTVersion = @"0.6.18";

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
static BOOL CDTKugouSyncEnabled(void) { return CDTBoolDefault(@"cdt.kugouSync", YES); }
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
@property (nonatomic, assign) BOOL qishuiFinishReported;   // 本曲 finish 结算已入队（防 pause 吃满后漏发/重发）
@property (nonatomic, strong) NSString *lastQishuiResult;
@property (nonatomic, assign) BOOL flushingQishuiPending;
// 酷狗身份与上报状态（hash/mixSongID 来自 platformSong 扁平字段或 pluginData）
@property (nonatomic, strong) NSString *kugouHash;
@property (nonatomic, strong) NSString *kugouMixSongID;
@property (nonatomic, strong) NSString *lastKugouResult;
@property (nonatomic, assign) BOOL flushingKugouPending;
+ (instancetype)shared;
- (void)start;
- (NSString *)statusSummary;
- (void)recordStatsPlatform:(NSString *)platform seconds:(NSInteger)seconds trackKey:(NSString *)trackKey;
- (NSDictionary *)statsForPlatform:(NSString *)platform;
- (void)qishuiAutoFillSignerConfigWithCompletion:(void (^)(void))completion;
- (NSString *)qishuiValidatedSignerURL:(NSString *)candidate;
- (NSArray<NSString *> *)qishuiSignerCandidates;
// 0.6.16：云端官方听歌数据（异步、主线程回调、60 秒节流）。
- (NSString *)cloudStatTextForKey:(NSString *)key fallback:(NSString *)fallback;
- (void)refreshCloudStatsForce:(BOOL)force completion:(void (^)(void))completion;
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
- (void)qishuiLogMusicWallWithCredentials:(NSDictionary<NSString *, NSString *> *)credentials
                                 deviceID:(NSString *)deviceID;
- (void)settleKugouSegmentFinal:(BOOL)final completed:(BOOL)completed;
- (void)flushKugouPendingSegments;
- (NSMutableArray<NSDictionary *> *)kugouPendingSegments;
- (NSDictionary *)sendKugouSegment:(NSDictionary *)segment;
- (void)enqueueKugouSegment:(NSDictionary *)segment;
- (NSDictionary *)qqHTTP:(NSURLRequest *)request;
- (NSString *)qqPersisted:(NSString *)key generator:(NSString * (^)(void))generator;
- (NSString *)randomHex:(NSUInteger)byteCount uppercase:(BOOL)uppercase;
- (NSString *)persistedSyntheticValueForKey:(NSString *)key generator:(NSString * (^)(void))generator;
- (NSString *)dailyDateKey;
- (void)pollStateFile;
- (void)nowPlayingInfoChanged:(NSDictionary *)info;
// 0.6.16：云端官方听歌数据拉取。
- (void)fetchCloudStatForPlatform:(NSString *)platform;
- (void)fetchNeteaseCloudStat;
- (void)fetchQQCloudStat;
- (void)fetchQishuiCloudStat;
- (void)fetchKugouCloudStat;
- (void)storeCloudStatText:(NSString *)text forKey:(NSString *)key;
- (NSDictionary *)neteaseEapiPost:(NSString *)apiPath
                          payload:(NSDictionary *)payload
                       cookiePairs:(NSArray<NSArray<NSString *> *> *)pairs
                        statusOut:(NSInteger *)statusOut;
- (NSDictionary *)qqCloudBarType:(NSInteger)type
                            date:(NSString *)date
                     credentials:(NSDictionary *)cred
                       statusOut:(NSInteger *)statusOut
                         codeOut:(NSInteger *)codeOut;
@end

// 递归在 JSON 树里找指定 key（music_wall 的 listen_duration 位置多层嵌套）。
static id CDTFindJSONValue(id node, NSString *key, NSInteger depth) {
    if (!node || depth > 6) return nil;
    if ([node isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)node;
        if (dict[key]) return dict[key];
        for (id value in dict.allValues) {
            id found = CDTFindJSONValue(value, key, depth + 1);
            if (found) return found;
        }
    } else if ([node isKindOfClass:[NSArray class]]) {
        for (id value in (NSArray *)node) {
            id found = CDTFindJSONValue(value, key, depth + 1);
            if (found) return found;
        }
    }
    return nil;
}

// 0.6.13：切回 12-27 晚用 Windows 汽水 PC 4.0.0 抓包验证能涨时长的
// 真机指纹——固定返回 device_id=3515564171222387 /
// install_id=3515564171226483，并把旧版注册/合成缓存在 NSUserDefaults
// 的 cdt.qishuiDeviceID / cdt.qishuiInstallID 直接覆盖掉；
// iid=install_id、fp=device_id。
static NSString *const CDTQishuiFixedDeviceID = @"3515564171222387";
static NSString *const CDTQishuiFixedInstallID = @"3515564171226483";

// 0.6.16：云端时长展示文本（秒 -> X 小时 Y 分钟 / Y 分钟 / Z 秒）。
static NSString *CDTCloudDurationText(long long seconds) {
    if (seconds <= 0) return @"0 分钟";
    long long hours = seconds / 3600;
    long long minutes = (seconds % 3600) / 60;
    if (hours > 0) return [NSString stringWithFormat:@"%lld 小时 %lld 分钟", hours, minutes];
    if (minutes > 0) return [NSString stringWithFormat:@"%lld 分钟", minutes];
    return [NSString stringWithFormat:@"%lld 秒", seconds];
}

// JSON 数值容错：NSNumber 原样，纯数字字符串转 NSNumber，其余 nil。
static NSNumber *CDTNumberFromJSONValue(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return (NSNumber *)value;
    if ([value isKindOfClass:[NSString class]]) {
        NSString *text = [(NSString *)value stringByTrimmingCharactersInSet:
                          NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!text.length) return nil;
        NSScanner *scanner = [NSScanner scannerWithString:text];
        long long number = 0;
        if ([scanner scanLongLong:&number] && scanner.isAtEnd) return @(number);
    }
    return nil;
}

@implementation CDTObserver

+ (instancetype)shared {
    static CDTObserver *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [[CDTObserver alloc] init]; });
    return instance;
}

- (NSString *)statusSummary {
    return [NSString stringWithFormat:
        @"版本 %@\n当前歌曲：%@ — %@\n平台：%@（%@）\n时长 %.0fs，状态文件进度 %.0fs\n播放中：%@\n网易云同步：%@，NCBL 待补 %lu 段，最近结果 %@\nQQ 同步：%@，QQ 待补 %lu 段，最近结果 %@\n汽水同步：%@，汽水待补 %lu 段，最近结果 %@\n酷狗同步：%@，酷狗待补 %lu 段，最近结果 %@\n凭证枚举：\n%@",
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
        CDTKugouSyncEnabled() ? @"开" : @"关",
        (unsigned long)[self kugouPendingSegments].count,
        self.lastKugouResult ?: @"（暂无）",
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
        } else if ([platform isEqualToString:@"kugou"]) {
            handle = [self stringValue:platformSong[@"kugouHash"]]
                ?: [self stringValue:pluginData[@"kugouHash"]]
                ?: [self stringValue:pluginData[@"hash"]]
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
    NSString *kugouHash = [platform isEqualToString:@"kugou"] ? [self stringValue:handle] : nil;
    NSString *kugouMixSongID = [self stringValue:platformSong[@"kugouMixSongID"]]
        ?: [self stringValue:pluginData[@"kugouMixSongID"]]
        ?: [self stringValue:pluginData[@"mixsongid"]]
        ?: [self stringValue:pluginData[@"mixSongID"]];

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
        self.qishuiFinishReported = NO;
        self.kugouHash = kugouHash;
        self.kugouMixSongID = kugouMixSongID;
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
        self.qishuiFinishReported = NO;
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
    if ([self.platform isEqualToString:@"kugou"]) {
        [self settleKugouSegmentFinal:final completed:completed];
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
    NSNumber *httpStatus = response[@"status"] ?: @0;
    if (response[@"error"] || ![response[@"data"] length]) {
        return @{@"code": @-1, @"reason": response[@"error"] ?: @"无响应", @"status": httpStatus};
    }
    id root = [NSJSONSerialization JSONObjectWithData:response[@"data"] options:0 error:nil];
    if (![root isKindOfClass:[NSDictionary class]]) {
        return @{@"code": @-2, @"reason": @"响应非 JSON", @"status": httpStatus};
    }
    NSDictionary *rootDict = (NSDictionary *)root;
    NSInteger topCode = [rootDict[@"code"] integerValue];
    if (topCode != 0) {
        return @{@"code": @(topCode), @"reason": @"musicu 顶层 code", @"status": httpStatus};
    }
    NSDictionary *req = [rootDict[@"req_0"] isKindOfClass:[NSDictionary class]] ? rootDict[@"req_0"] : nil;
    if (!req) return @{@"code": @-3, @"reason": @"缺 req_0", @"status": httpStatus};
    NSInteger code = [req[@"code"] integerValue];
    if (code != 0) {
        return @{@"code": @(code), @"reason": @"req_0 code", @"status": httpStatus};
    }
    NSInteger subcode = [req[@"subcode"] integerValue];
    if (subcode != 0) {
        return @{@"code": @(subcode), @"reason": @"req_0 subcode", @"status": httpStatus};
    }
    NSDictionary *data = [req[@"data"] isKindOfClass:[NSDictionary class]] ? req[@"data"] : nil;
    if (!data) return @{@"code": @-4, @"reason": @"缺 data", @"status": httpStatus};
    return @{@"data": data, @"code": @0, @"status": httpStatus};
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
    // 0.6.14：pause 已把整首报满时 segment=0，切歌 final 仍要补发
    // audio_finish / player_metrics(finish)（每曲只补一次）。
    BOOL finishCatchUp = final && !self.qishuiFinishReported
        && cappedPlayed >= (completed ? 1 : 5);
    if ((segment < minimum && !finishCatchUp) || cappedPlayed >= 3 * 3600) {
        if (final) self.sessionClosed = YES;
        return;
    }
    NSInteger allowance = 24 * 3600 - [self qishuiDailyReportedSeconds];
    if (allowance <= 0 && !finishCatchUp) {
        CDTLog(@"[qishui] 今日上报已达 24 小时上限，跳过本段 trackID=%@ segment=%ld",
               self.qishuiTrackID, (long)segment);
        self.reportedSeconds += segment;
        if (final) self.sessionClosed = YES;
        return;
    }
    NSInteger reportSegment = MAX(0, MIN(segment, allowance));
    NSInteger cumulative = self.reportedSeconds + segment; // 整曲实际累计（= cappedPlayed）
    [self enqueueQishuiSegment:@{
        @"kind": @"duration",
        @"trackID": self.qishuiTrackID,
        @"seconds": @(reportSegment),
        @"cumulativeSeconds": @(MAX(cumulative, self.reportedSeconds + reportSegment)),
        @"duration": @(MAX(0, (NSInteger)llround(self.duration))),
        @"final": @(final),
        @"completed": @(completed),
    }];
    CDTLog(@"[qishui] 结算入队 trackID=%@ 本段=%lds 累计=%lds 曲长=%.0fs %@%@ 待补 %lu 段",
           self.qishuiTrackID, (long)reportSegment,
           (long)MAX(cumulative, self.reportedSeconds + reportSegment),
           self.duration, completed ? @"finished" : (final ? @"next" : @"pause"),
           (finishCatchUp && segment <= 0) ? @" finish补发" : @"",
           (unsigned long)[self qishuiPendingSegments].count);
    self.reportedSeconds += segment;
    if (final) {
        self.qishuiFinishReported = YES;
        self.sessionClosed = YES;
    }
    [self flushQishuiPendingSegments];
}

// 串行补发（专用队列同步跑发送链）：每轮最多尝试到期前 3 段，
// 0.6.15：发送前失败阶梯退避——首次 10s、再失败 30s、之后 60s 起翻倍
// 封顶 30min；退避到期自动再调一轮补发（不用等下一条播放事件）。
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
        NSInteger retryDelay = 0;
        while (tried < 3) {
            if (!CDTQishuiSyncEnabled()) break;
            now = (long long)NSDate.date.timeIntervalSince1970;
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
                // 0.6.15：阶梯退避——首次 10s、再失败 30s、之后 60s 起翻倍封顶 30min。
                NSInteger delay = attempts <= 1 ? 10
                    : (attempts == 2 ? 30 : MIN(60 * (1 << MIN(attempts - 3, 5)), 1800));
                segment[@"attempted"] = @NO;
                segment[@"attemptCount"] = @(attempts);
                segment[@"nextAttemptAt"] = @(now + delay);
                segment[@"queuedAt"] = @(now);
                if (found >= 0) segments[found] = segment;
                [self saveQishuiPendingSegments:segments];
                [CDTQishuiPendingLock() unlock];
                retryDelay = delay;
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
                if ([segment[@"kind"] isEqualToString:@"duration"]
                    && [segment[@"seconds"] integerValue] > 0) {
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
        dispatch_async(dispatch_get_main_queue(), ^{
            self.flushingQishuiPending = NO;
            // 0.6.15：退避到期自动再补发一轮，不依赖下一条播放事件；
            // 撞在签名机地址刚发布前后失败也能 10s/30s 内自动重试并当场重签。
            if (retryDelay > 0) {
                __weak typeof(self) weakSelf = self;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                    (int64_t)(retryDelay * NSEC_PER_SEC)),
                    dispatch_get_main_queue(), ^{
                        [weakSelf flushQishuiPendingSegments];
                });
            }
        });
    });
}

#pragma mark - 汽水 applog / 最近播放（同步跑在汽水串行队列）

- (NSString *)qishuiDeviceID {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![[defaults stringForKey:@"cdt.qishuiDeviceID"] isEqualToString:CDTQishuiFixedDeviceID])
        [defaults setObject:CDTQishuiFixedDeviceID forKey:@"cdt.qishuiDeviceID"];
    return CDTQishuiFixedDeviceID;
}

- (NSString *)qishuiInstallID {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![[defaults stringForKey:@"cdt.qishuiInstallID"] isEqualToString:CDTQishuiFixedInstallID])
        [defaults setObject:CDTQishuiFixedInstallID forKey:@"cdt.qishuiInstallID"];
    return CDTQishuiFixedInstallID;
}

// applog session_id：每进程一个 UUID（0.6.3 口径）。
- (NSString *)qishuiSessionID {
    static NSString *sessionID = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sessionID = NSUUID.UUID.UUIDString; });
    return sessionID;
}

// 进程启动时刻（duration_from_launch / running_duration 用）。
- (NSTimeInterval)qishuiLaunchUptime {
    static NSTimeInterval launch = 0;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ launch = NSProcessInfo.processInfo.systemUptime; });
    return launch;
}

- (double)qishuiLaunchDurationMS {
    double elapsed = NSProcessInfo.processInfo.systemUptime
        - [self qishuiLaunchUptime];
    return MAX(elapsed, 0) * 1000.0 + 1000.0;
}

// applog report_count：每进程递增计数（0.6.3 口径）。
- (NSInteger)qishuiNextReportCount {
    static NSInteger count = 0;
    @synchronized (self) { return ++count; }
}

- (NSDictionary *)qishuiApplogEvent:(NSString *)event params:(NSDictionary *)params {
    NSMutableDictionary *full = [params mutableCopy];
    if (!full[@"report_count"])
        full[@"report_count"] = @([self qishuiNextReportCount]);
    if (!full[@"duration_from_launch"])
        full[@"duration_from_launch"] = @([self qishuiLaunchDurationMS]);
    NSData *json = [NSJSONSerialization dataWithJSONObject:full options:0 error:nil];
    return @{
        @"event": event,
        @"params": json ? [[NSString alloc] initWithData:json
                                                encoding:NSUTF8StringEncoding] : @"{}",
        @"time": @((long long)NSDate.date.timeIntervalSince1970),
    };
}

- (NSDictionary *)qishuiMediaParams:(NSString *)trackID {
    // 0.6.3 真机全量（反汇编核对）。
    return @{
        @"group_type": @"track", @"group_id": trackID ?: @"",
        @"media_type": @"track", @"scene_name": @"track_reco",
        @"page": @"track_reco", @"queue_type": @"daily_mix",
        @"is_red_collected": @0, @"media_start_play_mode": @"loop",
        @"play_action_type": @"next", @"risk_result": @0,
        @"is_preview": @0, @"track_quality": @"highest",
        @"user_selected_quality": @"highest",
    };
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
        params[@"engine_version"] = @"v4";
        params[@"enable_disk_cache"] = @1;
        params[@"enable_player_precreate"] = @1;
        params[@"session_id"] = [self qishuiSessionID];
        params[@"extra_data"] = [NSString stringWithFormat:@"%@",
                                 segment[@"progress"] ?: @0];
        params[@"duration"] = @(MAX(0, duration));
        return @[[self qishuiApplogEvent:@"player_metrics" params:params]];
    }
    // duration：暂停只发 audio_over；切歌/播完补 audio_finish + finish 指标。
    NSInteger seconds = [segment[@"seconds"] integerValue];
    NSInteger cumulative = [segment[@"cumulativeSeconds"] integerValue];
    BOOL final = [segment[@"final"] boolValue];
    BOOL completed = [segment[@"completed"] boolValue];
    NSString *status = completed ? @"finished" : (final ? @"next" : @"pause");
    // 0.6.14：audio_over/finish 带整首累计时长；tick 仍只按本段增量。
    long long segmentMS = MAX(0, seconds) * 1000LL;
    long long cumulativeSeconds = cumulative > seconds ? cumulative : MAX(0, seconds);
    long long playedMS = cumulativeSeconds * 1000LL;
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
        metric[@"enable_disk_cache"] = @1;
        metric[@"enable_player_precreate"] = @1;
        metric[@"session_id"] = [self qishuiSessionID];
        metric[@"cost"] = @(playedMS);
        metric[@"duration"] = @(MAX(0, duration));
        metric[@"extra_data"] = @"";
        [events addObject:[self qishuiApplogEvent:@"player_metrics" params:metric]];
    }
    // 0.6.3：duration 段尾随 usage_statistics tick（增量 0 的 finish 补发不发）。
    if (seconds > 0) {
        long long nowMS = (long long)(NSDate.date.timeIntervalSince1970 * 1000);
        [events addObject:[self qishuiApplogEvent:@"usage_statistics" params:@{
            @"type": @"tick",
            @"datetime": [NSString stringWithFormat:@"%lld", nowMS],
            @"foreground_duration": @(segmentMS),
            @"background_duration": @0,
            @"duration": @(segmentMS),
        }]];
    }
    return events;
}

// 同步 HTTP（汽水队列内）：返回 @{status, data?, error?}，
// error 只带错误码不带凭证。HTTPShouldHandleCookies 关，cookie 手动带。
- (NSDictionary *)qishuiHTTP:(NSMutableURLRequest *)request {
    return [self qishuiHTTP:request timeout:20];
}

// 0.6.14：可指定超时，mcheck 试探用短超时，避免拖慢 play action。
- (NSDictionary *)qishuiHTTP:(NSMutableURLRequest *)request timeout:(NSTimeInterval)timeout {
    request.HTTPShouldHandleCookies = NO;
    request.timeoutInterval = timeout;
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
    int64_t waitSeconds = (int64_t)(timeout + 5);
    dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, waitSeconds * NSEC_PER_SEC));
    [session finishTasksAndInvalidate];
    NSMutableDictionary *result = [@{@"status": @(status)} mutableCopy];
    if (resultData) result[@"data"] = resultData;
    if (resultError) result[@"error"] = @(resultError.code);
    return result;
}


// 0.6.13：固定用 PC 真机指纹（已注册），不再走 device_register；
// 调用 qishuiDeviceID / qishuiInstallID 顺手把 NSUserDefaults 旧缓存
// 覆盖成真机指纹。device_register 端点/参数留档：log.snssdk.com/
// service/2/device_register/?aid=386088...（0.6.10 修过 host）。
- (BOOL)qishuiEnsureDeviceRegistered {
    [self qishuiDeviceID];
    [self qishuiInstallID];
    return YES;
}

// TT 公共 query（最近播放 0.4.2 真机已通口径，feed played_media 共用）。
- (NSString *)qishuiCommonQueryWithDeviceID:(NSString *)deviceID {
    // iid=install_id、fp=device_id（0.6.3 真机口径，注册号）。
    NSDictionary<NSString *, NSString *> *common = @{
        @"aid": @"386088", @"app_name": @"luna_pc", @"region": @"cn",
        @"geo_region": @"cn", @"os_region": @"cn", @"sim_region": @"",
        @"device_id": deviceID, @"cdid": @"", @"iid": [self qishuiInstallID],
        @"version_name": @"4.0.0", @"version_code": @"40000000",
        @"channel": @"official", @"build_mode": @"master",
        @"network_carrier": @"", @"ac": @"wifi",
        @"tz_name": NSTimeZone.localTimeZone.name ?: @"Asia/Shanghai",
        @"resolution": @"", @"device_platform": @"windows",
        @"device_type": @"Windows", @"os_version": @"Windows 11 Home China",
        @"fp": deviceID,
    };
    NSMutableArray<NSString *> *pairs = [NSMutableArray array];
    for (NSString *key in common) {
        [pairs addObject:[NSString stringWithFormat:@"%@=%@", key,
            [common[key] stringByAddingPercentEncodingWithAllowedCharacters:
                NSCharacterSet.URLQueryAllowedCharacterSet]]];
    }
    return [pairs componentsJoinedByString:@"&"];
}

// cookie 拼法：凭证 cookie 若已是 name=value 串原样带；缺 sessionid
// 时用 sessionid 凭证补拼（只拼不记日志）。
- (NSString *)qishuiCookieHeaderWithCredentials:(NSDictionary<NSString *, NSString *> *)credentials {
    NSString *cookieHeader = credentials[@"cookie"] ?: @"";
    NSString *sessionID = credentials[@"sessionid"] ?: @"";
    if (sessionID.length && ![cookieHeader containsString:@"sessionid="]) {
        NSString *pair = [NSString stringWithFormat:@"sessionid=%@", sessionID];
        cookieHeader = cookieHeader.length
            ? [NSString stringWithFormat:@"%@; %@", cookieHeader, pair] : pair;
    }
    if (cookieHeader.length && ![cookieHeader containsString:@"="]) {
        cookieHeader = [NSString stringWithFormat:@"sessionid=%@", cookieHeader];
    }
    return cookieHeader;
}

// 签名机配置固定发布位置：第一行地址、第二行 token（轮换时发新
// token 覆盖内置默认，插件自动拉取，不用重构建）。发在本仓 main。
// 多源按序兜底：GitHub API raw（避开 raw CDN 缓存）、raw CDN、
// ghfast.top 国内免 VPN 直连代理。
// 0.6.15：秒拉取——先取 main 最新 commit SHA（GitHub API，Accept: sha
// 只回 40 位 SHA），再用不可变 SHA 路径的 raw / ghfast 源排最前，
// 绕开 main 分支路径的 CDN 边缘缓存。
static NSString *const CDTSignerCommitSHAAPI =
    @"https://api.github.com/repos/AuqarX/coda-duration-tweak/commits/main?t=%lld";
static NSString *const CDTSignerURLSourceRawSHA =
    @"https://raw.githubusercontent.com/AuqarX/coda-duration-tweak/%@/signer-url.txt";
static NSString *const CDTSignerURLSourceGhfastSHA =
    @"https://ghfast.top/https://raw.githubusercontent.com/AuqarX/coda-duration-tweak/%@/signer-url.txt";
static NSString *const CDTSignerURLSourceAPI =
    @"https://api.github.com/repos/AuqarX/coda-duration-tweak/contents/signer-url.txt?ref=main&t=%lld";
static NSString *const CDTSignerURLSourceRaw =
    @"https://raw.githubusercontent.com/AuqarX/coda-duration-tweak/main/signer-url.txt?t=%lld";
static NSString *const CDTSignerURLSourceGhfast =
    @"https://ghfast.top/https://raw.githubusercontent.com/AuqarX/coda-duration-tweak/main/signer-url.txt?t=%lld";

// 内置默认 token（分段拼接防随手 grep；公开仓/公开 dylib 里等于公开，
// 只作签名机低权限门票：签名机只签两条路径+限流，无 Cookie/账号）。
static NSString *CDTBuiltInSignerToken(void) {
    return [NSString stringWithFormat:@"%@%@%@",
        @"12a43d3b4a940156", @"2721cf3070447090", @"2954805fdf0cda29"];
}

// 已登录汽水判定：savedAccounts qishui 凭证含 cookie/sessionid/userid 任一。
- (BOOL)qishuiLoggedIn {
    NSDictionary<NSString *, NSString *> *cred = [self credentialsForProvider:@"qishui"];
    return cred[@"cookie"].length || cred[@"sessionid"].length || cred[@"userid"].length;
}

// 登录汽水 + 汽水开关开时自动填 token（面板/取签共用）：配置拉不到
// 时用内置默认填入存本机。返回是否新填入。
- (BOOL)qishuiFillBuiltInTokenIfNeeded {
    if (!CDTQishuiSyncEnabled() || ![self qishuiLoggedIn]) return NO;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults stringForKey:@"cdt.qishuiSignerToken"].length) return NO;
    [defaults setObject:CDTBuiltInSignerToken() forKey:@"cdt.qishuiSignerToken"];
    CDTLog(@"[qishui] 签名机 token 已自动填入");
    return YES;
}

// 0.6.17：签名机地址统一校验（https、白名单后缀、无 user/pass/port/
// path、长度上限），合法返回规范化 https://host，否则 nil。
- (NSString *)qishuiValidatedSignerURL:(NSString *)candidate {
    NSString *trimmed = [candidate ?: @""
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length || trimmed.length > 128) return nil;
    NSURL *url = [NSURL URLWithString:trimmed];
    NSString *host = url.host.lowercaseString ?: @"";
    BOOL hostOK = [host hasSuffix:@".serveousercontent.com"]
        || [host hasSuffix:@".app.lhr.life"]
        || [host hasSuffix:@".run.pinggy-free.link"]
        || [host hasSuffix:@".pinggy.link"];
    if (![url.scheme.lowercaseString isEqualToString:@"https"] || !hostOK
        || url.user.length || url.password.length || url.port
        || (url.path.length && ![url.path isEqualToString:@"/"]))
        return nil;
    return [NSString stringWithFormat:@"https://%@", host];
}

// 0.6.17：取签候选按序 = 发布列表（lhr 主、Pinggy 备）+ 手动地址兜底
// + 旧版单地址存量（升级迁移，防手动值丢失），去重保序。
- (NSArray<NSString *> *)qishuiSignerCandidates {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    id stored = [defaults objectForKey:@"cdt.qishuiSignerURLs"];
    if ([stored isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)stored) {
            if (![item isKindOfClass:[NSString class]]) continue;
            NSString *clean = [self qishuiValidatedSignerURL:item];
            if (clean && ![candidates containsObject:clean])
                [candidates addObject:clean];
        }
    }
    for (NSString *key in @[@"cdt.qishuiSignerManualURL", @"cdt.qishuiSignerURL"]) {
        NSString *clean = [self qishuiValidatedSignerURL:
            [defaults stringForKey:key] ?: @""];
        if (clean && ![candidates containsObject:clean])
            [candidates addObject:clean];
    }
    return candidates;
}

// 拉最新签名机地址+token 并校验后填入（节流 10 分钟，force 跳过）。
// 地址校验：https、Pinggy 后缀、无 user/pass/端口/路径、长度上限，
// 防地址源被篡改把 token 发给假签名机。token 只在已登录汽水且
// 开关开时自动填入；overwriteToken=YES（取签 401/失败轮换重试）
// 时覆盖旧 token，否则只填空缺、保留手动填的值。返回是否变化。
- (BOOL)qishuiRefreshSignerConfigForce:(BOOL)force overwriteToken:(BOOL)overwriteToken {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (!force && now - [defaults doubleForKey:@"cdt.qishuiSignerURLFetchedAt"] < 600)
        return [self qishuiFillBuiltInTokenIfNeeded];
    [defaults setDouble:now forKey:@"cdt.qishuiSignerURLFetchedAt"];
    // 多源按序尝试，直到拿到 HTTP 200 且地址通过 hostOK 校验为止。
    // 防缓存参数：raw CDN 缓存约 5 分钟，隧道轮换后不带参数会拉到旧地址；
    // GitHub API 源带 Accept: raw 与 no-cache 头，更直接绕开 CDN 缓存。
    // 0.6.15：先取 main 最新 commit SHA（Accept: sha，no-cache，12s 超时，
    // 校验去空白后为 40 位十六进制），把不可变 SHA 路径的 raw / ghfast 源
    // 排最前；取 SHA 失败或非法则跳过，仅用原有 main 分支多源兜底。
    NSString *commitSHA = @"";
    NSURL *shaURL = [NSURL URLWithString:[NSString stringWithFormat:
        CDTSignerCommitSHAAPI, (long long)now]];
    if (shaURL) {
        NSMutableURLRequest *shaReq = [NSMutableURLRequest requestWithURL:shaURL
            cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:12];
        [shaReq setValue:@"application/vnd.github.sha" forHTTPHeaderField:@"Accept"];
        [shaReq setValue:@"no-cache" forHTTPHeaderField:@"Cache-Control"];
        [shaReq setValue:@"CodaDurationTweak" forHTTPHeaderField:@"User-Agent"];
        NSDictionary *shaResponse = [self qishuiHTTP:shaReq timeout:12];
        NSData *shaData = shaResponse[@"data"];
        if (!shaResponse[@"error"] && [shaResponse[@"status"] integerValue] == 200
            && shaData.length && shaData.length <= 128) {
            NSString *shaText = [[[NSString alloc] initWithData:shaData
                encoding:NSUTF8StringEncoding] ?: @""
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            NSCharacterSet *shaBad = [NSCharacterSet characterSetWithCharactersInString:
                @"0123456789abcdefABCDEF"].invertedSet;
            BOOL shaOK = shaText.length == 40
                && [shaText rangeOfCharacterFromSet:shaBad].location == NSNotFound;
            if (shaOK) commitSHA = shaText.lowercaseString;
        }
    }
    NSMutableArray<NSString *> *sources = [NSMutableArray array];
    if (commitSHA.length) {
        [sources addObject:[NSString stringWithFormat:CDTSignerURLSourceRawSHA, commitSHA]];
        [sources addObject:[NSString stringWithFormat:CDTSignerURLSourceGhfastSHA, commitSHA]];
    }
    [sources addObjectsFromArray:@[
        [NSString stringWithFormat:CDTSignerURLSourceAPI, (long long)now],
        [NSString stringWithFormat:CDTSignerURLSourceRaw, (long long)now],
        [NSString stringWithFormat:CDTSignerURLSourceGhfast, (long long)now],
    ]];
    NSArray<NSString *> *signerURLs = nil;
    NSArray<NSString *> *fields = nil;
    for (NSUInteger i = 0; i < sources.count; i++) {
        NSURL *sourceURL = [NSURL URLWithString:sources[i]];
        if (!sourceURL) continue;
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:sourceURL
            cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20];
        [req setValue:@"no-cache" forHTTPHeaderField:@"Cache-Control"];
        [req setValue:@"CodaDurationTweak" forHTTPHeaderField:@"User-Agent"];
        if ([sourceURL.host.lowercaseString isEqualToString:@"api.github.com"]) {
            [req setValue:@"application/vnd.github.raw+json" forHTTPHeaderField:@"Accept"];
        }
        NSDictionary *response = [self qishuiHTTP:req];
        NSData *data = response[@"data"];
        if (response[@"error"] || [response[@"status"] integerValue] != 200
            || !data.length || data.length > 1024)
            continue;
        // 同一套安全校验对 SHA 源与 main 兜底源一视同仁（https、Pinggy
        // 后缀、无 user/pass/port/path、长度、token 字符集与长度）。
        NSString *text = [[NSString alloc] initWithData:data
                                               encoding:NSUTF8StringEncoding] ?: @"";
        NSArray<NSString *> *lines = [text componentsSeparatedByCharactersInSet:
            NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSMutableArray<NSString *> *parsed = [NSMutableArray array];
        for (NSString *line in lines) if (line.length) [parsed addObject:line];
        // 0.6.17：多行解析——逐行校验收集地址（保序去重），非地址行
        // 留作 token 候选；至少一条合法地址才接受该源。
        NSMutableArray<NSString *> *urls = [NSMutableArray array];
        for (NSString *line in parsed) {
            NSString *clean = [self qishuiValidatedSignerURL:line];
            if (clean && ![urls containsObject:clean]) [urls addObject:clean];
        }
        if (!urls.count) continue;
        signerURLs = urls;
        fields = parsed;
        break;
    }
    if (!fields) {
        CDTLog(@"[qishui] 拉取签名机配置失败");
        return [self qishuiFillBuiltInTokenIfNeeded];
    }
    BOOL changed = NO;
    // 升级迁移：旧单地址不在新列表且无手动值时，先存为手动兜底再覆盖
    // 兼容键，防用户手动填的可达地址被自动更新冲掉。
    NSString *legacy = [self qishuiValidatedSignerURL:
        [defaults stringForKey:@"cdt.qishuiSignerURL"] ?: @""];
    if (legacy && ![signerURLs containsObject:legacy]
        && ![defaults stringForKey:@"cdt.qishuiSignerManualURL"].length)
        [defaults setObject:legacy forKey:@"cdt.qishuiSignerManualURL"];
    NSArray *oldURLs = [defaults objectForKey:@"cdt.qishuiSignerURLs"];
    if (![signerURLs isEqual:oldURLs]) {
        [defaults setObject:signerURLs forKey:@"cdt.qishuiSignerURLs"];
        [defaults setObject:signerURLs.firstObject ?: @""
                     forKey:@"cdt.qishuiSignerURL"];
        CDTLog(@"[qishui] 签名机地址已自动更新（%lu 条）",
               (unsigned long)signerURLs.count);
        changed = YES;
    }
    NSString *remoteToken = @"";
    for (NSString *line in fields) {
        if (![self qishuiValidatedSignerURL:line]) { remoteToken = line; break; }
    }
    NSCharacterSet *tokenBad = [NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-"].invertedSet;
    BOOL tokenOK = remoteToken.length >= 16 && remoteToken.length <= 128
        && [remoteToken rangeOfCharacterFromSet:tokenBad].location == NSNotFound;
    if (tokenOK && CDTQishuiSyncEnabled() && [self qishuiLoggedIn]) {
        NSString *oldToken = [defaults stringForKey:@"cdt.qishuiSignerToken"] ?: @"";
        if (![remoteToken isEqualToString:oldToken]
            && (overwriteToken || !oldToken.length)) {
            [defaults setObject:remoteToken forKey:@"cdt.qishuiSignerToken"];
            CDTLog(@"[qishui] 签名机 token 已自动填入");
            changed = YES;
        }
    }
    if ([self qishuiFillBuiltInTokenIfNeeded]) changed = YES;
    return changed;
}

// 面板/开关触发：后台拉配置自动填地址+token，完成回主线程刷新面板。
- (void)qishuiAutoFillSignerConfigWithCompletion:(void (^)(void))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [self qishuiRefreshSignerConfigForce:YES overwriteToken:NO];
        if (completion) dispatch_async(dispatch_get_main_queue(), completion);
    });
}

// 外部签名机（云电脑 Wine+bdms）：只送 {url,ua,body}，Cookie 不出手机。
// 地址/token 自动拉取填入（登录汽水+开关开）；失败返回 NO 留待补。
// 0.6.14：allowRefresh=NO 用于非关键试探请求（mcheck）：取签失败不刷新
// 配置、不覆盖 token、不刷「留待补」日志，避免干扰主链路。
- (BOOL)qishuiApplySignatureToRequest:(NSMutableURLRequest *)request
                             bodyData:(NSData *)bodyData
                         allowRefresh:(BOOL)allowRefresh
                              retried:(BOOL)retried
                           logFailure:(BOOL)logFailure {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSArray<NSString *> *candidates = [self qishuiSignerCandidates];
    NSString *token = [defaults stringForKey:@"cdt.qishuiSignerToken"] ?: @"";
    if ((!token.length || !candidates.count) && !retried && allowRefresh) {
        // 登录汽水+开关开时自动填 token/地址，再重试一次。
        [self qishuiRefreshSignerConfigForce:YES overwriteToken:NO];
        return [self qishuiApplySignatureToRequest:request bodyData:bodyData
                                     allowRefresh:allowRefresh retried:YES logFailure:logFailure];
    }
    if (!token.length) {
        if (logFailure) CDTLog(@"[qishui] 签名机 token 未自动填入（未登录汽水或开关关），留待补");
        return NO;
    }
    if (!candidates.count) {
        if (logFailure) CDTLog(@"[qishui] 签名机地址未取到，留待补");
        return NO;
    }
    NSString *body = [[NSString alloc] initWithData:bodyData
                                           encoding:NSUTF8StringEncoding] ?: @"";
    // deviceId 与 URL device_id 同一 16 位值，签名机据此 re-init bdms，
    // 签名绑的设备与请求/applog 一致（旧 19 位被 worker 忽略用占位）。
    NSDictionary *payload = @{
        @"url": request.URL.absoluteString ?: @"",
        @"ua": [request valueForHTTPHeaderField:@"User-Agent"] ?: @"",
        @"body": body,
        @"deviceId": [self qishuiDeviceID],
    };
    NSData *payloadData = [NSJSONSerialization dataWithJSONObject:payload
                                                          options:0 error:nil];
    if (!payloadData) return NO;
    // 0.6.17：候选地址按序逐个尝试（lhr 主、Pinggy 备、手动兜底），
    // 单个失败切下一个；全部失败才强制拉新配置重试一轮。
    NSDictionary *headers = nil;
    NSInteger lastStatus = 0;
    for (NSString *base in candidates) {
        NSMutableURLRequest *signRequest = [NSMutableURLRequest requestWithURL:
            [NSURL URLWithString:[base stringByAppendingString:@"/sign"]]];
        signRequest.HTTPMethod = @"POST";
        [signRequest setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        [signRequest setValue:token forHTTPHeaderField:@"x-signer-token"];
        signRequest.HTTPBody = payloadData;
        // lhr 免费档限速延迟可达十余秒，主链路给 25 秒；试探请求 10 秒。
        NSDictionary *response = [self qishuiHTTP:signRequest
                                          timeout:allowRefresh ? 25 : 10];
        lastStatus = [response[@"status"] integerValue];
        id parsed = response[@"data"]
            ? [NSJSONSerialization JSONObjectWithData:response[@"data"] options:0 error:nil]
            : nil;
        NSDictionary *candidateHeaders = [parsed isKindOfClass:[NSDictionary class]]
            ? parsed[@"headers"] : nil;
        if (!response[@"error"] && lastStatus == 200
            && [candidateHeaders isKindOfClass:[NSDictionary class]]
            && [candidateHeaders[@"X-Helios"] length]
            && [candidateHeaders[@"X-Medusa"] length]) {
            headers = candidateHeaders;
            break;
        }
    }
    if (!headers) {
        if (logFailure) CDTLog(@"[qishui] 取签名失败 HTTP %ld（%lu 个地址均失败），留待补",
                               (long)lastStatus, (unsigned long)candidates.count);
        if (allowRefresh && !retried
            && [self qishuiRefreshSignerConfigForce:YES overwriteToken:YES])
            return [self qishuiApplySignatureToRequest:request bodyData:bodyData
                                         allowRefresh:allowRefresh retried:YES logFailure:logFailure];
        return NO;
    }
    for (NSString *name in headers) {
        if ([name isKindOfClass:[NSString class]]
            && [headers[name] isKindOfClass:[NSString class]])
            [request setValue:headers[name] forHTTPHeaderField:name];
    }
    // 0.6.13：签名长度每次请求都一样，同一种形态每进程只记一行，避免刷屏。
    NSString *signatureShape = [NSString stringWithFormat:@"%lu/%lu/%lu",
        (unsigned long)[headers[@"X-Helios"] length],
        (unsigned long)[headers[@"X-Medusa"] length],
        (unsigned long)[self qishuiDeviceID].length];
    static NSMutableSet<NSString *> *seenSignatureShapes = nil;
    static dispatch_once_t shapeOnce;
    dispatch_once(&shapeOnce, ^{ seenSignatureShapes = [NSMutableSet set]; });
    if (![seenSignatureShapes containsObject:signatureShape] && seenSignatureShapes.count < 8) {
        [seenSignatureShapes addObject:signatureShape];
        CDTLog(@"[qishui] 已取签名 helios=%lu medusa=%lu device_id=%lu位",
               (unsigned long)[headers[@"X-Helios"] length],
               (unsigned long)[headers[@"X-Medusa"] length],
               (unsigned long)[self qishuiDeviceID].length);
    }
    return YES;
}

- (BOOL)qishuiApplySignatureToRequest:(NSMutableURLRequest *)request
                             bodyData:(NSData *)bodyData {
    return [self qishuiApplySignatureToRequest:request bodyData:bodyData
                                  allowRefresh:YES retried:NO logFailure:YES];
}

- (BOOL)qishuiApplySignatureToRequest:(NSMutableURLRequest *)request
                             bodyData:(NSData *)bodyData
                             retried:(BOOL)retried {
    return [self qishuiApplySignatureToRequest:request bodyData:bodyData
                                  allowRefresh:YES retried:retried logFailure:YES];
}

- (void)qishuiApplyStubToRequest:(NSMutableURLRequest *)request bodyData:(NSData *)bodyData {
    unsigned char digest[CC_MD5_DIGEST_LENGTH];
    CC_MD5(bodyData.bytes, (CC_LONG)bodyData.length, digest);
    NSMutableString *stub = [NSMutableString stringWithCapacity:CC_MD5_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_MD5_DIGEST_LENGTH; i++) [stub appendFormat:@"%02X", digest[i]];
    [request setValue:stub forHTTPHeaderField:@"X-SS-STUB"];
}

// 响应 body 脱敏摘要（前 200 字，cookie/session/token 值抹掉）。
- (NSString *)qishuiSanitizedBodySummary:(NSData *)data {
    if (!data.length) return @"";
    NSString *body = [[NSString alloc] initWithData:data
                                           encoding:NSUTF8StringEncoding] ?: @"";
    NSRegularExpression *secret = [NSRegularExpression
        regularExpressionWithPattern:
            @"(?i)\"(cookie|sessionid|session_id|token|access_token|refresh_token)\"\\s*:\\s*\"[^\"]*\""
        options:0 error:nil];
    body = [secret stringByReplacingMatchesInString:body options:0
        range:NSMakeRange(0, body.length) withTemplate:@"\"$1\":\"***\""];
    body = [[body componentsSeparatedByCharactersInSet:
        NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@" "];
    if (body.length > 200) body = [body substringToIndex:200];
    return body;
}

// 真正计时长通道（0.4.7）：官方 getMediaPlayed 把最近播过曲目连实际
// 播放毫秒 played_mills 随推荐流请求回传，服务端据此累计总时长
// （libresoda media_ref.rs 明示；applog 只是埋点）。无 PC 签名器时
// libresoda 同样无签名直发，本机照最近播放已通口径发；成功与否看
// 回包 status_code，日志单独记，不拖累 applog 段结果。
- (BOOL)sendQishuiPlayedMediaForSegment:(NSDictionary *)segment
                            credentials:(NSDictionary<NSString *, NSString *> *)credentials
                               deviceID:(NSString *)deviceID {
    NSInteger cumulative = [segment[@"cumulativeSeconds"] integerValue];
    if (cumulative <= 0) cumulative = [segment[@"seconds"] integerValue];
    if (cumulative <= 0) return NO;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSInteger feedCount = [defaults integerForKey:@"cdt.qishuiFeedCount"] + 1;
    [defaults setInteger:feedCount forKey:@"cdt.qishuiFeedCount"];
    NSDictionary *body = @{
        @"played_media": @[@{
            @"media_id": segment[@"trackID"] ?: @"",
            @"type": @"track", @"media_type": @"track",
            @"duration": @([segment[@"duration"] integerValue]),
            @"played_mills": @(cumulative * 1000),
        }],
        @"is_first_request": @NO,
        @"is_did_first_request": @NO,
        @"feed_counts": @{@"mix_session_count": @(feedCount)},
    };
    NSData *bodyData = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    if (!bodyData) return NO;
    NSString *url = [NSString stringWithFormat:
        @"https://api.qishui.com/luna/pc/feed/song-tab?%@",
        [self qishuiCommonQueryWithDeviceID:deviceID]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:url]];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"LunaPC/4.0.0(604844871)" forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"foreground" forHTTPHeaderField:@"x-luna-background-type"];
    [request setValue:@"0" forHTTPHeaderField:@"x-luna-is-background-req"];
    [request setValue:@"1" forHTTPHeaderField:@"x-luna-is-local-user"];
    [self qishuiApplyStubToRequest:request bodyData:bodyData];
    if (![self qishuiApplySignatureToRequest:request bodyData:bodyData]) return NO;
    NSString *cookieHeader = [self qishuiCookieHeaderWithCredentials:credentials];
    if (cookieHeader.length) [request setValue:cookieHeader forHTTPHeaderField:@"Cookie"];
    request.HTTPBody = bodyData;
    NSDictionary *response = [self qishuiHTTP:request];
    NSInteger status = [response[@"status"] integerValue];
    NSString *summary = [self qishuiSanitizedBodySummary:response[@"data"]];
    BOOL ok = !response[@"error"] && status >= 200 && status < 300;
    if (ok && [response[@"data"] length]) {
        id parsed = [NSJSONSerialization JSONObjectWithData:response[@"data"]
                                                      options:0 error:nil];
        if ([parsed isKindOfClass:[NSDictionary class]]) {
            NSDictionary *dict = (NSDictionary *)parsed;
            for (NSString *key in @[@"status_code", @"code", @"err_code"]) {
                id value = dict[key];
                if ([value isKindOfClass:[NSNumber class]]
                    || [value isKindOfClass:[NSString class]]) {
                    if ([value integerValue] != 0) ok = NO;
                }
            }
        }
    }
    if (ok) {
        CDTLog(@"[qishui] played_media 已回传 trackID=%@ played_mills=%ld HTTP %ld",
               segment[@"trackID"], (long)(cumulative * 1000), (long)status);
    } else {
        CDTLog(@"[qishui] played_media 回传被拒 trackID=%@ played_mills=%ld HTTP %ld body=%@",
               segment[@"trackID"], (long)(cumulative * 1000), (long)status, summary);
    }
    return ok;
}

// 0.6.14：开播前 mcheck 试探（PC 4.0.0 抓包 Entry 50/103，在 play action
// 之前）。非阻塞容错：取签失败 / 签名机拒签 / HTTP 非 2xx / 网络错都只记
// 一条简短日志并跳过，返回值 void，绝不影响 start 段 mcs、最近播放与
// play action。
- (void)qishuiTryMcheckForSegment:(NSDictionary *)segment
                      credentials:(NSDictionary<NSString *, NSString *> *)credentials
                         deviceID:(NSString *)deviceID {
    if (!CDTQishuiSyncEnabled()) return;
    NSString *trackID = segment[@"trackID"];
    if (!trackID.length) return;
    NSInteger durationSec = [segment[@"duration"] integerValue];
    NSDictionary *body = @{
        @"media_list": @[@{
            @"type": @"track",
            @"id": trackID,
            @"play_count": @{@"600": @0, @"3600": @0, @"86400": @0},
            @"attr": @{@"duration": @(MAX(0, durationSec) * 1000)},
        }],
        @"scene": @1,
        @"scene_name": @"track_reco",
        @"queue_type": @"daily_mix",
    };
    NSData *bodyData = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    if (!bodyData) return;
    NSString *url = [NSString stringWithFormat:
        @"https://api.qishui.com/luna/pc/mcheck?%@",
        [self qishuiCommonQueryWithDeviceID:deviceID]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:url]];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"LunaPC/4.0.0(604844871)" forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"foreground" forHTTPHeaderField:@"x-luna-background-type"];
    [request setValue:@"0" forHTTPHeaderField:@"x-luna-is-background-req"];
    [request setValue:@"1" forHTTPHeaderField:@"x-luna-is-local-user"];
    [self qishuiApplyStubToRequest:request bodyData:bodyData];
    if (![self qishuiApplySignatureToRequest:request bodyData:bodyData
                                allowRefresh:NO retried:NO logFailure:NO]) {
        CDTLog(@"[qishui] mcheck 跳过 trackID=%@（未取到签名）", trackID);
        return;
    }
    NSString *cookieHeader = [self qishuiCookieHeaderWithCredentials:credentials];
    if (cookieHeader.length) [request setValue:cookieHeader forHTTPHeaderField:@"Cookie"];
    request.HTTPBody = bodyData;
    NSDictionary *response = [self qishuiHTTP:request timeout:8];
    NSInteger status = [response[@"status"] integerValue];
    BOOL ok = !response[@"error"] && status >= 200 && status < 300;
    if (ok) {
        CDTLog(@"[qishui] mcheck trackID=%@ HTTP %ld", trackID, (long)status);
    } else {
        CDTLog(@"[qishui] mcheck 跳过 trackID=%@ HTTP %ld%@", trackID, (long)status,
               response[@"error"] ? [NSString stringWithFormat:@" err=%@", response[@"error"]] : @"");
    }
}

// 播放计数通道（0.6.3 真机形态）：开播发 /luna/pc/action play，
// 服务端先有 play 记录，applog 时长才有归属曲目可累计。
- (BOOL)sendQishuiPlayActionForSegment:(NSDictionary *)segment
                           credentials:(NSDictionary<NSString *, NSString *> *)credentials
                              deviceID:(NSString *)deviceID {
    // 0.6.3 真机平铺字段（无 feed 嵌套 dict）。
    NSDictionary *body = @{@"actions": @[@{
        @"action_type": @"play", @"item_type": @"track",
        @"item_id": segment[@"trackID"] ?: @"",
        @"scene_name": @"track_reco", @"queue_type": @"daily_mix",
        @"sub_queue_type": @"",
        @"is_collected": @NO, @"need_report_feed": @NO,
        @"feed_request_id": @"", @"is_listen_video": @NO,
    }]};
    NSData *bodyData = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    if (!bodyData) return NO;
    NSString *url = [NSString stringWithFormat:
        @"https://api.qishui.com/luna/pc/action?%@",
        [self qishuiCommonQueryWithDeviceID:deviceID]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:url]];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"LunaPC/4.0.0(604844871)" forHTTPHeaderField:@"User-Agent"];
    [self qishuiApplyStubToRequest:request bodyData:bodyData];
    if (![self qishuiApplySignatureToRequest:request bodyData:bodyData]) return NO;
    NSString *cookieHeader = [self qishuiCookieHeaderWithCredentials:credentials];
    if (cookieHeader.length) [request setValue:cookieHeader forHTTPHeaderField:@"Cookie"];
    request.HTTPBody = bodyData;
    NSDictionary *response = [self qishuiHTTP:request];
    NSInteger status = [response[@"status"] integerValue];
    BOOL ok = !response[@"error"] && status >= 200 && status < 300;
    if (ok && [response[@"data"] length]) {
        id parsed = [NSJSONSerialization JSONObjectWithData:response[@"data"]
                                                      options:0 error:nil];
        if ([parsed isKindOfClass:[NSDictionary class]]) {
            NSDictionary *dict = (NSDictionary *)parsed;
            for (NSString *key in @[@"status_code", @"code", @"err_code"]) {
                id value = dict[key];
                if (([value isKindOfClass:[NSNumber class]]
                     || [value isKindOfClass:[NSString class]])
                    && [value integerValue] != 0) ok = NO;
            }
        }
    }
    if (ok) {
        CDTLog(@"[qishui] play action trackID=%@ HTTP %ld 已接受",
               segment[@"trackID"], (long)status);
    } else {
        CDTLog(@"[qishui] play action trackID=%@ HTTP %ld 被拒 body=%@",
               segment[@"trackID"], (long)status,
               [self qishuiSanitizedBodySummary:response[@"data"]]);
    }
    return ok;
}

// 0.6.13 诊断：/luna/me/music_wall 拉汽水官方总时长（listen_duration:
// total_duration 总时长 / week_duration 周时长），直接打进日志方便看
// 官方数字涨没涨。300 秒节流（开机后首次汽水同步或后台定时刷一次）。
// 签名机只签 song-tab/action：取签失败也照发（带 Cookie）并在日志
// 标明 signed=0，不阻断诊断。
- (void)qishuiLogMusicWallWithCredentials:(NSDictionary<NSString *, NSString *> *)credentials
                                 deviceID:(NSString *)deviceID {
    if (!CDTQishuiSyncEnabled()) return;
    static NSTimeInterval lastMusicWallAt = 0;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (now - lastMusicWallAt < 300) return;
    lastMusicWallAt = now;
    NSDictionary *body = @{
        @"ab_param": @"", @"recent_rankings_version": @"", @"schema_extra": @"",
    };
    NSData *bodyData = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    if (!bodyData) return;
    NSString *url = [NSString stringWithFormat:
        @"https://api.qishui.com/luna/me/music_wall?%@",
        [self qishuiCommonQueryWithDeviceID:deviceID]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:url]];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"LunaPC/4.0.0(604844871)" forHTTPHeaderField:@"User-Agent"];
    [self qishuiApplyStubToRequest:request bodyData:bodyData];
    BOOL signedOK = [self qishuiApplySignatureToRequest:request bodyData:bodyData];
    NSString *cookieHeader = [self qishuiCookieHeaderWithCredentials:credentials];
    if (cookieHeader.length) [request setValue:cookieHeader forHTTPHeaderField:@"Cookie"];
    request.HTTPBody = bodyData;
    NSDictionary *response = [self qishuiHTTP:request];
    NSInteger status = [response[@"status"] integerValue];
    NSData *data = response[@"data"];
    id parsed = data.length
        ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    id listen = CDTFindJSONValue(parsed, @"listen_duration", 0);
    id total = listen ? CDTFindJSONValue(listen, @"total_duration", 0) : nil;
    id week = listen ? CDTFindJSONValue(listen, @"week_duration", 0) : nil;
    if (!total && listen && ![listen isKindOfClass:[NSDictionary class]]
        && ![listen isKindOfClass:[NSArray class]]) {
        total = listen;
    }
    if (total || week) {
        CDTLog(@"[qishui] music_wall HTTP %ld signed=%d total_duration=%@ week_duration=%@ body=%@",
               (long)status, signedOK ? 1 : 0, total ?: @"?", week ?: @"?",
               [self qishuiSanitizedBodySummary:data]);
    } else {
        CDTLog(@"[qishui] music_wall HTTP %ld signed=%d body=%@",
               (long)status, signedOK ? 1 : 0,
               [self qishuiSanitizedBodySummary:data]);
    }
}

// 发送一段：outcome 0=已发送 1=发送前失败留队 2=终局丢弃。
// applog 用官方 Slardar batch envelope；最近播放只在开播段写，
// 失败不拖累 applog 结果，日志单独记。
- (NSDictionary *)sendQishuiSegment:(NSDictionary *)segment {
    NSDictionary<NSString *, NSString *> *credentials =
        [self credentialsForProvider:@"qishui"];
    NSString *cookie = credentials[@"cookie"];
    NSString *userID = credentials[@"userid"] ?: @"";
    if (!cookie.length && !userID.length) {
        return @{@"outcome": @1, @"reason": @"汽水凭证不可用（未登录）"};
    }
    if (![self qishuiEnsureDeviceRegistered]) {
        return @{@"outcome": @1, @"reason": @"汽水 device_register 未成功"};
    }
    NSString *deviceID = [self qishuiDeviceID];
    // 0.6.13 诊断：每进程首段打印一行无敏身份检查（只打位数，不打具体值）。
    static dispatch_once_t qishuiIdentityLogOnce;
    dispatch_once(&qishuiIdentityLogOnce, ^{
        NSCharacterSet *nonDigit = NSCharacterSet.decimalDigitCharacterSet.invertedSet;
        BOOL numeric = userID.length > 0
            && [userID rangeOfCharacterFromSet:nonDigit].location == NSNotFound;
        CDTLog(@"[qishui] 身份检查 user_id=%lu位(纯数字=%d) device_id=%lu位",
               (unsigned long)userID.length, numeric ? 1 : 0,
               (unsigned long)deviceID.length);
    });
    // 0.6.13 诊断：顺带拉官方总时长进日志（内部 300 秒节流）。
    [self qishuiLogMusicWallWithCredentials:credentials deviceID:deviceID];
    // 0.4.7：官方 Slardar batch envelope（libresoda applog_body）：
    // {ev_type:batch,list:[events]}。旧 {caller,user,header,events}
    // 带身份形态非官方 MCS 形态（libresoda legacy_applog_body 仅留调试），
    // 真机总时长没涨第一嫌疑即此。身份归属靠 Cookie 头带账号。
    // 官方 MCS envelope 带 user/header 身份归属；无身份 batch 服务端
    // 只能当匿名埋点，总时长不归账号（真机 0.4.8/0.6.0 不涨根因）。
    // applog install_id 与 device_id 同一 16 位值（全链路对齐）。
    // 0.6.3 真机 envelope（反汇编核对）：user_type=12、custom 为
    // 13 键 JSON 字符串、header 带 channel/pc_channel、无 install_id。
    BOOL isPlaying = ![segment[@"kind"] isEqualToString:@"duration"]
        || ![segment[@"final"] boolValue];
    NSDictionary *custom = @{
        @"pc_channel": @"official", @"scale_factor": @1.5,
        @"readable_os_version": @"10",
        @"is_playing": @(isPlaying), @"is_background": @0,
        @"background_type": @"foreground",
        @"user_login_status": @1, @"user_vip_status": @1,
        @"network_type": @"", @"os_arch": @"x64",
        @"pc_channel_vip_buy_qualification": @1,
        @"auto_startup": @0,
        @"running_duration": @((long long)([self qishuiLaunchDurationMS] / 1000)),
    };
    NSData *customData = [NSJSONSerialization dataWithJSONObject:custom
                                                         options:0 error:nil];
    NSString *customJSON = customData
        ? [[NSString alloc] initWithData:customData
                                encoding:NSUTF8StringEncoding] : @"{}";
    NSDictionary *body = @{
        @"caller": @"luna.desktop.client",
        @"user": @{
            @"user_unique_id": deviceID, @"user_type": @12,
            @"user_id": userID,
            @"user_is_auth": @YES, @"user_is_login": @YES,
            @"device_id": deviceID,
        },
        @"header": @{
            @"app_id": @386088, @"app_channel": @"master",
            @"channel": @"master", @"pc_channel": @"official",
            @"app_version": @"4.0.0", @"os_name": @"windows",
            @"os_version": @"10.0.22631",
            @"resolution": @"1707x1067",
            @"custom": customJSON,
        },
        @"events": [self qishuiEventsForSegment:segment],
    };
    NSData *bodyData = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    if (!bodyData) return @{@"outcome": @2, @"reason": @"applog 组装失败"};
    NSMutableURLRequest *request = [NSMutableURLRequest
        requestWithURL:[NSURL URLWithString:@"https://mcs.zijieapi.com/v1/json"]];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"Cronet/TTNetVersion:992a646e 2026-06-12 QuicVersion:40cc763c 2025-07-01"
        forHTTPHeaderField:@"User-Agent"];
    [self qishuiApplyStubToRequest:request bodyData:bodyData];
    // 0.6.3 真机 applog 不带 Cookie，身份靠 user/device_id 归属。
    request.HTTPBody = bodyData;
    NSDictionary *response = [self qishuiHTTP:request];
    // 0.6.13 诊断：mcs 回包脱敏摘要（异常回包、前 3 次或距上次 60 秒才打，避免刷屏）。
    NSInteger status = [response[@"status"] integerValue];
    static NSInteger mcsLogCount = 0;
    static NSTimeInterval mcsLastLoggedAt = 0;
    NSTimeInterval mcsNow = NSDate.date.timeIntervalSince1970;
    BOOL mcsAbnormal = response[@"error"] != nil || status < 200 || status >= 300;
    if (mcsAbnormal || mcsLogCount < 3 || mcsNow - mcsLastLoggedAt >= 60) {
        mcsLogCount++;
        mcsLastLoggedAt = mcsNow;
        CDTLog(@"[qishui] mcs HTTP %ld body=%@", (long)status,
               [self qishuiSanitizedBodySummary:response[@"data"]]);
    }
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
        NSString *recentURL = [NSString stringWithFormat:
            @"https://api.qishui.com/luna/me/recently-played?%@",
            [self qishuiCommonQueryWithDeviceID:deviceID]];
        NSDictionary *recentBody = @{@"track_ids": @[segment[@"trackID"]]};
        NSData *recentBodyData = [NSJSONSerialization dataWithJSONObject:recentBody
                                                                 options:0 error:nil];
        NSMutableURLRequest *recent = [NSMutableURLRequest requestWithURL:
            [NSURL URLWithString:recentURL]];
        recent.HTTPMethod = @"POST";
        [recent setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        [recent setValue:@"LunaPC/4.0.0(604844871)" forHTTPHeaderField:@"User-Agent"];
        [recent setValue:@"https://www.qishui.com/" forHTTPHeaderField:@"Referer"];
        [self qishuiApplyStubToRequest:recent bodyData:recentBodyData];
        [recent setValue:[self qishuiCookieHeaderWithCredentials:credentials]
            forHTTPHeaderField:@"Cookie"];
        recent.HTTPBody = recentBodyData;
        NSDictionary *recentResponse = [self qishuiHTTP:recent];
        NSInteger recentStatus = [recentResponse[@"status"] integerValue];
        BOOL recentOK = !recentResponse[@"error"] && recentStatus >= 200 && recentStatus < 300;
        NSString *responseBody = [self qishuiSanitizedBodySummary:recentResponse[@"data"]];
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
    if ([segment[@"kind"] isEqualToString:@"start"]) {
        [self qishuiTryMcheckForSegment:segment credentials:credentials deviceID:deviceID];
        BOOL actionOK = [self sendQishuiPlayActionForSegment:segment
                                                 credentials:credentials
                                                    deviceID:deviceID];
        if (!actionOK) return @{@"outcome": @1, @"reason": @"play action 未成功（签名/服务端），留待补"};
    }
    // 结算段另走 played_media 回传；body 非 0 判被拒、整段留待补，
    // 不再 HTTP 200 就当已发送（旧判定掩盖服务端拒绝）。
    // 0.6.14：增量 <=0 的 finish 补发只发 mcs，不重复加 played_media/每日时长。
    if ([segment[@"kind"] isEqualToString:@"duration"]
        && [segment[@"seconds"] integerValue] > 0) {
        BOOL ok = [self sendQishuiPlayedMediaForSegment:segment
                                            credentials:credentials
                                               deviceID:deviceID];
        if (!ok) return @{@"outcome": @1, @"reason": @"played_media 被服务端拒绝，留待补"};
    }
    return @{@"outcome": @0, @"reason": @""};
}

#pragma mark - 酷狗时长同步（grade_info 基线+增量）
//
// 核查（2026-12-27）：Coda 内置酷狗平台（legacy 五平台之一），状态文件
// platformSong.source="kugou"，扁平字段 kugouHash/kugouMixSongID/
// kugouAlbumAudioId（ProviderModels CodingKeys）；插件供数时 hash 在
// pluginData（kugouHash/hash/_id）。凭证：savedAccounts provider="kugou"
// （credentials 带 userid，PlatformSession 注释实证），旧版另有 Keychain
// account beans.kugou.auth.v2（波1 枚举实证、PluginSDK legacy 声明），
// 两处都读、只记 key 名。
// 官方时长通道（KuGouMusicApi user_grade_info.js，lite v2 协议）：
// POST http://userinfo.user.kugou.com/v2/get_grade_info?dfid=
// 查询模式 p=RSA({"clienttime":..,"userid":..}) 返回 data.d_sec 服务端
// 累计基线；上报模式 d_sec=基线+diff_sec、diff_sec=本段秒数，
// p=RSA({"token":..,"md5":MD5(d_sec+diff_sec+y_type+m_type)})，
// key=MD5(appid+appkey+clientver+clienttime)，appid=3116、
// appkey=LnT6xpN3khm36zse0QzvmgTZ3waWdRSA、clientver=10597。
// RSA 为裸模幂（明文右补零到 128 字节，e=65537，概念版公钥），
// 输出大写 hex。先查询拿基线再上报增量，基线只认服务端返回值，
// 不本地编累计；查询失败整段留待补。CSCC 播放事件（user_listen_report）
// 需 mixsongid 且只记播放历史，时长入账靠 grade 同步，本版不发 CSCC。
// 「已同步」= grade 接口 status=1/error_code=0，官方总时长对数待真机。

// 1024 位裸 RSA：32 个 32 位 limb 小端，模乘长除取余（同 NCBL 256 位手法放大）。
typedef struct { uint32_t limbs[32]; } CDTKugouBig;

static CDTKugouBig CDTKugouBigFromBE(const uint8_t *bytes) {
    CDTKugouBig value = {{0}};
    for (int i = 0; i < 128; i++)
        value.limbs[i / 4] |= (uint32_t)bytes[127 - i] << ((i % 4) * 8);
    return value;
}

static CDTKugouBig CDTKugouBigReduce(const uint32_t value[64], CDTKugouBig modulus) {
    uint32_t remainder[33] = {0};
    uint32_t modulusLimbs[33] = {0};
    memcpy(modulusLimbs, modulus.limbs, sizeof(modulus.limbs));
    for (int bit = 2047; bit >= 0; bit--) {
        uint32_t carry = 0;
        for (int i = 0; i < 33; i++) {
            uint32_t next = remainder[i] >> 31;
            remainder[i] = (remainder[i] << 1) | carry;
            carry = next;
        }
        if ((value[bit / 32] >> (bit % 32)) & 1) remainder[0] |= 1;
        BOOL less = NO;
        for (int i = 32; i >= 0; i--) {
            if (remainder[i] != modulusLimbs[i]) { less = remainder[i] < modulusLimbs[i]; break; }
        }
        if (!less) {
            int64_t borrow = 0;
            for (int i = 0; i < 33; i++) {
                int64_t diff = (int64_t)remainder[i] - (int64_t)modulusLimbs[i] - borrow;
                if (diff < 0) { remainder[i] = (uint32_t)(diff + 0x100000000LL); borrow = 1; }
                else { remainder[i] = (uint32_t)diff; borrow = 0; }
            }
        }
    }
    CDTKugouBig result;
    memcpy(result.limbs, remainder, sizeof(result.limbs));
    return result;
}

static CDTKugouBig CDTKugouBigMulMod(CDTKugouBig a, CDTKugouBig b, CDTKugouBig modulus) {
    uint32_t product[64] = {0};
    for (int i = 0; i < 32; i++) {
        uint64_t carry = 0;
        for (int j = 0; j < 32; j++) {
            uint64_t sum = (uint64_t)product[i + j]
                + (uint64_t)a.limbs[i] * (uint64_t)b.limbs[j] + carry;
            product[i + j] = (uint32_t)(sum & 0xFFFFFFFF);
            carry = sum >> 32;
        }
        product[i + 32] = (uint32_t)carry;
    }
    return CDTKugouBigReduce(product, modulus);
}

// 明文右补零到 128 字节裸模幂，输出大写 hex（对照 cryptoRSAEncrypt）。
- (NSString *)kugouRSAEncryptHex:(NSString *)plain {
    static const uint8_t modulusBytes[128] = {
        0xC4,0x0A,0x2D,0x0D,0xA7,0x65,0x11,0xF3,0xBB,0x1C,0xC2,0xBB,0xD3,0xAF,0xBD,0x8B,
        0xEA,0x83,0xB4,0xD6,0xB0,0x5B,0x6C,0x13,0xEB,0x89,0x20,0xC5,0x3F,0x1A,0xF7,0x67,
        0x9B,0x32,0xBA,0x0D,0x0E,0xDB,0x84,0x32,0x40,0xEF,0x1B,0x83,0x6E,0xFE,0xD3,0xEE,
        0x24,0x07,0x34,0xC1,0x4C,0x13,0x99,0xFD,0x65,0x94,0xD1,0x6A,0xF2,0x2F,0x52,0x52,
        0x5D,0x14,0xD7,0x2E,0x01,0x55,0xC6,0xDC,0xC8,0x63,0x8D,0x4F,0x7B,0xB9,0x4F,0x3A,
        0x0B,0x1F,0x4C,0x29,0xF9,0x91,0x97,0x2F,0x2A,0x16,0x0A,0x25,0xEB,0x0A,0x9E,0x72,
        0x43,0x36,0xBE,0x7F,0x69,0xBB,0xD3,0x19,0xFF,0xAB,0x1C,0x6D,0xD8,0x47,0x0B,0x02,
        0x1D,0xC4,0x34,0xF3,0xFA,0xBA,0x89,0xF4,0xA2,0xA0,0x1B,0x33,0xBD,0xBD,0xD0,0x8B,
    };
    NSData *plainData = [plain dataUsingEncoding:NSUTF8StringEncoding];
    if (plainData.length > 128) return nil;
    NSMutableData *padded = [NSMutableData dataWithLength:128];
    memcpy(padded.mutableBytes, plainData.bytes, plainData.length);
    CDTKugouBig modulus = CDTKugouBigFromBE(modulusBytes);
    uint32_t wide[64] = {0};
    CDTKugouBig baseRaw = CDTKugouBigFromBE(padded.bytes);
    memcpy(wide, baseRaw.limbs, sizeof(baseRaw.limbs));
    CDTKugouBig base = CDTKugouBigReduce(wide, modulus);
    CDTKugouBig result = {{1}};
    uint32_t exponent = 65537;
    while (exponent > 0) {
        if (exponent & 1) result = CDTKugouBigMulMod(result, base, modulus);
        exponent >>= 1;
        if (exponent > 0) base = CDTKugouBigMulMod(base, base, modulus);
    }
    NSMutableString *hex = [NSMutableString stringWithCapacity:256];
    for (int i = 127; i >= 0; i--)
        [hex appendFormat:@"%02X", (uint8_t)((result.limbs[i / 4] >> ((i % 4) * 8)) & 0xFF)];
    return hex;
}

- (NSString *)kugouMD5Hex:(NSString *)value {
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_MD5_DIGEST_LENGTH];
    CC_MD5(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:32];
    for (int i = 0; i < CC_MD5_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

// 酷狗凭证双来源：savedAccounts provider=kugou 优先，缺 token/userid 时
// 读旧 Keychain account beans.kugou.auth.v2（JSON 字典或嵌套 credentials）。
- (NSDictionary<NSString *, NSString *> *)kugouCredentials {
    NSDictionary<NSString *, NSString *> *saved = [self credentialsForProvider:@"kugou"];
    if (saved[@"token"].length && saved[@"userid"].length) return saved;
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: [self keychainService],
        (__bridge id)kSecAttrAccount: @"beans.kugou.auth.v2",
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
    };
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status != errSecSuccess || !result) return saved;
    NSData *data = (__bridge_transfer NSData *)result;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![parsed isKindOfClass:[NSDictionary class]]) return saved;
    NSDictionary *dict = (NSDictionary *)parsed;
    NSDictionary *nested = [dict[@"credentials"] isKindOfClass:[NSDictionary class]]
        ? dict[@"credentials"] : dict;
    NSMutableDictionary<NSString *, NSString *> *strings = [NSMutableDictionary dictionary];
    for (id key in nested) {
        NSString *value = [self stringValue:nested[key]];
        if ([key isKindOfClass:[NSString class]] && value) strings[key] = value;
    }
    static dispatch_once_t kugouCredOnce;
    dispatch_once(&kugouCredOnce, ^{
        CDTLog(@"[kugou] 旧凭证 beans.kugou.auth.v2 key 名 [%@]",
               [[strings.allKeys sortedArrayUsingSelector:@selector(compare:)]
                   componentsJoinedByString:@", "]);
    });
    return strings.count ? strings : saved;
}

- (NSString *)kugouPendingPath {
    return [CDTLogDirectory() stringByAppendingPathComponent:@"pending-kugou.json"];
}

- (NSMutableArray<NSDictionary *> *)kugouPendingSegments {
    NSData *data = [NSData dataWithContentsOfFile:[self kugouPendingPath]];
    if (!data.length) return [NSMutableArray array];
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![parsed isKindOfClass:[NSArray class]]) return [NSMutableArray array];
    NSMutableArray<NSDictionary *> *segments = [NSMutableArray array];
    for (id entry in (NSArray *)parsed) {
        if ([entry isKindOfClass:[NSDictionary class]]) [segments addObject:entry];
    }
    return segments;
}

- (void)saveKugouPendingSegments:(NSArray<NSDictionary *> *)segments {
    NSData *data = [NSJSONSerialization dataWithJSONObject:segments options:0 error:nil];
    [data writeToFile:[self kugouPendingPath] atomically:YES];
}

static NSLock *CDTKugouPendingLock(void) {
    static NSLock *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [[NSLock alloc] init]; });
    return lock;
}

- (void)enqueueKugouSegment:(NSDictionary *)segment {
    NSMutableDictionary *pending = [segment mutableCopy];
    pending[@"id"] = NSUUID.UUID.UUIDString;
    pending[@"queuedAt"] = @((long long)NSDate.date.timeIntervalSince1970);
    pending[@"attemptCount"] = @0;
    pending[@"nextAttemptAt"] = @0;
    pending[@"attempted"] = @NO;
    [CDTKugouPendingLock() lock];
    NSMutableArray<NSDictionary *> *segments = [self kugouPendingSegments];
    [segments addObject:pending];
    if (segments.count > 100)
        [segments removeObjectsInRange:NSMakeRange(0, segments.count - 100)];
    [self saveKugouPendingSegments:segments];
    [CDTKugouPendingLock() unlock];
}

- (NSInteger)kugouDailyReportedSeconds {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![[defaults stringForKey:@"cdt.kugouDailyDate"] isEqualToString:[self dailyDateKey]]) return 0;
    return [defaults integerForKey:@"cdt.kugouDailySeconds"];
}

- (void)addKugouDailyReportedSeconds:(NSInteger)seconds {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:[self dailyDateKey] forKey:@"cdt.kugouDailyDate"];
    [defaults setInteger:[self kugouDailyReportedSeconds] + seconds
                  forKey:@"cdt.kugouDailySeconds"];
}

// 段会计同汽水口径：暂停/切歌结算增量、误触 <5s 不报、曲长封顶、每日 24h 上限。
- (void)settleKugouSegmentFinal:(BOOL)final completed:(BOOL)completed {
    if (!CDTKugouSyncEnabled()) {
        if (final) self.sessionClosed = YES;
        return;
    }
    NSString *trackKey = self.kugouHash.length ? self.kugouHash : self.kugouMixSongID;
    if (!trackKey.length) {
        CDTLog(@"[kugou] 无 hash/mixSongID，跳过结算（身份字段待真机日志核）");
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
    NSInteger allowance = 24 * 3600 - [self kugouDailyReportedSeconds];
    if (allowance <= 0) {
        CDTLog(@"[kugou] 今日上报已达 24 小时上限，跳过本段 trackKey=%@ segment=%ld",
               trackKey, (long)segment);
        self.reportedSeconds += segment;
        if (final) self.sessionClosed = YES;
        return;
    }
    NSInteger reportSegment = MIN(segment, allowance);
    [self enqueueKugouSegment:@{
        @"trackKey": trackKey,
        @"hash": self.kugouHash ?: @"",
        @"mixSongID": self.kugouMixSongID ?: @"",
        @"seconds": @(reportSegment),
        @"duration": @(MAX(0, (NSInteger)llround(self.duration))),
    }];
    CDTLog(@"[kugou] 结算入队 trackKey=%@ 本段=%lds 此前已报=%lds 曲长=%.0fs %@ 待补 %lu 段",
           trackKey, (long)reportSegment, (long)self.reportedSeconds,
           self.duration, completed ? @"finished" : (final ? @"next" : @"pause"),
           (unsigned long)[self kugouPendingSegments].count);
    self.reportedSeconds += segment;
    if (final) self.sessionClosed = YES;
    [self flushKugouPendingSegments];
}

- (void)flushKugouPendingSegments {
    if (!CDTKugouSyncEnabled()) return;
    if (self.flushingKugouPending) return;
    self.flushingKugouPending = YES;
    static dispatch_queue_t kugouQueue;
    static dispatch_once_t kugouOnce;
    dispatch_once(&kugouOnce, ^{
        kugouQueue = dispatch_queue_create("wow.caicai.coda.durationtweak.kugou",
                                           DISPATCH_QUEUE_SERIAL);
    });
    dispatch_async(kugouQueue, ^{
        [CDTKugouPendingLock() lock];
        NSMutableArray<NSDictionary *> *segments = [self kugouPendingSegments];
        long long now = (long long)NSDate.date.timeIntervalSince1970;
        NSMutableArray<NSDictionary *> *kept = [NSMutableArray array];
        for (NSDictionary *segment in segments) {
            if ([segment[@"attempted"] boolValue]) continue;
            if (now - [segment[@"queuedAt"] longLongValue] > 7 * 24 * 3600) continue;
            [kept addObject:segment];
        }
        if (kept.count != segments.count) [self saveKugouPendingSegments:kept];
        [CDTKugouPendingLock() unlock];
        NSInteger tried = 0;
        while (tried < 3) {
            if (!CDTKugouSyncEnabled()) break;
            [CDTKugouPendingLock() lock];
            segments = [self kugouPendingSegments];
            NSInteger index = -1;
            for (NSInteger i = 0; i < (NSInteger)segments.count; i++) {
                if (![segments[i][@"attempted"] boolValue]
                    && [segments[i][@"nextAttemptAt"] longLongValue] <= now) { index = i; break; }
            }
            if (index < 0) { [CDTKugouPendingLock() unlock]; break; }
            NSMutableDictionary *segment = [segments[index] mutableCopy];
            if (!segment[@"id"]) segment[@"id"] = NSUUID.UUID.UUIDString;
            segment[@"attempted"] = @YES;
            segments[index] = segment;
            [self saveKugouPendingSegments:segments];
            [CDTKugouPendingLock() unlock];
            tried++;
            NSDictionary *result = [self sendKugouSegment:segment];
            NSInteger outcome = [result[@"outcome"] integerValue];
            NSString *reason = result[@"reason"] ?: @"";
            [CDTKugouPendingLock() lock];
            segments = [self kugouPendingSegments];
            NSInteger found = -1;
            for (NSInteger i = 0; i < (NSInteger)segments.count; i++) {
                NSDictionary *candidate = segments[i];
                if ([candidate[@"id"] isEqual:segment[@"id"]]) { found = i; break; }
            }
            if (outcome == 1) {
                NSInteger attempts = [segment[@"attemptCount"] integerValue] + 1;
                NSInteger delay = MIN(60 * (1 << MIN(attempts - 1, 5)), 1800);
                segment[@"attempted"] = @NO;
                segment[@"attemptCount"] = @(attempts);
                segment[@"nextAttemptAt"] = @(now + delay);
                segment[@"queuedAt"] = @(now);
                if (found >= 0) segments[found] = segment;
                [self saveKugouPendingSegments:segments];
                [CDTKugouPendingLock() unlock];
                CDTLog(@"[kugou] 发送前失败留队 trackKey=%@ 原因=%@ 待补剩 %lu，%lds 后重试",
                       segment[@"trackKey"], reason,
                       (unsigned long)segments.count, (long)delay);
                self.lastKugouResult = [NSString stringWithFormat:@"待补：%@", reason];
                break;
            }
            if (found >= 0) [segments removeObjectAtIndex:found];
            [self saveKugouPendingSegments:segments];
            [CDTKugouPendingLock() unlock];
            if (outcome == 0) {
                [self addKugouDailyReportedSeconds:[segment[@"seconds"] integerValue]];
                [self recordStatsPlatform:@"kugou" seconds:[segment[@"seconds"] integerValue]
                                 trackKey:segment[@"trackKey"]];
                CDTLog(@"[kugou] 已同步 seconds=%@ 待补剩 %lu",
                       segment[@"seconds"], (unsigned long)segments.count);
                self.lastKugouResult = [NSString stringWithFormat:@"已同步 %@s", segment[@"seconds"]];
            } else {
                CDTLog(@"[kugou] 失败丢弃 trackKey=%@ 原因=%@ 待补剩 %lu",
                       segment[@"trackKey"], reason, (unsigned long)segments.count);
                self.lastKugouResult = [NSString stringWithFormat:@"失败：%@", reason];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ self.flushingKugouPending = NO; });
    });
}

// grade_info 单次请求（同步跑在酷狗串行队列）：report=NO 查询基线，
// report=YES 上报 d_sec/diff_sec。返回解析后的 JSON 字典，失败 nil。
- (NSDictionary *)kugouGradeRequest:(NSDictionary<NSString *, NSString *> *)credentials
                             report:(BOOL)report
                               dSec:(long long)dSec
                            diffSec:(long long)diffSec
                         httpStatus:(NSInteger *)httpStatusOut {
    NSString *token = credentials[@"token"] ?: @"";
    long long userid = [credentials[@"userid"] longLongValue];
    NSString *mid = credentials[@"mid"].length ? credentials[@"mid"]
        : [self persistedSyntheticValueForKey:@"cdt.kugouMid" generator:^NSString * {
              return [self randomHex:16 uppercase:NO];
          }];
    NSString *uuid = credentials[@"uuid"].length ? credentials[@"uuid"] : @"-";
    NSString *dfid = credentials[@"dfid"].length ? credentials[@"dfid"] : @"-";
    long long clienttime = (long long)NSDate.date.timeIntervalSince1970;
    NSString *key = [self kugouMD5Hex:[NSString stringWithFormat:@"3116LnT6xpN3khm36zse0QzvmgTZ3waWdRSA10597%lld",
                                       clienttime]];
    NSMutableDictionary *body = [NSMutableDictionary dictionaryWithDictionary:@{
        @"mid": mid, @"type": @1, @"uuid": uuid, @"userid": @(userid),
        @"appid": @"3116", @"clientver": @"10597",
        @"clienttime": @(clienttime), @"key": key,
    }];
    NSString *plain;
    if (report) {
        NSString *md5 = [self kugouMD5Hex:[NSString stringWithFormat:@"%lld%lld00", dSec, diffSec]];
        plain = [NSString stringWithFormat:@"{\"token\":\"%@\",\"md5\":\"%@\"}", token, md5];
        body[@"d_sec"] = @(dSec);
        body[@"diff_sec"] = @(diffSec);
        body[@"y_type"] = @0;
        body[@"m_type"] = @0;
    } else {
        plain = [NSString stringWithFormat:@"{\"clienttime\":%lld,\"userid\":%lld}",
                 clienttime, userid];
    }
    NSString *p = [self kugouRSAEncryptHex:plain];
    if (!p.length) return nil;
    body[@"p"] = p;
    NSData *bodyData = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    NSString *urlString = [NSString stringWithFormat:
        @"http://userinfo.user.kugou.com/v2/get_grade_info?dfid=%@",
        [dfid stringByAddingPercentEncodingWithAllowedCharacters:
            NSCharacterSet.URLQueryAllowedCharacterSet]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:urlString]];
    request.HTTPMethod = @"POST";
    request.HTTPBody = bodyData;
    request.timeoutInterval = 15;
    [request setValue:@"text/plain; charset=ISO-8859-1" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"Android15-1070-10597-201-0-get_user_grade_info-wifi"
        forHTTPHeaderField:@"User-Agent"];
    [request setValue:[self randomHex:4 uppercase:NO] forHTTPHeaderField:@"KG-THash"];
    [request setValue:@"1" forHTTPHeaderField:@"KG-Rec"];
    [request setValue:@"1" forHTTPHeaderField:@"KG-RC"];
    __block NSData *responseData = nil;
    __block NSInteger statusCode = 0;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    NSURLSessionDataTask *task = [NSURLSession.sharedSession dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            responseData = data;
            statusCode = [(NSHTTPURLResponse *)response statusCode];
            dispatch_semaphore_signal(semaphore);
        }];
    [task resume];
    dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC));
    if (httpStatusOut) *httpStatusOut = statusCode;
    if (statusCode != 200 || !responseData.length) {
        CDTLog(@"[kugou] grade %@ HTTP %ld", report ? @"上报" : @"查询", (long)statusCode);
        return nil;
    }
    id parsed = [NSJSONSerialization JSONObjectWithData:responseData options:0 error:nil];
    return [parsed isKindOfClass:[NSDictionary class]] ? parsed : nil;
}

// outcome: 0 已同步 / 1 发送前失败留队 / 2 终局丢弃（服务端明确拒绝）。
- (NSDictionary *)sendKugouSegment:(NSDictionary *)segment {
    NSDictionary<NSString *, NSString *> *credentials = [self kugouCredentials];
    if (!credentials[@"token"].length || ![credentials[@"userid"] longLongValue]) {
        static dispatch_once_t kugouNoCredOnce;
        dispatch_once(&kugouNoCredOnce, ^{
            CDTLog(@"[kugou] 无酷狗凭证（savedAccounts/beans.kugou.auth.v2 均无 token+userid），段留待补");
        });
        return @{@"outcome": @1, @"reason": @"无酷狗凭证"};
    }
    long long diffSec = [segment[@"seconds"] longLongValue];
    NSDictionary *query = [self kugouGradeRequest:credentials report:NO dSec:0 diffSec:0 httpStatus:NULL];
    NSDictionary *queryData = [query[@"data"] isKindOfClass:[NSDictionary class]] ? query[@"data"] : nil;
    if (!queryData || ![queryData[@"d_sec"] isKindOfClass:[NSNumber class]]) {
        CDTLog(@"[kugou] grade 查询无基线 status=%@ error_code=%@",
               query[@"status"], query[@"error_code"]);
        return @{@"outcome": @1, @"reason": @"grade 查询失败"};
    }
    long long baseline = [queryData[@"d_sec"] longLongValue];
    NSDictionary *report = [self kugouGradeRequest:credentials report:YES
                                              dSec:baseline + diffSec diffSec:diffSec httpStatus:NULL];
    if (!report) return @{@"outcome": @1, @"reason": @"grade 上报未送达"};
    NSInteger status = [report[@"status"] integerValue];
    NSInteger errorCode = [report[@"error_code"] integerValue];
    NSDictionary *reportData = [report[@"data"] isKindOfClass:[NSDictionary class]] ? report[@"data"] : nil;
    CDTLog(@"[kugou] grade 同步 diff=%llds 基线=%lld 回包 d_sec=%@ status=%ld error_code=%ld",
           diffSec, baseline, reportData[@"d_sec"], (long)status, (long)errorCode);
    if (status == 1 && errorCode == 0) return @{@"outcome": @0, @"reason": @""};
    return @{@"outcome": @2,
             @"reason": [NSString stringWithFormat:@"grade 拒绝 status=%ld error_code=%ld",
                         (long)status, (long)errorCode]};
}

#pragma mark - 云端官方听歌数据（0.6.16）
// 面板四张卡片的云端行（QQ 另含 metric2）不再写死占位符：打开面板时异步拉取
// 各平台官方统计，结果缓存到 NSUserDefaults 并按平台 60 秒节流；UI 更新统一回主线程。

- (NSString *)cloudStatTextForKey:(NSString *)key fallback:(NSString *)fallback {
    NSString *text = [NSUserDefaults.standardUserDefaults stringForKey:
        [NSString stringWithFormat:@"cdt.cloud.%@.text", key]];
    return text.length ? text : fallback;
}

- (void)storeCloudStatText:(NSString *)text forKey:(NSString *)key {
    [NSUserDefaults.standardUserDefaults setObject:text ?: @""
        forKey:[NSString stringWithFormat:@"cdt.cloud.%@.text", key]];
}

// QQ 两块文本（metric2 与本周行）共用一个刷新时间戳。
- (void)refreshCloudStatsForce:(BOOL)force completion:(void (^)(void))completion {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    NSMutableArray<NSString *> *due = [NSMutableArray array];
    for (NSString *platform in @[@"netease", @"qq", @"qishui", @"kugou"]) {
        double last = [defaults doubleForKey:[NSString stringWithFormat:
            @"cdt.cloud.%@.at", platform]];
        if (force || last <= 0 || now - last >= 60) [due addObject:platform];
    }
    if (!due.count) {
        if (completion) dispatch_async(dispatch_get_main_queue(), completion);
        return;
    }
    dispatch_group_t group = dispatch_group_create();
    for (NSString *platform in due) {
        dispatch_group_enter(group);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            @autoreleasepool {
                [self fetchCloudStatForPlatform:platform];
            }
            dispatch_group_leave(group);
        });
    }
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        if (completion) completion();
    });
}

- (void)fetchCloudStatForPlatform:(NSString *)platform {
    [NSUserDefaults.standardUserDefaults setDouble:NSDate.date.timeIntervalSince1970
        forKey:[NSString stringWithFormat:@"cdt.cloud.%@.at", platform]];
    @try {
        if ([platform isEqualToString:@"netease"]) [self fetchNeteaseCloudStat];
        else if ([platform isEqualToString:@"qq"]) [self fetchQQCloudStat];
        else if ([platform isEqualToString:@"qishui"]) [self fetchQishuiCloudStat];
        else if ([platform isEqualToString:@"kugou"]) [self fetchKugouCloudStat];
    } @catch (NSException *exception) {
        CDTLog(@"[cloud] %@ 拉取异常 %@", platform, exception.reason ?: @"");
        if ([platform isEqualToString:@"netease"]) {
            [self storeCloudStatText:@"网易云云端累计听歌：—（获取失败）" forKey:@"netease"];
        } else if ([platform isEqualToString:@"qq"]) {
            [self storeCloudStatText:@"—（获取失败）" forKey:@"qq.metric2"];
            [self storeCloudStatText:@"QQ 音乐本周云端听歌：—（获取失败）" forKey:@"qq.cloud"];
        } else if ([platform isEqualToString:@"qishui"]) {
            [self storeCloudStatText:@"汽水音乐本周云端听歌：—（获取失败）" forKey:@"qishui"];
        } else if ([platform isEqualToString:@"kugou"]) {
            [self storeCloudStatText:@"酷狗云端累计听歌：—（获取失败）" forKey:@"kugou"];
        }
    }
}

// 网易云 eapi 通用 POST：apiPath 以 /api 开头（如 /api/v1/user/detail/{uid}），
// 请求体 params = AES-128-ECB(apiPath-36cd479b6b5-text-36cd479b6b5-md5) 大写 hex。
- (NSDictionary *)neteaseEapiPost:(NSString *)apiPath
                          payload:(NSDictionary *)payload
                      cookiePairs:(NSArray<NSArray<NSString *> *> *)pairs
                        statusOut:(NSInteger *)statusOut {
    if (statusOut) *statusOut = 0;
    NSMutableDictionary<NSString *, NSString *> *cookies = [NSMutableDictionary dictionary];
    for (NSArray<NSString *> *pair in pairs) {
        if (pair.count == 2) cookies[pair[0]] = pair[1];
    }
    NSString *deviceID = cookies[@"deviceId"]
        ?: [self persistedSyntheticValueForKey:@"cdt.ncblDeviceID"
            generator:^NSString * { return [self randomHex:26 uppercase:YES]; }];
    long long nowMS = (long long)(NSDate.date.timeIntervalSince1970 * 1000);
    NSString *requestId = [NSString stringWithFormat:@"%lld_%04u", nowMS,
                           arc4random_uniform(10000)];
    NSDictionary<NSString *, NSString *> *header = @{
        @"os": @"pc", @"appver": @"3.1.17.204416",
        @"osver": @"Microsoft-Windows-10-Professional-build-19045-64bit",
        @"deviceId": deviceID ?: @"", @"versioncode": @"140", @"mobilename": @"",
        @"buildver": [NSString stringWithFormat:@"%lld",
                       (long long)NSDate.date.timeIntervalSince1970],
        @"resolution": @"1920x1080", @"channel": @"netease",
        @"requestId": requestId, @"__csrf": cookies[@"__csrf"] ?: @"",
    };
    NSMutableDictionary *textObject = [NSMutableDictionary dictionaryWithDictionary:payload ?: @{}];
    textObject[@"header"] = header;
    textObject[@"e_r"] = @NO;
    NSData *textData = [NSJSONSerialization dataWithJSONObject:textObject options:0 error:nil];
    if (!textData) return nil;
    NSString *text = [[NSString alloc] initWithData:textData encoding:NSUTF8StringEncoding] ?: @"";
    NSString *digest = [self qqMD5Hex:[NSString stringWithFormat:@"nobody%@use%@md5forencrypt",
                                       apiPath, text] uppercase:NO];
    NSString *joined = [NSString stringWithFormat:@"%@-36cd479b6b5-%@-36cd479b6b5-%@",
                        apiPath, text, digest];
    NSData *joinedData = [joined dataUsingEncoding:NSUTF8StringEncoding];
    NSData *keyData = [@"e82ckenh8dichen8" dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *encrypted = [NSMutableData dataWithLength:joinedData.length + kCCBlockSizeAES128];
    size_t encryptedLength = 0;
    CCCryptorStatus cryptStatus = CCCrypt(kCCEncrypt, kCCAlgorithmAES,
        kCCOptionPKCS7Padding | kCCOptionECBMode,
        keyData.bytes, kCCKeySizeAES128, NULL,
        joinedData.bytes, joinedData.length,
        encrypted.mutableBytes, encrypted.length, &encryptedLength);
    if (cryptStatus != kCCSuccess) return nil;
    encrypted.length = encryptedLength;
    const uint8_t *bytes = encrypted.bytes;
    NSMutableString *params = [NSMutableString stringWithCapacity:encryptedLength * 2];
    for (NSUInteger i = 0; i < encryptedLength; i++) [params appendFormat:@"%02X", bytes[i]];
    NSMutableArray<NSString *> *cookieParts = [NSMutableArray array];
    for (NSArray<NSString *> *pair in pairs) {
        if (pair.count == 2) {
            [cookieParts addObject:[NSString stringWithFormat:@"%@=%@", pair[0], pair[1]]];
        }
    }
    for (NSString *key in header) {
        [cookieParts addObject:[NSString stringWithFormat:@"%@=%@", key, header[key]]];
    }
    NSString *urlPath = [apiPath hasPrefix:@"/api"]
        ? [apiPath substringFromIndex:4] : apiPath;
    NSURL *url = [NSURL URLWithString:
        [@"https://interface.music.163.com/eapi" stringByAppendingString:urlPath]];
    if (!url) return nil;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = 15;
    [request setValue:@"application/x-www-form-urlencoded"
        forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"https://music.163.com" forHTTPHeaderField:@"Referer"];
    [request setValue:@"NeteaseMusic 9.0.90/5038 (iPhone; iOS 16.2; zh_CN)"
        forHTTPHeaderField:@"User-Agent"];
    [request setValue:[cookieParts componentsJoinedByString:@"; "] forHTTPHeaderField:@"Cookie"];
    request.HTTPBody = [[NSString stringWithFormat:@"params=%@", params]
        dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *response = [self qishuiHTTP:request timeout:15];
    if (statusOut) *statusOut = [response[@"status"] integerValue];
    NSData *data = response[@"data"];
    if (!data.length) return nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [parsed isKindOfClass:[NSDictionary class]] ? parsed : nil;
}

- (void)fetchNeteaseCloudStat {
    NSString *prefix = @"网易云云端累计听歌：";
    NSArray<NSArray<NSString *> *> *pairs = [self desktopCookiePairs];
    if (!pairs.count) {
        [self storeCloudStatText:[prefix stringByAppendingString:@"未登录"] forKey:@"netease"];
        CDTLog(@"[netease] cloud_stat 未登录（无 MUSIC_U）");
        return;
    }
    NSDictionary<NSString *, NSString *> *credentials = [self credentialsForProvider:@"netease"];
    NSString *uid = [credentials[@"userid"] ?: @""
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!uid.length) {
        NSInteger accountStatus = 0;
        NSDictionary *account = [self neteaseEapiPost:@"/api/nuser/account/get"
            payload:@{} cookiePairs:pairs statusOut:&accountStatus];
        NSDictionary *profile = [account[@"profile"] isKindOfClass:[NSDictionary class]]
            ? account[@"profile"] : nil;
        uid = [self stringValue:profile[@"userId"]] ?: @"";
        if (!uid.length) {
            [self storeCloudStatText:[prefix stringByAppendingString:@"—（获取失败）"]
                              forKey:@"netease"];
            CDTLog(@"[netease] cloud_stat HTTP %ld account/get 未取到 uid code=%@",
                   (long)accountStatus, account[@"code"] ?: @"?");
            return;
        }
    }
    NSInteger status = 0;
    NSDictionary *root = [self neteaseEapiPost:
        [NSString stringWithFormat:@"/api/v1/user/detail/%@", uid]
        payload:@{} cookiePairs:pairs statusOut:&status];
    NSInteger code = [root[@"code"] integerValue];
    if (root && code == 301) {
        [self storeCloudStatText:[prefix stringByAppendingString:@"未登录"] forKey:@"netease"];
        CDTLog(@"[netease] cloud_stat HTTP %ld code=301 登录失效", (long)status);
        return;
    }
    id listen = root[@"listenSongs"];
    NSString *listenText = (listen && ![listen isKindOfClass:[NSNull class]])
        ? [self stringValue:listen] : nil;
    if (root && listenText.length) {
        [self storeCloudStatText:[NSString stringWithFormat:@"%@%@ 首", prefix, listenText]
                          forKey:@"netease"];
        CDTLog(@"[netease] cloud_stat HTTP %ld code=%ld listenSongs=%@",
               (long)status, (long)code, listenText);
    } else {
        [self storeCloudStatText:[prefix stringByAppendingString:@"—（获取失败）"] forKey:@"netease"];
        CDTLog(@"[netease] cloud_stat HTTP %ld code=%@ listenSongs=%@ 获取失败",
               (long)status, root[@"code"] ?: @"?", listen ?: @"?");
    }
}

- (NSDictionary *)qqCloudBarType:(NSInteger)type
                            date:(NSString *)date
                     credentials:(NSDictionary *)cred
                       statusOut:(NSInteger *)statusOut
                         codeOut:(NSInteger *)codeOut {
    NSMutableDictionary *param = [NSMutableDictionary dictionaryWithDictionary:@{
        @"type": @(type), @"optionType": @1, @"token": @"", @"uin": @"", @"version": @"v2",
    }];
    if (date.length) param[@"date"] = date;
    NSDictionary *result = [self qqMusicu:@"music.individuation.ListenReportSvr"
                                   method:@"GetBar" param:param
                              credentials:cred includeAuth:YES];
    if (statusOut) *statusOut = [result[@"status"] integerValue];
    if (codeOut) *codeOut = [result[@"code"] integerValue];
    return [result[@"data"] isKindOfClass:[NSDictionary class]] ? result[@"data"] : nil;
}

static NSNumber *CDTQQCloudListenTimeSec(NSDictionary *data) {
    if (![data isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *listenTime = [data[@"listenTime"] isKindOfClass:[NSDictionary class]]
        ? data[@"listenTime"] : nil;
    return CDTNumberFromJSONValue(listenTime[@"listenTimeSec"]);
}

- (void)fetchQQCloudStat {
    NSString *weekPrefix = @"QQ 音乐本周云端听歌：";
    NSDictionary *cred = [self qqCredentials];
    if (!cred) {
        [self storeCloudStatText:@"—" forKey:@"qq.metric2"];
        [self storeCloudStatText:[weekPrefix stringByAppendingString:@"未登录"] forKey:@"qq.cloud"];
        CDTLog(@"[qq] cloud_stat 未登录（无 QQ 凭证）");
        return;
    }
    NSInteger weekStatus = 0, weekCode = 0;
    NSDictionary *weekData = [self qqCloudBarType:2 date:nil credentials:cred
                                        statusOut:&weekStatus codeOut:&weekCode];
    NSNumber *weekSec = CDTQQCloudListenTimeSec(weekData);
    if ([self qqIsExpiredCode:weekCode]) {
        [self storeCloudStatText:@"—" forKey:@"qq.metric2"];
        [self storeCloudStatText:[weekPrefix stringByAppendingString:@"未登录"] forKey:@"qq.cloud"];
        CDTLog(@"[qq] cloud_stat week HTTP %ld code=%ld 登录失效",
               (long)weekStatus, (long)weekCode);
        return;
    }
    if (weekSec) {
        [self storeCloudStatText:[weekPrefix stringByAppendingString:
            CDTCloudDurationText(weekSec.longLongValue)] forKey:@"qq.cloud"];
        CDTLog(@"[qq] cloud_stat week HTTP %ld code=%ld listenTimeSec=%lld",
               (long)weekStatus, (long)weekCode, weekSec.longLongValue);
    } else {
        [self storeCloudStatText:[weekPrefix stringByAppendingString:@"—（获取失败）"]
                          forKey:@"qq.cloud"];
        CDTLog(@"[qq] cloud_stat week HTTP %ld code=%ld 无 listenTimeSec",
               (long)weekStatus, (long)weekCode);
    }
    // 云端累计：官方听歌报告本年度 GetBar（type=4 + 当年 date），失败回退总览 GetOverview。
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    formatter.dateFormat = @"yyyy";
    NSString *year = [formatter stringFromDate:NSDate.date] ?: @"";
    NSInteger totalStatus = 0, totalCode = 0;
    NSDictionary *yearData = [self qqCloudBarType:4 date:year credentials:cred
                                        statusOut:&totalStatus codeOut:&totalCode];
    NSNumber *totalSec = CDTQQCloudListenTimeSec(yearData);
    NSString *totalSource = [NSString stringWithFormat:@"GetBar year %@", year];
    if (!totalSec) {
        NSDictionary *overviewResult = [self qqMusicu:@"music.individuation.ListenReportSvr"
            method:@"GetOverview" param:@{} credentials:cred includeAuth:YES];
        totalStatus = [overviewResult[@"status"] integerValue];
        totalCode = [overviewResult[@"code"] integerValue];
        NSDictionary *overviewData = [overviewResult[@"data"] isKindOfClass:[NSDictionary class]]
            ? overviewResult[@"data"] : nil;
        totalSec = CDTQQCloudListenTimeSec(overviewData);
        totalSource = @"GetOverview";
    }
    if (totalSec) {
        [self storeCloudStatText:CDTCloudDurationText(totalSec.longLongValue)
                          forKey:@"qq.metric2"];
        CDTLog(@"[qq] cloud_stat total HTTP %ld code=%ld listenTimeSec=%lld source=%@",
               (long)totalStatus, (long)totalCode, totalSec.longLongValue, totalSource);
    } else {
        [self storeCloudStatText:@"—（获取失败）" forKey:@"qq.metric2"];
        CDTLog(@"[qq] cloud_stat total HTTP %ld code=%ld 获取失败 source=%@",
               (long)totalStatus, (long)totalCode, totalSource);
    }
}

- (void)fetchQishuiCloudStat {
    NSString *prefix = @"汽水音乐本周云端听歌：";
    NSDictionary<NSString *, NSString *> *credentials = [self credentialsForProvider:@"qishui"];
    NSString *cookieHeader = [self qishuiCookieHeaderWithCredentials:credentials ?: @{}];
    if (!cookieHeader.length && !credentials[@"userid"].length) {
        [self storeCloudStatText:[prefix stringByAppendingString:@"未登录"] forKey:@"qishui"];
        CDTLog(@"[qishui] cloud_stat 未登录（无 Cookie）");
        return;
    }
    [self qishuiEnsureDeviceRegistered];
    NSString *deviceID = [self qishuiDeviceID];
    NSData *bodyData = [@"{}" dataUsingEncoding:NSUTF8StringEncoding];
    NSString *url = [NSString stringWithFormat:@"https://api.qishui.com/luna/me/listen_stats?%@",
                     [self qishuiCommonQueryWithDeviceID:deviceID]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"LunaPC/4.0.0(604844871)" forHTTPHeaderField:@"User-Agent"];
    [self qishuiApplyStubToRequest:request bodyData:bodyData];
    BOOL signedOK = [self qishuiApplySignatureToRequest:request bodyData:bodyData
                                           allowRefresh:NO retried:NO logFailure:NO];
    if (cookieHeader.length) [request setValue:cookieHeader forHTTPHeaderField:@"Cookie"];
    request.HTTPBody = bodyData;
    NSDictionary *response = [self qishuiHTTP:request timeout:15];
    NSInteger status = [response[@"status"] integerValue];
    NSData *data = response[@"data"];
    id parsed = data.length
        ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSDictionary *root = [parsed isKindOfClass:[NSDictionary class]] ? parsed : nil;
    NSInteger code = 0;
    for (NSString *key in @[@"status_code", @"code", @"err_code"]) {
        NSNumber *value = CDTNumberFromJSONValue(root[key]);
        if (value) { code = value.integerValue; break; }
    }
    if (code == 1000016 || code == 1000001 || status == 401) {
        [self storeCloudStatText:[prefix stringByAppendingString:@"未登录"] forKey:@"qishui"];
        CDTLog(@"[qishui] cloud_stat HTTP %ld code=%ld signed=%d 登录失效",
               (long)status, (long)code, signedOK ? 1 : 0);
        return;
    }
    NSDictionary *mine = [root[@"my_listen_duration"] isKindOfClass:[NSDictionary class]]
        ? root[@"my_listen_duration"] : nil;
    if (!mine) {
        NSDictionary *friendRankings = [root[@"friend_rankings"] isKindOfClass:[NSDictionary class]]
            ? root[@"friend_rankings"] : nil;
        mine = [friendRankings[@"my_listen_duration"] isKindOfClass:[NSDictionary class]]
            ? friendRankings[@"my_listen_duration"] : nil;
    }
    NSNumber *weekSec = CDTNumberFromJSONValue(mine[@"week_duration"]);
    NSNumber *totalSec = CDTNumberFromJSONValue(mine[@"total_duration"]);
    if (!weekSec && !totalSec) {
        id listen = CDTFindJSONValue(root, @"listen_duration", 0);
        if ([listen isKindOfClass:[NSDictionary class]]) {
            weekSec = CDTNumberFromJSONValue(listen[@"week_duration"]);
            totalSec = CDTNumberFromJSONValue(listen[@"total_duration"]);
        }
    }
    if (weekSec || totalSec) {
        NSString *detail = nil;
        if (weekSec) {
            detail = CDTCloudDurationText(weekSec.longLongValue);
            if (totalSec) {
                detail = [NSString stringWithFormat:@"%@（累计 %@）", detail,
                          CDTCloudDurationText(totalSec.longLongValue)];
            }
        } else {
            detail = [NSString stringWithFormat:@"—（累计 %@）",
                      CDTCloudDurationText(totalSec.longLongValue)];
        }
        [self storeCloudStatText:[prefix stringByAppendingString:detail] forKey:@"qishui"];
        CDTLog(@"[qishui] cloud_stat HTTP %ld code=%ld signed=%d week=%@ total=%@",
               (long)status, (long)code, signedOK ? 1 : 0,
               weekSec ?: @"?", totalSec ?: @"?");
    } else {
        [self storeCloudStatText:[prefix stringByAppendingString:@"—（获取失败）"] forKey:@"qishui"];
        CDTLog(@"[qishui] cloud_stat HTTP %ld code=%ld signed=%d 无 listen_duration body=%@",
               (long)status, (long)code, signedOK ? 1 : 0,
               [self qishuiSanitizedBodySummary:data]);
    }
}

- (void)fetchKugouCloudStat {
    NSString *prefix = @"酷狗云端累计听歌：";
    NSDictionary<NSString *, NSString *> *credentials = [self kugouCredentials];
    if (!credentials[@"token"].length || ![credentials[@"userid"] longLongValue]) {
        [self storeCloudStatText:[prefix stringByAppendingString:@"未登录"] forKey:@"kugou"];
        CDTLog(@"[kugou] cloud_stat 未登录（无 token/userid）");
        return;
    }
    NSInteger status = 0;
    NSDictionary *query = [self kugouGradeRequest:credentials report:NO dSec:0 diffSec:0
                                        httpStatus:&status];
    NSDictionary *data = [query[@"data"] isKindOfClass:[NSDictionary class]] ? query[@"data"] : nil;
    NSNumber *dSec = CDTNumberFromJSONValue(data[@"d_sec"]);
    if (dSec) {
        [self storeCloudStatText:[prefix stringByAppendingString:
            CDTCloudDurationText(dSec.longLongValue)] forKey:@"kugou"];
        CDTLog(@"[kugou] cloud_stat HTTP %ld status=%@ error_code=%@ d_sec=%lld",
               (long)status, query[@"status"] ?: @"?", query[@"error_code"] ?: @"?",
               dSec.longLongValue);
    } else {
        [self storeCloudStatText:[prefix stringByAppendingString:@"—（获取失败）"] forKey:@"kugou"];
        CDTLog(@"[kugou] cloud_stat HTTP %ld status=%@ error_code=%@ 获取失败",
               (long)status, query[@"status"] ?: @"?", query[@"error_code"] ?: @"?");
    }
}

#pragma mark - 启动

- (void)start {
    CDTLog(@"[boot] CodaDurationTweak %@ 注入，宿主 %@ %@",
           CDTVersion, NSBundle.mainBundle.bundleIdentifier ?: @"?",
           NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"?");
    [self enumerateCredentials]; // 只 boot 枚举一次（波1 回前台全量枚举刷屏）
    CDTLog(@"[sync] 网易云时长同步%@，QQ时长同步%@，汽水时长同步%@，酷狗时长同步%@，简易日志%@",
           CDTNetEaseSyncEnabled() ? @"开" : @"关",
           CDTQQSyncEnabled() ? @"开" : @"关",
           CDTQishuiSyncEnabled() ? @"开" : @"关",
           CDTKugouSyncEnabled() ? @"开" : @"关",
           CDTSimpleLogEnabled() ? @"开" : @"关");
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [self qishuiRefreshSignerConfigForce:NO overwriteToken:NO]; // 启动拉最新签名机地址+token
    });
    [self pollStateFile];
    [self flushPendingSegments]; // 上次进程留下的待补段先补发
    [self flushQQPendingSegments];
    [self flushQishuiPendingSegments];
    [self flushKugouPendingSegments];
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
                        [[CDTObserver shared] flushKugouPendingSegments];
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

// 0.6.13：日志分类筛选（全部 / 汽水 / 网易云 / QQ / 酷狗 / 异常）。
typedef NS_ENUM(NSInteger, CDTLogFilter) {
    CDTLogFilterAll = 0,
    CDTLogFilterQishui,
    CDTLogFilterNetease,
    CDTLogFilterQQ,
    CDTLogFilterKugou,
    CDTLogFilterError,
};

// 简易模式保留的日志（boot/同步开关/各平台上报结果/待补/ui 入口检测）。
static BOOL CDTLogLineIsSimpleKept(NSString *line) {
    return [line containsString:@"[boot]"] || [line containsString:@"[sync]"]
        || [line containsString:@"[ncbl]"] || [line containsString:@"[qq]"]
        || [line containsString:@"[qishui]"] || [line containsString:@"[kugou]"]
        || [line containsString:@"[ui]"] || [line containsString:@"待补"];
}

// 异常行：失败/被拒/错误/留队/留待补，或 HTTP 0/4xx/5xx。
static BOOL CDTLogLineIsError(NSString *line) {
    static NSArray<NSString *> *keywords = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keywords = @[@"失败", @"被拒", @"错误", @"异常", @"留队", @"留待补",
                     @"未成功", @"不可用", @"丢弃", @"未取到", @"未自动填入"];
    });
    for (NSString *keyword in keywords) {
        if ([line containsString:keyword]) return YES;
    }
    for (NSString *code in @[@"HTTP 0", @"HTTP 4", @"HTTP 5"]) {
        if ([line containsString:code]) return YES;
    }
    return NO;
}

static BOOL CDTLogLineMatchesFilter(NSString *line, CDTLogFilter filter) {
    switch (filter) {
        case CDTLogFilterAll: return YES;
        case CDTLogFilterQishui: return [line containsString:@"[qishui]"];
        case CDTLogFilterNetease:
            return [line containsString:@"[ncbl]"] || [line containsString:@"[netease]"];
        case CDTLogFilterQQ: return [line containsString:@"[qq]"];
        case CDTLogFilterKugou: return [line containsString:@"[kugou]"];
        case CDTLogFilterError: return CDTLogLineIsError(line);
    }
    return YES;
}

static NSString *CDTLogFilterTitle(CDTLogFilter filter) {
    switch (filter) {
        case CDTLogFilterAll: return @"全部";
        case CDTLogFilterQishui: return @"汽水";
        case CDTLogFilterNetease: return @"网易云";
        case CDTLogFilterQQ: return @"QQ";
        case CDTLogFilterKugou: return @"酷狗";
        case CDTLogFilterError: return @"异常";
    }
    return @"全部";
}

@interface CDTLogViewController : UIViewController
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UISwitch *simpleSwitch;
@property (nonatomic, strong) UISegmentedControl *filterControl;
@property (nonatomic, assign) CDTLogFilter logFilter;
@end

@implementation CDTLogViewController

// 当前筛选 + 简易模式过滤后的日志行。
- (NSArray<NSString *> *)filteredLines {
    NSString *log = [NSString stringWithContentsOfFile:CDTLogPath()
                                              encoding:NSUTF8StringEncoding error:nil] ?: @"";
    BOOL simple = CDTSimpleLogEnabled();
    NSMutableArray<NSString *> *kept = [NSMutableArray array];
    for (NSString *line in [log componentsSeparatedByString:@"\n"]) {
        if (!line.length) continue;
        if (simple && !CDTLogLineIsSimpleKept(line)) continue;
        if (!CDTLogLineMatchesFilter(line, self.logFilter)) continue;
        [kept addObject:line];
    }
    return kept;
}

- (NSString *)logHeaderForCount:(NSUInteger)count {
    return [NSString stringWithFormat:@"—— 日志（%@%@，%lu 行）——",
        CDTSimpleLogEnabled() ? @"简易 · " : @"详细 · ",
        CDTLogFilterTitle(self.logFilter), (unsigned long)count];
}

- (NSString *)displayedLog {
    NSArray<NSString *> *lines = [self filteredLines];
    NSString *header = [self logHeaderForCount:lines.count];
    if (!lines.count) {
        return [NSString stringWithFormat:@"%@\n（暂无匹配日志）", header];
    }
    return [NSString stringWithFormat:@"%@\n%@", header,
            [lines componentsJoinedByString:@"\n"]];
}

- (void)refreshText {
    self.textView.text = [NSString stringWithFormat:@"%@\n\n%@",
        [CDTObserver shared].statusSummary, [self displayedLog]];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"日志";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.logFilter = CDTLogFilterAll;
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
    // 分类筛选：全部 / 汽水 / 网易云 / QQ / 酷狗 / 异常
    self.filterControl = [[UISegmentedControl alloc] initWithItems:
        @[@"全部", @"汽水", @"网易云", @"QQ", @"酷狗", @"异常"]];
    self.filterControl.frame = CGRectMake(12, 139, self.view.bounds.size.width - 24, 32);
    self.filterControl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.filterControl.selectedSegmentIndex = 0;
    [self.filterControl setTitleTextAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:12]}
                                      forState:UIControlStateNormal];
    [self.filterControl addTarget:self action:@selector(filterChanged)
                forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:self.filterControl];
    self.textView = [[UITextView alloc] initWithFrame:
        CGRectMake(0, 179, self.view.bounds.size.width,
                   self.view.bounds.size.height - 179)];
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

- (void)filterChanged {
    self.logFilter = (CDTLogFilter)self.filterControl.selectedSegmentIndex;
    [self refreshText];
}

- (void)copyTextWithHeader:(NSString *)logText {
    UIPasteboard.generalPasteboard.string =
        [NSString stringWithFormat:@"%@\n\n%@", [CDTObserver shared].statusSummary, logText];
}

// 复制：可选当前筛选或全部日志（全部 = 原始日志文件，不受简易/筛选影响）。
- (void)copyLog {
    NSArray<NSString *> *filtered = [self filteredLines];
    NSString *filteredText = [self displayedLog];
    NSString *allLog = [NSString stringWithContentsOfFile:CDTLogPath()
                                                encoding:NSUTF8StringEncoding error:nil]
        ?: @"（暂无日志）";
    NSString *currentTitle = [NSString stringWithFormat:@"复制当前筛选（%@，%lu 行）",
        CDTLogFilterTitle(self.logFilter), (unsigned long)filtered.count];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:currentTitle
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        [self copyTextWithHeader:filteredText];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"复制全部日志"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        [self copyTextWithHeader:allLog];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    [self presentViewController:sheet animated:YES completion:nil];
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
@property (nonatomic, strong) UISwitch *kugouSwitch;
@property (nonatomic, strong) UITextField *signerURLField;
@property (nonatomic, strong) UITextField *signerTokenField;
@property (nonatomic, assign) BOOL signerAutoFillAttempted;
// 0.6.16：云端官方数据异步刷新时直接更新的标签引用（主线程）。
@property (nonatomic, strong) UILabel *neteaseCloudLabel;
@property (nonatomic, strong) UILabel *qqMetric2Label;
@property (nonatomic, strong) UILabel *qqCloudLabel;
@property (nonatomic, strong) UILabel *qishuiCloudLabel;
@property (nonatomic, strong) UILabel *kugouCloudLabel;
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
// 0.6.16：valueOut 返回数值 UILabel 引用，供云端数据异步刷新。
- (UIStackView *)metricValue:(NSString *)value label:(NSString *)label
                  valueLabel:(UILabel **)valueOut {
    UILabel *valueLabel = [self label:value
                                 font:[UIFont systemFontOfSize:(value.length > 7 ? 14 : 18)
                                                         weight:UIFontWeightBold]
                                color:UIColor.labelColor];
    valueLabel.numberOfLines = 1;
    valueLabel.adjustsFontSizeToFitWidth = YES;
    valueLabel.minimumScaleFactor = 0.6;
    if (valueOut) *valueOut = valueLabel;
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
               toggle:(UISwitch **)toggleOut
         metric2Label:(UILabel **)metric2Out cloudLabel:(UILabel **)cloudOut {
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

    UILabel *metric2Label = nil;
    UILabel *metric1Label = nil;
    UILabel *statusLabel = nil;
    UIStackView *metrics = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self metricValue:metric1 label:caption1 valueLabel:&metric1Label],
        [self metricValue:metric2 label:caption2 valueLabel:&metric2Label],
        [self metricValue:status label:@"状态" valueLabel:&statusLabel]]];
    metrics.axis = UILayoutConstraintAxisHorizontal;
    metrics.distribution = UIStackViewDistributionFillEqually;
    metrics.spacing = 10;
    metrics.alignment = UIStackViewAlignmentTop;

    UILabel *cloudLabel = [self label:cloud font:[UIFont systemFontOfSize:13]
                                color:UIColor.secondaryLabelColor];
    if (metric2Out) *metric2Out = metric2Label;
    if (cloudOut) *cloudOut = cloudLabel;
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
    NSDictionary *kugou = [observer statsForPlatform:@"kugou"];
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

    UILabel *cloudLabel = nil;
    UILabel *metric2Label = nil;
    UIView *neteaseCard = [self cardTitle:@"网易云音乐" symbol:@"waveform.circle.fill"
        platform:@"netease"
        metric1:[self durationText:[netease[@"seconds"] integerValue]] caption1:@"本机已提交"
        metric2:[NSString stringWithFormat:@"%@", netease[@"songs"]] caption2:@"歌曲数"
        cloud:[observer cloudStatTextForKey:@"netease" fallback:@"网易云云端累计听歌：—"]
        desc:@"播放歌曲达到有效时长后，插件会提交实际收听时长。这里显示本机已提交的累计量；云端数据取网易云官方用户详情 listenSongs，以官方统计为准。"
        pending:[observer pendingSegments].count
        on:CDTNetEaseSyncEnabled() action:@selector(neteaseSwitchChanged) toggle:&toggle
        metric2Label:NULL cloudLabel:&cloudLabel];
    self.neteaseSwitch = toggle;
    self.neteaseCloudLabel = cloudLabel;
    cloudLabel = nil;
    metric2Label = nil;
    UIView *qqCard = [self cardTitle:@"QQ 音乐" symbol:@"music.note"
        platform:@"qq"
        metric1:[self durationText:[qq[@"todaySeconds"] integerValue]] caption1:@"今日已上报"
        metric2:[observer cloudStatTextForKey:@"qq.metric2" fallback:@"—"] caption2:@"云端累计"
        cloud:[observer cloudStatTextForKey:@"qq.cloud" fallback:@"QQ 音乐本周云端听歌：—"]
        desc:@"播放 QQ 音乐曲目达到有效时长后，插件会通过官方时长接口自动上报实际收听秒数；云端累计与本周时长取 QQ 音乐官方听歌报告（本年度累计 / 本周），以官方返回为准。"
        pending:[observer qqPendingSegments].count
        on:CDTQQSyncEnabled() action:@selector(qqSwitchChanged) toggle:&toggle
        metric2Label:&metric2Label cloudLabel:&cloudLabel];
    self.qqSwitch = toggle;
    self.qqMetric2Label = metric2Label;
    self.qqCloudLabel = cloudLabel;
    cloudLabel = nil;
    UIView *qishuiCard = [self cardTitle:@"汽水音乐" symbol:@"drop.fill"
        platform:@"qishui"
        metric1:[self durationText:[qishui[@"seconds"] integerValue]] caption1:@"本机已提交"
        metric2:[NSString stringWithFormat:@"%@", qishui[@"songs"]] caption2:@"歌曲数"
        cloud:[observer cloudStatTextForKey:@"qishui" fallback:@"汽水音乐本周云端听歌：—"]
        desc:@"播放汽水音乐曲目达到有效时长后，插件会提交实际收听时长；云端时长取汽水官方 /luna/me/listen_stats 的本周与累计值，官方统计有延迟，以官方为准。"
        pending:[observer qishuiPendingSegments].count
        on:CDTQishuiSyncEnabled() action:@selector(qishuiSwitchChanged) toggle:&toggle
        metric2Label:NULL cloudLabel:&cloudLabel];
    self.qishuiSwitch = toggle;
    self.qishuiCloudLabel = cloudLabel;
    cloudLabel = nil;
    UIView *kugouCard = [self cardTitle:@"酷狗音乐" symbol:@"music.note"
        platform:@"kugou"
        metric1:[self durationText:[kugou[@"seconds"] integerValue]] caption1:@"本机已提交"
        metric2:[NSString stringWithFormat:@"%@", kugou[@"songs"]] caption2:@"歌曲数"
        cloud:[observer cloudStatTextForKey:@"kugou" fallback:@"酷狗云端累计听歌：—"]
        desc:@"播放酷狗音乐曲目达到有效时长后，插件会按官方等级时长接口同步实际收听秒数；云端累计取酷狗官方等级时长，以官方统计为准。"
        pending:[observer kugouPendingSegments].count
        on:CDTKugouSyncEnabled() action:@selector(kugouSwitchChanged) toggle:&toggle
        metric2Label:NULL cloudLabel:&cloudLabel];
    self.kugouSwitch = toggle;
    self.kugouCloudLabel = cloudLabel;

    // 汽水签名机设置：地址/token 存 NSUserDefaults，token 不进日志。
    UIView *signerCard = [[UIView alloc] init];
    signerCard.backgroundColor = UIColor.secondarySystemBackgroundColor;
    signerCard.layer.cornerRadius = 22;
    UILabel *signerTitle = [self label:@"汽水签名机"
                                  font:[UIFont systemFontOfSize:17 weight:UIFontWeightSemibold]
                                 color:UIColor.labelColor];
    UILabel *signerDesc = [self label:@"汽水时长请求需动态签名。登录汽水并打开汽水时长开关后，地址与 token 自动填入，Cookie 不会发给签名服务。"
                                 font:[UIFont systemFontOfSize:13]
                                color:UIColor.secondaryLabelColor];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    UITextField *urlField = [[UITextField alloc] init];
    urlField.placeholder = @"https://签名服务地址";
    urlField.text = [defaults stringForKey:@"cdt.qishuiSignerManualURL"].length
        ? [defaults stringForKey:@"cdt.qishuiSignerManualURL"]
        : ([defaults stringForKey:@"cdt.qishuiSignerURL"] ?: @"");
    urlField.keyboardType = UIKeyboardTypeURL;
    urlField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    urlField.autocorrectionType = UITextAutocorrectionTypeNo;
    urlField.borderStyle = UITextBorderStyleRoundedRect;
    urlField.font = [UIFont systemFontOfSize:14];
    self.signerURLField = urlField;
    UITextField *tokenField = [[UITextField alloc] init];
    tokenField.placeholder = @"签名 token";
    tokenField.text = [defaults stringForKey:@"cdt.qishuiSignerToken"] ?: @"";
    tokenField.secureTextEntry = YES;
    tokenField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    tokenField.autocorrectionType = UITextAutocorrectionTypeNo;
    tokenField.borderStyle = UITextBorderStyleRoundedRect;
    tokenField.font = [UIFont systemFontOfSize:14];
    self.signerTokenField = tokenField;
    UIButton *saveButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [saveButton setTitle:@"保存签名设置" forState:UIControlStateNormal];
    saveButton.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [saveButton.heightAnchor constraintEqualToConstant:40].active = YES;
    [saveButton addTarget:self action:@selector(saveSignerSettings)
        forControlEvents:UIControlEventTouchUpInside];
    UIStackView *signerStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        signerTitle, signerDesc, urlField, tokenField, saveButton]];
    signerStack.axis = UILayoutConstraintAxisVertical;
    signerStack.spacing = 10;
    signerStack.translatesAutoresizingMaskIntoConstraints = NO;
    [signerCard addSubview:signerStack];
    [NSLayoutConstraint activateConstraints:@[
        [signerStack.topAnchor constraintEqualToAnchor:signerCard.topAnchor constant:16],
        [signerStack.leadingAnchor constraintEqualToAnchor:signerCard.leadingAnchor constant:16],
        [signerStack.trailingAnchor constraintEqualToAnchor:signerCard.trailingAnchor constant:-16],
        [signerStack.bottomAnchor constraintEqualToAnchor:signerCard.bottomAnchor constant:-16],
    ]];

    // 已登录汽水+开关开但 token 还空：自动填入后刷新面板显示。
    if (!self.signerAutoFillAttempted && CDTQishuiSyncEnabled()
        && ![defaults stringForKey:@"cdt.qishuiSignerToken"].length) {
        self.signerAutoFillAttempted = YES;
        __weak typeof(self) weakSelf = self;
        [[CDTObserver shared] qishuiAutoFillSignerConfigWithCompletion:^{
            [weakSelf rebuild];
        }];
    }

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
        header, neteaseCard, qqCard, qishuiCard, kugouCard, signerCard, logButton]];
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

// 0.6.16：云端官方数据刷新完成后（主线程回调）直接更新对应标签，不重建整个面板。
- (void)applyCloudStatsTexts {
    CDTObserver *observer = [CDTObserver shared];
    self.neteaseCloudLabel.text = [observer cloudStatTextForKey:@"netease"
        fallback:@"网易云云端累计听歌：—"];
    NSString *qqMetric2 = [observer cloudStatTextForKey:@"qq.metric2" fallback:@"—"];
    self.qqMetric2Label.text = qqMetric2;
    self.qqMetric2Label.font = [UIFont systemFontOfSize:(qqMetric2.length > 7 ? 14 : 18)
                                                  weight:UIFontWeightBold];
    self.qqCloudLabel.text = [observer cloudStatTextForKey:@"qq.cloud"
        fallback:@"QQ 音乐本周云端听歌：—"];
    self.qishuiCloudLabel.text = [observer cloudStatTextForKey:@"qishui"
        fallback:@"汽水音乐本周云端听歌：—"];
    self.kugouCloudLabel.text = [observer cloudStatTextForKey:@"kugou"
        fallback:@"酷狗云端累计听歌：—"];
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
    [self applyCloudStatsTexts];
    // 0.6.16：打开面板异步刷新四平台云端官方数据（60 秒节流，主线程回调更新标签）。
    __weak typeof(self) weakSelf = self;
    [[CDTObserver shared] refreshCloudStatsForce:NO completion:^{
        [weakSelf applyCloudStatsTexts];
    }];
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
    if (self.qishuiSwitch.on) {
        // 开开关即自动填地址+token（已登录汽水时），填完补发待补。
        __weak typeof(self) weakSelf = self;
        [[CDTObserver shared] qishuiAutoFillSignerConfigWithCompletion:^{
            [[CDTObserver shared] flushQishuiPendingSegments];
            [weakSelf rebuild];
        }];
    }
    [self rebuild];
}

- (void)kugouSwitchChanged {
    [NSUserDefaults.standardUserDefaults setBool:self.kugouSwitch.on forKey:@"cdt.kugouSync"];
    CDTLog(@"[sync] 酷狗时长同步%@", self.kugouSwitch.on ? @"开" : @"关");
    if (self.kugouSwitch.on) [[CDTObserver shared] flushKugouPendingSegments];
    [self rebuild];
}

- (void)saveSignerSettings {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *url = [self.signerURLField.text ?: @""
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *token = [self.signerTokenField.text ?: @""
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    // 0.6.17：手动地址单独存，自动更新只改发布列表不覆盖手动值。
    [defaults setObject:url forKey:@"cdt.qishuiSignerManualURL"];
    [defaults setObject:token forKey:@"cdt.qishuiSignerToken"];
    [self.view endEditing:YES];
    CDTLog(@"[qishui] 签名设置已保存 configured=%@", (url.length && token.length) ? @"YES" : @"NO");
    if (url.length && token.length) [[CDTObserver shared] flushQishuiPendingSegments];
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

// ---------------------------------------------------------------- 设置页左上角胶囊入口（0.4.6）
// 设置页是 SwiftUI hosting controller，子视图 accessibilityLabel 基本为空
// （0.2 前实测 label 共 0 个），改扫三类锚点打分判定：
//   ① 右上角「完成」按钮（真实 UIButton 标题或无障碍元素，位置在右上）；
//   ② 「设置」大标题（UILabel 文本或无障碍元素）；
//   ③ 设置页特有文本（账号管理/登录账号/自定义源管理/插件/存储空间等）。
// 无障碍树（UIAccessibilityContainer）与视图树都扫，检测结果变化时打日志
// 便于真机调阈值。胶囊挂在设置页 VC 的 view 上，离开设置页移除；
// 左上角已有其他插件元素时排其右侧，放不下排其下方，不重叠。
// 双指长按保留为兜底入口。

static UIView *CDTCapsuleView = nil;
static __weak UIViewController *CDTCapsuleHostVC = nil;
static BOOL CDTSettingsDetected = NO;
static BOOL CDTCapsuleHiddenForSubpage = NO;
static NSString *CDTLastDetectSignature = nil;
static NSString *CDTLastDetectSummary = nil;

static UIView *CDTMakeCapsuleView(void) {
    // 系统胶囊：iOS 26 UIGlassEffect（运行时取类，低版本 SDK 头文件没有），
    // 不可用时退 UIBlurEffect systemMaterial 毛玻璃，圆角全圆。
    UIVisualEffect *effect = nil;
    Class glassClass = NSClassFromString(@"UIGlassEffect");
    if (glassClass) {
        id glass = [[glassClass alloc] init];
        if ([glass respondsToSelector:@selector(setInteractive:)]) {
            [glass setValue:@YES forKey:@"interactive"];
        }
        if ([glass isKindOfClass:[UIVisualEffect class]]) effect = glass;
    }
    if (!effect) effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial];
    UIVisualEffectView *capsule = [[UIVisualEffectView alloc] initWithEffect:effect];
    capsule.layer.cornerRadius = 19;
    capsule.layer.masksToBounds = YES;
    capsule.accessibilityIdentifier = @"cdt.capsule";

    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.accessibilityIdentifier = @"cdt.capsule.button";
    UIImageSymbolConfiguration *config =
        [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold];
    [button setImage:[UIImage systemImageNamed:@"clock" withConfiguration:config]
            forState:UIControlStateNormal];
    [button setTitle:@"听歌时长上报" forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    button.tintColor = UIColor.labelColor;
    [button setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
    button.imageEdgeInsets = UIEdgeInsetsMake(0, -4, 0, 4);
    button.contentEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 14);
    [button addTarget:[CDTOpenPanelTarget shared]
               action:@selector(openPanel)
     forControlEvents:UIControlEventTouchUpInside];
    button.frame = capsule.bounds;
    button.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [capsule.contentView addSubview:button];
    [button sizeToFit];
    capsule.frame = CGRectMake(0, 0, button.frame.size.width, 38);
    button.frame = capsule.bounds;
    return capsule;
}

// 递归扫视图树 + 无障碍树，收集锚点。frame 一律换算到 window 坐标。
@interface CDTSettingsScan : NSObject
@property (nonatomic) NSInteger viewCount;
@property (nonatomic) NSInteger a11yCount;
@property (nonatomic) CGRect doneFrame;      // 「完成」按钮，CGRectNull 为未找到
@property (nonatomic) CGRect titleFrame;     // 「设置」标题
@property (nonatomic, strong) NSMutableSet<NSString *> *hits;
@property (nonatomic, strong) NSMutableSet<NSString *> *strongHits; // 设置特有文本（强锚点）
@property (nonatomic, strong) NSMutableSet<NSString *> *topTitles; // 顶栏居中标题
@end
@implementation CDTSettingsScan
- (instancetype)init {
    self = [super init];
    if (self) {
        _doneFrame = CGRectNull;
        _titleFrame = CGRectNull;
        _hits = [NSMutableSet set];
        _strongHits = [NSMutableSet set];
        _topTitles = [NSMutableSet set];
    }
    return self;
}
@end

static void CDTScanNoteText(CDTSettingsScan *scan, NSString *text, CGRect windowFrame, CGFloat windowWidth) {
    if (text.length == 0) return;
    // 顶栏居中标题：根页为「设置」，二级页为该页标题（如自定义源管理）。
    if (windowFrame.origin.y > 40 && windowFrame.origin.y < 160 &&
        CGRectGetMidX(windowFrame) > windowWidth * 0.35 &&
        CGRectGetMidX(windowFrame) < windowWidth * 0.65 &&
        ![text isEqualToString:@"完成"]) {
        [scan.topTitles addObject:text];
    }
    if ([text isEqualToString:@"完成"] && CGRectIsNull(scan.doneFrame) &&
        windowFrame.origin.y < 200 && CGRectGetMidX(windowFrame) > windowWidth * 0.55) {
        scan.doneFrame = windowFrame;
    } else if ([text isEqualToString:@"设置"] && CGRectIsNull(scan.titleFrame) &&
               windowFrame.origin.y < 320) {
        scan.titleFrame = windowFrame;
    }
    static NSArray<NSString *> *keywords = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keywords = @[@"账号管理", @"登录账号", @"导出登录数据到剪贴板", @"自定义源管理",
                     @"插件", @"存储空间", @"AutoMix", @"通用"];
    });
    // 「插件」「通用」太泛只记 hits；其余为设置页特有文本，单独记强锚点。
    static NSSet<NSString *> *strongKeywords = nil;
    static dispatch_once_t strongOnce;
    dispatch_once(&strongOnce, ^{
        strongKeywords = [NSSet setWithArray:@[@"账号管理", @"登录账号",
            @"导出登录数据到剪贴板", @"自定义源管理", @"存储空间", @"AutoMix"]];
    });
    for (NSString *keyword in keywords) {
        if ([text containsString:keyword]) {
            [scan.hits addObject:keyword];
            if ([strongKeywords containsObject:keyword]) [scan.strongHits addObject:keyword];
        }
    }
}

static void CDTScanViewTree(CDTSettingsScan *scan, UIView *view, NSInteger depth) {
    if (!view || depth > 40 || scan.viewCount > 3000) return;
    scan.viewCount++;
    UIWindow *window = view.window;
    CGRect windowFrame = window ? [view convertRect:view.bounds toView:window] : view.frame;
    CGFloat windowWidth = window ? window.bounds.size.width : 430;
    if ([view isKindOfClass:[UILabel class]]) {
        CDTScanNoteText(scan, ((UILabel *)view).text, windowFrame, windowWidth);
    }
    if ([view isKindOfClass:[UIButton class]]) {
        CDTScanNoteText(scan, ((UIButton *)view).currentTitle, windowFrame, windowWidth);
    }
    CDTScanNoteText(scan, view.accessibilityLabel, windowFrame, windowWidth);
    // SwiftUI 文本多在无障碍树里，子视图 label 为空时靠这里。
    if ([view respondsToSelector:@selector(numberOfAccessibilityElements)]) {
        NSInteger count = ((NSInteger (*)(id, SEL))objc_msgSend)(view, @selector(numberOfAccessibilityElements));
        if (count > 0 && count < 300) {
            for (NSInteger i = 0; i < count; i++) {
                id element = ((id (*)(id, SEL, NSInteger))objc_msgSend)(view, @selector(accessibilityElementAtIndex:), i);
                if (!element) continue;
                scan.a11yCount++;
                NSString *label = nil;
                CGRect frame = CGRectNull;
                if ([element respondsToSelector:@selector(accessibilityLabel)]) {
                    label = [element accessibilityLabel];
                }
                if ([element respondsToSelector:@selector(accessibilityFrame)]) {
                    frame = [element accessibilityFrame]; // 屏幕坐标，近似 window 坐标
                }
                CDTScanNoteText(scan, label, frame, windowWidth);
            }
        }
    }
    for (UIView *subview in view.subviews) {
        if (subview.hidden || subview.alpha < 0.05) continue;
        if ([subview.accessibilityIdentifier isEqualToString:@"cdt.capsule"]) continue;
        CDTScanViewTree(scan, subview, depth + 1);
    }
}

// 左上角让位：找 host view / window 直接子视图里占着左上区域的非宿主元素
// （排除全屏容器、隐藏视图与自家胶囊），返回其在 host 坐标系的 frame 列表。
static NSArray<NSValue *> *CDTTopLeftOccupants(UIView *hostView) {
    NSMutableArray<NSValue *> *occupants = [NSMutableArray array];
    NSMutableArray<UIView *> *candidates = [NSMutableArray arrayWithArray:hostView.subviews];
    if (hostView.window) [candidates addObjectsFromArray:hostView.window.subviews];
    for (UIView *view in candidates) {
        if (view == CDTCapsuleView || view.hidden || view.alpha < 0.05) continue;
        if ([view.accessibilityIdentifier hasPrefix:@"cdt."]) continue;
        CGRect frame = [view convertRect:view.bounds toView:hostView];
        // 全屏/大容器是宿主 SwiftUI 层，不算占用。
        if (frame.size.width > hostView.bounds.size.width * 0.6) continue;
        if (frame.size.height > 120 || frame.size.width < 20 || frame.size.height < 16) continue;
        if (frame.origin.y > 140) continue;                    // 只看顶部区域
        if (CGRectGetMidX(frame) > hostView.bounds.size.width * 0.55) continue; // 右侧是「完成」
        [occupants addObject:[NSValue valueWithCGRect:frame]];
    }
    return occupants;
}

// 0.5.0 全窗口单实例（真机视频：有时出现两个胶囊）：递归扫 window，
// 移除所有非当前实例的 cdt.capsule（旧 dylib 残留/重复挂载），返回移除数。
static NSInteger CDTSweepStaleCapsules(UIView *view) {
    NSInteger removed = 0;
    for (UIView *subview in [view.subviews copy]) {
        if (subview != CDTCapsuleView &&
            [subview.accessibilityIdentifier isEqualToString:@"cdt.capsule"]) {
            [subview removeFromSuperview];
            removed++;
            continue;
        }
        removed += CDTSweepStaleCapsules(subview);
    }
    return removed;
}

static void CDTRemoveCapsule(NSString *reason) {
    if (!CDTCapsuleView) return;
    [CDTCapsuleView removeFromSuperview];
    CDTCapsuleView = nil;
    CDTCapsuleHostVC = nil;
    CDTCapsuleHiddenForSubpage = NO;
    CDTLog(@"[ui] 设置页胶囊已移除（%@）", reason);
}

static void CDTSettingsWatcherTick(void) {
    // 找最上层非自家面板的 presented VC 作为候选（面板开着时胶囊保留在下层）。
    UIViewController *candidate = CDTKeyWindow().rootViewController;
    if (!candidate) return;
    while (candidate.presentedViewController) {
        UIViewController *next = candidate.presentedViewController;
        if ([next isKindOfClass:[UINavigationController class]] &&
            [((UINavigationController *)next).topViewController isKindOfClass:[CDTSyncPanelViewController class]]) {
            break;
        }
        candidate = next;
    }
    BOOL isPresented = candidate.presentingViewController != nil;
    CDTSettingsScan *scan = [[CDTSettingsScan alloc] init];
    if (isPresented) CDTScanViewTree(scan, candidate.view, 0);
    NSInteger score = 0;
    if (!CGRectIsNull(scan.doneFrame)) score += 3;
    if (!CGRectIsNull(scan.titleFrame)) score += 3;
    score += MIN((NSInteger)scan.hits.count, 3);
    // 0.4.8 放宽（真机实证：candidate=PresentationHostingController
    // presented=1 score=3 views=121 a11y=0，只有设置标题命中
    // {20,140.7,62.7,39.7}，完成与特有文本全空，旧阈值 5 没过）：
    // 设置标题 / 完成按钮 / 设置特有文本任一强锚点 + presented 即判定
    // （等价 score>=3 且锚点为强锚点）。sheet 形态只记日志不作门槛，
    // modalPresentationStyle 真机值未知，不能拿它挡。
    BOOL sheetLike = isPresented && candidate.view.window != nil &&
        candidate.modalPresentationStyle != UIModalPresentationFullScreen;
    BOOL strongAnchor = !CGRectIsNull(scan.doneFrame) ||
        !CGRectIsNull(scan.titleFrame) || scan.strongHits.count > 0;
    BOOL detected = isPresented && strongAnchor;

    // 0.6.13：降噪——简易日志（非调试）下只在检测结论/候选页变化时记一行，
    // 详细日志（调试）下才记完整锚点明细；滑动动画里 frame 抖动不刷屏。
    NSString *signature = [NSString stringWithFormat:@"%@|%d|%ld|%@|%@|%@",
        NSStringFromClass([candidate class]), sheetLike, (long)score,
        NSStringFromCGRect(scan.doneFrame),
        [[scan.hits allObjects] sortedArrayUsingSelector:@selector(compare:)],
        [[scan.strongHits allObjects] sortedArrayUsingSelector:@selector(compare:)]];
    NSString *summarySignature = [NSString stringWithFormat:@"%@|%d|%d",
        NSStringFromClass([candidate class]), isPresented, detected];
    BOOL detailChanged = ![signature isEqualToString:CDTLastDetectSignature ?: @""];
    BOOL summaryChanged = ![summarySignature isEqualToString:CDTLastDetectSummary ?: @""];
    CDTLastDetectSignature = signature;
    CDTLastDetectSummary = summarySignature;
    if (summaryChanged || (detailChanged && !CDTSimpleLogEnabled())) {
        CDTLog(@"[ui] 设置页检测 candidate=%@ presented=%d sheet=%d score=%ld views=%ld a11y=%ld "
               @"完成=%@ 设置标题=%@ 命中=%@ 强命中=%@ -> %@",
               NSStringFromClass([candidate class]), isPresented, sheetLike, (long)score,
               (long)scan.viewCount, (long)scan.a11yCount,
               NSStringFromCGRect(scan.doneFrame), NSStringFromCGRect(scan.titleFrame),
               [[scan.hits allObjects] sortedArrayUsingSelector:@selector(compare:)],
               [[scan.strongHits allObjects] sortedArrayUsingSelector:@selector(compare:)],
               detected ? @"是设置页" : @"非设置页");
    }

    // 0.5.1 二级页隐藏（真机截图：胶囊带到「自定义源管理」二级页压住返回键）：
    // 根页 host 已挂时，candidate 变成覆盖其上的 UINavigationController
    // （真机日志进子页 candidate=UINavigationController）或导航深度>1，
    // 即二级页，只隐藏不移除；candidate 回到根页 host 时恢复显示。
    BOOL navDeep = [candidate isKindOfClass:[UINavigationController class]] &&
        ((UINavigationController *)candidate).viewControllers.count > 1;
    BOOL coveredBySubpage = CDTCapsuleView && CDTCapsuleHostVC &&
        candidate != CDTCapsuleHostVC && isPresented &&
        [candidate isKindOfClass:[UINavigationController class]];
    BOOL subpageTitle = NO;
    for (NSString *topTitle in scan.topTitles) {
        if (![topTitle isEqualToString:@"设置"]) { subpageTitle = YES; break; }
    }
    if (CDTCapsuleView && (navDeep || coveredBySubpage || subpageTitle)) {
        if (!CDTCapsuleHiddenForSubpage) {
            CDTCapsuleHiddenForSubpage = YES;
            CDTCapsuleView.hidden = YES;
            CDTLog(@"[ui] 设置二级页，胶囊隐藏 candidate=%@ navDeep=%d topTitles=%@",
                   NSStringFromClass([candidate class]), navDeep, scan.topTitles);
        }
        return;
    }
    if (CDTCapsuleView && CDTCapsuleHiddenForSubpage &&
        candidate == CDTCapsuleHostVC) {
        CDTCapsuleHiddenForSubpage = NO;
        CDTCapsuleView.hidden = NO;
        CDTLog(@"[ui] 返回设置根页，胶囊恢复");
    }

    if (!detected) {
        // 0.4.9 粘性（真机 01:16:17/01:17:14：滑动后标题滚出、score 掉到 1，
        // 胶囊被移除）：同一 presented host 挂上后不因 score 掉移除，
        // 子页 UINavigationController 覆盖时 host 仍在 presented 链里也保留；
        // 只在 host 消失/被 dismiss（不在链里或 view 离窗）时移除。
        if (CDTCapsuleView && CDTCapsuleHostVC) {
            BOOL hostAlive = NO;
            UIViewController *chain = CDTKeyWindow().rootViewController;
            while (chain) {
                if (chain == CDTCapsuleHostVC) { hostAlive = YES; break; }
                chain = chain.presentedViewController;
            }
            if (hostAlive && CDTCapsuleHostVC.view.window) return;
            CDTSettingsDetected = NO;
            CDTRemoveCapsule(@"host 已 dismiss");
        }
        return;
    }
    CDTSettingsDetected = YES;

    UIView *hostView = candidate.view;
    NSInteger swept = CDTSweepStaleCapsules(CDTKeyWindow());
    if (swept > 0) CDTLog(@"[ui] 胶囊单实例清理：移除旧胶囊 %ld 个", (long)swept);
    if (!CDTCapsuleView) CDTCapsuleView = CDTMakeCapsuleView();
    if (CDTCapsuleView.superview != hostView) {
        [CDTCapsuleView removeFromSuperview];
        [hostView addSubview:CDTCapsuleView];
        CDTCapsuleHostVC = candidate;
        CDTLog(@"[ui] 设置页胶囊已挂左上角 host=%@", NSStringFromClass([candidate class]));
    }
    [hostView bringSubviewToFront:CDTCapsuleView];

    // 定位：与「完成」同行（中心对齐），左对齐安全区 +16。真机「完成」
    // 未命中，无完成锚点时按标题行推算完成行：胶囊底边在标题顶上方 10
    // （标题 frame {20,140.7,62.7,39.7} 时胶囊 y≈92.7，与截图完成行同高）；
    // 标题也没有才贴顶 +12。
    CGFloat width = CDTCapsuleView.frame.size.width;
    CGFloat height = 38;
    // 0.5.0 位置固定（真机视频：滑动时标题 frame 变、胶囊上下跳）：
    // 纵坐标恒为安全区顶 +12（与「完成」同行），不跟标题/完成 frame 变。
    CGFloat x = hostView.safeAreaInsets.left + 16;
    CGFloat y = hostView.safeAreaInsets.top + 12;
    // 让位：与已有左上元素重叠则排其右侧，右侧放不下（会撞「完成」）排其下方。
    CGRect proposed = CGRectMake(x, y, width, height);
    NSString *shiftNote = nil;
    for (NSValue *value in CDTTopLeftOccupants(hostView)) {
        CGRect occupant = value.CGRectValue;
        if (!CGRectIntersectsRect(proposed, occupant)) continue;
        CGFloat rightX = CGRectGetMaxX(occupant) + 8;
        CGFloat limitX = hostView.bounds.size.width - width - 16;
        if (!CGRectIsNull(scan.doneFrame) && hostView.window) {
            CGRect doneInHost = [hostView.window convertRect:scan.doneFrame toView:hostView];
            limitX = MIN(limitX, doneInHost.origin.x - width - 8);
        }
        if (rightX <= limitX) {
            proposed.origin.x = rightX;
            shiftNote = [NSString stringWithFormat:@"左上已有元素 %@，排其右侧 x=%.0f",
                         NSStringFromCGRect(occupant), rightX];
        } else {
            proposed.origin.x = x;
            proposed.origin.y = CGRectGetMaxY(occupant) + 8;
            shiftNote = [NSString stringWithFormat:@"左上已有元素 %@，右侧放不下排其下方 y=%.0f",
                         NSStringFromCGRect(occupant), proposed.origin.y];
        }
    }
    // 0.6.13：让位说明只在结果变化时记一行（旧版每 0.6s tick 重复刷）。
    if (shiftNote.length) {
        static NSString *lastShiftNote = nil;
        if (![shiftNote isEqualToString:lastShiftNote ?: @""]) {
            lastShiftNote = shiftNote;
            CDTLog(@"[ui] 胶囊让位：%@", shiftNote);
        }
    }
    if (!CGRectEqualToRect(CDTCapsuleView.frame, proposed)) {
        CDTCapsuleView.frame = proposed;
        CDTCapsuleView.layer.cornerRadius = height / 2;
    }
}

static void CDTStartSettingsWatcher(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSTimer *timer = [NSTimer timerWithTimeInterval:0.6
                                                 repeats:YES
                                                   block:^(NSTimer *t) {
            CDTSettingsWatcherTick();
        }];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
        CDTLog(@"[ui] 设置页胶囊 watcher 已启动");
        CDTSettingsWatcherTick(); // 启动即扫一次，不等首个 0.6s tick
    });
}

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
        CDTStartSettingsWatcher();
    });
}
