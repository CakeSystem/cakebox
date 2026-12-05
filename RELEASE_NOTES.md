# CakeBox v0.1.17

## 本次升级内容

**广域网大体积 Stratum 提交有界整行聚合 + CompactV3 深度无损压缩**

- **有界 JSON 行聚合（最高 48 KiB）**：修复矿机接入侧在 `2 KiB` 读取缓冲与广域网 TCP MSS 分片下，将大体积 `mining.submit`（如 ~30 KB PRL 证明与 ~2.8 KB Equihash 解）切碎成多条不完整 `Frame::Data` 残片的问题；现在完整单行将精准聚合为单条 `Frame::Data` 送入编码器（普通短行零延迟直发，空闲内存自动回缩至 `2 KiB`，并在隧道断链续传与矿机断开时 100% 保留字节顺序）。
- **释放 CompactV3 与 HexPack 真实生产压缩比**：与 [HashCake v0.1.32](https://github.com/hashultra/hashcake/releases/tag/v0.1.32) 配合运行时，大体积 Base64 / Gzip 证明与多行并发请求均可完整命中 `CompactV3` / `CompactV2` / `HexPack`，将重度 PRL 场景上行隧道压缩比由约 3.8x–5.1x 大幅提升至 **11x–12x** 级别。
- **平滑滚动升级兼容**：向下完整兼容旧版服务端与 v1 / v2 内置字典，升级期间矿机不断链。

**配套升级建议**

- 配合中心服务端 [HashCake v0.1.32](https://github.com/hashultra/hashcake/releases/tag/v0.1.32) 使用（已升级至 v0.1.32 的服务端无需再次改动，仅更新矿场端 CakeBox 至 v0.1.17 即可生效）。

## 下载

| 平台 | 文件 |
|---|---|
| Windows x64 | `cakebox-0.1.17-windows.exe` |
| Linux amd64 | `cakebox-0.1.17-linux-amd64` |
| Linux arm64 | `cakebox-0.1.17-linux-arm64` |

## Windows 使用方法

1. 把下载的 exe 放到任意可写目录（例如 `D:\CakeBox`），不要放在 `C:\Program Files`。
2. 双击运行，保持窗口打开。首次启动会显示后台网址和一次性登录令牌。
3. 用浏览器打开该网址，输入一次性令牌设置管理员账号。
4. 在「令牌」页面粘贴 HashCake 签发的 `cakebox1.` 隧道加密令牌，即可完成接入。

## Linux 安装与更新

首次安装：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/hashultra/cakebox/main/install.sh) install
```

已有节点更新（支持在后台「更新日志」页在线一键更新）：

```bash
sudo bash /opt/cakebox/install.sh update
```

国内服务器可使用镜像入口（不带动作进入管理菜单）：

```bash
CAKEBOX_RELEASE_MIRROR_BASE=https://cdn.jsdmirror.com/gh/hashultra/cakebox@main bash <(curl -fsSL https://cdn.jsdmirror.com/gh/hashultra/cakebox@3ebf55609c495af7e2d9429ee4f3ecabece6d7ef/install.sh)
```

## 配套项目

- HashCake 服务端：https://github.com/hashultra/hashcake
