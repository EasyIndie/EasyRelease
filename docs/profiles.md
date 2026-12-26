# Apple Bundle ID / Provisioning Profile 生成

`apple-profiles` 按项目 JSON 配置幂等创建或复用 Bundle ID、capability 和
Developer ID / Mac App Store / iOS provisioning profiles。项目标识全部在配置里,
仓库代码不含任何业务常量。

```yaml
- uses: EasyIndie/EasyRelease/apple-profiles@apple-v0.8.0
  id: profiles
  with:
    config: release/apple-bundles.json
    distribution: all        # all 或 developer-id,appstore,ios
    sign_sha1: ${{ vars.DEVELOPER_ID_SHA1 }}
    asc_key_id: ${{ secrets.APPLE_ASC_API_KEY_ID }}
    asc_issuer_id: ${{ secrets.APPLE_ASC_ISSUER_ID }}
    asc_key_p8: ${{ secrets.APPLE_ASC_API_KEY }}
    out: profiles
```

配置示例(`release/apple-bundles.json`):

```json
{
  "bundles": [
    {
      "identifier": "com.example.app",
      "name": "Example App",
      "capabilities": ["NETWORK_EXTENSIONS", "SYSTEM_EXTENSION_INSTALL"],
      "profile_names": {
        "developer-id": "Example App Developer ID",
        "appstore": "Example App App Store",
        "ios": "Example App iOS"
      },
      "file_names": {
        "developer-id": "Example-macos-app.provisionprofile",
        "appstore": "Example-macos-app-appstore.provisionprofile",
        "ios": "Example-ios-app.mobileprovision"
      }
    }
  ]
}
```

- `capabilities` 可省略;`profile_names` / `file_names` 省略时使用默认名称。
- `distribution` 与 `sign_sha1` 需匹配:Developer ID 用 Developer ID Application
  证书的 SHA-1,App Store / iOS 用 Apple Distribution 证书的 SHA-1。不同证书需分别运行。
- `dry_run: true` 只校验配置并生成 `apple-profiles-manifest.json`(status=`dry-run`),
  不需要 Apple 凭据。
- 输出文件权限 600;输出 manifest 包含每个 profile 的 id/name/type/file/status。
- 已存在同名 active profile 但未包含目标签名证书时会报错,请在 App Store Connect
  删除旧 profile 后重跑。
- 生成的 profile 不应提交到 git;按项目需要写入 GitHub Secrets 或临时注入构建。
