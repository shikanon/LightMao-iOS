# 开发与联调

## 工程结构

| 目录 | 内容 |
| --- | --- |
| `LightMao/Application` | 应用生命周期、首次恢复和断开 |
| `LightMao/Pairing` | 扫码、相册识别、手动输入和连接帮助 |
| `LightMao/Connection` | 配对码校验、临时 URLSession、证书指纹、LM2 消息、钥匙串和桌面 API |
| `LightMao/Chat` | 项目、分页搜索、会话、草稿、任务、Markdown 和选择题 |
| `LightMao/Files` | 文件快照、分块传输、受限预览、音频播放 |
| `LightMao/Media` | 实时语音、听写、PCM 采集和播放 |
| `Tests`、`UITests` | XCTest、XCUITest 和可选桌面联调 |
| `Scripts` | 只在开发机运行的测试辅助程序，不包含在应用包中 |

## 只使用 Xcode

安装可用的 iOS 模拟器，打开 `LightMao.xcodeproj` 选择 `LightMao`，以 ⌘U 运行。没有联调服务时，需要这些服务的测试会标为跳过。也可指定已安装的模拟器执行。

```sh
xcrun simctl list devices available
xcodebuild -project LightMao.xcodeproj -scheme LightMao \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' \
  -parallel-testing-enabled NO test
```

仅验证设备端编译和链接时，可使用下面的命令。它不会生成可安装的已签名 IPA。

```sh
xcodebuild -project LightMao.xcodeproj -scheme LightMao -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

## 桌面联调

需要包含手机遥控功能与测试支持的轻喵桌面源码、Node 24 及其锁定的 pnpm 依赖。默认目录是相邻的 `../LightMao`，也可以使用 `LIGHTMAO_DESKTOP` 指定独立检出。联调使用桌面端提供的测试账号、模型和本机回环接口，不需要线上模型密钥。

1. 在桌面端项目中按其文档安装依赖。要验证 Electron 路径及 MP4，请在该目录执行 `pnpm build:desktop`，并确认 Electron 与 Playwright 可以运行。
2. 在 iOS 目录中选择一个专用于测试的模拟器。可将 `DESTINATION` 设为 `id=<模拟器 UDID>`。测试会安装并反复启动轻喵，请勿使用仍有待保存草稿或真实配对的设备。
3. 选择下面的命令。辅助服务只监听 `127.0.0.1`，使用随机端口，并在脚本结束时清理。

```sh
export LIGHTMAO_DESKTOP="../LightMao"
export DESTINATION="platform=iOS Simulator,name=iPhone 17,OS=latest"

# 原生单元测试、真实桌面通信模块和一组模拟会话的 UI 测试
Scripts/test-bridge.sh

# 加入隔离的 Electron 桌面端、本地 Agent 和扫码联调
Scripts/test-bridge.sh --electron

# 只跑非 UI 测试，也可以配合 --electron
Scripts/test-bridge.sh --no-ui

# 单独创建一个临时 iPhone 17 模拟器做系统相册测试，完成后移除
Scripts/test-bridge.sh --album
```

`--album` 要求安装兼容 iPhone 17 的模拟器运行时。它会向临时相册加入项目头像和一次性回环配对截图，验证系统选择器、配对、附件草稿隔离、纯附件发送、自填回答、拒绝麦克风权限和取消选择文件。其他命令不会写入相册。不同系统版本的系统选择器可能使用不同的无障碍标识。

### 覆盖范围

- `BridgeTests` 与 `RecoveryTests` 直接使用桌面端的局域网 HTTPS 服务和本地启动的公网中继实现，覆盖证书匹配、一次性配对、撤销、钥匙串恢复、条件刷新、快速切换、离线重连和旧会话删除后的回退。只有测试目标会把 LM2 请求转到本机中继。
- `ChatFlowTests` 检查项目与会话草稿隔离、首发建会话、取消上传、文件分块、回答原始序号和自定义选项、过期回答、停止与丢失操作确认时不会自动重发。
- `ElectronTests` 通过桌面设置开启回环配对，读取页面实际生成的二维码，再经 iOS 客户端执行项目浏览、会话创建、附件发送、两种回答和退出登录后的撤销检查。桌面端加载隔离的测试用户目录与模拟模型。
- `ContentTests`、`ProtocolTests`、`WireTests`、`VoiceTests` 覆盖二维码、Markdown、链接解析、附件约束、响应校验、音频转换、语音状态与权限拒绝。语音测试使用合成 PCM，不打开真实麦克风。
- UI 测试使用正常应用和本机通信服务，检查配对、帮助、错误提示、历史搜索、回到最新消息、文件预览、发送、选择、停止和断开。系统无障碍检查覆盖配对页与会话页的对比度、文字裁切、触控区域、元素说明和特征。媒体样本由脚本在本地构造，音频为静音。如果桌面构建未提供 FFmpeg，会跳过 MP4 样片。

## 真机验收清单

- 在 Xcode 选择可用的开发团队、设备和匹配的 Bundle ID，签名后安装。首次扫码检查授权弹框，再验证拒绝时可回到相册或粘贴入口。
- 在同一局域网用电脑实际的 IPv4 地址配对，检查本地网络权限。局域网模式进程退出后应回到配对页。
- 在授权的线上账号中开启公网配对，切换 Wi-Fi 与蜂窝网络，验证读取恢复、重启后会话定位、断开后清理记录。
- 检查听写结果只进入输入框。用实际麦克风和耳机验证通话、静音、打断、拔出耳机、来电和切到后台释放音频设备。
- 使用实际桌面端生成的产物检查图片缩放、PDF 翻页、音视频播放以及中文文件名。断开时核对电脑上已提交的任务不会被一并停止。

公开反馈问题时请隐藏配对码、二维码、令牌、电脑名称、真实项目和账号资料。XCTest 的原始日志及录屏可能包含临时测试配对信息，勿直接公开上传。
