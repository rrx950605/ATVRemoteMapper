# Remote Mapper for Mac

用 Apple TV 的 Siri Remote 控制 Mac。滑动圆盘移动指针，轻触点击，沿外圈转动滚动页面。点按设备图就能编辑按键，也可以直接录制键盘组合键。

**[下载安装包 DMG](https://github.com/rrx950605/ATVRemoteMapper/releases/download/v0.2.0/ATVRemoteMapper-0.2.0-arm64.dmg)** · [中文说明书 PDF](https://github.com/rrx950605/ATVRemoteMapper/releases/download/v0.2.0/Remote-Mapper-Guide.pdf) · [下载源码 ZIP](https://github.com/rrx950605/ATVRemoteMapper/archive/refs/heads/main.zip)

适用 Apple 芯片 Mac，构建目标 macOS 14 或更新版本。建议使用银色圆盘款 Siri Remote。独立开发，非 Apple 官方产品。

## 可选：遥控器麦克风（实验版）

**只用按键、触控或 Xbox？** 跳到[快速开始](#快速开始)，不用安装 PacketLogger 或运行任何 `.pkg`。

麦克风仅适用于**第三代 USB-C Siri Remote**。按住侧边 Siri 键说话，松手停止，不支持免提。公开版尚未在全新系统上验证实机收音。

### 麦克风安装向导

> 安装需要管理员权限，会添加系统音频驱动和开机启动的后台服务，并短暂中断声音。任何应用打开此输入设备时（包括系统声音设置），服务会临时启用系统级蓝牙诊断，可能接触其他蓝牙设备的通信。请先阅读[隐私与后台服务说明](Microphone/README.txt)，只在信任的个人 Mac 上使用。

1. **下载 Apple 工具。** 打开 [Apple 开发者下载页](https://developer.apple.com/download/all/?q=Additional%20Tools%20for%20Xcode)，按提示登录 Apple 账户，搜索 `Additional Tools for Xcode`。下载适合系统的工具磁盘映像，不需要下载完整 Xcode。
2. **放好 PacketLogger。** 双击打开刚下载的 Apple 磁盘映像，在里面找到 `PacketLogger.app`，拖到访达的“应用程序”。在访达按 `Shift + Command + G`，输入 `/Applications/PacketLogger.app` 并回车，确认能找到它。只打开磁盘映像或把工具留在下载文件夹里不行。
3. **连接一只遥控器。** 打开“系统设置 → 蓝牙”。尚未配对时，靠近 Mac 同时按住返回和音量加约 5 秒，再点连接。已配对时按一下方向键唤醒，确认显示“已连接”。安装时只连接一只第三代遥控器。
4. **运行驱动安装向导。** 打开 [Remote Mapper 的 DMG](https://github.com/rrx950605/ATVRemoteMapper/releases/tag/v0.2.0)（不是 Apple 的工具磁盘映像）。将主程序拖入“应用程序”，再打开磁盘映像里的 `Optional-Microphone` 文件夹。双击 `Install-SiriRemoteMic.pkg`，按 macOS 安装器提示继续并授权，等待约一分钟。已有同名驱动时请勿覆盖。
5. **先试收音。** 在“系统设置 → 声音 → 输入”选择 `Siri Remote Mic`，按住遥控器侧边 Siri 键说话。看到输入电平随声音跳动，才表示收到了声音。试完关闭声音设置。
6. **再试语音输入。** 打开 Remote Mapper 并启动映射，将微信输入法的语音快捷键设为“长按 Fn 说话”。点进文本框，按住 Siri 键说话，松手结束。

**安装或试音失败？**

- **安装器报错：** 检查第 2 步的路径、第 3 步的连接状态，以及是否已有同名驱动。不要绕过系统签名检查。
- **有设备但电平不动：** 确认按住的是遥控器侧键，检查蓝牙连接和输入选择。仍无声时请切回原麦克风。
- **电平正常但没有文字：** 检查输入法的麦克风权限、长按 Fn 设置，以及主程序的辅助功能和输入监控权限。

**卸载或换遥控器：** 关闭使用该输入的应用，切回原麦克风，运行同一文件夹里的 `Remove-SiriRemoteMic.pkg`。仅退出主程序不会卸载后台服务。更换遥控器时，卸载后从第 3 步重新开始。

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
