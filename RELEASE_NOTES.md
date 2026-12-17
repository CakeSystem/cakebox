# CakeBox v0.1.19

## 本次升级内容

**代理端口动态同步无中断热增删、端口更新可靠性修复与不可达上游退避重试**

- **支持按端口粒度无中断动态增删本地监听**：重构矿机监听端口管理逻辑，当中心 HashCake 新增或移除代理端口时，CakeBox 仅增量开启新增端口或平滑回收被移除的端口并等待释放完成，不再重建整批监听，其余在途矿机端口完全不受影响。
- **修复端口更新推送与通知竞态**：消除 `PortUpdate` 状态变更通知在临界窗口可能丢唤醒的竞态问题，同步更新路由指纹并保留最新端口快照，避免隧道字典滚动或切代过程中把刚收到的新端口误回退为旧列表。
- **不可达上游节点退避重试**：当多机配置中某个上游后端持续不可达时，连续建链失败自动启用 1 秒至 60 秒指数退避重试（收到配置热更新时立即唤醒），避免反复高频重连造成日志刷屏与无效资源消耗。
- **动态令牌离线端口文案优化**：对于未固定白名单、由中心端动态下发端口的令牌，在节点离线时后台明确提示「动态同步（连接后自动获取）」，避免误显示为无端口。

**配套升级建议**

- 建议与 [HashCake v0.1.34](https://github.com/hashultra/hashcake/releases/tag/v0.1.34) 配套升级；存量已固化端口白名单的旧令牌可在升级 HashCake 后重新签发，并在 CakeBox 后台「令牌」页原地热替换生效。

## 下载

| 平台 | 文件 |
|---|---|
| Windows x64 | `cakebox-0.1.19-windows.exe` |
| Linux amd64 | `cakebox-0.1.19-linux-amd64` |
| Linux arm64 | `cakebox-0.1.19-linux-arm64` |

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
