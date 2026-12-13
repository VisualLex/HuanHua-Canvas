# 幻画画布

幻画画布是一款在本机运行的无限画布。你可以把文本、图片、视频和音频放到同一张画布，用连线接入 ComfyUI 或 RunningHub，再把生成结果整理、比较或合成为视频。

[幻画画布官网](https://visuallex.github.io/HuanHua-Canvas/)

## 下载与安装

公开版本发布后，可在 [GitHub Releases](https://github.com/VisualLex/HuanHua-Canvas/releases) 的附件（Assets）中下载。

| 文件 | 怎么用 |
| --- | --- |
| `HuanhuaCanvas-Setup-<版本>.exe` | 双击运行安装程序，安装后从开始菜单打开幻画画布 |
| `HuanhuaCanvas-Portable-<版本>.zip` | 完整解压，再打开解压目录里的 `huanhua.exe` |
| macOS ARM64 DMG | 搭载 Apple 芯片的 Mac 使用。打开 DMG，将幻画拖入「应用程序」 |
| macOS x86_64 DMG | 搭载 Intel 处理器的 Mac 使用。打开 DMG，将幻画拖入「应用程序」 |
| `SHA256SUMS.txt` | 核对下载文件的 SHA-256 校验值 |

安装器在电脑缺少 WebView2 时会尝试联网准备该运行时。绿色版可直接从解压目录启动，需要电脑已具备 WebView2。

## 开始使用

新建画布后，可以拖入本机素材，或双击空白处添加节点。需要 ComfyUI、RunningHub 或在线模型时，在应用的「配置」中填写自己的服务地址和凭据。

Windows 桌面版的画布和配置保存在 `%APPDATA%\huanhua-canvas`。要完整备份，退出应用后复制这个目录。

## 交流群

使用中遇到问题，或想看看别人怎么用幻画，欢迎加入 QQ 群。群号：1108115227

<img src="docs/assets/qrcode_1797139915850.jpg" width="260" alt="幻画画布 QQ 交流群二维码，群号 1108115227">

[更新记录](CHANGELOG.md) · [第三方组件声明](THIRD_PARTY_NOTICES.md)
