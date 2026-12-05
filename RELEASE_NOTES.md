# CakeBox v0.1.16

## 本次升级内容

**大体积上行证明（Base64 / Gzip Proof）无损深度压缩（CompactV3）**

- **CompactV3 大证明无损转码压缩**：与中心服务端协商启用 `tunnel-stratum-compact-v3` 能力后，针对 PRL 等携带大体积 Base64 证明的 `mining.submit` 上行负载，在隧道侧自动执行确定性字节级无损重压缩（消除单帧 32 KiB 滑窗盲区与无填充 Base64 编码开销），对端逐字节严格还原并内置编码端自检回退保护。
- **综合隧道压缩比大幅跃升**：实测在重度大体积证明矿场场景下，PRL 上行隧道压缩率由约 5.1x 提升至 11.2x–12.1x（单币种隧道带宽再降超过 52%），带动混合矿场总隧道压缩比大幅提升，单条大证明编解码耗时仅约 1 毫秒级。
- **平滑滚动升级兼容**：完整保留 v1 / v2 内置字典与 CompactV2 回退兼容；服务端尚未升级时自动维持 CompactV2 稳定建链，服务端升级后自动启用 CompactV3 深度压缩。

**配套升级建议**

- 建议先将中心服务端升级至 [HashCake v0.1.32](https://github.com/hashultra/hashcake/releases/tag/v0.1.32)，再升级矿场端 CakeBox 至 v0.1.16，即可自动启用 CompactV3 大证明无损深度压缩。

## 下载

| 平台 | 文件 |
|---|---|
| Windows x64 | `cakebox-0.1.16-windows.exe` |
| Linux amd64 | `cakebox-0.1.16-linux-amd64` |
| Linux arm64 | `cakebox-0.1.16-linux-arm64` |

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
