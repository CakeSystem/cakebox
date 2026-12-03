# CakeBox v0.1.13

## 本次升级内容

**新增：实时隧道握手故障诊断（告别一直卡在「等待握手完成」）**

- 后端实时记录每条上游隧道的重试次数、最近握手失败原因与底层连接错误，不再在重试期间被「连接中」状态静默覆盖。
- 管理后台「运行状态」与「上游信息」页自动将握手中断、伪装站点不兼容、令牌失效、端口超时等故障翻译为清晰的中文排查建议，并附可展开的底层原始错误与「去替换令牌」直达入口。

**新增：热切换伪装站点配置持久化与实时展示**

- 收到中心 HashCake 推送的伪装站点热更新并平滑切换后，CakeBox 会自动将新伪装站点配置持久化写回本地状态文件，主机重启后不会回退到旧伪装站点；同时后台「上游信息」立即展示生效中的新伪装站点与传输指纹。

**改进：管理后台表单简化与持久化错误提示**

- 修正隧道令牌前缀提示（统一为 `cakebox1.`），粘贴时即时校验前缀并拦截误贴多机集群口令（`hcgroup1.`）等常见输入错误。
- 简化「流量混淆」策略配置页：保留混淆级别、下载策略、日/月预算与运行时间段 5 项常用配置，将人格模板、细项预算与站点类别折叠至「详细行为与访问范围（可选）」。
- 为运行状态、上游信息、隧道令牌、流量混淆与安全设置页面补齐持久化内联错误提示框，失败原因不再仅靠短暂提示闪现消失。

## 下载

| 平台 | 文件 |
|---|---|
| Windows x64 | `cakebox-0.1.13-windows.exe` |
| Linux amd64 | `cakebox-0.1.13-linux-amd64` |
| Linux arm64 | `cakebox-0.1.13-linux-arm64` |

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
