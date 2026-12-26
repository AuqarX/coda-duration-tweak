# CodaDurationTweak

给 Coda 用的听歌时长同步插件。注入后，在 Coda 里听的歌会同步到对应平台的听歌时长：

- 播网易云的歌 → 同步到网易云音乐时长
- 播 QQ 音乐的歌 → 同步到 QQ 音乐时长

不用额外登录，插件直接用 Coda 里已经登录的账号。

## 功能

- 网易云、QQ 音乐时长同步，各有一个开关，可单独关
- 暂停、切歌时自动结算上报；网络不好时先存着，之后自动补报，不丢时长
- 简易日志：只看同步结果；关掉简易日志可看详细日志，方便排查问题

## 怎么用

1. 把 `CodaDurationTweak.dylib` 注入 Coda 的 IPA，整包重签后安装（Feather、ESign 等签名工具选 dylib 一起签即可；也可以用仓库里的 `tools/inject.py` 注入后再签名）。
2. 打开 Coda，确认网易云、QQ 音乐账号已登录。
3. 正常听歌即可，时长会自动同步。
4. 想看同步情况或开关：任意页面**双指长按**打开插件面板，顶部是网易云时长同步、QQ 时长同步、简易日志三个开关，下方是日志，可一键复制。

## 注意事项

- 每次注入都用**同一个签名证书**重签，登录状态会保留，不用重新登录；换证书则要重新登录。
- 注入前建议先在 Coda 设置里「导出登录数据到剪贴板」备份，万一登录掉了，用「从剪贴板导入登录数据」恢复，不用重新扫码。
- QQ 会话过期时插件无法自己续期，会先把时长存入待补队列，等 Coda 里 QQ 账号恢复正常后自动补报；长时间没恢复的话，在 Coda 里重新登录一次 QQ 即可。
- 日志里不包含账号凭证，可以放心复制发出来排查问题。

## 构建

无 Mac 时走 GitHub Actions：手动跑 `Build dylib` workflow，产物 `CodaDurationTweak-dylib`。
有 Mac 时 `make` 即可。产物为 arm64、iOS 16+。

用脚本注入：

```sh
pip install lief
python3 tools/inject.py Coda.ipa CodaDurationTweak.dylib -o Coda-injected.ipa
```

产出未签名 IPA，整包重签后安装。
