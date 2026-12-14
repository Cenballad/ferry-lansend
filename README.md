# Ferry · 拾光互传

> 两台设备连同一个 Wi-Fi，不经过任何服务器，把文件直接传给对方。
> 没有账号，没有云同步，不做聊天。

> ⚠️ **先说清楚**：这是个人业余时间写的小工具，功能完整度和稳定性肯定比不上 LocalSend 这类成熟项目。
> 自己日常用没问题，但**不建议当作主力传输软件**，重要数据请自行保留副本。

![首页](docs/ui-shots/01-home.png)

## 这是什么

Ferry 是一个**局域网点对点文件传输工具**。发送端主动连接接收端，数据只经过同一条局域网链路：
不上传云端、不登录、不夹带广告与遥测。

- **平台**：Android、Windows
- **形态**：手机 ↔ 手机、手机 ↔ 电脑
- **原则**：文件原样传输，不转码、不压缩、不加水印

## 功能

| 能力 | 说明 |
|---|---|
| 自动发现 | 同一局域网内自动列出已开启「可被发现」的设备（组播 + 广播 + 接收端主动宣告） |
| 扫码配对 | 接收端显示二维码，发送端扫一下直连；二维码被拒绝时还可以手动输入 IP |
| 指纹确认 | 两台设备显示同一串指纹，人眼比对一致才建立信任 |
| 断点续传 | 接收端用 `.part` 文件记录偏移量，断网重连后从断点继续，不重传已收部分 |
| 完整性校验 | 发送端边传边算 SHA-256，接收端收完比对，不一致即丢弃并回报 |
| 后台保活 | 接收端用前台服务持有监听 socket，切后台/锁屏仍可接收 |
| 落盘到系统位置 | 图片/视频进系统相册，其它文件进「下载」 |
| 失败可恢复 | 断线自动重连最多 3 次；对方忙碌时明确提示"正在接收其它设备" |

## 界面

| 发送 | 接收 |
|---|---|
| ![发送](docs/ui-shots/03-send-with-file.png) | ![接收](docs/ui-shots/04-receive.png) |

> 截图由 `pelican/tool/ui_shots_test.dart` 离线渲染生成（1180×2560），
> 首页那张图里的"正在检查网络环境…"是渲染环境没有真实网卡回调导致的，真机正常。

## 技术栈

| 项 | 选择 |
|---|---|
| 语言 / UI | Flutter 3.47.7（Dart 3.13.5）+ Material 3 自定义主题 |
| Android | minSdk 24 / targetSdk 36，前台服务 + MediaStore 落盘 |
| Windows | Flutter Windows（Win32 runner + 托盘） |
| 网络 | 原生 `Socket` / `ServerSocket` / `DatagramSocket`，无网络框架 |
| 校验 | `crypto` 的 SHA-256，单次遍历 |

## 协议

自研的二进制帧协议，**不是 HTTP**：

- 帧头固定 **8 字节**：`[type, flags, reserved(2), length(4, 大端)]`
- `type 1` = JSON 控制帧（≤ 1 MiB），`type 2` = 文件块（**256 KiB**）
- 发现：UDP **47822**（广播 + 组播 `224.0.0.167` + 接收端每 3 秒主动宣告）
- 传输：TCP **47821**，接收端当服务端，发送端主动连接
- 续传：`accept {id, offset}` 协商起点；`end {id, sha256}` 收尾校验
- 版本：主版本不等直接拒绝；能力用 `caps` 取交集

完整规范见 [PROTOCOL.md](pelican/PROTOCOL.md)。

## 构建

环境要求（Windows + Android）：

- Flutter **3.47.7**（Dart 3.13.5）
- JDK **17**；Android SDK Platform 35/36、Build-Tools 36.0.0
- 打 Windows 端需要 Visual Studio 2022「使用 C++ 的桌面开发」

```powershell
# 手机端
cd pelican
flutter pub get
flutter test            # 115 个用例
flutter build apk --release

# 电脑端
cd desktop
flutter pub get
flutter test            # 96 个用例
flutter build windows --release
```

> 仓库**不包含**发布签名材料。`android/key.properties` 被 `.gitignore` 排除；
> 缺失时构建会自动回退到 debug 签名，可以直接跑起来。

## 目录结构

```
pelican/          手机端（Android）
  lib/core/       协议、发现、收发引擎、落盘
  lib/ui/         页面与主题
  tool/           离线截图渲染脚本
desktop/          电脑端（独立 Dart 代码）
docs/ui-shots/    界面截图
pelican/PROTOCOL.md
```

## 隐私与数据

- **没有服务器**：项目不运营任何后端，文件不经过第三方。
- **没有账号**：不需要注册或登录。
- **没有遥测**：不收集设备信息、不打点上报。
- 应用内提供隐私政策页，首次启动需确认。

## 已知限制

- 只能在同一局域网使用（跨网、跨城市不支持）。
- 传输未做 TLS：改用「配对码 + 屏幕指纹确认」防同网陌生人推送；
  威胁模型不覆盖能抓包篡改的中间人。
- 接收端同一时间只服务一个发送方，第二台会被明确拒绝（提示稍后再试）。
- 自动发现在开启「AP 隔离」的路由器上会失效，此时用扫码或手动输入 IP。

## 开源许可

本项目以 [MIT 许可证](LICENSE) 发布。

### 第三方依赖

| 依赖 | 用途 | 许可证 |
|---|---|---|
| Flutter / Dart SDK | 跨端框架与运行时 | BSD-3-Clause |
| `file_picker` | 选择任意文件 | MIT |
| `mobile_scanner` | 扫描配对二维码 | BSD-3-Clause |
| `qr_flutter` / `qr` | 生成本机二维码 | BSD-3-Clause / MIT |
| `gal` | 写入系统相册 | MIT |
| `video_player` | 视频首帧预览 | BSD-3-Clause |
| `device_info_plus` | 读取机型拼设备名 | BSD-3-Clause |
| `path_provider` | 应用目录 | BSD-3-Clause |
| `window_manager`、`desktop_drop` | 窗口控制、拖拽入窗 | MIT / Apache-2.0 |
| `crypto`、`path` | SHA-256、路径处理 | BSD-3-Clause |

完整的依赖许可文本随 App 打包（Flutter 自动生成的 NOTICES）。

### 致谢

- 局域网点对点传输的产品设计和协议思路参考了
  [LocalSend](https://github.com/localsend/localsend)（Apache License 2.0）的公开协议文档：
  **仅参考设计思想与消息模型，未复用其源代码**。Ferry 的协议、帧格式与实现均为独立编写。
- 图标字体 Material Icons、Roboto 由 Flutter SDK 分发（Apache License 2.0）。
- 应用图标为本项目自制。

## 贡献

欢迎提 Issue 与 Pull Request。提交前请：

1. 跑通 `pelican` 与 `desktop` 两端的 `flutter test`；
2. 不要提交签名材料、口令、`local.properties` 等本机配置；
3. 传输相关改动请先读 `pelican/PROTOCOL.md` 的兼容性契约。

## 免责声明

本项目按「现状」提供，不附带任何担保。传输前请自行确认对端设备可信；
因误传、误删或网络环境导致的数据问题，作者不承担责任。
