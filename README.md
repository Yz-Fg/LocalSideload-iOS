# LocalSideload 手机端（配对码）

电脑侧载工具 `LocalSideload` 的手机配套 App。打开后主页面与电脑版一样是「选择手机」，
右上角 **查看配对码**：把手机显示的 6 位码填到电脑端「网络模式 → 进行配对」，
两端即可配对；也可以把电脑显示的码填到手机上，效果相同。

## 它能做什么、不能做什么

- 能：显示配对码、扫描同一 WiFi 里的电脑、输入对方配对码完成配对、记住已配对电脑、查看在线状态。
- **不能**：在自己手机上安装 IPA。免费 Apple 开发者证书签出的 App 没有权限安装其他 App，
  这是 iOS 系统限制（需要企业证书 / 越狱 / TestFlight 才能换一种方式分发）。
  真正的签名与安装始终在电脑端完成，配对码只用来确认两端是同一用户。

## 配对流程

1. 电脑：运行 `LocalSideload` → 进入「网络模式」→ 首页右上角「进行配对」，
   窗口里能看到电脑的 6 位码。
2. 手机：打开本 App → 右上角「查看配对码」→ 输入电脑的 IP 和 6 位码 → 配对。
   或者反过来：把手机显示的码填进电脑的配对窗口。
3. 配对成功后，在电脑端设备列表里双击手机进入，后续按钮与连线模式完全一样，
   只是传输走局域网。首次需要在连线模式用数据线给手机开启「通过 Wi-Fi 同步」。

## 下载 IPA

仓库 Actions 每次推送都会构建一个 **unsigned IPA**，在本次工作流的 Artifacts 里，
或 Release `latest` 里。未签名的 IPA 需要用你自己的电脑端 `LocalSideload`
（签名安装页）签上你的免费开发者证书后装到手机。

## 自己构建

```bash
brew install xcodegen
xcodegen generate
xcodebuild -project LocalSideloadPhone.xcodeproj -scheme LocalSideloadPhone \
  -configuration Release -sdk iphoneos -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
mkdir -p Payload && cp -R build/Build/Products/Release-iphoneos/LocalSideloadPhone.app Payload/
zip -qry LocalSideloadPhone-unsigned.ipa Payload
```

需要 macOS + Xcode 14+（SwiftUI / Network.framework，iOS 16+）。
