# CakeBox v0.1.17

## 本次升级内容

- **隧道压缩率大幅跃升**：配合 [HashCake v0.1.32](https://github.com/hashultra/hashcake/releases/tag/v0.1.32) 使用时，混合矿场实测综合压缩率由约 **5x** 提升至 **10.6x 以上**，隧道总带宽再省超过 **53%**（PRL 等币种单币种压缩率达 **11x–12x**）。
- **Windows 版支持开机自动后台运行**：首次双击运行即自动开启开机自启，后续登录系统后自动在后台无窗口静默运行；支持在本地后台「安全设置」页随时开关开机自启或退出当前运行，后台运行期间再次双击程序将直接打开管理页面。
- **平滑升级不断连**：兼容新旧版本服务端，升级期间矿机正常在线。

**配套升级建议**

- 配合中心服务端 [HashCake v0.1.32](https://github.com/hashultra/hashcake/releases/tag/v0.1.32) 使用效果最佳（已升级至 v0.1.32 的服务端无需重复操作，仅更新矿场端即可）。

## 下载

| 平台 | 文件 |
|---|---|
| Windows x64 | `cakebox-0.1.17-windows.exe` |
| Linux amd64 | `cakebox-0.1.17-linux-amd64` |
| Linux arm64 | `cakebox-0.1.17-linux-arm64` |

## Windows 使用方法

1. 把下载的 exe 放到任意可写目录（例如 `D:\CakeBox`），不要放在 `C:\Program Files`。
2. 双击运行，程序将自动开启开机自启（后续重启登录系统会自动在后台静默运行，再次双击程序可直接打开管理页面）。首次启动会显示后台网址和一次性登录令牌。
3. 用浏览器打开该网址，输入一次性令牌设置管理员账号（如需关闭开机自启或退出后台运行，可在「安全设置」页面操作）。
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
