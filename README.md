# CodaDurationTweak

给 Coda 注入的 dylib 插件：实现 Cyanic 同款网易云 NCBL + QQ 听歌时长上报（一期同平台双报：播网易云报 NCBL、播 QQ 报 QQ）。

## 路线（可行性核查结论）

- 不直 hook Coda 的 PlayerService（纯 Swift、无 @objc，swizzle 不了）；
- 播放边沿：swizzle `-[MPNowPlayingInfoCenter setNowPlayingInfo:]`；
- 歌曲身份：监听 `Application Support/Coda/player-state.json`（id/平台/进度，`platformSong == nil` 即网易云，QQ 带 `qqMid/qqMediaMid`）；
- 凭证：同进程读 Keychain `wow.caicai.coda.music-accounts` / `music.savedAccounts.v1`，Coda 自己维护续期、插件每次现读；
- 上报线缆层搬 Cyanic（NCBL + QQ 子集），段会计事件源改接上面两个信号。

已知能力差：QQ 会话过期时插件不能强制续期，只能探针拦住 + 待补队列，等宿主续期后补发。

## 波次

- **波1（当前）**：工程骨架 + 状态观察 + 凭证枚举。只观察不上报：日志记切歌/播放/暂停边沿、状态文件身份、凭证 provider 与 key 名（绝不记凭证值）；设置页贴「时长上报」按钮看状态/日志/复制。
- 波2：NCBL 上报（搬 Cyanic `NeteaseNCBL.swift` + 段会计）。
- 波3：QQ 上报（剥 Cyanic `QQDurationReporter` 子集 + 过期探针 + 待补队列）。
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

## 波1 验收

1. 注入重签装好，打开 Coda，进设置页应看到右上「时长上报」按钮，点开看状态与日志；
2. 日志应有 `[boot]` 行、`[cred]` 行（每平台凭证 key 名清单，QQ 的 key 名是波3 先决信息）；
3. 播一首网易云歌：日志 `[np] 播放` + `[state] 切歌 … 平台=netease id=netease:<id>`；暂停、切歌各有对应行；
4. 播一首 QQ 歌：`平台=qq id=qq:<mid> qqMid=有`；
5. 把日志复制发回核对（日志不含凭证值，可放心发）。
