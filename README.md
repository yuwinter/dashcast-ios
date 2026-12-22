# DashCast

> 一款基于 **Swift 6 + SwiftUI + CarPlay + Metal + ReplayKit + DLNA + WebDAV** 打造的 iOS 开源车载全能投屏工具，支持 **电视直播（央视频 / M3U 测速去死链）**、**视频影音（本地离线续播 / WebDAV 网盘 NAS / DLNA 投屏接收）**、**浏览器投屏**、**整机屏幕镜像**、**CarPlay 车机原生列表选台** 以及 **驻车大时钟/极光氛围屏保**，并针对传统 CarPlay 车机及 **CarLife 转 CarPlay 互联盒子** 进行了专项防黑屏渲染优化。

![Platform](https://img.shields.io/badge/Platform-iOS%2018%2B%20%7C%20CarPlay-14DF9C?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square)
![License](https://img.shields.io/badge/License-MIT-blue?style=flat-square)

> [!CAUTION]
> **安全与合规声明**
> - 本项目仅供学习研究与**车辆完全停稳（驻车/充电休息）**时使用，**严禁在驾驶过程中观看视频或操作网页**。
> - 本项目不提供、不托管任何视频流或版权内容；内置网页链接均指向公开官方页面，M3U 直播源由用户自行导入合法来源。

---

## 界面预览

| 电视（央视频 / M3U） | 浏览器投屏 | 手机镜像 | 设置与音画同步 |
| :---: | :---: | :---: | :---: |
| <img src="./docs/screenshots/tv.png" width="210" alt="电视投屏" /> | <img src="./docs/screenshots/browser.png" width="210" alt="浏览器投屏" /> | <img src="./docs/screenshots/mirror.png" width="210" alt="手机镜像" /> | <img src="./docs/screenshots/settings.png" width="210" alt="设置与音画同步" /> |

---

## 核心功能

### 1. 电视（央视频 + M3U 直播源 + 一键测速排雷）
- **央视频开箱即用**：内置 26 个官方 `yangshipin.cn` 频道清单（涵盖 CCTV-1~15 及四川、湖南、浙江、江苏、东方、北京、广东、深圳、重庆、湖北、河南等热门卫视），使用桌面端 Safari UA 自动加载并注入全屏控制脚本，支持频道搜索、分组、收藏及单频道 PID / 直链热编辑。
- **M3U / M3U8 直播源与并发测速**：支持远程订阅链接拉取与一键刷新、导入本地 `.m3u/.m3u8`、粘贴 M3U 或 `频道名,URL` 文本、自定义 `User-Agent` / `Referer`；支持**一键并发测速**显示毫秒延迟并**一键隐藏失效死链**。
- **播放控制与音画同步**：支持「上一个台 / 播放暂停 / 下一个台」循环切换、断流自动重连、导航语音/来电中断自动恢复，以及 **`-1.0s ~ +5.0s` 画面延时微调**（解决车载蓝牙声音滞后问题）。

### 2. 视频影音（本地离线续播 + WebDAV/NAS + DLNA 投屏接收）
- **本地视频离线播放**：支持从手机「相册」或「文件」导入 MP4/MOV/M4V 视频，地库/无网环境直接播；支持**自动断点续播**、`0.75x ~ 2.0x` 倍速、进度条拖动与 ±15 秒快进/快退。
- **WebDAV 网盘 / NAS 影音库**：内置轻量 `PROPFIND` 客户端，支持挂载 **Alist / OpenList、群晖、飞牛 NAS、极空间或各类网盘**，逐级浏览片库并原生硬解直播（同样支持断点续播）。
- **DLNA / UPnP AV 1.0 接收端（DMR）**：内置 SSDP 组播发现 + HTTP/SOAP 服务端，在手机 B 站、爱奇艺、腾讯视频、阿里云盘/夸克网盘或同 Wi-Fi/热点下的其他手机点击「TV 投屏」选中本机即可直接推送到车机，投完可切微信或锁屏不中断。

### 3. 浏览器投屏
- **快捷站点 & 网址补全**：内置常用站点网格（央视频、爱奇艺、哔哩哔哩、腾讯视频、优酷、抖音、芒果 TV，以及内置离线版 HTML5 **2048** 小游戏），支持自定义增删站点、域名自动补全、关键词搜索与记忆上次访问页面。
- **手机直触选片 + 车机同步**：打开浏览器控制页时可直接在手机上用手指滑动、点选视频、登录或玩 2048，后台实时同步画面到车机；收起弹窗后车机继续播放不中断；同时内置 `target="_blank"` 拦截（解决主流视频站点击封面无反应）与视频一键全屏脚本。

### 4. 手机镜像（ReplayKit 整机投屏）
- **跨 App 实时镜像**：独立 `DashCastBroadcastExtension` 扩展捕获整机画面，开启后可切到任意 App——手机显示什么，车机屏就显示什么。
- **低内存硬编硬解**：扩展内使用 VideoToolbox `VTCompressionSession` 硬件编码 H.264（无 B 帧、自动偶数分辨率缩放，严控在扩展 50 MB 内存红线内），通过 **`127.0.0.1` 本地回环 TCP（`TCP_NODELAY`）** 实时发回主 App，再由 `VTDecompressionSession` 硬解渲染至车机。
- **后台保活 & 方向自适应**：点击开始即预启动静音音频保活防止切后台断流，自动随帧同步竖屏/横屏旋转角度，并支持 720p 30fps / 1080p 30fps / 720p 60fps 三档画质切换。

### 5. CarPlay 车机直选列表 & 驻车大时钟屏保 & 防黑屏渲染
- **CarPlay 原生列表直选（`CPListTemplate`）**：车机顶栏直接点「选频道 / 选视频 / 站点」，用方向盘旋钮或车机触屏即可快速点选收藏频道、本地视频和常用网站，无需低头操作手机；
- **驻车大时钟 / 极光氛围屏保**：待机页提供「驻车大时钟」「极光氛围钟（动态呼吸光晕 + 时间/日期/手机电量）」「经典车标」三种主题一键切换；
- **专为 CarLife 转 CarPlay 盒子防黑屏优化**：通过 **`CPMapTemplate` + `CPWindow` + Metal 零拷贝统一帧绘（`MTKView` + `CIContext`）** 输出全部视频、镜像与网页画面，避免车机盒子对受保护视频层涂黑；手机端同时提供「车机预览」弹窗方便无车机本机验收。

---

## 系统架构

```mermaid
flowchart LR
    subgraph Ext["DashCastBroadcastExtension (ReplayKit)"]
        RP["RPBroadcastSampleHandler"] --> VTE["H264HardwareEncoder<br/>(VTCompressionSession)"]
        VTE --> TC["MirrorLoopbackClient<br/>(127.0.0.1 TCP)"]
    end

    subgraph Core["Packages/DashCastCore (跨平台 Swift Package)"]
        M3U["M3UParser & ChannelCatalogStore"]
        BM["BrowserBookmarkStore & URLNormalizer"]
        IPC["MirrorStreamProtocol & Loopback/Unix Transport"]
        STATE["SessionCoordinator & SettingsStore"]
    end

    subgraph App["DashCast iOS 主应用"]
        UI["SwiftUI 手机控制端<br/>电视 · 浏览器 · 手机镜像 · 设置"]
        SR["MirrorReceiverEngine<br/>(VTDecompressionSession)"]
        TVE["TVPlaybackEngine<br/>(央视频 WebBridge + AVPlayer VideoOutput)"]
        WBE["BrowserCastEngine<br/>(WKWebView + 帧捕/直挂双模式)"]
        KA["BackgroundKeepAliveManager"]
    end

    subgraph CP["CarPlay 车机端 (CPWindow)"]
        CPD["CarPlaySceneDelegate (CPMapTemplate)"]
        MTL["CarPlayMetalVideoView (MTKView)"]
        CANVAS["CarPlayCanvasViewController"]
    end

    TC -- "127.0.0.1 Loopback TCP" --> SR
    SR -- "CVPixelBuffer" --> MTL
    TVE -- "CVPixelBuffer / Snapshot" --> CANVAS
    WBE -- "WKWebView / Snapshot" --> CANVAS
    MTL --> CANVAS
    UI <--> STATE
    STATE <--> CPD
    Core -.依赖.-> App
    Core -.依赖.-> Ext
```

---

## 目录结构

```text
DashCast/
├── project.yml                         # XcodeGen 工程配置（双 Target + 本地 Swift Package）
├── Config.xcconfig                     # 团队 ID / Bundle ID / App Group 集中配置
├── DashCast.xcodeproj/                 # 已生成的标准 Xcode 工程，可直接打开
├── RUN_ON_XCODE27.md                   # Xcode 真机签装与车机排障详细指南
├── Packages/
│   └── DashCastCore/                   # 纯 Swift 6 跨平台核心库（支持 macOS 直接 swift test）
│       ├── Sources/DashCastCore/
│       │   ├── Models/                 # Tab、频道、站点、设置、状态快照模型
│       │   ├── Services/               # M3U 解析器、频道库、书签与 URL 规范化、状态协调器
│       │   └── IPC/                    # 二进制帧协议（DCST）与回环 TCP / AF_UNIX 传输层
│       └── Tests/DashCastCoreTests/    # 14 项单元与真实 Socket 端到端集成测试
├── App/
│   ├── Info.plist                      # CarPlay Scene + Window Scene + 后台音频 + ATS 配置
│   ├── DashCast.entitlements           # CarPlay Maps 与 App Group 权限声明
│   ├── Resources/
│   │   ├── Assets.xcassets/            # 图标与暗色主题色资源
│   │   ├── YangshipinWebBridge.js      # 央视频与网页视频自动全屏及流嗅探脚本
│   │   └── game2048.html               # 内置离线 2048 网页小游戏
│   └── Sources/
│       ├── DashCastApp.swift           # AppDelegate / PhoneSceneDelegate / 离屏 WebView 宿主
│       ├── AppModel.swift              # 全局状态与各播放/渲染引擎协调中心
│       ├── CarPlay/                    # CarPlaySceneDelegate、画布控制器、Metal 渲染视图
│       ├── Engines/                    # 电视双引擎、浏览器投屏引擎、镜像硬解接收、后台保活
│       └── UI/                         # 深色液态玻璃风格 SwiftUI 界面与设置页
└── BroadcastExtension/
    ├── Info.plist                      # RPBroadcastSampleHandler 扩展配置
    ├── DashCastBroadcastExtension.entitlements
    └── Sources/
        ├── SampleHandler.swift         # ReplayKit 帧捕获与方向同步入口
        └── H264HardwareEncoder.swift   # VideoToolbox 低内存 H.264 硬件编码器
```

---

## 环境要求与重要权限说明

> [!IMPORTANT]
> **关于真机 CarPlay 桌面图标权限（必读）**
> - **iOS 模拟器（含 CarPlay 模拟器）**：**无需**付费账号与 CarPlay 权限，在 Xcode 模拟器运行后打开菜单 `I/O → External Displays → CarPlay` 即可体验完整 CarPlay 界面。
> - **真机连接真实车机 CarPlay**：iOS 系统底层强制校验签名描述文件中是否包含苹果官方签发的 **`com.apple.developer.carplay-maps`** 权限：
>   - 使用**免费个人 Apple ID（Personal Team）**或普通不带 CarPlay 权限的第三方证书，删除 `.entitlements` 里的 `carplay-maps` 后可以安装到手机体验全部界面与「车机预览」，但**图标不会出现在真实车机的 CarPlay 桌面上**；
>   - 如需在真实车机 CarPlay 上使用，必须使用**付费 Apple Developer 账号**并在 [Apple CarPlay Entitlement 申请页](https://developer.apple.com/contact/carplay/) 为对应 Explicit App ID 获批 CarPlay Navigation 权限。

### 开发环境
- **Xcode**：Xcode 16 / 26 / 27（Deployment Target：`iOS 18.0`，兼容 iOS 18 / 26 / 27 真机）
- **Swift**：Swift 6.0
- **可选工具**：[XcodeGen](https://github.com/yonaskolb/XcodeGen)（仅在修改 `project.yml` 后重新生成 `.xcodeproj` 时需要）

---

## 快速开始

### 1. 克隆仓库并运行核心单元测试（无需 Xcode，有 Swift 工具链即可）

```bash
git clone https://github.com/yuwinter/dashcast-ios.git
cd dashcast-ios/Packages/DashCastCore
swift test
```

测试覆盖 M3U 解析与导出、央视频频道库、URL 规范化、WebDAV `PROPFIND` XML 解析、本地视频续播、真实 DLNA HTTP/SOAP 控制、并发测速排雷，以及 `127.0.0.1` 回环 TCP / `AF_UNIX` 跨进程视频帧流式收发（共 18 项测试）。

### 2. 配置签名信息

编辑根目录下的 `Config.xcconfig`（请勿将个人真实 Team ID 提交到公开仓库）：

```xcconfig
DEVELOPMENT_TEAM = YOUR_TEAM_ID
APP_BUNDLE_IDENTIFIER = com.car.dashcast
APP_GROUP_IDENTIFIER = group.com.car.dashcast
```

> 如仅使用免费个人账号在手机端预览或使用 Xcode CarPlay 模拟器，请将 `App/DashCast.entitlements` 和 `BroadcastExtension/DashCastBroadcastExtension.entitlements` 中受限权限项按 Xcode 提示移除。

### 3. 在 Xcode 中编译运行

1. 打开 `DashCast.xcodeproj`（零第三方远程依赖，本地包自动解析）；
2. 检查 `DashCast` 与 `DashCastBroadcastExtension` 两个 Target 的 **Signing & Capabilities**；
3. 选择 **Scheme: `DashCast`**，目标选择 iOS 模拟器或真机，按 `⌘ + R` 运行。
4. 更多真机与车机联调排障步骤详见 [RUN_ON_XCODE27.md](./RUN_ON_XCODE27.md)。

---

## 常见问题（FAQ）

**Q：为什么部分视频网站网页版放不出画面或只出字幕？**  
A：部分主流商业视频平台对 VIP / 高清视频启用了硬件级 DRM 版权保护，网页帧捕模式无法捕获受保护的视频帧。可在浏览器控制页右上角切换「兼容帧捕 / 直挂车机」模式尝试，或使用无 DRM 的直播源（M3U）。

**Q：手机镜像时声音怎么输出到车机？**  
A：ReplayKit 扩展仅负责将整机画面低延迟硬编推流至车机；你切换到抖音、B 站、微信等任意 App 播放音频时，声音会直接通过 iOS 系统音频通道经 CarPlay / 车载蓝牙输出，避免扩展重复采集产生回声或突破 50 MB 内存限制。

**Q：车机蓝牙声音和画面不同步怎么办？**  
A：点击右上角齿轮进入「设置 → 音画同步微调」，支持 `-1.0s ~ +5.0s`（步进 `0.1s`）延迟补偿，正值延后视频画面以对齐车载蓝牙延迟。

**Q：底部导航栏为什么是 4 个 Tab？**  
A：当前涵盖 `电视 / 视频（本地 + WebDAV + DLNA）/ 浏览器 / 手机镜像` 四大核心入口，`DashCastTab` 枚举已预留 `photos`（车载相册）扩展位，欢迎二次开发或提 PR。

---

## License

本项目采用 [MIT License](https://opensource.org/licenses/MIT) 开源。欢迎 Issue 与 PR。
