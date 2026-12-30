# Mac App Store `.pkg` 与 ASC 版本同步

## `apple-mas-pkg`

输入已打包的 `.app`、`MAC_APP_STORE` profile、App Sandbox entitlements、Apple Distribution 与
Mac Installer Distribution 身份；action 负责嵌入 profile、签名 app、`productbuild --component` 和
`productsign`，产出可上传 ASC 的 `.pkg`。具体产品 entitlements 由调用方提供。

```yaml
- uses: EasyIndie/EasyRelease/apple-mas-pkg@apple-v0.1.0
  with:
    app: clients/apple/.build/bundle/MyApp.app
    profile: build/profiles/MyApp-macos-appstore.provisionprofile
    entitlements: clients/apple/Config/MyApp-macOS.entitlements
    identity: "Apple Distribution: Example (TEAMID)"
    installer_identity: "3rd Party Mac Developer Installer: Example (TEAMID)"
```

## `asc-versions`

把 App Store Connect 中 `PREPARE_FOR_SUBMISSION` 的 iOS/macOS 版本草稿 `versionString` 对齐到发布版本；
可选 `create_missing` 在不存在草稿时创建。

```yaml
- uses: EasyIndie/EasyRelease/asc-versions@apple-v0.1.0
  with:
    bundle_id: com.example.app
    version: 1.2.3
    platforms: IOS,MAC_OS
    asc_key_id: ${{ secrets.APPLE_ASC_API_KEY_ID }}
    asc_issuer_id: ${{ secrets.APPLE_ASC_ISSUER_ID }}
    asc_key_p8: ${{ secrets.APPLE_ASC_API_KEY }}
```
