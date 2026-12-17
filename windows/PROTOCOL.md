# 共享设备协议

macOS 与 Windows 的协议以[项目首页](../README.md#对等设备协议)为准。

共享目录为 `https://dav.jianguoyun.com/dav/xink/`，每台设备只覆盖自己的 `<device_id>.json`。标准 UUID 必须与文件名匹配，JSON 包含 `device_id`、`hostname`、`platform`、`ip`、`timestamp`。平台值为 `windows` 或 `macos`，IPv4 使用四段十进制，时间为 Unix 秒级整数。内容使用 UTF-8 无 BOM。

每次点击先发布自身，发布成功后再列出、读取其他设备，随后启动原版 Oink 并尝试连接。记录不按年龄过滤。UUID 的存储位置、本机地址选择和原版连接接口由各端实现决定，见各自使用说明。
