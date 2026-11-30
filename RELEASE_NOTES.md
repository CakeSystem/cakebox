# CakeBox v0.1.12

## 本次升级内容

**新增：Linux 后台网页一键在线更新**

在 Linux（systemd）主机上，安装脚本会自动启用独立的更新代理。今后发现新版本时，可直接在 CakeBox 后台「更新日志」页面点击「在线一键更新」，支持优先国内高速镜像下载、SHA-256 完整性校验、重启后 15 秒连续稳定性检查，以及启动异常时自动回滚至旧版本。

> 从旧版本升级到 v0.1.12 时，先在 Linux 主机执行一次 `sudo bash /opt/cakebox/install.sh update` 即可自动启用网页一键更新；之后的新版本均可直接在网页端完成升级。

**改进：管理后台界面布局与使用体验全面优化**

- 侧边栏与移动端底栏按「监控 / 配置 / 系统」清晰分组，统一术语与关键指标说明，减少理解成本。
- 状态页采用双栏矿池端口卡片与内联复制反馈；上游页按连接身份、隧道压缩效率与时序混淆分组呈现。
- 流量统计页新增活跃分钟数、24 小时上下行占比、色标图例、仅看有流量时段筛选与当前小时高亮。
- 令牌页新增集群提示与实时粘贴行数计数；混淆设置与安全访问路径页补充逐项参数说明与实时地址预览。

**改进：前后端性能与资源占用大幅优化**

- 优化高并发矿机接入路径与读写缓冲复用，减少无效内存拷贝、重复锁竞争与后台状态轮询开销。
- 后台网页支持 `ETag` 缓存协商与 `zstd` 预压缩，前端轮询在页面隐藏时自动暂停并采用增量 DOM 更新，降低长时间挂机占用。

## 下载

| 平台 | 文件 |
|---|---|
| Windows x64 | `cakebox-0.1.12-windows.exe` |
| Linux amd64 | `cakebox-0.1.12-linux-amd64` |
| Linux arm64 | `cakebox-0.1.12-linux-arm64` |

## Windows 使用方法

1. 把下载的 exe 放到任意可写目录（例如 `D:\CakeBox`），不要放在 `C:\Program Files`。
2. 双击运行，保持窗口打开。首次启动会显示后台网址和一次性登录令牌。
3. 用浏览器打开该网址，输入一次性令牌设置管理员账号。
4. 在「令牌」页面粘贴 HashCake 签发的隧道加密令牌，即可完成接入。

## Linux 安装与更新

首次安装：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/hashultra/cakebox/main/install.sh) install
```

已有节点更新（更新后将自动开启后台网页一键更新）：

```bash
sudo bash /opt/cakebox/install.sh update
```

国内服务器可使用镜像入口（不带动作进入管理菜单）：

```bash
CAKEBOX_RELEASE_MIRROR_BASE=https://cdn.jsdmirror.com/gh/hashultra/cakebox@main bash <(curl -fsSL https://cdn.jsdmirror.com/gh/hashultra/cakebox@3ebf55609c495af7e2d9429ee4f3ecabece6d7ef/install.sh)
```

## 配套项目

- HashCake 服务端：https://github.com/hashultra/hashcake
