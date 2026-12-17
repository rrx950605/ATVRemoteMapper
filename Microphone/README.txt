Remote Mapper 0.2.0 | Siri Remote Mic 实验版
仅需触控、手柄或快捷键？只安装主程序，不要运行任何 pkg。

使用条件
Apple 芯片，macOS 14+；仅检测第三代 USB-C Siri Remote。不是免提麦克风。
自用版本已验证按住说话，本公开测试版调整了蓝牙诊断选项，尚未验证全新安装实机收音。系统更新可能导致无声。
先从 https://developer.apple.com/download/all/ 下载 Additional Tools for Xcode，
将 Apple 的 PacketLogger.app 放入 /Applications（开发时使用 26.0）。本包不分发 Apple 工具。
在蓝牙设置配对并唤醒一只遥控器。已有同名驱动请勿覆盖。

安装前须知
可选组件会以管理员权限安装系统音频插件和开机启动的后台服务，重启音频会短暂中断声音。
任何应用打开 Siri Remote Mic（包括声音设置）时，服务会临时开启系统级蓝牙诊断，
此时可能接触其他蓝牙设备的通信。仅在信任的个人 Mac 上使用，避免同时处理敏感信息。
临时缓冲仅在本机处理，按配对地址筛选声音，不上传；客户端关闭后服务停止跟踪并尝试恢复设置。
退出主程序不会移除服务。不要让应用一直打开这个输入设备。语音识别由你选择的输入法完成。

1. 阅读上述说明并同意后，双击 Install-SiriRemoteMic.pkg，输入管理员密码，等待约一分钟。
2. 在系统设置 > 声音 > 输入中选择 Siri Remote Mic。按住遥控器侧边 Siri 键说话，检查输入电平。
3. 先确认有电平，再将微信输入法设置为长按 Fn 说话，打开映射，点击文本框，按住 Siri 说话，松开结束。
4. 无声时先检查遥控器连接、输入设备和使用应用的麦克风权限。仍失败请切回原来的麦克风并卸载。
5. 更换遥控器或卸载：关闭使用该输入的应用，切换回原输入，运行 Remove-SiriRemoteMic.pkg。
该卸载程序仅处理本公开组件。普通映射可继续使用。请保留卸载包。

主程序 MIT；独立麦克风组件基于 HOLODATA-COM/SiriRemoteForge 和 BlackHole，GPLv3；Opus 另见许可。
对应源码、构建脚本及授权文件见同一下载页的 Microphone-Source-0.2.0.zip。
https://github.com/rrx950605/ATVRemoteMapper/releases/tag/v0.2.0
