<div align="center">
  <img src="Resources/AppIcon.svg" width="116" alt="SculptorSplit Icon" />
  <h1>SculptorSplit (<code>sculptor-dual-4k</code>)</h1>
  <p><strong>把单根 Type-C 线连上 Mac 时被识别为 <code>3840 × 4320</code> 纵向拼接大屏的折叠双屏便携显示器，在系统层切分为上下两台真正独立的 <code>4K</code> 视网膜显示器。</strong></p>
  <p>
    <img src="https://img.shields.io/badge/平台-macOS_14%E2%80%9326_(Apple_Silicon)-0284c7?style=flat-square" alt="macOS 14-26" />
    <img src="https://img.shields.io/badge/体积-173_KB-10b981?style=flat-square" alt="173 KB" />
    <img src="https://img.shields.io/badge/语言-100%25_原生_Swift-f97316?style=flat-square" alt="Swift" />
    <img src="https://img.shields.io/badge/第三方依赖-零-6366f1?style=flat-square" alt="Zero Dependencies" />
    <img src="https://img.shields.io/badge/开源协议-MIT-slate?style=flat-square" alt="MIT License" />
  </p>
  <p>
    <a href="./README.md">English</a> &nbsp;|&nbsp; <strong>简体中文</strong>
  </p>
</div>

---

## 为什么做这个小工具？

市面上主流的上下折叠双 4K 便携显示器（如雕塑家 **Sculptor**、**JSAUX FlipGo**、**EHOMEWEI** 等）在详情页里宣传支持扩展、合并、复制、翻转等多种模式，但用单根普通 `USB Type-C` 线连上 `MacBook` 时却会撞上两层限制：

1. **苹果阉割了普通 USB-C 接口的 `DP MST` 多流菊花链协议**：在 Windows 上单根 C 线能直接扩出 `A / B` 两台独立显示器，但 macOS 底层不支持普通 Type-C `DP MST`（单线输出两路只会变成上下一模一样的复制屏）。
2. **厂商内置拼接芯片的副作用**：为了单根线点亮两块 4K 面板，显示器主板内置了纵向硬件拼接模式，向 macOS 上报一整块 **`3840 × 4320`（逻辑外观 `1920 × 2160 @ 2x HiDPI`）** 的超长竖屏——整个桌面只有最顶上一条菜单栏和最底下一条程序坞（Dock），任何软件一旦点最大化或绿灯全屏，窗口就会直接跨越中间粗黑的物理铰链折缝。
3. **告别商业软件付费墙与系统版本锁**：无需购买付费专业版商业工具，也不用担心商业软件在 `Info.plist` 里硬锁 `macOS` 小版本号拒不启动。**`SculptorSplit.app`** 用四百余行纯原生 Swift（编译后仅 **`~175 KB`**，零外部依赖）一步到位解决。

<table>
  <tr>
    <th width="50%">切分前 — 默认单块 <code>3840 × 4320</code> 合并画布</th>
    <th width="50%">切分后 — <code>SculptorSplit</code> 上下独立双 <code>4K</code></th>
  </tr>
  <tr>
    <td align="center"><img src="docs/assets/before-split-hinge.jpg" width="96%" alt="切分前：最大化窗口被中间物理铰链拦腰劈开" /></td>
    <td align="center"><img src="docs/assets/dual-4k-live.jpg" width="96%" alt="切分后：上下两块屏幕各自拥有独立的 macOS 顶部菜单栏" /></td>
  </tr>
  <tr>
    <td align="center"><sub>全屏仅 1 条菜单栏，窗口最大化直接跨过中间物理折缝</sub></td>
    <td align="center"><sub>2 台独立 <code>3840×2160</code> 视网膜屏，各自独立菜单栏与全屏边界</sub></td>
  </tr>
</table>

---

## 核心工作原理

<p align="center">
  <img src="docs/assets/architecture.svg" width="100%" alt="SculptorSplit 零拷贝虚拟双屏贴膜架构" />
</p>

1. **`CoreGraphics` 用户态原生双 4K 虚拟屏（`CGVirtualDisplay`）**  
   直接调用与苹果自家 iPad「随航（Sidecar）」同源的底层虚拟显示器接口——**无需内核扩展（`kext`）、无需 DriverKit、无需付费苹果企业开发者证书**。在 `(0, 0)`（主屏）和 `(0, 1080)` 创建上下两台 `3840 × 2160`（`1920 × 1080 @ 2x HiDPI @ 60Hz`）视网膜显示器，各自拥有独立的顶部菜单栏、独立的绿灯全屏空间（Spaces）与标准 `16:9` 窗口最大化边界。
2. **物理底屏对角单点停靠 `(1920, -2160)`**  
   原始 `3840 × 4320` 物理屏在系统里不能关闭（关闭即断信号黑屏），代码将其在显示器排列里挪到工作区右上斜对角的 `(1920, -2160)`——仅在 `(1920, 0)` 单像素角点接触、四边零公共边缘，配合 `60Hz` 越界夹紧确保真实鼠标永远留在上下双 4K 工作区内。
3. **Apple Silicon 统一内存 `IOSurface` 零拷贝直投（`ScreenCaptureKit` → `CALayer`）**  
   以 `60 FPS` 采集上下两块虚拟 4K 屏（`showsCursor = true` 原生合成高清光标），直接取出帧内 GPU `IOSurface` 句柄赋给底层物理屏无边框穿透窗口上下半区的 `CALayer.contents`（`nearest` 最近邻滤波锁死 `1:1` 物理像素，CPU 零像素拷贝）。

<p align="center">
  <img src="docs/assets/macos-displays.jpg" width="68%" alt="macOS 系统设置中两台虚拟 4K 显示器与退居幕布的物理 Sculptor 显示器" />
</p>

---

## 三重防黑屏安全锁

- **前置录屏权限预检**：点击开启时先校验 `ScreenCaptureKit` 录屏权限，未授权前绝不创建虚拟屏或遮挡当前屏幕；
- **4.5 秒双路首帧看门狗**：只有上下两路 `3840 × 2160` 画面流均真正送达首帧 `IOSurface` 后才置顶投射窗口，超时自动销毁虚拟屏安全回退单屏；
- **免权限全局热键一键恢复（`⌃⌥⌘Q`）**：任何时刻按下 **`Control + Option + Command + Q`**（或拔掉便携屏、点击菜单栏退出切分），1 秒内销毁虚拟屏恢复原始单块大屏。

---

## 一键编译与安装

仅需 macOS 自带的 Xcode Command Line Tools（`xcode-select --install`）：

```bash
git clone https://github.com/lmxxf/sculptor-dual-4k.git
cd sculptor-dual-4k
./build.sh --install
open /Applications/SculptorSplit.app
```

### 使用步骤
1. 启动后右上角菜单栏会出现上下双屏矢量小图标，点击 **「开启上下双 4K 独立显示器 (⌃⌥⌘Q)」**；
2. 首次点击按提示在 `系统设置 → 隐私与安全性 → 录屏与系统录音` 中开启 **`SculptorSplit`**，重开应用后再点一次即可切分为上下两台独立 4K 显示器；
3. *(可选)* 若切分前已打开的旧窗口留在原底屏，点菜单 **「把旧窗口归拢到上下双屏」**（授予辅助功能权限）即可按原上下位置一键平移归位；
4. 随时按 **`⌃⌥⌘Q`** 一秒切回原始单屏。

## 开源协议

[MIT License](./LICENSE)
