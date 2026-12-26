# 平台规则与签名快照(2026-12-26)

> 时间敏感内容。每次正式发布前按引用链接复核官方原文,不要把本页当作永久规则。

## Apple App Store / macOS

### 账号与提交资格

- **VPN 类应用必须使用组织账号**。App Review Guidelines 5.4 要求提供 VPN 服务的应用
  使用 `NEVPNManager` API,并且只能由注册为组织的开发者提供;还需在购买/使用前的应用界面
  清楚声明收集哪些用户数据及用途,不得向第三方出售/使用/披露数据,并遵守当地法律与许可要求。
  App Review 中可能需要填写 VPN 许可证信息。
  <https://developer.apple.com/app-store/review/guidelines/#vpn-apps>
- 新账号若使用个人身份,不能把现有 VPN 功能直接提交正式上架;仅管理服务器、真正移除隧道
  能力的产品需重新评估。测试分发也必须最终符合审核指南(2.2 Beta Testing)。
- 应用若支持账号创建,必须支持应用内删除账号(5.1.1(v))。EasyNet 当前无中央账号。

### 构建/上传/SDK 要求(Upcoming Requirements,2026-12-26 读取)

- **2026-04-28 起**:上传 App Store Connect 的 App 必须用 Xcode 26 或更高版本、并链接
  iOS/iPadOS 26、tvOS 26、visionOS 26 或 watchOS 26 SDK。当前 EasyNet 使用 Xcode 27。
- **2026-09-09 起**:iOS/iPadOS App 上传必须最低支持 iOS 13。
- **年龄分级**:2026-01-31 起 App Store 使用新年龄分级体系;需在 App Store Connect
  回答更新后的年龄分级问题,否则可能阻止版本提交。记录仍需在 App Store Connect 回答年龄分级问题。
- **出口合规/加密声明**:通过 `ITSAppUsesNonExemptEncryption` 或 App Store Connect
  填写;同时遵守适用地区的加密出口法规。
- **公证/上传工具**:公证自 2023-11-01 起不再接受 `altool`,必须使用 `notarytool`
  (或 Xcode 14+)。App 二进制上传仍可用 Xcode、Swift Playground、`altool`、Transporter
  或 Xcode Cloud;使用 App Store Connect API 时推荐 Transporter 命令行 + JWT。
- **第三方 SDK 隐私清单与签名**:列在 Apple“SDKs that require a privacy manifest and
  signature”清单中的 SDK 必须包含隐私清单和签名;使用 required reason API 的 App/
  SDK 必须在 `PrivacyInfo.xcprivacy` 中声明 approved reasons(自 2024-05-01 起未声明会被
  App Store Connect 拒绝)。
  <https://developer.apple.com/support/third-party-SDK-requirements/>
- **App Privacy**:提交新 App/更新都必须在 App Store Connect 填写隐私实践(含第三方合作方);
  含账号或数据收集时需配置隐私政策 URL。
- **macOS 隔离属性**:上传 App Store Connect 的 macOS App 内不得包含
  `com.apple.quarantine` 扩展属性(2025-02-18 起)。
- **欧盟 DSA**:在欧盟分发需在 App Store Connect 提供并验证 trader status;未提供会被移除
  (更新也受影响)。

### 推荐自动化方式

- metadata / profile / 构建回读:App Store Connect REST API + .p8 Team Key(JWT),
  `asc` CLI 或 EasyRelease 规划中的通用工具。
- 签名/公证:原生 `codesign` / `notarytool` / `stapler` / `productsign` → EasyRelease `apple`。
- 上传:`altool` / Transporter / Xcode Cloud → EasyRelease `apple-upload` 或调用方 CI。

## Google Play

### 账号与分发资格

- **VPN 服务应用**必须使用 **组织账号**(organization account),组织账号需 D-U-N-S 编号。
  参考:Choose a developer account type
  <https://support.google.com/googleplay/android-developer/answer/13634885>
- **新个人账号(2023-11-13 后创建)**:正式发布前必须在 closed testing track 有至少
  **12 名持续 opt-in 14 天的测试者**,然后在 Play Console 申请 production access。
  <https://support.google.com/googleplay/android-developer/answer/14151465>
- 个人账号不能用于正式发布使用 VpnService 的应用;内部测试可在受限范围进行,但正式上架需
  组织账号。

### 目标 API / AAB / 16 KB

- **2026-08-31 起**:新 App 和 App 更新提交 Google Play 必须 target Android 16
  (API 36)或更高;Wear OS / Automotive 为 API 35+,TV / XR 为 API 34+。现有 App 需
  至少 target API 35 才能对新设备用户可见。可申请延长至 2026-11-01。
  <https://developer.android.com/google/play/requirements/target-sdk>
- **AAB 要求**:2021-08 起新 App 必须用 Android App Bundle(`.aab`)发布;2021-08 前
  创建的旧 App 仍可上传 APK 更新,也可改用 AAB。EasyNet 是新包名,应使用 AAB。
  <https://developer.android.com/guide/app-bundle>
- **16 KB page size**:所有 target Android 15(API 35)+ 的 App 必须在 64 位设备上支持
  16 KB 内存页;**2027-02-01 起**不支持的更新无法发布。需要检查 native `.so` 的 ELF
  对齐(NDK/AGP/依赖库)。
  <https://developer.android.com/guide/practices/page-sizes>
- Play Console 发布方式:internal / closed / open testing / production;内部测试最多
  100 名受邀测试者;正式生产需先满足账号类型与测试要求。

### Play App Signing(2026 现状)

- 新 App 自动加入 Play App Signing,并默认使用 **quantum-ready hybrid signing**,
  由 Google 生成签名密钥:Android 17+ 使用 hybrid 签名(`v3.2`),旧系统使用传统
  RSA 签名;Google 会为不同 Android 版本使用不同密钥,因此 API 提供方/Asset Links
  可能需要登记多个指纹。
- 两个核心密钥:
  - **upload key**:开发者持有,用于签名上传的 AAB;Google 用它验证身份;丢失/泄露可申请
    reset,不会改变应用签名密钥。
  - **app signing key**:Google Play 持有并用于签名最终下发 APK;决定用户设备上的签名
    证书。若自己提供并丢失,Google 无法找回;可在开放测试/生产发布前更改默认选择,
    发布后通过 key upgrade 轮换(Android 17+ / 13+ 的旧版本行为不同)。
- Google 官方建议 upload key 与 app signing key 不同(安全隔离;泄露时可单独重置上传密钥)。
- 官方文档:<https://support.google.com/googleplay/android-developer/answer/9842756>

### Android Developer Verification(分发渠道影响)

- 2026-09-30 起在巴西、印尼、新加坡、泰国对参与商店生效;2027 年全球推广到认证
  Android 设备上的所有 App。Google Play 上的应用会自动登记;只在 Google Play 之外分发
  的开发者需在 Android Developer Console 验证身份并注册包名/签名密钥(已有 key 和包名
  归属规则,包名冲突按安装量/先到先得处理)。
- EasyNet 若继续通过 GitHub Release 直接分发 APK,需要准备开发者验证与包名注册,否则在
  受影响地区/2027 年后用户安装体验会降级或被拦截(ADB 安装仍不受影响)。
  <https://developer.android.com/developer-verification/guides>
- 这意味着“GitHub APK + Play 双渠道”不仅是签名问题,还涉及开发者身份验证与包名注册。

## Android 双渠道签名分析

### 什么是“双渠道签名”

EasyNet 目前的方案(ADR-009)实际涉及三类密钥/证书:

1. **APK 应用签名密钥**:GitHub Release 直接分发 APK 使用;同时作为 Play App Signing
   的 app signing key 导入 Google(Google 持有副本)。
2. **Play upload key**:只用于签名上传到 Play 的 AAB;Google 不把它下发给用户。
3. 新 App 默认还可能出现 Google 生成的量子就绪 hybrid key:不同 Android 版本由 Google
   用不同密钥签名 Play 下发的 APK。

用户设备能覆盖升级的前提是 **应用签名证书一致**,不是“上传密钥一致”。Play 下发的 APK
由 app signing key(以及 Android 17+ 的 hybrid key)签名;直接分发的 APK 必须用同一把
应用签名密钥签,才能与 Play 版本互相覆盖安装并保留数据。

### 官方推荐/要求

- Google Play **要求**新 App 使用 Play App Signing(2021-08 后创建);是否使用独立
  upload key 不是硬性强制,但官方明确建议 upload key 与 app signing key 不同。
- 若同时在 Google Play 之外分发且想保持同签名,Google 给出两条官方路径:
  1. 让 Google 生成应用签名密钥,从 Play Console / Play Developer API 下载 **Play 签名的
     universal APK**,用它分发到其他渠道(无法自行用 app signing key 签发任意构建)。
  2. 自己生成/持有应用签名密钥,在配置 Play App Signing 时把加密副本交给 Google
     (EasyNet 当前 ADR-009 思路);之后其他渠道用同一把密钥签 APK。
- Google 默认新 App 会自动加入 quantum-ready hybrid signing with Google-generated keys;
  若要走“自备 app signing key”或迁移旧密钥,需要在开放测试/生产发布前按 Play Console
  流程处理,并核对 hybrid/多指纹影响。已有 internal/closed 测试者在更改 app signing key
  后可能需要卸载重装并重新上传版本。

### 必要性评估

| 目标 | 是否必须双密钥 | 说明 |
|---|---|---|
| 仅上架 Google Play | 否,但推荐独立 upload key | 使用 Google 生成的 app signing key + 自己的 upload key 即可;上传密钥可重置 |
| GitHub APK + Play 同包名互覆盖升级 | 是,需要同一个应用签名证书 | 要么把现有 APK 应用签名密钥交给 Play 作 app signing key,要么把 Play 签名的 universal APK 作为其他渠道产物 |
| 保留独立构建/签名 GitHub APK 的能力 | 推荐自备 app signing key + 独立 upload key | 自备 app signing key 让本地/CI 可签 APK;独立 upload key 降低上传凭据泄露风险 |
| 不同渠道允许独立签名/独立包名 | 不是双签名,而是拆包 | 改为不同 applicationId(如 `com.easynet.app` 与 `...direct`),代价是应用数据/更新链独立 |

### 结论

- **“独立 upload key”有明确价值,建议保留**:它是 Google 官方推荐的安全隔离;泄露时可单独
  reset,不会导致用户必须卸载重装。
- **“GitHub APK 与 Play 共用同一应用签名密钥”是跨渠道互覆盖升级的必要条件**,不是可选的
  锦上添花;如果放弃双向覆盖升级,可以简化成 Google 生成 app signing key + 下载 Play 签名
  universal APK 分发,但会失去本地自行签 APK 的能力(且要接受下载/分发 Play 签名包)。
- EasyNet 当前 ADR-009 的思路(保留 GitHub APK 应用签名密钥并导入 Play,另设独立上传密钥)
  在“需要独立构建 GitHub APK + 同包名双渠道互升级”的目标下是合理的;但要先处理:
  1. Google 新 App 默认 hybrid signing 与“提供自己的 app signing key”之间的交互;
  2. 当前 internal 测试轨道已发布过版本时,更改 app signing key 会导致测试者需重装;
  3. Android Developer Verification 的包名/签名密钥注册(尤其 GitHub 直发 APK);
  4. 个人开发者账号不满足 VPN 正式发布要求,需要组织账号;
  5. 每次 Play key/签名策略变更都要重新核对 ADR-009 与公开指纹。
