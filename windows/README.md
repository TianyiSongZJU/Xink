# Windows 版 Xink

Windows 原生 Oink 启动器，使用 C#、WinForms 和系统自带的 .NET Framework。它与 [macOS 版](../docs/macos.md) 共享 WebDAV 设备协议，每次点击都会重新发布本机地址、发现其他设备并调用原版 Oink 连接。整体介绍见 [项目首页](../README.md)。

## 运行环境

- Windows 10 或 Windows 11，提供 .NET Framework 4.x、WMI 和系统 C# 编译器。
- 已安装原版 Oink，包含 `oink.exe` 和 `oink-agent.exe`。默认路径为 `C:\Program Files\Oink`，启动器也会读取 Oink 的安装注册表项。
- 设备已在原版 Oink 中完成配对。
- 用于发布的本机地址来自在线的物理 Wi-Fi 网卡，当前仅接受 `10.192.0.0/16`。虚拟网卡、回环和其他网段不作为本机发布地址。读取到的其他设备记录不受这个网段限制。
- 自己的坚果云 WebDAV 账号和应用密码，所有设备访问同一目录。

无需 .NET SDK 或坚果云客户端。本实现已在 Oink 0.3.7 上验证。

## 构建、安装、配置

在仓库的 `windows` 目录打开 PowerShell，依次运行：

```powershell
.\build.ps1
.\test.ps1
.\install.ps1
.\configure.ps1
```

`configure.ps1` 交互读取自己的账号和应用密码，密码隐藏输入。账号和密码经当前 Windows 用户的 DPAPI 加密，保存在 `%LOCALAPPDATA%\Xink\credentials.dpapi`，不进入命令参数或源码。

构建产物为 `bin\Xink.exe`。安装器将程序放在 `%LOCALAPPDATA%\Xink`，创建桌面与开始菜单的 **Xink** 快捷方式。以后点击该快捷方式即可。重新安装保留已有凭据，更换账号时再次运行 `configure.ps1`。

## 每次点击的行为

1. 读取或首次生成 UUID，获取物理 Wi-Fi 上符合要求的 IPv4、设备名和当前 Unix 秒级时间。
2. 创建共享目录并覆盖本机 UUID 文件。HTTP 请求超时为 10 秒，发布最多尝试 3 次，等待间隔为 1 秒和 2 秒。
3. 仅在发布成功后执行 `PROPFIND Depth: 1`，读取其他 UUID 文件。跳过自身、损坏记录和非法 IPv4，不按记录年龄过滤。
4. 使用原版 CLI 检查后台；未就绪则调用 `oink.exe --autostart`。最多进行 4 次启动检查，每次间隔 500 ms，CLI 单次等待约 3 秒。后台未确认时才打开 Oink 主界面。此启动参数不会注册新的登录自启项。
5. 匹配已有 Oink 组成员的设备名，使用原版 `set_member_address` 更新 `IPv4:47470` 地址；其他地址交给 `query-address` 尝试发现。保留已有配对与信任关系，新设备仍需完成原版配对。
6. 读取一次原版连接状态，显示通知后退出。CLI 请求被受理不算连接成功，当前实现以原版组成员的在线状态和连接信息确认已有连接。

发布失败或读取其他设备失败时，仍会尝试启动本机 Oink。对端离线或连接失败不弹错误，本机 Oink 继续等待后来启动的设备。再次点击会重新执行完整流程；Xink 不在退出后轮询或安排后台任务。

## 通知

正常提示为主屏幕中央的浅色圆角卡片，不抢输入焦点，3 秒后自动关闭：

- 勾号表示已连接，时钟表示本机已就绪、等待其他设备，提醒图标表示已打开原版主界面以便检查。
- 设备区展示其他设备的名称、IPv4、平台和记录更新时间，时间转换为本地时间。
- 没有读取到对方记录时显示暂无记录；多条记录逐项列出，超过三项可滚动查看。

Windows 版当前没有 macOS 版的深色主题适配、相对时间或旧记录提醒。发布、凭据或原版启动异常仍使用系统错误提示，需点击确定关闭。

## 凭据、身份与诊断

安装目录仅允许当前用户和 SYSTEM 访问。DPAPI 凭据与 Windows 用户绑定，换电脑或用户后需要重新配置。

设备 UUID 保存在 `HKCU\Software\Xink\DeviceId`。升级、IP 变化和重新安装均复用该值；损坏时报告错误，不自动生成新身份。`last-run.json` 保存最近一次设备记录、发布、发现、启动和连接结果，不保存凭据。

手动读回本机 WebDAV 记录：

```powershell
& "$env:LOCALAPPDATA\Xink\Xink.exe" --verify
Get-Content "$env:LOCALAPPDATA\Xink\verification.json"
```

诊断文件包含设备名、UUID 和 IP，分享前请检查内容。

## 测试与源码

`test.ps1` 覆盖协议校验、发布后读取的顺序、两种设备启动顺序、离线容错和后台启动回退。它使用模拟 WebDAV，不需要配置凭据。

`integration-test.ps1` 需要已安装的 Xink 和已配置的凭据。它访问真实 WebDAV，创建临时随机 UUID 记录并在结束时清理自己的测试记录；如果原版 Oink 已连接 Mac，也会验证已有连接状态。

| 文件 | 用途 |
| --- | --- |
| `src/Xink.cs` | Windows 网络接口、DPAPI、设备协议、WebDAV、Oink 启动与连接 |
| `src/NotificationCard.cs` | 状态图标、对方设备信息和通知计时 |
| `src/IconResources.cs` | 图标资源辅助方法与系统图标刷新 |
| `build.ps1`、`make-icon.ps1` | 使用系统编译器构建 EXE 和多尺寸图标 |
| `install.ps1`、`configure.ps1` | 当前用户安装与隐藏输入凭据 |
| `tests/` | 协议测试、集成测试和开发用卡片预览 |

云朵 PNG 位于 `assets/xink.png`，图标嵌入程序。构建和运行状态文件不纳入版本控制。

## Oink 开机自启与卸载

安装器移除当前用户 `Run` 注册表项中的 Oink 登录入口，并将原值保存在安装目录的 `startup-backup.json`。原版 Oink Input Service 保留，它提供 Oink 的系统输入能力；Xink 不创建新服务或计划任务。

在 `windows` 目录运行：

```powershell
.\uninstall.ps1
```

也可运行安装目录中的 `uninstall.ps1`。它删除 Xink 程序、DPAPI 凭据、运行状态及桌面和开始菜单快捷方式，保留原版 Oink、源码、设备 UUID 和云端记录。

需要恢复安装时移除的 Oink 登录入口时：

```powershell
.\uninstall.ps1 -RestoreStartup
```
