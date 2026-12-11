# MGAide iOS

MGAide 的 iOS 学习版，包含音乐播放、收藏、图库、纪念日和小组件。这个版本已经脱敏，仅供个人学习与技术交流。

## 运行

1. 用 Xcode 打开 `MGAide.xcodeproj`，等待 Swift Package 依赖解析完成。
2. 选择 `MGAide` scheme 和 iOS 17 或更新版本的模拟器，点击 Run。真机调试时请在 Xcode 中配置自己的签名团队。
3. 在线内容需要自行配置。「我的 → 设置 → 内容源 Base URL」填写你有权使用的 HTTPS 内容目录。目录需与 [Endpoints.swift](MGAide/Services/Networking/Endpoints.swift) 中的相对路径对应。

学习版移除了内置内容源、旧反馈后端、支付和联系方式、小镇功能及 iMessage 贴纸扩展。应用内可查看本地诊断日志。直播和账号等功能会在使用时访问各自的第三方服务。

## 署名与许可

项目贡献者见应用内「设置 → 制作人员」。第三方依赖按各自许可证使用，相关音视频、图片和商标的权利归原权利人。商业使用或再分发须取得相应权利人的许可。
