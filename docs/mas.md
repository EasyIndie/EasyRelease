# Mac App Store 发布

Mac App Store 使用独立的 reusable workflow，不与 Developer ID / 公证流程混用。
签名使用 **Apple Distribution**（app）与 **Mac Installer Distribution**（pkg），
不会自动提交审核，也不保存任何产品常量。

## 1. reusable workflow

```yaml
jobs:
  mas:
    uses: EasyIndie/EasyRelease/.github/workflows/mas-release.yml@apple-v0.11.0
    with:
      app: MyApp
      mode: archive
      project: MyApp.xcodeproj
      scheme: MyApp
      bundle_id: com.example.app
      team_id: ${{ secrets.APPLE_TEAM_ID }}
      version: 1.2.0
      build_number: ${{ github.run_number }}
      signing_style: automatic
      expected_min_macos: "13.0"
      required_files: Contents/Resources/Rules/manifest.json,Contents/Resources/PrivacyInfo.xcprivacy
      required_entitlements: com.apple.security.app-sandbox,com.apple.security.network.client
      build_command: make generate
      validate: true
      upload: false       # 默认 false；只有显式 true 才上传
      submit: false       # 默认 false；必须同时通过 environment 审批
    secrets: inherit
```

- `mode: archive`：`apple-mas-archive` 归档/导出 `.pkg` 并自动做两次 `apple-mas-validate`。
- `mode: pkg`：先用构建命令产出 `.app`，再复用 `apple-mas-pkg` 签 app + 生成签名 `.pkg`，
  最后用 `apple-mas-validate` 校验 pkg 内的 app。
- profile 来源优先级：`profile` 输入路径、`APPLE_MAS_PROFILE_BASE64` secret、可选
  `profile_config`（写入 `apple-profiles` 输出目录并解析）。
- 使用 `APPLE_MAS_PROFILE_BASE64` + `signing_style: automatic` 时，同时通过
  `APPLE_DEVELOPMENT_P12_*` 注入 Apple Development 证书；Xcode 自动签名归档，再用 Apple
  Distribution + Mac Installer Distribution 导出签名 pkg。Team API Key 没有 Admin 权限时
  `POST /profiles` 会返回 403，因此不能依赖 `apple-profiles` 现场创建 profile，应提前生成并保存
  profile secret。
- 不提供 profile 时走 Xcode automatic provisioning（需要 runner 上有对应签名身份或 ASC 凭据）。
- `validate: true`（默认）调用 `altool --validate-app`；`upload: false`（默认）不上传。
- `upload: true` 才会调用 `altool --upload-app` 并在成功后只读查询 ASC build id。
- `submit: false`（默认）不创建审核提交；只有 `submit: true` 且 `release` 成功、并且
  `environment`（默认 `mac-app-store`）Required reviewers 批准后才运行 `asc-submit`。
- 输出：`pkg_path`、`delivery_uuid`、`asc_build_id`、`bundle_id`、`version`、`build_number`、
  `manifest_path`。上传成功后 `asc_build_id` 取 altool `Delivery UUID`；2026-12-31 实测该值与
  App Store Connect build id 一致（build 6：`875b0193-5085-4fa8-bdb4-4f8dfd8bc201`），无需等待构建处理完成。

### 必需 secrets（名称与 EasyIndie 组织一致）

| Secret | 用途 |
|---|---|
| `APPLE_DISTRIBUTION_P12_BASE64` / `APPLE_DISTRIBUTION_P12_PASSWORD` | Apple Distribution 证书 |
| `APPLE_MAC_INSTALLER_P12_BASE64` / `APPLE_MAC_INSTALLER_P12_PASSWORD` | Mac Installer Distribution 证书 |
| `APPLE_DEVELOPMENT_P12_BASE64` / `APPLE_DEVELOPMENT_P12_PASSWORD` | 可选：Apple Development 证书（automatic 归档） |
| `APPLE_MAS_PROFILE_BASE64` | 可选：`MAC_APP_STORE` `.provisionprofile` base64（推荐，不依赖 API 创建 profile） |
| `APPLE_ASC_API_KEY_ID` / `APPLE_ASC_ISSUER_ID` / `APPLE_ASC_API_KEY` | automatic signing 与 `altool`/ASC |
| `APPLE_TEAM_ID` | 未显式传 `team_id` 时使用 |
| `APPLE_KEYCHAIN_PASSWORD` | 可选：临时 keychain 密码 |

### 人工闸门

- `submit` 默认关闭；即使 workflow 传 `submit: true`，调用仓库也必须给
  `mac-app-store` environment 配置 Required reviewers，审批通过后 job 才会执行。
- App Privacy、年龄分级、出口合规、价格/地区等没有可靠的公开自动填写 API，仍是人工步骤；
  `submit` 前的 `apple-store` readiness 只检查审核联系人、build 与本地化基础字段。
- 首次使用 `asc-submit` 前必须由维护者在测试应用上验证；不要把它当作“已经全自动上架”。

## 2. 独立 composite actions

### `apple-mas-archive`

输入 `project` / `scheme` / `target` / `configuration` / `team_id` / `archive_path` / `export_dir` /
`export_method` / `version` / `build_number` / `archs` / `bundle_id` / `profile` /
`provisioning_profiles` / `signing_style` / `expected_min_macos` / `required_files` /
`required_entitlements` / `require_profile` / `skip_export` / `export_only` / 证书与 ASC 凭据 /
`dry_run` / `output_dir` / `debug`。

- 复用 `apple/scripts/import-cert.sh` 把 Apple Distribution 与 Mac Installer Distribution 导入临时
  keychain，结束时删除。
- 归档默认 `generic/platform=macOS`、`archs: arm64 x86_64`；可用 `version` / `build_number`
  覆盖 `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`。
- 归档后与导出后都调用 `apple-mas-validate`；输出 pkg、SHA-256 与 manifest。
- `dry_run: true` 不导入证书、不调用 xcodebuild，只生成 `ExportOptions*.plist` 与 manifest。

### `apple-mas-validate`

本地只读校验 `.app` / `.xcarchive` / `.pkg`，支持：

- pkg 必须签名且不是 Developer ID；解包后检查载荷 `.app`。
- `codesign --verify --deep --strict`；Archive 允许 Apple Development，store 阶段必须是
  Apple Distribution / 3rd Party Mac Developer Application / TestFlight Beta Distribution；
  拒绝 Developer ID Application。
- Bundle ID / 版本 / 纯数字 build 可配置比对；最低 macOS、架构（`lipo`）可配置。
- 必需 entitlements（默认 `com.apple.security.app-sandbox`）、必需包内文件、plist 格式。
- `get-task-allow`：Archive 仅告警，store 阶段直接失败。
- `embedded.provisionprofile`：团队、application-identifier、到期时间、`get-task-allow`；
  TestFlight 系统重签构建允许没有 profile。`require_profile: true` 时 store 阶段缺失即失败。
  Archive 阶段未嵌入 profile 仅输出提示（导出 pkg 时会使用商店分发描述文件），不作为 warning 注解。
- 只读取产物，不联网、不上传；输出 `apple-mas-validate-manifest.json`。

### `apple-mas-pkg`

输入已打包的 `.app`、`MAC_APP_STORE` profile、App Sandbox entitlements、Apple Distribution 与
Mac Installer Distribution 身份；action 负责嵌入 profile、签名 app、`productbuild --component` 和
`productsign`，产出可上传 ASC 的 `.pkg`。具体产品 entitlements 由调用方提供。

也可以把 `p12_base64` / `p12_password`、`installer_p12_base64` / `installer_p12_password` 直接传给
`apple-mas-pkg`，此时 `identity` / `installer_identity` 可留空，由临时 keychain 自动查找。

```yaml
- uses: EasyIndie/EasyRelease/apple-mas-pkg@apple-v0.11.0
  with:
    app: clients/apple/.build/bundle/MyApp.app
    profile: build/profiles/MyApp-macos-appstore.provisionprofile
    entitlements: clients/apple/Config/MyApp-macOS.entitlements
    identity: "Apple Distribution: Example (TEAMID)"
    installer_identity: "3rd Party Mac Developer Installer: Example (TEAMID)"
```

### `asc-versions`

把 App Store Connect 中 `PREPARE_FOR_SUBMISSION` 的 iOS/macOS 版本草稿 `versionString` 对齐到发布版本；
可选 `create_missing` 在不存在草稿时创建。

```yaml
- uses: EasyIndie/EasyRelease/asc-versions@apple-v0.11.0
  with:
    bundle_id: com.example.app
    version: 1.2.3
    platforms: IOS,MAC_OS
    asc_key_id: ${{ secrets.APPLE_ASC_API_KEY_ID }}
    asc_issuer_id: ${{ secrets.APPLE_ASC_ISSUER_ID }}
    asc_key_p8: ${{ secrets.APPLE_ASC_API_KEY }}
```

### `asc-submit`

显式提交审核动作：检查版本/构建、必要时关联 build、创建 `reviewSubmissions` 并提交。
默认由 `mas-release.yml` 的 `submit` job 在 environment 审批后调用；建议先在测试应用上验证。
