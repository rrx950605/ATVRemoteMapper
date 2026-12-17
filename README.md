# Remote Mapper for Mac

用 Apple TV 的 Siri Remote 控制 Mac。滑动圆盘移动指针，轻触点击，沿外圈转动滚动页面。点按设备图就能编辑按键，也可以直接录制键盘组合键。

**[下载安装包 DMG](https://github.com/rrx950605/ATVRemoteMapper/releases/download/v0.2.0/ATVRemoteMapper-0.2.0-arm64.dmg)** · [中文说明书 PDF](https://github.com/rrx950605/ATVRemoteMapper/releases/download/v0.2.0/Remote-Mapper-Guide.pdf) · [下载源码 ZIP](https://github.com/rrx950605/ATVRemoteMapper/archive/refs/heads/main.zip)

适用 Apple 芯片 Mac，构建目标 macOS 14 或更新版本。建议使用银色圆盘款 Siri Remote。独立开发，非 Apple 官方产品。

## 可选：遥控器麦克风（实验版）

仅第三代 USB-C Siri Remote，需另装 Apple PacketLogger 至 /Applications。DMG 内 Optional-Microphone 文件夹含安装与卸载包。使用前请读[安装、诊断范围及卸载说明](Microphone/README.txt)。需要管理员权限；使用此输入时后台服务临时启用系统级蓝牙诊断，可能接触其他设备通信。按住 Siri 才有声音，不支持免提。新打包版尚未在干净系统上验证实机收音。只用按键、触控或 Xbox 无需安装此组件。

![首次授权前的控制中心](docs/06.png)

## 快速开始

1. 打开 DMG，把应用拖入“应用程序”。只启动一个副本。
2. 打开 Mac 蓝牙设置，靠近 Mac 同时按住返回和音量加约 5 秒，在设备列表连接遥控器。此时不能同时控制原 Apple TV。
3. 允许输入监控（读取按键）和辅助功能（模拟输入），按系统提示重新打开应用。
4. 选择“Apple TV 遥控器 → 按键映射”，点选按键和手势，选好动作后保存配置。

![按键和手势编辑](docs/07.png)

## 从源码构建

在 Apple 芯片 Mac 上安装完整 Xcode（建议 26 或更新版本），使用其 Swift 工具链：

```sh
git clone https://github.com/rrx950605/ATVRemoteMapper.git
cd ATVRemoteMapper
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test
./package-local.sh
```

输出为 `.build/local/ATVRemoteMapper.app`，使用本地临时签名，无需开发者证书。运行前退出已安装版。二者使用同一配置目录，签名变化后可能需要重新授权。正式安装请使用上面的已公证 DMG。

本仓库的 `main` 包含 0.2.0 公开版源码。早期标签 `v0.1.1` 创建于源码公开之前，该标签自动生成的 Source code 压缩包不含完整工程。

## 兼容性与隐私

- 触摸功能依赖 macOS 私有框架 MultitouchSupport，系统更新可能影响兼容性。HDMI-CEC 取决于硬件与连接方式。
- Xbox 手柄映射默认关闭。公开版不附带 ADB，网络切源选项未开放。
- 配置保存在 `~/Library/Application Support/ATVRemoteMapper/config.json`。快捷密码默认未绑定，设置后保存在本机钥匙串。请勿在共享设备启用，提交问题时请隐去本机路径、设备标识及个人信息。

## 许可

主程序 [MIT](LICENSE)。独立的 Microphone 组件按 [GPLv3](Microphone/LICENSE) 分发，见[来源与构建](Microphone/BUILD.md)。Apple、Xbox 等商标归各自权利人所有。
