# 4D4Y（路线 1：Swift 壳 + hipda-next-ng core-parser）

自用的 4D4Y / HiPDA 论坛 iOS 客户端，通过 **GitHub Actions 云端 macOS 打出未签名 IPA**，再在本机用 SideStore / Sideloadly / 爱思助手等工具重签安装。不需要 Mac，也不需要 Apple 开发者账号（免费 Apple ID 即可，7 天有效期）。

## 来源与改动

- UI / 网络壳：[`baoliang2009/hipda-4d4y`](https://github.com/baoliang2009/hipda-4d4y)（Swift + UIKit + SwiftSoup + SDWebImage，iOS 14+，自带 Cloudflare 验证自愈、登录、版块/帖子列表、回帖、搜索、私信、收藏等完整功能）。
- 解析内核：[`zhaofucheng/hipda-next-ng`](https://github.com/zhaofucheng/hipda-next-ng) 的 `core-parser`（Kotlin/JVM，纯 jsoup，无 Android 依赖），逐行移植为 Swift：`Sources/CoreParser/`。

### 本次新增 / 修改

| 文件 | 说明 |
| --- | --- |
| `Sources/CoreParser/CoreModels.swift` | 移植 NG 的数据模型：`TextFormat` / `InlineSpan` / `ContentBlock`（Text、Code、Quote、GoToFloor、Image、Attachment、Notice）/ `ThreadPoll` / `PostFloor` / `ThreadDetailPage`（`Codable`） |
| `Sources/CoreParser/DiscuzText.swift` | `RegexMatcher`（NSRegularExpression 封装）、二次转义实体解码（`&amp;#128512;` → 😀）、`DiscuzUrlHelper`（URL 补全、头像路径、参数提取等） |
| `Sources/CoreParser/ThreadDetailParser.swift` | `ThreadDetailParser.parse(html:tid:avatarBaseUrl:forumBaseUrl:)` 全量移植：标题/分页/版块、楼层作者/头像/时间/警告/签名/编辑状态、投票解析、内容块（引用消毒、代码块、附件、表情、图片原图+缩略图+大小、跳楼回复、Youku 视频链接、空白折叠），非递归遍历、不修改 DOM |
| `Sources/CoreParser/BlockContentRenderer.swift` | UIKit 渲染层：把 `[ContentBlock]` 渲染成 `NSAttributedString`（粗体/斜体/下划线/删除线/颜色/小字号/链接/引用/代码/附件/提示），并提供 `imagePairs(from:)` 给列表取缩略图+原图 |
| `Sources/Models/ForumPost.swift` | 新增可选字段 `blocks: [ContentBlock]?`（旧缓存 JSON 无此字段时自动为 nil，兼容） |
| `Sources/Views/PostCell.swift` | 优先用 `blocks` 渲染正文与图片（缩略图展示、点开大图）；没有 `blocks` 时走原 `ContentFormatter` 纯文本逻辑 |
| `Sources/Network/NetworkManager.swift` | `fetchThreadDetailWithoutCache` 拿到 HTML 后先用 `parseThreadDetailWithCoreParser` 映射为 `ThreadDetail/ForumPost`，解析不出楼层时回退旧的 `ForumHTMLParser` |
| `.github/workflows/build-ios.yml` | GitHub Actions：`macos-15` 上 `xcodegen generate` → `xcodebuild archive CODE_SIGNING_ALLOWED=NO` → 打包 `Payload` 成未签名 `FourD4Y-unsigned.ipa` 并上传 artifact |
| `Package.swift` + `Tests/CoreParserTests/` | 单独编译 / 测试 core-parser 的 SwiftPM 包与 21 个 XCTest（移植自 NG 的 `ContentBlockParserTest`、`ThreadDetailParserTest`，并跑 NG 真机脱敏样本 `thread_p1/p2/author_only.html`） |

### 相比原壳的显示改进

- 富文本：粗体、斜体、下划线、删除线、`<font color>` 颜色（深色主题下过暗颜色自动提亮）、小字号。
- 引用块：去掉「作者 发表于 时间」跳转链接和 `display:none` 隐藏水印，只保留作者/时间头 + 引用正文。
- 代码块：等宽字体 + 底色，保留缩进/空行/制表符。
- 表情：`normalizeSmileyKey` 归一化后映射为系统 emoji（常见表情）；未知表情显示为 `[key]`。
- 图片：`onclick zoom > file > thumb` 优先级取原图，列表显示缩略图、点开加载原图，识别 `t_attach` 尺寸。
- 附件：`attachment.php?aid=` 链接显示为 📎 标题 + 大小描述，描述文字不再重复进正文。
- 跳楼回复（`回复 12# Bob`）、锁定提示、空正文提示、Youku 视频链接、二次转义 emoji 解码。

## 目录结构

```
hipda-ios/
├── .github/workflows/build-ios.yml   # 云端出未签名 IPA
├── project.yml                       # XcodeGen 工程描述（新增源文件自动纳入 Sources）
├── Resources/                        # Info.plist / 图标 / LaunchScreen / entitlements
├── Sources/
│   ├── CoreParser/                   # ← NG core-parser 的 Swift 移植 + BlockContentRenderer
│   ├── Models/ Views/ Network/ Parser/ ViewControllers/ Managers/ ...
├── Tests/CoreParserTests/            # XCTest（内容块 / 线程详情 / 真机样本）
├── Package.swift                     # 仅用于 `swift test` 跑解析器测试
└── build_ipa.sh                      # 本机 macOS 打未签名 IPA 的等价脚本
```

## 一、推到 GitHub 并云端构建 IPA

1. 在 GitHub 新建一个仓库（建议 **Private**，见文末「自用说明」）。
2. 在本目录执行：

   ```bash
   git init -b main
   git add .
   git commit -m "hipda-ios: 4D4Y shell + hipda-next-ng core-parser (Swift)"
   git remote add origin https://github.com/<你的用户名>/<仓库名>.git
   git push -u origin main
   ```

3. 推送后 Actions 自动触发 `Build unsigned iOS IPA`（也可在仓库 **Actions** 页手动 **Run workflow**）。
4. 首次构建约 3～6 分钟（之后有缓存更快）。构建完成后进入该次运行，在页面底部 **Artifacts** 下载 `FourD4Y-unsigned-ipa`，解压得到 `FourD4Y-unsigned.ipa`。

> 私有仓库同样有 Actions 免费额度（Free 账号每月 2000 分钟，macOS runner 按 10 倍计费 ≈ 200 分钟，一次构建约消耗 30～60 分钟额度；不够可改公开仓库或在 `workflow_dispatch` 时临时公开）。
>
> 也可以先在 Windows 上改好 `project.yml` 里的 `PRODUCT_BUNDLE_IDENTIFIER`（如 `com.yourname.fourd4y`），再推送。

## 二、本地 Windows 重签安装

IPA 是**未签名**的，必须用自签工具用自己的 Apple ID 重签后才能装到 iPhone。任选一种：

### 方案 A：Sideloadly（最简单，需电脑 + 数据线）

1. 安装 [Sideloadly](https://sideloadly.io/) 和 iTunes（Microsoft Store 版或 Apple 官网版，提供驱动）。
2. 用数据线连接 iPhone，在 iPhone「设置 → 隐私与安全性 → 开发者模式」打开开发者模式（iOS 16+）。
3. Sideloadly 里拖入 `FourD4Y-unsigned.ipa`，填自己的 Apple ID，点 **Start**，按提示输入密码/双重认证验证码。
4. 安装完成后首次打开如提示「不受信任的开发者」，到 **设置 → 通用 → VPN 与设备管理** 里信任你的 Apple ID 证书。
5. 免费 Apple ID 签名 **7 天过期**，到期后重新用 Sideloadly 安装一次（自动续签需 Apple Developer 账号 + 描述文件）。

### 方案 B：SideStore（免线/常驻自签，需一次电脑配对）

适用于你已有的 `SideStore-0.7.0-alpha.ipa`：

1. 电脑安装 [AltServer](https://altstore.io/)（Windows 版）或使用 jitterbugpair 生成 iPhone 配对文件（`pairing_file.plist`），并安装 WireGuard。
2. 用 AltServer / Sideloadly 先把 `SideStore-0.7.0-alpha.ipa` 装到 iPhone 并信任。
3. iPhone 打开 SideStore，导入配对文件、配置 WireGuard 本地 VPN（Anisette 服务器默认即可）。
4. 在 SideStore **My Apps → +** 里选择 `FourD4Y-unsigned.ipa`，SideStore 会在设备上自动重签并安装，每 7 天可在后台刷新续签。

### 方案 C：爱思助手 / 牛蛙助手 等

导入 `FourD4Y-unsigned.ipa`，用「IPA 签名 / 自签」功能填 Apple ID 重签后安装即可。

### 安装常见问题

- **Bundle ID 冲突 / 已装过原版 4D4Y**：不同时共存请先卸载旧的；或把 `project.yml` 里两处 `PRODUCT_BUNDLE_IDENTIFIER` 改成别的（如 `com.forum.fourd4y.ng`）再重新构建。
- **Keychain -34018**：主工程默认带 `keychain-access-groups` entitlement，源工程注释说原壳不关代码签名就是为了它。未签名 IPA 由自签工具重签时会自动补上 application-identifier 与 keychain-access-groups（Sideloadly/SideStore 均如此），正常可用；若你用了关闭 entitlement 的方式重签导致记不住登录，重新用上述工具默认方式重签即可。
- **Cloudflare 人机验证**：原壳带 `CloudflareManager`（隐藏 WKWebView 解 turnstile 拿 `cf_clearance`），首次登录若弹验证按提示通过一次即可。
- **打开 App 闪退**：确认 iOS 为 14 及以上；检查自签工具是否选错了架构（IPA 为 arm64 真机包，不能装模拟器）。

## 三、本地 macOS 构建（可选）

有 Mac 时可以绕开 GitHub Actions：

```bash
brew install xcodegen
./build_ipa.sh          # 产物 build/FourD4Y.ipa，同样未签名
```

## 四、跑解析器测试（可选）

```bash
# 在仓库根目录（需要 Swift 5.9+，macOS 或 Linux 均可）
swift test
```

- 21 个用例：内容块解析 11 个（移植自 NG `ContentBlockParserTest`）、线程页解析 6 个（`ThreadDetailParserTest` 可复用部分）、NG 真机脱敏样本 4 个（`thread_p1.html` 50 楼 / 第 49 楼引用 / `thread_p2.html` 第 51 楼二次转义 emoji / `thread_author_only.html`）。
- 真机样本需要 `hipda-next-ng` 仓库放在本仓库同级目录（即 `../hipda-next-ng/hipda/src/test/resources/samples/thread_detail`），或设置环境变量 `NG_SAMPLES_DIR`；找不到时这 4 个用例自动 skip。

## 五、已知限制 / 可继续做的事

- 帖子正文目前仍是 `UILabel.attributedText`：链接显示为链接色但**不可点**；表情为 Unicode emoji 替代（非论坛原生表情图片）；投票只解析未渲染；`smallImage`（老帖 WIN 角标）显示为文字 `[win]`。
- 分页右侧「回复 / 引用」等原壳功能不变；发帖/回帖/传图仍走原壳的原生表单实现，不经过 NG 的 parser。
- 富内容仍会写入 JSON 缓存（`blocks` 字段），旧缓存无该字段时自动退回纯文本渲染，更新后首次加载可能命中旧缓存，下拉刷新或清缓存即见新渲染。
- 进阶方向：正文换成 `UITextView` 支持链接/选字/长按（iOS 14 用 `UITextView` 关闭编辑），或按 NG 的 `PostFloor.blocks` 拆成多子视图（引用/代码独立卡片、图片内嵌在正文原位）。

## 自用说明

- 上游 `baoliang2009/hipda-4d4y` 与 `zhaofucheng/hipda-next-ng` 仓库均未附带 LICENSE 文件；本工程仅供**个人学习、自用侧载**，请勿公开分发源码或 IPA，也勿上架。
- 论坛内容与接口归 4D4Y / HiPDA 所有，请遵守版规，控制请求频率。