# iOS archive 导出(IPA)

`apple-ios-export` 从已有 `.xcarchive` 生成 `ExportOptions.plist` 并导出 IPA。
构建/归档仍由业务仓库完成,上传交给 [`apple-upload`](upload.md)。

```yaml
- uses: EasyIndie/EasyRelease/apple-ios-export@apple-v0.8.0
  id: export
  with:
    archive: app/ios/build-release/App.xcarchive
    team_id: ${{ secrets.APPLE_TEAM_ID }}
    signing_style: manual
    provisioning_profiles: |
      com.example.app=PROFILE-UUID
      com.example.app.tunnel=TUNNEL-PROFILE-UUID
    export_dir: dist/export
```

- `method` 默认 `app-store-connect`。
- `signing_style: automatic` 时可传 `asc_key_id` / `asc_issuer_id` / `asc_key_p8`,
  内部加 `-allowProvisioningUpdates` 并传入认证参数;不传则由 Xcode 本机凭据处理。
- `signing_style: manual` 必须提供 `provisioning_profiles`(`bundle_id=specifier` 每行一个)。
- `dry_run: true` 只校验输入并生成 `ExportOptions.plist` 与 manifest,不调用 xcodebuild。
- 导出时 `PATH` 限制为系统工具,避免 Xcode 27 的 openrsync 与 Homebrew rsync 冲突。
- 输出:`ipa_path`、`export_options`、`manifest_path`。
