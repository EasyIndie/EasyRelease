# 验证记录

> **单一证据账本。** README、`apple.md`、`pkg.md` 只写状态并链接到这里,
> 不再重复 run / 公证 ID,避免同一主题散落多处。
>
> 环境快照:macOS 27 / Xcode 27(2026-10-24)。

## 1. 总表

| 能力 | 验证方式 | Run | 公证 submission | 结果 |
|---|---|---|---|---|
| ad-hoc `.app` / `.dmg` / `.zip` / pkg / ios-export / profiles dry-run | `scripts/local-selftest.sh`（27 项） | 本地 2026-12-26 | — | ✅ |
| `.app` Developer ID + 公证 | `verify-release.yml` | [40095862502](https://github.com/EasyIndie/EasyApple/actions/runs/40095862502) | `78a6fd71-1b0c-49c4-acf7-68e0e33f29af` | ✅ |
| reusable workflow 全链路 | `verify-reusable.yml` | [40096049639](https://github.com/EasyIndie/EasyApple/actions/runs/40096049639) | `cbfc8bb4-53ff-418e-9af5-6d80cc6c0e01` | ✅ |
| `secrets: inherit` | `verify-reusable.yml` | [40097027827](https://github.com/EasyIndie/EasyApple/actions/runs/40097027827) | `6229b65c-de5c-4667-be8d-30b33f63bf63` | ✅ |
| `.dmg` Developer ID + 公证 | `verify-formats.yml`(dmg job) | [40099541736](https://github.com/EasyIndie/EasyApple/actions/runs/40099541736) | `9c43591c-25ca-4608-8566-3ab84cf43df1` | ✅ |
| `.zip` 输入 + 重打包校验 | `verify-formats.yml`(zip job) | [40099541736](https://github.com/EasyIndie/EasyApple/actions/runs/40099541736) | `06a78317-6150-4ab9-b4e3-d3182425b001` | ✅ |
| `release.yml` dry-run(不建 Release) | `release.yml` + `dry_run=true` | [40099918160](https://github.com/EasyIndie/EasyApple/actions/runs/40099918160) | `12b46464-cd74-434e-848b-d6018fc60aac` | ✅ |
| Apple ID + App 专用密码 | `verify-apple-id.yml` | [40101281656](https://github.com/EasyIndie/EasyApple/actions/runs/40101281656) | `cff3b8b8-02db-438b-ba05-c9446c9f9ad8` | ✅ |
| `.pkg` + Developer ID Installer | `verify-pkg.yml` | [40105139059](https://github.com/EasyIndie/EasyApple/actions/runs/40105139059) | `aa154aa3-e359-41f0-b5c8-240317b87d76` | ✅ |
| 证书到期检查 | `credential-health.yml` | [40107660113](https://github.com/EasyIndie/EasyRelease/actions/runs/40107660113) | — | ✅ |
| Android 双渠道证书分别锁指纹 | `scripts/local-selftest-android.sh`（33 项） | 本地 2026-12-26 | — | ✅ |
| `apple-upload` dry-run / manifest | `scripts/local-selftest.sh` + CI selftest | 本地 2026-12-26 | — | ✅（未真实上传） |
| Apple 预签名 / `apple-pkg` / `apple-ios-export` / `apple-profiles` dry-run | `scripts/local-selftest.sh`（27 项） | 本地 2026-12-26 | — | ✅（未真实 ASC/签名上传） |
| `store-readiness` 离线校验 | `scripts/local-selftest-store.sh`（4 项） | 本地 2026-12-26 | — | ✅ |
| `play-version` 真实只读查询 | EasyNet `store-readiness.yml` | [52009036671](https://github.com/EasyIndie/EasyNet/actions/runs/52009036671)（1306 exists=true） | — | ✅ |
| `apple-store` readiness 真实只读查询 | EasyNet `store-readiness.yml` | [52009036671](https://github.com/EasyIndie/EasyNet/actions/runs/52009036671)（IOS/MAC_OS 0.13.6 无缺项） | — | ✅ |
| `apple-profiles` 真实复用 | EasyNet `apple-profiles.yml` | [52009108957](https://github.com/EasyIndie/EasyNet/actions/runs/52009108957)（6 profiles reused） | — | ✅ |
| `apple-upload` `.ipa` 真实上传 | EasyNet `ios-release.yml` | [52010410700](https://github.com/EasyIndie/EasyNet/actions/runs/52010410700)（0.13.6 build 29） | — | ✅ ASC build `a4d6b4ef-...` VALID |
| `apple-upload` `.pkg` 真实上传 | EasyNet `macos-appstore.yml` | [52012402439](https://github.com/EasyIndie/EasyNet/actions/runs/52012402439)（0.13.6 build 30） | — | ✅ ASC build `5075dd25-...` VALID |
| `apple-ios-export` 真实导出 | EasyNet `ios-release.yml` | [52010410700](https://github.com/EasyIndie/EasyNet/actions/runs/52010410700) | — | ✅ EXPORT SUCCEEDED |
| `apple` / `apple-pkg` 真实公证与 PKG | EasyNet `macos-release.yml` | [52018693396](https://github.com/EasyIndie/EasyNet/actions/runs/52018693396) | app `657d6ad7-91db-4581-ae19-b9ca0e81e7e2` / pkg `a21d06fe-ee3a-4e28-8c0d-92fcf508b244` | ✅ Accepted / Gatekeeper |
| Android 双证书校验真实构建 | EasyNet `android-release.yml` | [52009231594](https://github.com/EasyIndie/EasyNet/actions/runs/52009231594) / [52009831483](https://github.com/EasyIndie/EasyNet/actions/runs/52009831483) | — | ✅ APK/AAB 指纹分别匹配 |
| `apple-mas-archive` + `apple-mas-validate` 本地归档/导出/校验 | 本地 2026-12-31 用临时 keychain 对 EasyAPIClock 1.0.0 (6) 跑 archive → export pkg → validate | — | — | ✅ Archive/导出 pkg 与 pkg 内 app 校验通过（未上传） |
| `apple-mas-archive` / `apple-mas-validate` / `apple-mas-pkg` dry-run 与失败路径 | `scripts/local-selftest.sh`（30 项） | 本地 2026-12-31 | — | ✅ |
| `apple-mas-validate` 对历史真机 Archive | 2026-12-31 对本地 `Gudeng-1.0.0 (4).xcarchive` 校验 | — | — | ✅ Bundle/版本/架构/entitlements/必需文件通过 |
| `mas-release.yml` 真实 CI 归档/校验/上传 | EasyAPIClock `mas-release.yml` run [52941922413](https://github.com/EasyIndie/EasyAPIClock/actions/runs/52941922413)（1.0.0 build 6，upload=true） | — | Delivery UUID `875b0193-5085-4fa8-bdb4-4f8dfd8bc201` | ✅ 上传成功；ASC build 6 VALID，TestFlight internalBuildState=IN_BETA_TESTING |
| `asc-submit` | 仅静态检查/离线 selftest；未对真实 ASC 提交 | — | — | ⏳ 未真实验证，默认关闭 |

## 2. 关键细节

### `.app`

- 身份:`Developer ID Application: Zhizhou Wang (2N62934Y28)`
- `codesign`:hardened runtime + secure timestamp
- `stapler validate`:passed
- `spctl`:`accepted` / `source=Notarized Developer ID`

### `.dmg`

- 先签 app(Developer ID Application),再制作 DMG,再签 DMG
- `Notarization Ticket=stapled`
- `spctl -a -t open --context context:primary-signature`:`accepted` / `source=Notarized Developer ID`

### `.zip`

- 输入 zip 内含 `EnvDemo.app`;EasyRelease 解包、签名、公证、staple、重打包
- 重新解压后 `codesign` / `stapler validate` / `spctl -a -t exec` 全部通过
- manifest:`container=zip`、`inner_artifact=EnvDemo.app`、`inner_kind=app`

### `.pkg`

- 先用 Developer ID Application 签 pkg 内的 app,再 `pkgbuild`
- pkg 用 `Developer ID Installer` + `productsign --timestamp` 签名
- `pkgutil --check-signature`:
  - `signed by a developer certificate issued by Apple for distribution`
  - `Notarization: trusted by the Apple notary service`
- `stapler validate`:passed
- `spctl -a -t install`:`accepted` / `source=Notarized Developer ID`

### Apple ID + App 专用密码

- `notary auth: apple-id`
- manifest:`notary_auth=apple-id`、`notarized/stapled/verified=true`
- 使用 EasyApple 的测试专用密码 secret;生产建议仍用 Team API Key

### 证书到期检查

- Run:[40107660113](https://github.com/EasyIndie/EasyRelease/actions/runs/40107660113)
- Developer ID Application:`NotAfter=2031-05-19`
- Developer ID Installer:`NotAfter=2027-02-01`
- 首次运行曾因直接用 `openssl` 解析 Apple p12 失败产生误报 issue,
  已改为 `security import` 并关闭误报。

### `release.yml` dry-run

- `prepare` 与 `sign` 都检出目标 tag(`0.3.0`)
- 产出 `<app>-<tag>.zip` + `<app>-<tag>-manifest.json` + 各自 `.sha256`
- 下载 zip 后用 `ditto -x -k` 解压,签名/票据仍有效
- **未执行**真实 tag 触发的 `gh release create`;dry-run 在发布前停止

## 3. 复现

```bash
# app
gh workflow run verify-release.yml -R EasyIndie/EasyApple

# reusable workflow
gh workflow run verify-reusable.yml -R EasyIndie/EasyApple

# dmg + zip
gh workflow run verify-formats.yml -R EasyIndie/EasyApple

# Apple ID + app 专用密码
gh workflow run verify-apple-id.yml -R EasyIndie/EasyApple

# pkg(需要 Installer secrets)
gh workflow run verify-pkg.yml -R EasyIndie/EasyApple

# 证书到期检查
gh workflow run credential-health.yml -R EasyIndie/EasyRelease
```

## 4. 未覆盖

- 真实 tag 触发的 `gh release create`
- `.pkg` 的 ad-hoc 模式（设计上不支持；`.pkg` 必须用 Installer 证书）
- `apple-upload` 真实调用 `altool --validate-app` / `--upload-app`（需要 Apple 凭据与服务；`mas-release.yml` 的门禁逻辑已在本地验证，CI 真实上传待消费方凭据）
- `asc-submit` 真实提交审核（未在真实 ASC 上验证，默认不在 workflow 开启）
- Android 真实发布流水线（由消费方仓库的真发版流程覆盖）
