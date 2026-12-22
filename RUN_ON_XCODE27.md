# 在 Xcode 27 电脑上签名并运行到 iPhone 18 Pro Max（iOS 27.3）指南

将整个 `DashCast` 文件夹拷贝到具备 **Xcode 27 与签名证书** 的 Mac 后，按以下 5 步即可直接跑到手机并连接丰田 CarLife 转 CarPlay 盒子。

---

## 第 1 步：配置签名与标识符（只需改 3 行）

打开根目录下的 `Config.xcconfig`，按你的签名证书修改以下三项：

```xcconfig
DEVELOPMENT_TEAM = 你的TeamID
APP_BUNDLE_IDENTIFIER = 你的带CarPlay权限的BundleID
APP_GROUP_IDENTIFIER = group.你的BundleID
```

> **重要提醒**：
> - `APP_BUNDLE_IDENTIFIER` 必须与你证书/描述文件中获批 CarPlay 权限的主 App ID 完全一致；
> - `DashCastBroadcastExtension` 会自动使用 `$(APP_BUNDLE_IDENTIFIER).BroadcastExtension`；
> - 主 App 和扩展两端都会自动读取同一个 `$(APP_GROUP_IDENTIFIER)`，用于共享配置与 `127.0.0.1` 本地回环镜像通道端口，请确保在 Apple Developer Portal 中两个 App ID 都已勾选该 App Group。

---

## 第 2 步：核对 CarPlay Entitlement 权限键

打开 `App/DashCast.entitlements`，默认已配置：

```xml
<key>com.apple.developer.carplay-maps</key>
<true/>
```

- 如果你的描述文件获批的是导航权限（`com.apple.developer.carplay-maps`），**无需任何修改**；
- 如果你的证书使用的是其他 CarPlay 权限键（例如 `com.apple.developer.carplay-video`），请把该键名替换成你描述文件中对应的键名即可。

---

## 第 3 步：用 Xcode 27 打开并编译运行

1. 双击打开 `DashCast.xcodeproj`；
2. 首次打开会瞬间自动解析本地包 `Packages/DashCastCore`（无任何第三方网络依赖，离线可编）；
3. 分别检查 `DashCast` 和 `DashCastBroadcastExtension` 两个 Target 的 **Signing & Capabilities**：
   - 确认 Team 已选中你的开发者账号/证书；
   - 如使用手动签名（Manual Signing），分别选中对应的主 App 描述文件（含 CarPlay + App Group）和 Extension 描述文件（含 App Group）；
4. 顶部 Scheme 选择 **`DashCast`**，目标设备选择你的 **iPhone 18 Pro Max（iOS 27.3）**，按 `⌘ + R` 编译并安装到手机。

*(可选：如果你修改了 `project.yml`，可在目录内运行 `xcodegen generate` 重新生成工程，不会覆盖 `Info.plist` 和 `.entitlements`。)*

---

## 第 4 步：无车机快速验收（先在手机上测）

1. 在手机上打开 **DashCast**，点击顶部卡片上的 **「车机预览」**（该窗口复用与 CarPlay 完全相同的 Metal 渲染画布）；
2. **测电视**：在「央视频」点 `在车机播放`（默认四川卫视），测试 `上一个台` / `下一个台` / `频道` 列表；再切到「直播源（M3U）」点 `导入 M3U` 贴入你的 `.m3u8` 链接或导入 `.m3u` 文件；
3. **测浏览器**：切到「浏览器」点 `2048`（离线秒开）或 `哔哩哔哩` / 输入任意网址，测试手机端滚屏、方向键和视频全屏；
4. **测手机镜像**：切到「手机镜像」点 `开始`，在系统弹窗中点击「开始直播」（已自动预选 `DashCast 屏幕镜像`），倒计时 3 秒后即可开始推流。

---

## 第 5 步：连接丰田 CarLife 转 CarPlay 盒子实测与排障

1. 连接盒子进入 CarPlay 桌面，点击 **DashCast** 图标，车机屏幕会显示深色翠绿「DashCast 已就绪」待机画面；
2. **如遇到个别网页或视频黑屏**：
   - 打开右上角 **设置（齿轮）**；
   - 确认「视频渲染引擎」为 **`兼容性 Metal 帧绘（推荐盒子）`**（默认）；
   - 确认「网页投屏模式」为 **`兼容帧捕投屏（防黑屏）`**（默认），帧率可在 `5~30 fps` 间调整；
   - 若车机蓝牙声音有延迟，调节「画面延迟补偿（`-1.0s ~ +5.0s`）」即可精确对齐音画；
3. **如手机镜像点击「开始」后车机无画面**：
   - 打开 DashCast 设置页最底部 **「运行环境诊断」**，确认主 App 与 Extension 的 `App Group` 完全一致且双 Target 均已正确签名；
   - 确认「切后台静音保活」开关处于开启状态。
