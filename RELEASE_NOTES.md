# CakeBox v0.1.15

## 本次升级内容

**隧道压缩全面升级：内置多币种 Zstd v2 字典 + 双向协议层紧凑帧（CompactV2 / HexPack）**

- **内置 17 币种 Zstd v2 压缩字典**：内置基于多币种真实 Stratum 流量训练且通过零隐私审计的 64 KiB Zstd v2 字典，在保留 v1 字典完整兼容的基础上自动协商启用新字典，覆盖 SHA-256、Scrypt、Etchash、KAWPOW、RandomX、Blake3、Equihash 等主流算法。
- **双向 CompactV2 与 HexPack 协议层提速**：与中心服务端协商启用 `tunnel-stratum-compact-v2` 能力后，上下行 Stratum 帧同时采用结构化紧凑编码与十六进制半字节打包，实测全币种压缩率由 6.60x 提升至 7.88x（总隧道流量降低 16.22%，单帧编解码仅微秒级开销）。
- **无感滚动升级回退保护**：升级期间若中心服务端尚未更新到支持 v2 字典的版本，CakeBox 会在隧道握手拒绝后自动回退至旧版 v1 字典无缝建链，待服务端升级后自动切回 v2 字典与 CompactV2 加速。

**配套升级建议**

- 建议先将中心服务端升级至 [HashCake v0.1.31](https://github.com/hashultra/hashcake/releases/tag/v0.1.31)，再升级矿场端 CakeBox 至 v0.1.15，即可自动启用 v2 字典与双向 CompactV2 压缩加速。

## 下载

| 平台 | 文件 |
|---|---|
| Windows x64 | `cakebox-0.1.15-windows.exe` |
| Linux amd64 | `cakebox-0.1.15-linux-amd64` |
| Linux arm64 | `cakebox-0.1.15-linux-arm64` |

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
