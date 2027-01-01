# DevHistory — `sculptor-dual-4k` 航海日志

## 2027-01-01 · `v0.1.0` 初版架构落地与真机编译跑通

### 1. 问题现场与硬件底账
- **设备实测（Apple M4, `macOS 26.0.1 / Build 25A362`）**：`system_profiler SPDisplaysDataType` 确认雕塑家（`Sculptor`）折叠双屏便携显示器在单根 USB-C 线接入时，内置拼接主控向 macOS 上报单块纵向拼接屏：
  - `Resolution`: `3840 x 4320`
  - `UI Looks like`: `1920 x 2160 @ 60.00Hz`（`2x HiDPI`）
- **痛点**：
  1. 因 macOS 不支持普通 USB-C `DisplayPort MST` 多流菊花链，单线拼接模式下系统把上下两块 `4K` 屏当成同一块 `8:9` 巨屏，最大化与绿灯全屏直接跨过中间物理铰链；
  2. 第三方商业软件 `BetterDisplay 5.4.3` 在 `Info.plist` 硬锁 `LSMinimumSystemVersion = 26.3` 在 `macOS 26.0.1` 上拒绝启动，且虚拟屏 + PiP 切分功能受 Pro 付费许可证限制。

### 2. 原生零依赖破局方案（`171 KB` `SculptorSplit.app`）
- **反射核验 `CoreGraphics.framework` 私有虚拟屏接口**：
  - 通过 Objective-C Runtime 枚举核实 `macOS 26.0.1` 中 `CGVirtualDisplayDescriptor`、`CGVirtualDisplayMode`、`CGVirtualDisplaySettings`、`CGVirtualDisplay` 方法签名；
  - 实测当 `hiDPI = 1` 且同时填入 `3840×2160 @ 60Hz` 与 `1920×1080 @ 60Hz` 两条 `CGVirtualDisplayMode` 时，WindowServer 原生激活 `mode: 1920x1080 pixels=3840x2160 @60.0Hz` 视网膜模式。
- **拓扑排列与光标防逃逸**：
  - `Sculptor 4K 上屏` 置于 `(0, 0)` 接管主屏幕（Primary Display）；
  - `Sculptor 4K 下屏` 置于 `(0, 1080)` 紧接上屏底边，上下无缝贯通；
  - 原始 `3840×4320` 物理拼接屏对角停靠至 `(1920, -2160)`（与 `(0..1920, 0..2160)` 工作区仅在 `(1920, 0)` 单点相接，四边天然硬墙），配合 `60Hz` `CGWarpMouseCursorPosition` 越界夹紧，无需辅助功能权限即可防止光标误入物理底屏。
- **Apple Silicon 统一内存 `IOSurface` 零拷贝直投**：
  - 使用 `ScreenCaptureKit`（`3840×2160 @ 60fps`、`showsCursor = true`）采集上下两块虚拟 4K 屏，直接从 `CMSampleBuffer` 提取 GPU `IOSurface` 赋给物理屏无边框 `.screenSaver` 级窗口上下两个 `CALayer.contents`（`nearest` 点对点滤波）。
- **三重防黑屏安全网**：
  - 开启前先调 `SCShareableContent.getExcludingDesktopWindows` 校验录屏授权，未授权时绝不创建虚拟屏或遮挡屏幕；
  - `4.5s` 双路首帧看门狗：上下两路均收到首帧 `IOSurface` 前不拉起画布，超时自动销毁虚拟屏回退单屏；
  - Carbon 全局免权限热键 `Control + Option + Command + Q` 与 `SIGTERM` 信号优雅回滚。

## 2027-01-01 · `v0.2.0` 原生圆角 `AppIcon.icns` 与菜单栏矢量模板图标

- 新增 `1024×1024` 矢量图标源 `Resources/AppIcon.svg`（macOS 暗夜深蓝圆角底座 + 上下双独立带菜单栏 `4K` 视网膜屏幕 + 中轴激光切分铰链）；
- `build.sh` 内置纯 AppKit `NSBitmapImageRep` 透明通道光栅化与 `iconutil -c icns` 打包流程，零外部依赖自动生成 `16px ~ 1024px` 全尺寸透明 `AppIcon.icns`；
- 右上角菜单栏图标从字符 emoji 升级为 `isTemplate = true` 原生 `NSBezierPath` 矢量上下双屏图标（自动适配 macOS 浅色/深色顶栏，待命态虚线铰链、激活态实心发光分割线配 `2×4K` 标识）。

## 2027-01-01 · `v0.2.1` 中英双语开源门面与界面自动国际化

- GitHub 默认首页 `README.md` 升级为全英文排版（带图标居中头图、Shields 徽章栏、矢量零拷贝架构图 `docs/assets/architecture.svg` 与真机双屏/系统设置实拍图），顶部一键切换至中文版 `README_CN.md`；
- `SculptorSplit.swift` 新增 `Locale.preferredLanguages` 自动语言检测，英文系统自动展示英文显示器名称与菜单项，中文系统保持原生中文文案。
- `build.sh --install` 新增 `ad-hoc` 签名 `CDHash` 变更检测：覆盖安装重编译版本时自动调用 `tccutil reset` 清理绑定旧 `CDHash` 的过期 TCC 条目，避免系统设置里开关仍显示开启但底层 `tccd` 校验旧指纹拒绝授权的假开关现象。



