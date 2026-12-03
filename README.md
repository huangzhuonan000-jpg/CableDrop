# 直传 · CableDrop

CableDrop is a Mac menu bar app that sends videos and photos straight to your iPhone’s Photos library. AirDrop can be slow with large files, and Finder’s File Sharing can leave you wondering where a file went. Drop a file on CableDrop and it travels over your USB cable through the macOS `usbmuxd` service, arriving in Photos › Recently Saved without leaving your devices. You can build and install both apps with Xcode and a free Apple ID. [English guide](README.en.md)

一根数据线，把 Mac 上的视频和图片直接送进 iPhone 相册。

[![下载最新源码](https://img.shields.io/badge/%E4%B8%8B%E8%BD%BD-%E6%9C%80%E6%96%B0%E6%BA%90%E7%A0%81%20ZIP-0071E3?style=for-the-badge&logo=github)](https://github.com/huangzhuonan000-jpg/CableDrop/archive/refs/heads/main.zip) [![CI](https://github.com/huangzhuonan000-jpg/CableDrop/actions/workflows/ci.yml/badge.svg)](https://github.com/huangzhuonan000-jpg/CableDrop/actions/workflows/ci.yml)

> **为什么没有现成的安装包？** 不通过 App Store 的 iPhone App，必须用你自己的 Apple ID 签名才能装到手机上。所以 CableDrop 提供源码和一键脚本，全程双击即可，不用写代码，约 10 分钟。

## 3 步快速上手

1. **准备**：在 Mac 上安装 Xcode 并登录你的 Apple ID（免费账号即可），点上方按钮下载源码并解压。
2. **装到 iPhone**：用数据线连上 iPhone 并解锁，依次双击 `scripts` 里的 `setup.command` 和 `install-iphone.command`；然后在手机的 **设置 › 通用 › VPN 与设备管理** 里信任自己的开发者账户。
3. **开始传**：双击 `build-mac.command`，打开 `dist` 里的 **CableDrop.app**，把视频拖到菜单栏图标上，在 iPhone 的 **照片 › 最近存储** 里就能看到。

遇到问题，看下面的[详细安装步骤](#安装与首次使用)和[常见问题](#常见问题)。

## 截图

<img src="docs/images/mac-light-zh.png" width="315" alt="浅色 Mac 面板正在向 iPhone 发送 Demo Motion.mp4，显示进度、速度和剩余时间"> <img src="docs/images/iphone-zh.png" width="200" alt="iPhone 接收页显示已存入照片，以及两条演示记录">

左图是菜单栏面板，右图是 iPhone 模拟器收到演示文件后的页面。[深色英文面板](docs/images/mac-dark-en.png) · [英文接收页](docs/images/iphone-en.png)

## 为什么做

隔空投送大视频时，可能要等很久，偶尔还得从头再来。用访达的「文件共享」拖入文件，有时看不出是否开始，传完还要到对应的 App 里找。直传把这件事缩短为两个动作：在 Mac 上拖入，在 iPhone「照片」里打开。

## 特点

- **有线传输。** iPhone 16 Pro 在协商为 USB 3、10 Gb/s 的连接上，单路实测约 210 MB/s，2 GB 约 10 秒。照片导入另计。[测速条件与对照](docs/BENCHMARK.md)
- **直接存入照片。** iPhone 只申请「仅添加」权限，无需读取相册里已有的照片。
- **拖放和排队。** 把一个或多个文件拖到菜单栏图标，面板显示发送进度、即时速度、剩余时间和最近记录。
- **可以拔线再续传。** 手机保留已经收到的字节，完整文件通过 SHA-256 校验后才写入照片。完成回执用于核对重试。
- **兼容素材可自动转封装。** MKV、WebM 等容器中的音视频轨道若兼容 MP4，直传用 ffmpeg 原样复制轨道，免去重新编码。
- **在本机使用免费 Apple ID。** 自己签名安装，Mac 可提醒到期，并在接线、解锁后自动尝试续签。

## 工作原理

```mermaid
flowchart LR
    A["Mac 菜单栏或命令行"] --> B["计算 SHA-256"]
    B -->|"usbmuxd · USB 数据线"| C["iPhone 暂存并校验"]
    C -->|"PhotoKit · 仅添加"| D["照片 › 最近存储"]
    C -->|"已收字节数或完成回执"| A
```

Mac 通过系统 USB 服务找到手机。两端用固定服务名和版本号握手，手机回报已有的字节数。Mac 从该位置发送，收到手机的保存回执后才将文件移到「最近发送」。[协议细节](docs/PROTOCOL.md)

## 系统要求

- Mac 端运行目标为 macOS 14 或更高版本。**从源码安装**还需要能运行完整 Xcode 26 或更新版本的 Mac，以及 Xcode 的 iOS 平台组件。选择支持你手机系统的 Xcode 版本。[Apple 的 Xcode 兼容表](https://developer.apple.com/xcode/system-requirements)
- 一部运行 iOS 17 或更高版本的 iPhone，一根支持数据传输的 USB 数据线，以及一个能在 Xcode 中登录的 Apple ID。免费个人团队即可。
- ffmpeg 和 ffprobe 仅用于转封装。发送常见的 MP4、MOV、JPEG 和 PNG 可以直接开始。

## 安装与首次使用

1. **安装并打开 Xcode。** 从 Mac App Store 安装 Xcode，首次打开时按提示安装组件，包含 iOS 平台。打开 **Xcode › 设置 › 账户（Apple Accounts）**，登录自己的 Apple ID。选中个人团队，在「管理证书」中查看 **Apple Development** 证书。如果没有，点左下角的加号创建一个。
2. **下载并解压源码。** 在本项目的 GitHub 页面点绿色 **Code › Download ZIP**。双击 ZIP，把解压后的整个文件夹移到准备长期保留的位置，例如「文稿」。打开里面的 `scripts` 文件夹。
3. **双击 `setup.command`。** 终端会打开并查找本机证书。若列出多个团队，输入序号并按回车。看到「配置完成」后继续。脚本把团队和 App 编号前缀写进本地 `Config/Local.xcconfig`。
4. **插线并解锁 iPhone。** 手机弹出「要信任此电脑吗」时，点「信任」并输入设备密码。第一次配对可能需要片刻。
5. **双击 `install-iphone.command` 安装到 iPhone。** 有多部手机时，选择本次要安装的那一部。保持手机解锁，等终端显示「安装完成」。
6. **第一次打开手机端。** 在主屏幕轻点「直传」。若提示开发者不受信任，到 **设置 › 通用 › VPN 与设备管理**，选中自己的开发者账户，按提示信任。若提示需要开发者模式，到 **设置 › 隐私与安全性 › 开发者模式** 开启，按提示重启并确认，再打开直传。[Apple 开发者模式说明](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)
7. **双击 `build-mac.command` 构建 Mac 端。** 完成后回到源码文件夹，打开 `dist`，双击 **CableDrop.app（直传）**。菜单栏会出现手机图标。保持 iPhone 上的直传打开，将一张小图片拖到图标上；第一次接收时在 iPhone 上允许「仅添加照片」。看到保存完成后，打开 **照片 › 最近存储**。

如果 macOS 拦住下载的脚本，先核对下载来源，再在 **系统设置 › 隐私与安全性** 中允许打开这次选择的项目。若终端提示正在使用 Command Line Tools 而找不到 iOS 平台，在 **Xcode › 设置 › 位置 › Command Line Tools** 选择刚安装的完整 Xcode。

## 日常使用

- **拖放文件。** 可拖到菜单栏图标或已展开的面板。等开始传输再看速度和剩余时间。中途断线时，重新插入同一部手机并打开直传。若文件报错，解决提示的问题后点「重试」。
- **切换手机。** 多部 iPhone 同时接线时，点面板设备卡片的选择按钮。名称相同时，可用菜单里显示的编号末几位区分。直传会记住选择。已绑定到一部手机的队列项会等待那部手机。
- **从其他 App 或快捷指令发送。** 访达中右键选「打开方式 › 直传」。任何 App、脚本或快捷指令也可以执行 `open -b <Mac 端编号> <文件>`。把尖括号部分换成真实值，路径有空格时用引号包住。从源码根目录可复制以下两行使用，最后一个参数改成自己的文件路径。

  ```sh
  mac_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' dist/CableDrop.app/Contents/Info.plist)
  open -b "$mac_id" "Demo Motion.mp4"
  ```

- **命令行。** 构建 Mac 端后，在源码根目录运行 `mac/.build/release/cabledrop devices` 列出 USB 手机。`mac/.build/release/cabledrop send "Demo Motion.mp4"` 可发送文件。有多部手机时，在命令中加 `--device <设备编号>`。
- **配置编号或 ffmpeg。** 高级用户可在 `Config/Local.xcconfig` 编辑 `CABLEDROP_BUNDLE_PREFIX`，然后重新构建两端。仓库默认使用 `com.example.cabledrop` 占位，setup 会生成 `io.github.cabledrop.<小写团队编号>`。Mac 和 iPhone 的编号分别以 `.mac` 和 `.ios` 结尾。Mac 设置中可以选 ffmpeg 可执行文件。自动查找依次检查 PATH、`/opt/homebrew/bin`、`/usr/local/bin` 和 `~/bin`，并查找配套的 ffprobe。

## 7 天续期

免费个人团队的描述文件从签发起有效 7 天。iPhone 会把实际到期日告诉 Mac。允许 Mac 通知，即可收到到期提醒。到期前 48 小时内，Mac 端运行、选中的手机已接线并解锁、当前无传输时，直传会调用 Xcode 尝试重新签名并安装同一编号的手机端。Xcode 需要保持登录，并可连接 Apple 的签名服务。[Apple 个人团队说明](https://developer.apple.com/help/account/basics/about-your-developer-account)

保留源码文件夹和 `Config/Local.xcconfig`。若移动了源码或把 Mac App 拖进「应用程序」，可在 **设置 › iPhone 端有效期 › 选择源码文件夹** 重新指定位置。也可点「立即续期」。如果 Apple 仍返回同一到期日，面板会如实显示；到期后仍可双击安装脚本为同一部手机重装。更改 App 编号会被 iPhone 视为另一款 App，免费账号的安装名额有限。

## 常见问题

| 遇到的情况 | 怎么处理 |
| --- | --- |
| iPhone 提示「不受信任的开发者」 | 到「设置 › 通用 › VPN 与设备管理」，找到自己的开发者账户并信任，再打开直传。电脑信任提示需要在插线时另行确认。 |
| 找不到开发者模式开关 | 先把手机接到 Mac 并完成配对，在 Xcode 的设备窗口确认手机出现，再去「设置 › 隐私与安全性」开启。重启后按提示确认。 |
| 提示传完，在图库里找不到 | 打开「照片 › 最近存储」。若系统版本没有这个集合，在「最近项目」或图库按最近添加排序。按拍摄日期浏览时，旧照片可能出现在很早的位置。 |
| 传输慢 | 先检查手机、线、Mac 接口和扩展坞是否都支持 USB 3。看面板报告的协商速度。标称能快充的线也可能只传 USB 2；可直接接 Mac 对照。 |
| 相册不认 MKV、WebM 或某个 MP4 | 如提示缺少工具，可用 Homebrew 运行 `brew install ffmpeg`。若轨道无法直接装入 MP4，或照片仍拒绝导入，先将视频转码成 H.264 或 HEVC，再发送。改后缀不会改变编码。 |
| 同时连接多部 iPhone | 在面板中选接收手机；安装脚本会列出有线 iPhone 供选择，并记住上次成功安装的设备。命令行用 `devices` 查看编号。 |

## 已知限制

接收时请尽量让 iPhone 保持解锁，并将直传留在前台。系统可能暂停后台任务。照片导入耗时取决于文件、编码和可用空间，手机需要空间暂存完整文件。普通传输一次处理一个文件，并行模式仅供测速。若系统在写入照片时中断且结果不明，直传会暂停同一文件的重复导入，请先在「最近存储」核对。

## 隐私说明

文件传输完全在本地完成。Mac 只通过系统 USB 服务连接手机，iPhone 只监听回环地址。直传不连接互联网，没有统计、埋点或远程日志。照片权限只申请「仅添加」，接收记录和缩略图来自本次收到的文件。Mac 队列、文件名、设备选择和到期日保存在本机。安装和续签时，Xcode 会单独联系 Apple。

## 免责声明

直传是独立开源项目，与 Apple 无关，供个人使用。项目以源码提供，不上架 App Store。请自行构建，使用自己的设备和开发账户。

## 许可证

MIT，© 2026 CableDrop contributors。[许可证全文](LICENSE)
