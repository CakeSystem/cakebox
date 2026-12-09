# CakeBox v0.1.18

## 本次升级内容

**实时分端口矿机连接数统计、多机热推伪装站即时同步与单令牌热替换**

- **修复后台「活跃矿机连接」始终显示为 0**：修正 `/api/status` 仅在无运行池时返回默认 0 的统计路径，现在直接汇总所有上游活跃隧道与排水中隧道的真实在途矿机数。
- **新增各端口真实在线矿机数显示**：在矿机转发连接建立与断开时实时维护按端口维度的活跃计数，Web 后台「矿池与监听端口」看板及各上游节点卡片均直接展示每个监听端口的实时在线矿机数（多机共享端口自动按全局与单节点口径清晰区分）。
- **修复多机负载均衡热推后端隧道后伪装站未刷新**：当某个中心子节点更换伪装站点后，通过热推后端隧道下发新令牌时，CakeBox 会自动匹配并原地更新持久化令牌及运行态伪装站池，同时无缝平滑重建该节点隧道，页面立即展示最新伪装站点且不影响其它节点。
- **支持多令牌下单独热替换与热移除（免重启）**：Web 后台「令牌」页为每个已接入节点新增独立的「替换令牌」与「移除」入口，且顶部的「安装 / 合并」与「替换全部」按钮均已支持在线热生效——替换或增删单个节点令牌时无需重启 CakeBox，其余健康节点与在线矿机连接保持不中断（仅在更换本地监听地址时才提示重启）。

**配套升级建议**

- 配合中心服务端 [HashCake v0.1.32](https://github.com/hashultra/hashcake/releases/tag/v0.1.32) 使用，服务端无需改动，仅更新矿场端 CakeBox 至 v0.1.18 即可生效。

## 下载

| 平台 | 文件 |
|---|---|
| Windows x64 | `cakebox-0.1.18-windows.exe` |
| Linux amd64 | `cakebox-0.1.18-linux-amd64` |
| Linux arm64 | `cakebox-0.1.18-linux-arm64` |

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
