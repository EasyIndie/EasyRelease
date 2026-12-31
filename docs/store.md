# 商店检查与准备度工具

这三个工具都不修改商店、不上传、不创建 Play edit/commit:

## 1. `play-version`（只读 Play versionCode 查询）

```yaml
- uses: EasyIndie/EasyRelease/play-version@android-v0.5.0
  id: play_version
  with:
    package_name: com.example.app
    version_code: 10203
    service_account_json: ${{ secrets.GOOGLE_PLAY_SERVICE_ACCOUNT_JSON }}
  # outputs: exists=true|false, manifest_path
```

- `service_account_json` 支持原始 JSON 或 base64。
- 查询 `generatedApks/<versionCode>`:HTTP 200 → `exists=true`,404 → `exists=false`;
  其他错误一律失败,不把错误当不存在。
- 服务账号需要只读/发布权限;key 写入临时文件并在结束时删除。

## 2. `apple-store`（只读 App Store Connect 查询）

```yaml
- uses: EasyIndie/EasyRelease/apple-store@apple-v0.9.0
  with:
    mode: readiness          # builds 或 readiness
    bundle_id: com.example.app
    platforms: IOS,MAC_OS
    asc_key_id: ${{ secrets.APPLE_ASC_API_KEY_ID }}
    asc_issuer_id: ${{ secrets.APPLE_ASC_ISSUER_ID }}
    asc_key_p8: ${{ secrets.APPLE_ASC_API_KEY }}
```

- `mode: builds`:列出最近构建的 platform / marketing / build / processingState / uploaded /
  expired / expiration；可按 `version` / `build_number` 过滤，输出匹配的 `build_id` 与 `build_state`。
- `mode: readiness`:检查 `PREPARE_FOR_SUBMISSION` 版本是否缺审核联系人、build、本地化
  description/supportUrl;缺项时 exit 1。只输出缺项字段名,不打印联系人值。
- 只读,不 attach build、不提交审核、不改元数据或 availability。
- 输出 `manifest_path`(`apple-store-manifest.json`)与 `ok`。

## 3. `store-readiness`（离线元数据/图片校验）

```yaml
- uses: EasyIndie/EasyRelease/store-readiness@apple-v0.9.0
  with:
    play_dir: dist/play-metadata
    apple_dir: dist/apple-metadata
    locales: en-US,zh-CN
    play_screenshot_size: 1080x2400
    min_apple_screenshots: "3"
```

目录布局:

```text
play_dir/<locale>/
  title.txt  short_description.txt  full_description.txt
  images/icon.png                    # 512x512, ≤1MB
  images/featureGraphic.png          # 1024x500, ≤15MB
  images/phoneScreenshots/*.png
apple_dir/<locale>/
  name.txt description.txt keywords.txt support_url.txt
  # 可选 subtitle.txt promotional_text.txt release_notes.txt ...
  screenshots/*.png
```

- 校验文本长度上限、PNG 头/尺寸、图片大小、截图数量;不联网、不检查图片内容。
- Apple `min_apple_screenshots` 默认 0;提交前按项目需要显式设置。
- 输出 `store-readiness-manifest.json`;有错误时 exit 1。
- 它不代替真实商店后台校验(隐私政策、分级、Data safety、人工素材审核等)。
