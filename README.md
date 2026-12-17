# Xink

**两台电脑都已联网，共用一套键鼠却还得反复查 IP、手动填写地址。**

校园网里，Oink 的自动发现有时找不到另一台设备。重新联网后，IP 又可能变化，昨天填好的地址今天就失效了。开始工作前，还得去另一台电脑上查地址，再回到 Oink 中填写。设备明明就在手边，这套操作却要在每次地址变化后重来一遍。

Xink 将这些操作合并到一次启动中：发布本机最新 IP，读取其他设备的地址，再调用原版 Oink 连接。项目提供 **macOS 和 Windows 两个原生版本**，使用相同的对等协议。两端都通过 Xink 启动时，不必约定哪一台先开。

任务结束后 Xink 自动退出，原版 Oink 继续提供键鼠、剪贴板等服务。Xink 不常驻，不注册定时任务或持续轮询，也不依赖坚果云客户端。WebDAV 只交换设备地址，实际共享仍由 Oink 在设备间建立连接。

## 选择你的版本

| 平台 | 实现与要求 | 安装位置 | 详细说明 |
| --- | --- | --- | --- |
| macOS | Swift、系统框架；Apple Silicon，macOS 14.2 或更新版本 | `/Applications/Xink.app` | [macOS 使用说明](docs/macos.md) |
| Windows | C#、WinForms、系统 .NET Framework 4.x；Windows 10 / 11 | `%LOCALAPPDATA%\Xink` | [Windows 使用说明](windows/README.md) |

两端都需要先安装原版 Oink、完成设备配对，并配置自己的坚果云 WebDAV 账号与应用密码。参与发现的设备必须访问同一个 WebDAV 目录，也需要能够通过 Oink 建立网络连接。Xink 保留原版配对和信任关系，新设备仍需完成配对。

## 构建、安装与首次配置

### macOS

在仓库根目录执行，需要 Xcode Command Line Tools：

```sh
./test.sh
./build.sh
ditto build.noindex/Xink.app /Applications/Xink.app
open /Applications/Xink.app --args --configure
```

在配置窗口输入自己的坚果云账号和应用密码。完成后，可用 Command + Space 搜索 **Xink**，或将应用拖入 Dock。

构建脚本生成 Apple Silicon 应用，使用本地 ad-hoc 签名，不是经过开发者签名和公证的分发包。更换凭据时使用同一配置命令；重新编译后，系统可能要求重新批准钥匙串访问或配置凭据。权限、签名和卸载细节见 [macOS 使用说明](docs/macos.md)。

### Windows

在 PowerShell 中进入仓库的 `windows` 目录：

```powershell
cd windows
.\build.ps1
.\test.ps1
.\install.ps1
.\configure.ps1
```

配置脚本读取账号和应用密码，密码隐藏输入。安装完成后，点击桌面快捷方式，或在开始菜单搜索 **Xink** 启动。构建使用系统自带的 C# 编译器，不需要额外安装 .NET SDK。重新运行 `install.ps1` 会保留已有凭据。

本版本默认从 `C:\Program Files\Oink` 启动原版 Oink，也会读取其安装注册表项。Windows 的网络范围、系统输入服务及卸载选项见 [Windows 使用说明](windows/README.md)。

## 每次启动会做什么

1. 读取或首次生成本机 UUID，获取设备名称、当前 IPv4 和时间戳。
2. 创建共享目录，用 `PUT` 覆盖本机的 `<device_id>.json`。只有发布成功后才继续读取其他设备。
3. 用一次 `PROPFIND Depth: 1` 枚举目录，读取其他设备的记录，排除自身，跳过损坏、格式不符或已消失的文件。
4. 复用原版 Oink 后台；未就绪时，使用当前平台的原生方式启动它。
5. 对读取到的地址调用原版 Oink 接口尝试连接，检查结果，短暂显示状态后退出 Xink。

发布、就绪检查和连接尝试都有时间或次数上限。对方暂未启动或连接失败时，本机 Oink 仍会运行，接受另一台设备稍后发起的连接。获取本机地址或向 WebDAV 发布失败时，Xink 也会尝试启动 Oink，并提示具体问题。

再次点击 Xink，会重新发布地址并读取其他设备的记录。本次任务结束后，Xink 不会定时访问 WebDAV。

两端分别使用原生方式集成 Oink。macOS 通过 LaunchServices 启动完整应用，检查共享、权限和输入捕获状态。Windows 使用 `--autostart` 后台启动，通过原版组成员状态和连接信息确认已有连接；未能确认后台就绪时，才打开主界面。具体检查和重试方式见各端说明。CLI 返回 `accepted` 本身不表示已连接。

## 对等设备协议

共享目录固定为 `https://dav.jianguoyun.com/dav/xink/`。每台设备只维护自己的 `<device_id>.json`，不会覆盖另一台设备的记录。以下为虚构示例：

```json
{
  "device_id": "11111111-1111-4111-8111-111111111111",
  "hostname": "Example Mac",
  "platform": "macos",
  "ip": "192.0.2.10",
  "timestamp": 1797319903
}
```

| 字段 | 含义 |
| --- | --- |
| `device_id` | 首次生成后持久复用的 UUID，必须与文件名一致 |
| `hostname` | 设备名称 |
| `platform` | `macos` 或 `windows` |
| `ip` | 严格的四段十进制 IPv4 |
| `timestamp` | 本次发布的 Unix 秒级整数时间戳 |

JSON 使用 UTF-8。IPv4 不接受空白、前导零、端口、域名或命令字符。**记录不会因时间较旧而被过滤**，避免排除一直运行、却没有重新发布地址的设备。

两端选择本机地址的方式不同。macOS 使用活动的 Wi-Fi 或以太网接口；Windows 当前只发布物理 Wi-Fi 上 `10.192.0.0/16` 内的 IPv4，排除虚拟网卡。共享协议及其他设备的记录校验不受这一网段限制。

| 本机身份存储 | 位置 |
| --- | --- |
| macOS | `~/Library/Application Support/Xink/device-id` |
| Windows | `HKCU\Software\Xink\DeviceId` |

设备身份在升级和重新安装后复用，损坏时报告问题，不自动生成新的身份。

## 状态卡片

两端的通知都展示对方设备名称、IP 和记录更新时间，并用状态图标区分已连接、等待连接或需要检查。没有读取到对方记录时显示暂无记录。正常的连接成功或本机就绪提示均在 **3 秒后自动关闭**，不要求点击确定。

| 细节 | macOS | Windows |
| --- | --- | --- |
| 卡片外观 | 原生磨砂圆角，随系统深浅色变化 | 主屏幕中央的浅色圆角卡片 |
| 更新时间 | 相对时间；悬停可查看完整日期和时区 | 本地时间，精确到秒 |
| 较旧记录 | 超过 24 小时提醒，但仍尝试连接 | 显示原始记录时间，不按年龄过滤 |
| 对方离线或连接超时 | 中性提示本机已就绪，3 秒后关闭 | 中性提示本机已就绪，3 秒后关闭 |
| 发布、凭据或启动异常 | 显示具体原因，8 秒后关闭 | 系统错误提示，需点击确定 |

连接状态来自各端对原版 Oink 的检查。更新时间表示设备发布这条地址记录的时间，不代表对方刚刚上线。

## 凭据、诊断与卸载

仓库不附带 WebDAV 账号或应用密码，也不提交设备身份、运行记录或构建产物。

| 项目 | macOS | Windows |
| --- | --- | --- |
| 凭据保护 | macOS 登录钥匙串 | 当前 Windows 用户的 DPAPI 加密 |
| 更换凭据 | `open /Applications/Xink.app --args --configure` | 在 `windows` 目录运行 `.\configure.ps1` |
| 诊断 | `/Applications/Xink.app/Contents/MacOS/Xink --diagnose` | 安装目录的 `last-run.json`；`Xink.exe --verify` 手动读回后查看 `verification.json` |
| 卸载 | 在仓库根目录运行 `./uninstall.sh` | 在 `windows` 目录运行 `.\uninstall.ps1` |

卸载会删除 Xink 应用与凭据，保留原版 Oink、本机 UUID 和云端记录，便于重新安装后复用身份。诊断信息包含设备名和网络地址，分享前请自行检查。

Xink 自身不注册开机自启。Mac 端可通过原版接口关闭 Oink 登录项；Windows 安装器会备份并移除当前用户 `Run` 中的 Oink 登录入口，保留原版必需的 Oink Input Service。关闭及恢复方式见各端说明。

## 源码与图标

| 路径 | 用途 |
| --- | --- |
| `Sources/`、`Tests/` | macOS 原生实现与测试 |
| `build.sh`、`test.sh`、`uninstall.sh` | macOS 构建、测试与卸载 |
| `windows/src/`、`windows/tests/` | Windows 原生实现与测试 |
| `windows/*.ps1` | Windows 构建、配置、安装、测试与卸载 |
| `Assets/` | macOS 云朵图标和设计说明 |
| `windows/assets/` | Windows 图标源文件 |

两端使用系统原生能力，不修改原版 Oink 的应用文件。macOS 构建产物位于 `build.noindex/`，Windows 构建产物位于 `windows/bin/`，均不纳入版本控制。

云朵图标基于原版 Oink 图标编辑，设计提示见 [Assets/icon-design.md](Assets/icon-design.md)。各端的图标生成和开发测试方式见 [macOS 使用说明](docs/macos.md) 与 [Windows 使用说明](windows/README.md)。
