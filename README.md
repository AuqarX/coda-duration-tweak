# CodaDurationTweak

给 Coda 注入的 dylib 插件：实现 Cyanic 同款网易云 NCBL + QQ 听歌时长上报（一期同平台双报：播网易云报 NCBL、播 QQ 报 QQ）。

## 路线（可行性核查结论）

- 不直 hook Coda 的 PlayerService（纯 Swift、无 @objc，swizzle 不了）；
- 播放边沿：swizzle `-[MPNowPlayingInfoCenter setNowPlayingInfo:]`；
- 歌曲身份：监听 `Application Support/Coda/player-state.json`（id/平台/进度，`platformSong == nil` 即网易云，QQ 插件供数时 mid 在 `platformSong.pluginData.qqMid/_id`，内置路径为扁平 `qqMid/qqMediaMid`，两种都认）；
- 凭证：同进程读 Keychain `wow.caicai.coda.music-accounts` / `music.savedAccounts.v1`，Coda 自己维护续期、插件每次现读；
- 上报线缆层搬 Cyanic（NCBL + QQ 子集），段会计事件源改接上面两个信号。

已知能力差：QQ 会话过期时插件不能强制续期，只能探针拦住 + 待补队列，等宿主续期后补发。

## 波次

- 波1（已真机验证）：工程骨架 + 状态观察 + 凭证枚举。只观察不上报：日志记切歌/播放/暂停边沿、状态文件身份、凭证 provider 与 key 名（绝不记凭证值）；设置页贴「时长上报」按钮看状态/日志/复制。
- 波2（已真机验证）：NCBL 上报（线缆层移植 Cyanic `NeteaseNCBL.swift`：ChaCha20/RSA-256/Zstd raw 帧；段会计同 Cyanic 口径：暂停/切歌结算、interrupt <5s 不报、每日 24h 上限、失败待补队列落盘）；QQ 身份修 pluginData 路径；日志降噪（np 只记边沿、cred 只 boot 枚举）。入口为双指长按（0.8s）任意页面打开日志页。
- **波3（当前）**：QQ 上报（移植 Cyanic `QQDurationReporter` 上报子集：QIMEI 设备引导、会话过期探针、GetSession、身份解析、vkey 补取、imusic_tj XML 上报、首段回写最近播放；发送前失败待补队列落盘+退避，可能已达服务端永不重发）；日志页加网易云/QQ 时长同步双开关（默认开，关则不结算不上报、待补保留）与简易日志模式（默认简易，只显 boot/同步/上报结果/待补，可切详细）。
- 波4：真机对数（两平台今日时长实际增长）与修复。

## 构建 dylib

无 Mac 时走 GitHub Actions：推到 GitHub 仓后手动跑 `Build dylib` workflow，产物 `CodaDurationTweak-dylib`。
有 Mac 时 `make` 即可。产物为 arm64、iOS 16+、`install_name = @executable_path/Frameworks/CodaDurationTweak.dylib`。

## 注入 IPA

```sh
pip install lief
python3 tools/inject.py Coda.ipa CodaDurationTweak.dylib -o Coda-injected.ipa
```

产出未签名 IPA，整包重签后安装（Feather/ESign 等自带注入的签名工具也可直接选 dylib 一起签，效果相同）。
注意：重签换 Team 后 Keychain 归新组，须在重签包里重新登录网易云/QQ，插件才读得到凭证。

## 波3 验收

1. 注入新版 dylib 重签装好，双指长按打开日志页，版本应为 0.3.1-wave3，顶部有网易云时长同步/QQ时长同步/简易日志三个开关（默认全开）；
2. 播一首 QQ 歌 ≥10 秒后暂停：简易日志应有 `[qq] 结算入队`、`[qq] 已入账确认 … 待补剩 0`；状态行 QQ 待补 0、最近结果已入账；
3. 播一首网易云歌暂停：`[ncbl] _pld 已接收` 照常（双开关互不影响）；
4. 关 QQ 同步再播 QQ 歌暂停：无新 `[qq] 结算入队`；重开后待补（如有）自动补发；
5. 简易日志关掉看详细：np/state/cred/ui 细节都在；把日志复制发回（不含凭证值）。

## 波2 验收（已完成）

1. 注入新版 dylib 重签装好，任意页面双指长按 0.8s 打开日志页，版本应为 0.2.0-wave2；
2. 播一首网易云歌 ≥10 秒后暂停：日志依次 `[state] 切歌 … 平台=netease`、`[ncbl] _plv 已接收`、`[np] 暂停`、`[ncbl] 结算入队`、`[ncbl] _pld 已接收 … 待补剩 0`；
3. 播一首 QQ 歌：`平台=qq id=qq:<mid>`（不再是 qq:0），字段名行能看到 platformSong/pluginData 的 key 清单；
4. 日志不再每 0.5 秒刷 `[np] 更新`、回前台不再刷 `[cred]`；
5. 次日/结算后对网易云累计时长是否增长（波4 对数）；把日志复制发回（不含凭证值）。

## 波1 验收（已完成）

1. 注入重签装好，打开 Coda，进设置页应看到左上角「时长上报」按钮，点开看状态与日志；
2. 日志应有 `[boot]` 行、`[cred]` 行（每平台凭证 key 名清单，QQ 的 key 名是波3 先决信息）；
3. 播一首网易云歌：日志 `[np] 播放` + `[state] 切歌 … 平台=netease id=netease:<id>`；暂停、切歌各有对应行；
4. 播一首 QQ 歌：`平台=qq id=qq:<mid> qqMid=有`；
5. 把日志复制发回核对（日志不含凭证值，可放心发）。
