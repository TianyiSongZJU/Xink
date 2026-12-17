# Xink

Xink 源于校园网中使用 Oink 时遇到的一个问题：Mac 和 Windows 都已联网，Oink 的自动发现却无法可靠地找到对方，需要手动输入 IP 才能连接。

校园网中的 IP 还可能随重新联网而变化。地址变化后，又要查找对方的新 IP，再到 Oink 中填写。Xink 用来减少这些重复操作。

Xink 是用 Swift 编写的 macOS Oink 启动器。每次启动，它先把本机地址发布到坚果云 WebDAV，再读取其他设备的记录，调用 Oink CLI 主动连接。任务结束后，Xink 自行退出，由原版 Oink 继续提供键鼠、剪贴板等服务。Xink 不常驻，不注册轮询、launchd 或定时任务，也不依赖坚果云客户端。应用使用 macOS 系统框架，不需要额外运行时。

本仓库提供 Mac 端实现。Windows 或其他 Mac 的启动器需使用下述对等协议，才能在不同启动顺序下交换地址。

## 使用前准备

- Apple Silicon Mac，macOS 14.2 或更新版本。
- 原版 Oink 已安装到 `/Applications/Oink.app`，并提供 `oink-agent` CLI。
- 已在 Oink 中完成设备配对，并授予其所需的辅助功能和输入监控权限。
- 可用的坚果云 WebDAV 账号和应用密码。参与发现的设备需要访问同一目录。
- 从源码构建时，需要 Xcode Command Line Tools。可通过 `xcode-select --install` 安装。

## 构建、安装与首次配置

在项目目录中运行：

```sh
./test.sh
./build.sh
ditto build.noindex/Xink.app /Applications/Xink.app
```

构建脚本生成 Apple Silicon 应用，并使用本地 ad-hoc 签名。该构建不是经过开发者签名和公证的分发包。

首次使用必须配置自己的坚果云凭据：

```sh
open /Applications/Xink.app --args --configure
```

在弹出的窗口中填写账号和应用密码。保存后，可按 Command + Space 搜索 **Xink**，也可将 `/Applications/Xink.app` 拖到 Dock。

更换凭据时使用同一配置命令。若 Xink 正在连接，先等待本次任务结束。重新编译会改变本地签名，系统可能要求重新批准钥匙串访问或重新配置凭据。

## 每次启动会做什么

1. 读取或首次生成本机 UUID，获取设备名称、当前 IPv4 和时间戳。
2. 确保 WebDAV 目录存在，先用 `PUT` 覆盖本机的 `<device_id>.json`。发布失败时，不继续读取其他设备。
3. 用一次 `PROPFIND Depth: 1` 枚举目录，每个其他设备文件最多读取一次。排除自身 UUID 和本机 IP，跳过损坏、格式不符或已消失的记录。
4. 复用已运行且服务就绪的原版 Oink；否则通过 LaunchServices 启动完整的 Oink.app。此路径保留 Oink 的权限身份和原生菜单栏，并用标准启动事件的后台标记避免打开主窗口。该标记仅用于本次启动，不注册开机自启。若发现旧版留下的独立 CLI 服务，会先停止它，再启动完整的 Oink.app。
5. 对设备记录快照中的地址调用 `query-address`。每轮等待 3 秒后检查状态，首次失败最多再试 3 轮。重试只使用内存中的记录，不重新请求 WebDAV；多个设备共用每轮的等待窗口。
6. 确认连接结果后，短暂显示状态并退出 Xink。

连接成功需要同时满足：对端在线且可达、连接地址和平台匹配，以及 Oink 服务健康、共享开启、权限与键鼠捕获正常。CLI 返回 `accepted` 或设备网络在线，均不能单独作为共享可用的依据。

没有其他设备在线时，原版 Oink 仍会运行，接受另一台设备稍后发起的连接。即使获取本机网络信息或访问 WebDAV 失败，Xink 也会尝试确保 Oink 启动，再显示具体问题。运行期间的就绪检查和连接重试均有次数及时间上限。

每次再次点击 Xink，都会重新获取本机 IP、覆盖自身记录并发现其他设备。

## 对等设备协议

目录固定为 `https://dav.jianguoyun.com/dav/xink/`。每台设备独立维护自己的 `<device_id>.json`，避免并发覆盖其他设备的记录。以下为虚构示例：

```json
{
  "device_id": "11111111-1111-4111-8111-111111111111",
  "hostname": "Example Mac",
  "platform": "macos",
  "ip": "192.0.2.10",
  "timestamp": 1797319903
}
```

- `device_id`：首次生成的 UUID，保存在 `~/Library/Application Support/Xink/device-id`，后续运行和升级复用。文件损坏时会报错，不会自动生成新的身份。文件名 UUID 必须与内容一致。
- `hostname`：设备名称。
- `platform`：只接受 `macos` 或 `windows`。
- `ip`：严格的四段 IPv4，不接受空白、前导零、端口、域名或命令字符。
- `timestamp`：Unix 秒级整数，表示该设备发布记录的时间。

本机地址优先取自活动的 Wi-Fi 或以太网接口，排除回环和自动分配的链路本地地址。校园网可能切换网段，因此当前协议不限定旧的 `10.192/16`。

Xink 不按时间戳筛除旧记录。记录超过 24 小时未更新时，只显示橙色“IP 可能已过期”提醒，仍尝试连接。若连接成功，提醒改为“记录较旧，本次连接已验证”。这样可以保留长时间运行、但未重新发布地址的设备。

## 状态卡片

原生磨砂圆角卡片显示设备名称、IP 和更新时间，适配系统深浅色。近期时间显示为“刚刚”“5 分钟前”或“3 小时前”；较早记录按本机日历显示“昨天晚上8点”等表达，跨年时保留年份。鼠标悬停可查看完整日期和时区。

| 状态 | 提示与退出行为 |
| --- | --- |
| 发布或连接中 | 显示本机发布状态或对端地址，不抢输入焦点 |
| 连接成功 | 显示“已连接 Windows / Mac”或连接数量，3 秒后关闭 |
| 暂无记录、对端离线或连接超时 | 显示中性的“本机已就绪”，等待其他设备连接，3 秒后关闭 |
| 鉴权、发布、权限或启动异常 | 显示具体原因，8 秒后关闭 |

状态卡片包含旧记录提醒和自动关闭进度条，底部高度随提示文字调整。

## 凭据与诊断

项目不附带 WebDAV 账号或应用密码。配置窗口将二者保存到 macOS 登录钥匙串，不使用明文配置文件。条目保留默认访问控制，并设置为仅在本机解锁时可读。

| 钥匙串字段 | 值 |
| --- | --- |
| 服务 | `com.songtianyi.xink.webdav` |
| 条目账号（内部标签） | `jgy@oink` |
| 名称 | `Xink · 坚果云 WebDAV` |

这些标识用于定位本机钥匙串条目，不是坚果云登录凭据。

需要排查问题时，可在终端中运行：

```sh
/Applications/Xink.app/Contents/MacOS/Xink --diagnose
```

此模式输出设备 ID、IP、更新时间、发现数量及结果，不输出账号和应用密码。分享诊断输出前，请自行检查其中的设备和网络信息。

## 源码与图标

| 文件 | 用途 |
| --- | --- |
| `Sources/Core.swift` | 设备协议、UUID、IPv4 与状态校验、时间表达 |
| `Sources/PeerDiscovery.swift` | 本机网络接口和 WebDAV 请求 |
| `Sources/Notice.swift` | 状态卡片布局与样式 |
| `Sources/main.swift` | 应用生命周期、钥匙串、Oink 启动与一次性连接流程 |
| `Tests/main.swift` | 协议、校验及相关回归检查 |

构建产物位于 `build.noindex/`，其中 `module-cache/` 仅为编译缓存，不会安装。Xink 不修改原版 Oink 的应用文件。

云朵图标基于原版 Oink 图标编辑，PNG 与 ICNS 分别保存在 `Assets/xink-cloud.png` 和 `Assets/xink-cloud.icns`，设计提示见 [Assets/icon-design.md](Assets/icon-design.md)。运行 `./make-icon.sh` 可重新生成标准与 Retina 尺寸的 ICNS；macOS 图标服务可能需要在正常用户环境中执行该脚本。

## Oink 开机自启

Xink 自身不注册登录项。若要用 Xink 作为启动入口，可通过原版接口关闭 Oink 开机自启，并检查状态：

```sh
/Applications/Oink.app/Contents/MacOS/oink-agent call set_launch_at_login '{"enabled":false}'
/Applications/Oink.app/Contents/MacOS/oink-agent call launch_at_login_status
```

关闭后的状态应为 `state: disabled`。需要恢复时，在 Oink 设置中开启即可。

## 卸载

等待本次 Xink 任务结束，在项目目录运行：

```sh
./uninstall.sh
```

脚本删除 `/Applications/Xink.app` 及其钥匙串凭据，保留原版 Oink、Oink 数据和项目源码。为便于重新安装后复用身份，也保留本机 `device-id` 与云端自身记录。若固定过 Dock 图标，可从 Dock 移除。

也可手动删除 Xink.app，并在“钥匙串访问”中删除服务名为 `com.songtianyi.xink.webdav` 的条目。卸载不会重新开启 Oink 自启。
