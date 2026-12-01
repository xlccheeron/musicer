# Musicer 项目长期约定

- 工程用 XcodeGen：`project.yml` 是源文件，修改后运行 `xcodegen generate --spec project.yml --project .` 重新生成 `Musicer.xcodeproj`。bundle id `com.xlccheeron.musicer`，iOS 17+，Swift 5 模式。
- 产品定位：本地音乐播放器，**主屏显示名 `Musicer`**，关于页写作「**Musicer（妙私卡）**」（中文名仅在介绍页出现，正文一律用 Musicer，不单独出现「妙私卡」），作者 **xlccheeron**；Apple Music 风格简约 UI。目标 iOS。切歌淡入淡出（crossfade）是核心特性，时长用户自定义（0–8 秒，0 表示直接切换）。
- 隐私红线：只读取用户通过文件选择器授权的本地音乐；不把音频文件复制/缓存到 App 目录，不上传。UserDefaults 只允许存 bookmark、日期、设置值；封面和歌词每次从原文件读取。
- 元数据路径：AVFoundation 负责通用/M4A/Vorbis，自写 ID3Reader 负责 MP3 的 USLT/SYLT/TXXX/APIC；LRC 解析在 LyricsParser。
- 构建验证：`xcodebuild -project Musicer.xcodeproj -scheme Musicer -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build`。
- 根目录 `README.md` 记录技术栈、架构、核心机制原理、性能实践、调试钩子与已知限制；**新增或改动关键技术决策后要同步更新 README**（例如新增 UIKit 桥接点、改动高刷/手势实现）。
- 交互层坚持纯 SwiftUI；UIKit 桥接目前只有 3 处（文件选择器、投屏选择器、UITabBar 标签栏文字），新增桥接需在 README 记录原因。
- 高频数据（唱片旋转 `spinElapsed`、实时进度 `liveProgress`）一律不 `@Published`，靠 `TimelineView` 本地逐帧驱动；手势位移加在最外层避免子树每帧重排。
