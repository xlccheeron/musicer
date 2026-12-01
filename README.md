# Musicer（妙私卡）

纯本地音乐播放器，Apple Music 风格的简约界面。

- **平台**：iOS 17.0+（iPhone / iPad），Swift 5 语言模式
- **Bundle ID**：`com.xlccheeron.musicer`
- **作者**：xlccheeron
- **工程生成**：[XcodeGen](https://github.com/yonaskolb/XcodeGen)（`project.yml` 是唯一事实来源，`Musicer.xcodeproj` 为生成产物）
- **代码规模**：约 4800 行 Swift

核心原则：**只读取、绝不复制**。App 只在用户授权后读取本地音乐文件，不把音频复制进沙盒、不缓存、不上传；仅保存安全书签与显示所需的元信息。

---

## 目录

- [技术栈](#技术栈)
- [目录结构](#目录结构)
- [架构与数据流](#架构与数据流)
- [核心机制与原理](#核心机制与原理)
- [性能实践](#性能实践)
- [构建与运行](#构建与运行)
- [调试钩子](#调试钩子)
- [验证方法与已知限制](#验证方法与已知限制)

---

## 技术栈

| 领域 | 使用 | 说明 |
|---|---|---|
| 界面与交互 | **SwiftUI** | 全部滑动、切换、动画均为 SwiftUI |
| UIKit 桥接 | 3 处 | 仅用于 SwiftUI 无对应控件的场景，见下表 |
| 播放引擎 | AVFoundation / AVKit | `AVPlayer` 双 Deck 交叉淡化 |
| 音效处理 | MediaToolbox | `MTAudioProcessingTap` 实时均衡器 |
| 系统集成 | MediaPlayer / AppIntents / CoreImage / UniformTypeIdentifiers | 锁屏信息、Siri 与快捷指令、封面取色、文件类型 |

### UIKit 桥接点（共 3 处）

| 位置 | 桥接对象 | 原因 |
|---|---|---|
| `Views/DocumentPicker.swift` | `UIViewControllerRepresentable` → `UIDocumentPickerViewController` | 导入本地音乐必须使用系统文件选择器 |
| `Views/Components.swift` | `UIViewRepresentable` → `AVRoutePickerView` | 系统未提供 SwiftUI 版投屏/输出设备选择器 |
| `Services/TabBarTextStyle.swift` | 直接操作 `UITabBar` / `UITabBarAppearance` | 隐藏标签栏文字；SwiftUI 无此 API，而重建 `TabView` 会重置各 tab 的导航栈 |

除此之外没有 UIKit 代码。SwiftUI 的 `List` / `ScrollView` 底层虽由 UIKit 实现，但项目代码层完全是声明式 SwiftUI。

---

## 目录结构

```
Musicer/
├── MusicerApp.swift            应用入口，注入 EnvironmentObject
├── Models/
│   ├── AppEnvironment.swift    App Intents 使用的环境桥接
│   ├── SettingsStore.swift     全部设置项 + UserDefaults 持久化
│   └── Track.swift             歌曲模型（书签 + 现场读取的元数据）
├── Services/
│   ├── LibraryStore.swift      媒体库扫描、安全书签、来源管理
│   ├── MetadataReader.swift    AVFoundation 通用元信息解析
│   ├── ID3Reader.swift         自写 ID3v2 读取器（USLT/SYLT/TXXX/APIC）
│   ├── LyricsParser.swift      LRC 解析（逐行 / 逐字 / 翻译）
│   ├── CrossfadePlayer.swift   播放引擎：双 Deck、交叉淡化、锁屏信息
│   ├── AudioEqualizer.swift    MTAudioProcessingTap 均衡器
│   ├── ArtworkPalette.swift    封面主色提取（CoreImage 采样 + 缓存）
│   └── TabBarTextStyle.swift   标签栏「只显示图标」桥接
├── Views/
│   ├── ContentView.swift       根视图：TabView + 迷你播放器 + 播放页
│   ├── LibraryView.swift       资料库（最近添加 / 歌曲 / 专辑 / 歌手）
│   ├── SearchView.swift        搜索（关键词 + 歌词）
│   ├── SettingsView.swift      设置与关于页
│   ├── NowPlayingView.swift    播放页（封面 / 唱片 / 歌词 / 控件）
│   ├── GraphicEQView.swift     十段图形均衡器界面
│   ├── Components.swift        通用组件（滑杆、投屏按钮、缓存等）
│   └── DocumentPicker.swift    文件 / 文件夹选择器桥接
├── Intents/
│   └── MusicerIntents.swift    Siri 与快捷指令
└── Resources/
    ├── Assets.xcassets         App 图标（AppIcon + AppLogo）
    └── Info.plist              含 ProMotion 关键键
```

---

## 架构与数据流

```
文件选择器授权
      │  (安全书签)
      ▼
LibraryStore ──扫描──► MetadataReader ──► ID3Reader ──► LyricsParser
      │                                                  │
      │ tracks[]                                         ▼
      ▼                                          Track（标题/封面/歌词/音质）
CrossfadePlayer ◄── queue / currentTrack / seek / 音量
      │
      ├─► NowPlayingView（封面、歌词滚轮、唱片、控件）
      ├─► MiniPlayer（悬浮播放条）
      ├─► MediaPlayer（锁屏 / 控制中心）
      └─► MusicerIntents（Siri / 快捷指令）
```

- `LibraryStore`、`CrossfadePlayer`、`SettingsStore` 都是 `@MainActor` + `ObservableObject`。
- 视图层只读状态、只通过命令方法改状态，不在视图里直接操作 AVPlayer。
- 设置项由 `SettingsStore` 统一持久化到 `UserDefaults`；资料库与来源列表用 JSON 编解码存 `UserDefaults`（均为小数据）。

---

## 核心机制与原理

### 1. 资料库与隐私

- 用户通过系统选择器授权**文件**或**整个文件夹**；文件夹来源保存为「来源」，可随时重新扫描，新增或恢复已移除的歌曲。
- 每首歌保存的是**安全书签**（`bookmarkData`），不是文件副本。每次需要时用书签重新解析 URL。
- 封面与歌词**每次都从原文件现场读取**，不在 App 目录落任何副本。
- 支持的扩展名：`mp3 m4a aac alac wav aiff aif flac ogg oga opus mp2 m4b`。
  其中 `ogg / oga / opus / mp2` 能导入并显示，但 iOS 本身不提供 Ogg Vorbis 与 Opus 解码器，能否播放取决于系统与设备。

### 2. 元数据解析：AVFoundation + 自写 ID3Reader

`MetadataReader` 用 `async let` 并发读取时长、通用元数据、iTunes 元数据与 ID3；因为 AVFoundation 对 MP3 内嵌歌词与封面的支持不稳定，再用 `ID3Reader` 直接读文件字节兜底：

- 读取 ID3v2.2/2.3/2.4 头，处理扩展头与 syncsafe 长度；
- 解析 `USLT`（整行歌词）、`SYLT`（逐字同步歌词）、`TXXX`（自定义字段）、`APIC`（封面）；
- 全程只读字节，不修改、不落盘。

### 3. LRC 歌词解析

`LyricsParser` 同时支持：

- 逐行时间戳 `[mm:ss.xx]`；
- 逐字（enhanced LRC）`<mm:ss.xx>`；
- 同一时间戳成对出现的**翻译行**（显示为小字对照）。

歌词视图采用「滚轮」设计：高亮窗口固定在中央，歌词像贴在滚轮上从窗口穿过；点击任意一句跳转到对应时间播放；手动上下翻看后 5 秒自动回到当前行。

### 4. 交叉淡化（Crossfade）

切歌时不做「暂停旧歌再播新歌」，而是**两个 Deck 并行**：

1. `outgoing` Deck 保持播放并从当前音量开始衰减，`incoming` Deck 从 0 音量开始播放；
2. 60Hz 的 `Timer` 按时长比例线性插值两者音量；
3. 渐变结束后停掉旧 Deck，音量归位。

时长 0–8 秒可调（步进 0.5 秒，默认 3 秒），设为 0 即退化为直接切换。淡出期间用户改音量不会打断渐变（`volume` 的 `didSet` 在淡变中让位给渐变逻辑）。

### 5. 图形均衡器

基于 `MTAudioProcessingTap`：把音频渲染回调接入 `AVAudioEngine` 处理链，在回调里对每个采样点做十段 biquad 滤波（31Hz–16kHz），实时生效，可开关。内置七种预设：平坦 / 流行 / 摇滚 / 爵士 / 古典 / 人声 / 低音增强。

### 6. 唱片旋转与暂停语义

- 盘面 15 秒一圈；唱臂停在 2 点钟方向落针，暂停时抬起、恢复时落回。
- 角度来自 `CrossfadePlayer.spinElapsed`，由播放页的 `TimelineView` 每帧推进；播放器内部校验时间戳单调递增，**暂停的那段时间不会被一次性算进去**，所以唱片不会猛转一下。
- `spinElapsed` **刻意不是 `@Published`**（见性能实践）。

### 7. 封面取色主题

`ArtworkPalette` 用 CoreImage 把封面缩到 12×12 网格采样，按 `饱和度 × 1.6 + 亮度 × 0.4` 打分挑出最鲜艳的颜色，作为播放页背景与「随机」强调色。结果按数据哈希缓存，同一首歌不重复解码。

### 8. 播放页抽屉手势

下滑收起播放页的实现要点：

- **跟手**：`DragGesture` 的 `translation` 直接驱动最外层的 `.offset(y:)`，1:1 跟手；向上回拖时同样跟随回弹。跟手阶段显式 `.animation(nil, value: dismissDrag)`，杜绝任何隐式插值。
- **判定**：距离阈值 `min(max(页高 × 0.14, 70), 140)`（约 122pt）→ 匀速或减速滑一段距离即收起；峰值速度 > 900pt/s 且位移 > 20pt → 手指明显加速的甩动也收起；否则 spring 回弹。
- **收起动画**：**页面自己从手指离开的位置继续下滑出屏幕**（0.22s easeOut），滑出后才把 `expanded` 置 false。早先依赖外层 `.transition(.move(edge: .bottom))` 会导致内容先跳回顶部再滑出——那是肉眼可见的「抽搐」，根因是 SwiftUI 的 transition 从**布局位置**插值、忽略了 offset。
- **性能**：位移加在**最外层**而非内容 VStack 上，手势期间只做 transform，整棵子树不再每帧重新布局。

### 9. 高刷适配（1Hz～120Hz）

- `Info.plist` 的 **`CADisableMinimumFrameDurationOnPhone = true`** 是 iPhone 上突破 60fps 的**前提**：不加这个键，Core Animation 会强制 60Hz 上限，SwiftUI 动画最高只能 60 帧。加了之后，任何 SwiftUI 动画与手势跟随都会自动跑满 120Hz（ProMotion 机型）。
- 唱片旋转的 `TimelineView` 用 `minimumInterval: nil` 跟随屏幕刷新率（60Hz 设备 60 帧、ProMotion 120 帧），暂停时 `paused` 让时间线停摆，系统得以把刷新率降到低频。
- 歌词滚轮改用 `CrossfadePlayer.liveProgress`（实时读 AVPlayer 位置，**不发布**）逐帧刷新——原先依赖 0.2 秒一次的 `progress`，歌词会一跳一跳。
- 支持范围：iPhone 13 Pro 及以后 120Hz；iPhone 13 及以前与 SE 最高 60Hz；iPad Pro 120Hz。

### 10. 响应式布局（SE2 ~ Pro Max）

`NowPlayingView.layoutScale(forHeight:)` 以 iPhone X（812pt 高）为 1，`min(1, max(0.80, height / 812))`：小屏按高度等比收缩控件与间距，大屏保持设计尺寸不放大。封面尺寸同时受宽高约束（`min(width - 52·s, height × 0.5·s)`），避免小屏上底部控件被挤出屏幕。超过 Pro Max 的更大屏幕按同一套单栏布局渲染。

### 11. 标签栏「只显示图标」

SwiftUI 不会在运行时重新求值 `tabItem` 的内容，而给 `TabView` 加 `.id(...)` 强制重建又会让每个 tab 的导航栈被重置。于是直接操作 `UITabBar`：清空 `item.title`（文字彻底不参与布局）+ 把 `UITabBarAppearance` 的标题文字色设为透明（双保险）。SwiftUI 端始终保持 `Label`，保证冷启动与运行时切换的图标位置完全一致。

---

## 性能实践

这几条是本项目里比较关键、也容易被忽略的取舍：

1. **高频数据不要 `@Published`**。`spinElapsed` 每帧变化，若发布出去会让所有观察播放器的视图每帧重新求值，与手势刷新叠加直接掉帧。它改成普通 `private(set) var`，由 `TimelineView` 自己按帧重绘角度。`liveProgress` 同理。
2. **低频全局 + 高频局部**。`progress` 每 0.2 秒更新一次（够全局用），但歌词需要 60/120Hz 的连续滚动——于是另开一条只读取、不发布的 `liveProgress`，由 `TimelineView` 在歌词子树内逐帧驱动。
3. **位移加在最外层**。手势期间的 `.offset()` 若挂在内容 VStack 上，每一帧都会让整棵子树重新布局；挂到最外层只剩 transform。
4. **逐帧动画用 `TimelineView`**。唱片旋转、歌词滚动都由它驱动，`minimumInterval: nil` 即可跟随屏幕刷新率。
5. **同层装饰不要跟着转**。唱片的 7 圈沟槽是同心圆、阴影方向固定，都移出了旋转层——120Hz 下每帧少重建 7 个 `Circle` 和一次阴影栅格化。
6. **图片与取色都要缓存**：`ArtworkCache`（UIImage）与 `ArtworkPalette`（主色）均按数据哈希缓存。

---

## 构建与运行

```bash
# 1) 生成 Xcode 工程（project.yml 改动后必须执行）
xcodegen generate --spec project.yml --project .

# 2) 模拟器构建
xcodebuild -project Musicer.xcodeproj -scheme Musicer \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build

# 3) Release 构建
xcodebuild -project Musicer.xcodeproj -scheme Musicer \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -configuration Release CODE_SIGNING_ALLOWED=NO build
```

---

## 调试钩子

仅在 `#if DEBUG` 下生效，通过环境变量传入（`SIMCTL_CHILD_` 前缀）：

| 环境变量 | 作用 |
|---|---|
| `MUSICER_SAMPLE=1` | 载入内置示例资料库 |
| `MUSICER_SAMPLE_PLAY=1` | 启动即播放第一首 |
| `MUSICER_SAMPLE_AUTO=1` | 启动即展开播放页 |
| `MUSICER_SAMPLE_LYRICS=1` | 播放页默认歌词页 |
| `MUSICER_SAMPLE_DRAG=<pt>` | 播放页初始位移（验证跟手/抽屉效果） |
| `MUSICER_SAMPLE_TAB=0/1/2` | 初始标签页（资料库/搜索/设置） |
| `MUSICER_SAMPLE_SETTINGS=about\|appearance\|eq\|…` | 直接进入对应设置子页 |
| `MUSICER_SAMPLE_PAGE=album\|artist` | 打开歌手/专辑页 |
| `MUSICER_SAMPLE_PICK=<标题关键字>` | 播放指定示例歌曲 |
| `MUSICER_SAMPLE_PAUSED=1` / `MUSICER_SAMPLE_RESUME=1` | 验证唱臂抬起、唱片旋转不跳变 |
| `MUSICER_SAMPLE_INTERRUPT=1` | 模拟系统音频打断 |

---

## 验证方法与已知限制

### 验证方法

- **录屏逐帧分析**：`ffprobe -show_entries frame=pts_time` 统计帧间隔；`ffmpeg -vf "signalstats,metadata=print:key=lavfi.signalstats.YAVG"` 画亮度曲线；把帧转成灰度原始帧（`-f rawvideo`）后用 Python 做相邻帧**垂直互相关**，得到逐帧位移曲线——这是判断「抽搐」最有效的手段（负值=内容上移，出现负值回跳即说明有跳变）。
- **手势注入**：宿主 AppleScript（System Events）权限常被拒，可改用 CoreGraphics `CGEvent` 注入到 Simulator 窗口（拖拽、滚轮、点击均可用）。

### 已知限制

- 更大尺寸屏幕（如传闻中的 iPhone Duo）未做专门适配，按 Pro Max 的单栏布局渲染，不会崩溃但留白较多。
- `ogg / opus / mp2` 仅保证可导入与显示，能否播放取决于系统解码能力。
- 模拟器中 **SwiftUI 的 `DragGesture` 对注入的鼠标拖拽不响应**（UIKit 的 `UICollectionView` 滚动可以），因此「跟手」类交互只能在真机验证。
- 用 macOS 录制 iPhone 镜像得到的视频会**周期性掉帧**（每 0.2 秒固定掉 1 帧，页面完全静止时同样如此），那是录制链路的编码问题，不是 App 掉帧——判断前请先确认静止段是否也在掉。
- `xcrun simctl spawn booted defaults write <bundleid> <key>` 写的是设备全局偏好域，与 App 容器内的 plist 不同步，且 App 启动后会用自己的值覆盖回去；改 App 设置请走 App 自身界面或直接改容器内的 plist。
