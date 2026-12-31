# 契约(Contract)

> 这是 EasyRelease 与业务仓库之间的稳定接口。改这里等于改公共 API,需要新的主版本。

## 1. 设计边界

| 做 | 不做 |
|---|---|
| 对已有产物签名、公证、staple、校验 | 构建 SwiftPM / Xcode / Gradle 工程 |
| 校验 Android APK / AAB(清单 / 版本 / 签名 / ABI / 结构) | 构建 APK / AAB、上架商店 |
| 生成 `manifest.json` 与校验结果 | 决定版本号策略、打 tag |
| 用平台原生工具 | 引入 fastlane / 第三方公证 SDK |
| 接收调用方注入的凭证 | 存储、读取、回传凭证 |

## 2. 命名约定

输入/输出统一 **snake_case**(如 `p12_base64`、`dry_run`、`signed_artifact`)。

原因:GitHub Actions 表达式里 `inputs.p12-base64` 的连字符会被解析器当运算符,必须写成
`inputs['p12-base64']`。snake_case 在 YAML、shell、表达式里都安全。

布尔输入在 composite action 中是字符串,统一接受 `true/false/1/0/yes/no/on/off`。

## 3. 通用输入

| 输入 | 必填 | 默认 | 说明 |
|---|---|---|---|
| `artifact` | ✅ | — | `.app` / `.dmg` / `.pkg` / `.zip` 路径 |
| `mode` | | `adhoc` | `adhoc` 或 `developer-id` |
| `sign` | | `true` | `false` 时不重新签名,只做公证/staple/校验 |
| `notarize` | | `false` | 仅 `developer-id` 可用 |
| `staple` | | `true` | 公证通过后自动 staple |
| `dry_run` | | `false` | 只校验输入并产出 manifest |
| `version` | | 从 Info.plist | 写入 manifest |
| `build_number` | | 从 Info.plist | 写入 manifest |
| `bundle_id` | | 从 Info.plist | 写入 manifest |
| `checkout_ref` | | 事件 ref | reusable workflow 检出业务仓库的 ref |
| `output_dir` | | `$GITHUB_WORKSPACE/easyrelease` | manifest 输出目录 |
| `debug` | | `false` | 打印环境信息,不打印密钥 |

## 4. Apple 专属输入

> 凭据获取、导出、GitHub 配置与轮换统一见 [credentials.md](credentials.md)。

| 输入 | 用途 | 何时必填 |
|---|---|---|
| `p12_base64` | Developer ID Application 证书;`.pkg` 用 Developer ID Installer | `mode=developer-id` |
| `p12_password` | p12 密码 | `mode=developer-id` |
| `installer_p12_base64` / `installer_p12_password` | 可选:额外导入同一临时 keychain 的 Installer/Apple Distribution 证书 | 按需 |
| `team_id` | 按 Team ID 匹配签名身份 | 建议填 |
| `identity` | 完整签名身份(名称或 SHA-1) | 留空则按产物类型匹配 Application / Installer |
| `keychain_password` | 临时 keychain 密码 | 留空自动生成 |
| `notary_auth` | `auto` / `api-key` / `apple-id` | 默认 `auto` |
| `apple_id` | Apple ID | `notary_auth=apple-id` |
| `apple_password` | App 专用密码 | `notary_auth=apple-id` |
| `asc_key_id` | App Store Connect API Key ID | `notary_auth=api-key` |
| `asc_issuer_id` | App Store Connect Issuer ID | `notary_auth=api-key` |
| `asc_key_p8` | API 私钥内容(PEM 或 base64) | `notary_auth=api-key` |
| `entitlements` | hardened runtime 权限文件 | 按需 |
| `timeout` | 公证等待超时,默认 `30m` | 按需 |

### zip 输入

`.zip` 必须**恰好包含一个** `.app` / `.dmg` / `.pkg`;嵌套在子目录里也可以。
处理流程:解包 → 签名/公证/staple 内层 → 重新打包为 `<name>-signed.zip` → 再解压校验。
manifest 会记录 `container=zip`、`inner_artifact`、`inner_kind`。

## 4b. Android 专属输入

> 校验项与排错见 [android.md](android.md)。默认 `mode=verify`(**只校验**):
> 签名在构建期由业务仓库完成,事后重签会破坏 v2/v3 签名链。产物确实未签名时
> 才用 `mode=sign`(`android-v0.2.0` 起),由本 action 补签。

| 输入 | 用途 | 何时必填 |
|---|---|---|
| `mode` | `verify`(默认)/ `sign` | 产物未签名时 |
| `keystore_base64` / `store_password` / `key_password` / `key_alias` | 补签用凭据 | `mode=sign` |
| `apk` | `.apk` 路径 | 与 `aab` 至少一个 |
| `aab` | `.aab` 路径 | 与 `apk` 至少一个 |
| `expected_package` | 期望的 applicationId | 建议填 |
| `expected_version_name` / `expected_version_code` | 期望版本 | 建议填 |
| `expected_sha256` | 签名证书 SHA-256,逗号分隔可多个 | 建议填(锁死密钥) |
| `expected_apk_sha256` | APK 专用签名证书 SHA-256;留空回退 `expected_sha256` | 双渠道签名时锁死应用签名密钥 |
| `expected_aab_sha256` | AAB 专用签名证书 SHA-256;留空回退 `expected_sha256` | Play 上传密钥与应用签名密钥不同时使用 |
| `forbidden_strings` | 产物里不允许出现的字符串(如 debug 钩子的广播 action) | 按需 |
| `require_abis` | 必须包含的 ABI,默认 `arm64-v8a` | 按需 |
| `min_target_sdk` | targetSdk 下限 | 按需(Play / 国内商店门槛由调用方决定) |
| `build_tools` | 显式指定 build-tools 目录 | 留空则从 `ANDROID_HOME` 挑最高版本 |

reusable workflow 额外接受:`build_command`(构建命令,留空表示产物已存在)、
`tag_prefix`(从 `GITHUB_REF_NAME` 剥前缀得版本)、`version_file` / `version_file_key`
(可选的版本一致性断言)、`keystore_path` / `keystore_properties` / `alias_property`
(密钥落盘位置与 properties 写法)、`upload_artifact`。

**密钥与凭据**全部来自 secrets(`ANDROID_KEYSTORE_BASE64` / `ANDROID_STORE_PASSWORD` /
`ANDROID_KEY_PASSWORD` / `ANDROID_KEY_ALIAS`),与 EasyIndie 组织一致,
调用方直接 `secrets: inherit`。没给 base64 时跳过还原并打 warning。

`keystore.properties` 的 `storeFile` 写**相对 properties 文件的路径**,
这样同一份配置在本机与 CI 都能用。

## 4b2. 其他 Apple 专属 action

- `apple-pkg`（`docs/pkg.md`）：输入 `app`、`pkg_id`、`version`、`distribution`
  （`developer-id` / `appstore`）、`install_location`、`scripts_dir`、`relocatable`、
  `output`、`output_dir`、`debug`；输出 `pkg_path`、`sha256`、`manifest_path`、`pkg_id`、
  `version`、`bundle_id`。只构建未签名 `.pkg`，不做签名/公证。
- `apple-profiles`（`docs/profiles.md`）：输入 `config`、`distribution`、`sign_sha1`、
  `asc_key_id`、`asc_issuer_id`、`asc_key_p8`、`out`、`dry_run`、`debug`；输出
  `manifest_path`、`count`；manifest 为 `apple-profiles-manifest.json`（schema 1，type profiles）。
- `apple-ios-export`（`docs/ios.md`）：输入 `archive`、`export_dir`、`method`、`team_id`、
  `signing_style`、`provisioning_profiles`、可选 `asc_*`、`upload_symbols`、
  `manage_app_version_and_build_number`、`dry_run`、`output_dir`、`debug`；输出 `ipa_path`、
  `export_options`、`manifest_path`；manifest 为 `apple-ios-export-manifest.json`。
- `apple-mas-pkg`（`docs/mas.md`）：输入 `app`、`profile`、`entitlements`、`identity`、
  `installer_identity`、可选 `team_id` 与 `p12_base64`/`installer_p12_base64` 证书注入、`pkg_id`、
  `version`、`install_location`、`output`、`dry_run`；嵌 `MAC_APP_STORE` profile、签 App Sandbox app、
  `productbuild` + `productsign`，输出 `pkg_path`、`sha256`、`manifest_path`。
- `apple-mas-archive`（`docs/mas.md`）：输入 `project`、`scheme`/`target`、`configuration`、`team_id`、
  `archive_path`、`export_dir`、`export_method`、`version`、`build_number`、`archs`、`bundle_id`、
  `profile`/`provisioning_profiles`、`signing_style`、证书与 ASC 凭据、校验参数、`skip_export`、
  `export_only`、`dry_run`；输出 `archive_path`、`pkg_path`、`sha256`、`manifest_path` 与校验 manifests。
- `apple-mas-validate`（`docs/mas.md`）：输入 `artifact`、可选期望 `bundle_id`/`version`/`build_number`/
  `team_id`/`expected_min_macos`/`archs`、`required_entitlements`、`required_files`、`require_profile`；
  输出 `verified`、`manifest_path`、`bundle_id`、`version`、`build_number`、`signing_authority`、`stage`。
- `asc-versions`（`docs/mas.md`）：输入 `bundle_id`、`version`、`platforms`、`create_missing`、`asc_*`、
  `dry_run`；把 `PREPARE_FOR_SUBMISSION` 版本草稿版本号对齐到目标版本，输出 `changed`、`manifest_path`。
- `asc-submit`（`docs/mas.md`）：输入 `bundle_id`、`version`、可选 `build_number`、`platform`、`asc_*`、
  `dry_run`；核验版本与 build、创建 review submission 并提交；输出 `submitted`、`submission_id`、
  `version_id`、`build_id`、`manifest_path`。只由 `mas-release.yml` 的 `submit` job 在 environment
  审批后调用，默认不执行。
- `apple-upload` 新增输出 `delivery_uuid` / `request_uuid`，manifest 同名字段来自 altool 输出。
- `apple-store` `builds` 新增可选 `build_number` 过滤与 `build_id`/`build_state` 输出；`require_build`
  可在过滤不到时失败。

## 4d. Google Play 专属 action（`docs/play.md`）

- `play-publish`：输入 `package_name`、`aab`、`track`、`release_status`、`release_notes`、
  `release_notes_language`、`user_fraction`、`service_account_json`、`validate_only`、`dry_run`；
  上传 AAB 到指定轨道并 commit，输出 `version_code`、`track`、`status`、`manifest_path`。
- `play-store-listing`：输入 `package_name`、`language`，以及 `play_dir` 或显式文本/图片路径
  （`title(_file)`、`short_description(_file)`、`full_description(_file)`、`icon`、`feature_graphic`、
  `phone_screenshots_dir`、`ten_inch_screenshots_dir`、`tv_screenshots_dir`、`tv_banner`）；
  更新 listing 并上传图片，输出 `uploaded_count`、`manifest_path`。
- `play-auth-check`：输入 `package_name`、`service_account_json`；验证 token / edit / listings / tracks，
  并探测是否有商店详情写权限，输出 `ok`、`store_presence`、`manifest_path`。

## 4c. Apple 上传专属输入（`apple-upload` action）

> 只处理已经签好名的 `.ipa` / `.pkg`，不构建、不签名、不公证。说明见 [upload.md](upload.md)。

| 输入 | 用途 | 何时必填 |
|---|---|---|
| `artifact` | `.ipa` 或 `.pkg` 路径 | 必填 |
| `platform` | `auto` / `ios` / `osx`；`auto` 按扩展名推导 | 否，默认 `auto` |
| `asc_key_id` / `asc_issuer_id` / `asc_key_p8` | App Store Connect API Key；p8 支持 PEM 或 base64 | 非 `dry_run` 时必填 |
| `validate` | 上传前执行 `altool --validate-app` | 否，默认 `true` |
| `upload` | 是否执行 `altool --upload-app`；`false` 表示只验证 | 否，默认 `true` |
| `dry_run` | 只校验输入并产出 manifest，不调用 Apple 服务 | 否，默认 `false` |
| `output_dir` | manifest 输出目录；默认 `$GITHUB_WORKSPACE/easyrelease` | 否 |
| `debug` | 打印环境信息，不打印密钥 | 否，默认 `false` |

输出：`artifact`、`platform`、`validated`、`uploaded`、`manifest_path`。
manifest 文件名固定为 `apple-upload-manifest.json`，包含 `schema`、`platform: "apple"`、
`type: "upload"`、`artifact`、`artifact_kind`、`upload_platform`、`dry_run`、`validated`、
`uploaded`、`sha256`、`toolchain`、`created_at`。

## 4d. 商店检查专属 action

- `play-version`（`docs/store.md`）：输入 `package_name`、`version_code`、
  `service_account_json`、`output_dir`、`debug`；输出 `exists`、`manifest_path`。
  只读查询,不创建 edit、不提交/发布。
- `apple-store`（`docs/store.md`）：输入 `mode`（`builds` / `readiness`）、`bundle_id`、
  可选 `version`、`platforms`、`require_platforms`、`asc_key_id`、`asc_issuer_id`、
  `asc_key_p8`、`output_dir`、`debug`；输出 `manifest_path`、`ok`。只读,不打印审核联系人值。
- `store-readiness`（`docs/store.md`）：输入 `play_dir` / `apple_dir`（至少一个）、
  `locales`、`min/max_play_screenshots`、`play_screenshot_size`、
  `min/max_apple_screenshots`、`apple_required_files`、`output_dir`、`debug`；输出
  `manifest_path`、`ok`、`error_count`、`warning_count`。不联网、不上传。

## 5. 输出

| 输出 | 说明 |
|---|---|
| `signed_artifact` | 处理后的产物绝对路径 |
| `sha256` | 处理后产物的 SHA-256 |
| `manifest_path` | `manifest.json` 路径 |
| `notarization_id` | `notarytool` submission id;未公证为空 |
| `verified` | `true` / `false` |

Android 侧输出(平台字段用 `platform: "android"`,签名相关输出留空):

| 输出 | 说明 |
|---|---|
| `artifact` | 主产物(有 APK 时是 APK,否则 AAB) |
| `apk` / `aab` | 各自的绝对路径 |
| `sha256` / `sha256_aab` | 各自的 SHA-256 |
| `package` / `version_name` / `version_code` | 从产物里读出来的值 |
| `certificate_sha256` | 签名证书指纹(小写十六进制) |
| `verified` | APK 与 AAB 的校验是否全部通过 |
| `mode` / `signed` | 实际模式;`sign` 模式下产物是补签后的 `*-signed.apk` / `*-signed.aab` |

zip 输入时 `signed_artifact` 指向新生成的 `<name>-signed.zip`。

reusable workflow 在 `upload_artifact: true` 时上传**扁平** artifact:
根目录直接是 `<app>.app` 与 `apple-manifest.json`,下游 release job 不需要解析
`apps/...` 深路径。

## 6. manifest schema

```json
{
  "schema": 1,
  "platform": "apple",
  "status": "ok",
  "artifact": "/abs/path/MyApp.app",
  "artifact_kind": "app",
  "container": "",
  "inner_artifact": "",
  "inner_kind": "app",
  "input_artifact": "/abs/path/MyApp.app",
  "bundle_id": "com.easyindie.myapp",
  "version": "1.2.0",
  "build": "10200",
  "mode": "developer-id",
  "sign_requested": true,
  "dry_run": false,
  "signed": true,
  "notarized": true,
  "stapled": true,
  "gatekeeper": "accepted",
  "verified": true,
  "notary_auth": "api-key",
  "notarization_id": "…",
  "sha256_before": "…",
  "sha256": "…",
  "toolchain": { "xcode": "Xcode 27.0", "macos": "27.0.1" },
  "created_at": "2026-10-24T12:00:00Z"
}
```

约定:

Android 用同一套字段,`platform: "android"`,签名相关字段留空,另加产物维度:

```json
{
  "schema": 1,
  "platform": "android",
  "status": "ok",
  "artifact": "/abs/path/app-release.apk",
  "artifact_kind": "apk",
  "apk": "/abs/path/app-release.apk",
  "aab": "/abs/path/app-release.aab",
  "bundle_id": "com.example.myapp",
  "version": "1.2.3",
  "build": "10203",
  "target_sdk": "36",
  "abis": "arm64-v8a armeabi-v7a",
  "certificate_sha256": "d8121929…",
  "mode": "verify",
  "signed": false,
  "input_apk": "/abs/path/app-release.apk",
  "input_aab": "/abs/path/app-release.aab",
  "dry_run": false,
  "verified": true,
  "apk_verified": true,
  "aab_verified": true,
  "sha256": "…",
  "sha256_aab": "…",
  "toolchain": { "build_tools": "36.0.0", "java": "/opt/java" },
  "created_at": "2026-11-20T12:00:00Z"
}
```

约定:

- `status`:`ok` / `dry-run`
- `gatekeeper`:`accepted` / `disabled` / `skipped`
- `sha256_before` 与 `sha256` 不同,说明签名/staple 确实改写了产物
- 后续 Android 复用同名字段,只把 `platform` 改成 `android`

## 7. 版本策略

| 平台 | 不可变 tag | 浮动别名 |
|---|---|---|
| Apple | `apple-v0.4.0` | `apple-v0` |
| Android | `android-v0.1.0` | `android-v0` |

- 破坏性变更 → 升主版本,旧主版本保留至少一个大版本周期。
- 生产仓库 pin 精确 tag 或 SHA。
- 业务仓库只在 `pull_request` 之外使用带凭证的调用。

## 8. Runner 与权限

| 平台 | runner | 必需工具 |
|---|---|---|
| Apple | macOS(默认 `xcode-27`) | 完整 Xcode:`codesign` / `notarytool` / `stapler` / `productsign` |
| Android | Linux | JDK + Android build-tools:`apksigner` |

调用方必须给:

```yaml
permissions:
  contents: write   # 只有 release=true 时需要
```

`workflow_call` 额外支持 `APPLE_ID` / `APPLE_APP_SPECIFIC_PASSWORD`(App 专用密码认证);
其 secret 名与 EasyIndie 组织一致
(`APPLE_CERTIFICATE_P12_BASE64` / `APPLE_CERTIFICATE_P12_PASSWORD` /
`APPLE_ASC_API_KEY` / `APPLE_ASC_API_KEY_ID` / `APPLE_ASC_ISSUER_ID`),
调用方直接 `secrets: inherit`。其他组织若命名不同,仍可在 `jobs.<id>.secrets` 显式映射。

`release: true` 时,reusable workflow 会自动打包发布物:
`.app` → zip、`.zip` → 直传、`.dmg` / `.pkg` → 原生文件,并附带
`<app>-<tag>-manifest.json` 与各自的 `.sha256`。

composite action 不能提升权限,只能使用调用方授予的上限。

## 9. 安全规则

凭据的存放、导入、清理、轮换与排错统一见
[credentials.md 第 10 节](credentials.md#10-安全规则);这里只保留 action 接口层约束:

1. 凭证只经 `secrets` → 输入,不落盘、不回传。
2. 带凭证的 job 不加 `pull_request_target`,不让 fork PR 触达。
3. 生产 pin SHA;tag 保护 + PR review。
4. action 内部临时文件由 `EXIT` trap 清理(实现见 `apple/scripts/`)。

## 10. 兼容矩阵

> 实测 run 与公证 ID 见 [verification.md](verification.md)。

| EasyRelease | Xcode | macOS | 备注 |
|---|---|---|---|
| `apple-v0.x` | 27.0 | 26+/27 | 与 EasyApple 当前环境对齐;2026-10-24 快照 |
| `apple-v0.7.0` | 27.0 | 26+/27 | 新增 `apple-upload`;2026-12-26 快照 |
| `apple-v0.8.0` | 27.0 | 26+/27 | 预签名/多证书/系统扩展 + `apple-pkg` / `apple-profiles` / `apple-ios-export`;本地自测 27 项 |
| `apple-v0.9.0` | 27.0 | 26+/27 | 只读 `apple-store` / 离线 `store-readiness`;2026-12-26 快照 |

| EasyRelease | build-tools | JDK | 备注 |
|---|---|---|---|
| `android-v0.1.0` | 36.0.0 | 17 | 只校验;本地自测 21 项通过(WSL2);2026-11-20 快照 |
| `android-v0.2.0` | 36.0.0 | 17 | 增加 `mode=sign`;自测 29 项 |
| `android-v0.4.0` | 36.0.0 | 17 | 双渠道证书分别锁指纹;自测 33 项 |
| `android-v0.5.0` | 36.0.0 | 17 | 只读 `play-version` / 离线 `store-readiness` |
