# Google Play 发布 / 商店详情 action

这些 action 只用 Google Play Android Publisher API（Ruby 标准库，无 fastlane 依赖），不构建、不保存凭证。

## 前置权限

在 Play Console → 用户和权限中给项目专用服务账号授权：

- `查看应用信息（只读）`
- `将应用发布到测试轨道`（上传 AAB 到 internal/alpha/beta）
- `管理测试轨道和修改测试人员列表`（如需维护测试人员列表）
- `管理商店发布`（更新 listing/icon/feature/screenshots）
- 若应用尚无正式版，还可能需要 `修改和删除草稿应用`

注意：Android Publisher API 不支持 Play Console UI 的“电子邮件列表”测试人员（只支持 Google Groups）；
App content 表单（Data Safety / 内容分级 / 目标受众 / 前台服务声明）也无完整 API，仍需在 Console 人工完成。

## `play-auth-check`

```yaml
- uses: EasyIndie/EasyRelease/play-auth-check@play-v0.1.0
  with:
    package_name: com.example.app
    service_account_json: ${{ secrets.GOOGLE_PLAY_SERVICE_ACCOUNT_JSON }}
```

## `play-publish`

```yaml
- uses: EasyIndie/EasyRelease/play-publish@play-v0.1.0
  with:
    package_name: com.example.app
    aab: dist/MyApp.aab
    track: internal
    release_status: completed
    release_notes: "首次内部测试"
    release_notes_language: zh-CN
    service_account_json: ${{ secrets.GOOGLE_PLAY_SERVICE_ACCOUNT_JSON }}
```

## `play-store-listing`

`play_dir` 使用 fastlane metadata 布局（`<play_dir>/<locale>/{title,short_description,full_description}.txt` + `images/{icon,featureGraphic,tvBanner}.png` + `images/phoneScreenshots/*.png`），
也可显式传 `title_file` / `short_description_file` / `full_description_file` 和图片路径。

```yaml
- uses: EasyIndie/EasyRelease/play-store-listing@play-v0.1.0
  with:
    package_name: com.example.app
    language: zh-CN
    play_dir: store/play
    service_account_json: ${{ secrets.GOOGLE_PLAY_SERVICE_ACCOUNT_JSON }}
```

尺寸约束：icon 512×512、featureGraphic 1024×500、tvBanner 1280×720；手机截图/平板/TV 截图按 Play 规则校验。
