# Apple 上传(IPA / PKG)

`apple-upload` 用 App Store Connect API Key 调用 `altool --validate-app` /
`--upload-app`,只处理已经签好名的 `.ipa` / `.pkg`,不做构建、签名或公证。

```yaml
- uses: EasyIndie/EasyRelease/apple-upload@apple-v0
  with:
    artifact: dist/MyApp.ipa        # .ipa 默认 platform=ios;.pkg 默认 osx
    asc_key_id: ${{ secrets.APPLE_ASC_API_KEY_ID }}
    asc_issuer_id: ${{ secrets.APPLE_ASC_ISSUER_ID }}
    asc_key_p8: ${{ secrets.APPLE_ASC_API_KEY }}
```

- `validate: true`(默认):先跑 `altool --validate-app`,再上传。
- `upload: false`:只验证,不上传。
- `dry_run: true`:只校验输入/产物并生成 manifest,不调用 Apple 服务,也不需要凭据。
- 密钥支持 PEM 或 base64;写入 `RUNNER_TEMP` 下的临时目录,结束时清理。
- 旧版 altool(不支持 `--api-key`)会自动回退到 `--apiKey` / `--apiIssuer`
  并把 p8 放到 `~/.appstoreconnect/private_keys/`。

> 生产环境请 pin 到实际发布后的不可变 tag 或 commit SHA,不要长期使用浮动别名。
>
> 输出:`artifact`、`platform`、`validated`、`uploaded`、`delivery_uuid`、`request_uuid`、
`manifest_path`(`apple-upload-manifest.json`)。`delivery_uuid` / `request_uuid` 从 altool 输出解析，
没有对应行时为空。

说明:
- `.pkg` 上传到 Mac App Store 时平台类型是 `osx`;`.ipa` 是 `ios`。
- 上传成功不代表已提交审核,也 **不等于** 构建已处理完成(仍需在 App Store Connect
  查询 processing/valid 状态)。
- App Store 上传方式以 Apple 当前文档为准(Xcode、altool、Transporter、Xcode Cloud);
  `altool` 仍可用于上传,但公证已不再接受 altool(必须 `notarytool`)。
