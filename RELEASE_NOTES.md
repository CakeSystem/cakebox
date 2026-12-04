# CakeBox v0.1.14

## 本次升级内容

**修复：彻底治理矿场端零字节僵尸连接泄漏与 FD/活跃流耗尽**

- **首字节门禁前置与并发限流**：新接入的矿机 TCP 连接在收到首包有效数据前不再提前占用活跃流配额或向中心 HashCake 发送 `StreamOpen`，新增 30 秒首字节超时以及全局 `2048` / 单 IP `512` 预握手并发上限，静默扫描或异常空连接会被自动回收且限频记录日志，不再耗尽文件描述符与最大并发配额。
- **跨平台 TCP Keepalive 保活探测**：为每条接入的矿机 TCP 连接统一启用 `SO_KEEPALIVE`（60 秒空闲探测、15 秒间隔；Linux/macOS 下 4 次重试）与 `TCP_NODELAY`，及时发现并清理已静默失效的对端与过期 NAT 会话。
- **双向空闲超时保护**：新增 30 分钟双向空闲超时机制，矿机上行与矿池下行（如常规 `mining.notify` 下发）均会刷新活动时间，确保低频出块/低频提交矿机稳定在线不受影响，同时自动清理长期双向僵死连接。

**配套升级建议**

- 建议同步将中心服务端升级至 [HashCake v0.1.30](https://github.com/hashultra/hashcake/releases/tag/v0.1.30)，开启服务端待激活虚拟流超时回收，形成端到端双层防护。

## 下载

| 平台 | 文件 |
|---|---|
| Windows x64 | `cakebox-0.1.14-windows.exe` |
| Linux amd64 | `cakebox-0.1.14-linux-amd64` |
| Linux arm64 | `cakebox-0.1.14-linux-arm64` |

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

已有节点更新（v0.1.12 起亦支持在后台「更新日志」页在线一键更新）：

```bash
sudo bash /opt/cakebox/install.sh update
```

国内服务器可使用镜像入口（不带动作进入管理菜单）：

```bash
CAKEBOX_RELEASE_MIRROR_BASE=https://cdn.jsdmirror.com/gh/hashultra/cakebox@main bash <(curl -fsSL https://cdn.jsdmirror.com/gh/hashultra/cakebox@3ebf55609c495af7e2d9429ee4f3ecabece6d7ef/install.sh)
```

## 配套项目

- HashCake 服务端：https://github.com/hashultra/hashcake
