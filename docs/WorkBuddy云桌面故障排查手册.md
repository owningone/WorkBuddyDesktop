# WorkBuddy云桌面故障排查手册

# WorkBuddy 云桌面故障排查手册

先跑 `bash status.sh`，它会逐项给出 ✅/❌。

## 公网登录

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| 403 `authorization_failed` | 用错沙箱 ID | 必须用 `AGENT_RUNTIME_SANDBOX_ID`，不是 `AGENTOS_RUNTIME_ID`（后者是会话 ID） |
| `missing required cookie: x-sandbox-id` | 直接打开 `vnc.html` 没带参数 | 用带 `x-cs-sandbox-id` 的完整链接，让网关种 Cookie |
| 反复弹账号密码框 | 密码错误 / 浏览器缓存了旧凭据 | 核对 `config.env` 的 `CLOUDTOP_PASS`，强刷 `Ctrl+Shift+R` |
| 打开链接无任何响应 | 沙箱休眠，进程全停 | `bash start.sh`；**不要** `reboot`（容器无 systemd） |
| 401 但页面空白 | 3001 网桥挂了 | `websockify --web=/workspace/cloudtop/webroot 0.0.0.0:3001 localhost:5900 &` |

## 画面

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| 黑屏 / 黑窗口 | `xfwm4` 没起来，或黑底叠黑终端 | `bash start.sh`；`pgrep -x xfwm4` 确认 |
| 界面英文 | LANG 未生效 | 检查 `config.env` 的 `CLOUDTOP_LANG`，确认 `locale -a` 有 `zh_CN.utf8` |
| 分辨率不对 | Xvfb 启动参数 | 改 `CLOUDTOP_RES` 后 `bash stop.sh && bash start.sh` |
| 画面不随浏览器窗口变化 | noVNC 缩放被关掉，或 websockify 指向系统 `/usr/share/novnc` 旧页面 | 确认 `CLOUDTOP_RESIZE=scale`、`grep "initSetting('resize'" webroot/app/ui.js` 为 scale，再 `bash start.sh`；也可临时用 `?resize=scale` 覆盖 |
| 缩放后字太小/发糊 | `scale` 只缩放 1280x720 像素，不重排桌面 | 按屏幕选更合适的 `CLOUDTOP_RES`（如 `1920x1080x24` 或 `1024x600x24`）后重启，或浏览器全屏（F11） |
| 截图看起来全黑 | `xwd`/部分截图工具对 32 位 ARGB 视觉误读 | 用 VNC 协议抓帧或 `PIL.ImageGrab.grab(xdisplay=':99')` 复核 |

## 中文输入法

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| 所有应用都打不出中文 | D-Bus 总线分裂 | 确认 `start.sh` 只 `dbus-launch` 一次并 export；`fcitx5-diagnose` 看 IC focus |
| 终端能用、某应用不能 | 该应用启动时没继承 IM 变量 | 环境变量必须在桌面会话前 export；重启该应用 |
| 模块加载失败 | 模块名写成 `fcitx` | Ubuntu 24.04 是 `fcitx5`；查 `/usr/lib/x86_64-linux-gnu/gtk-3.0/3.0.0/immodules/` |
| **WorkBuddy 客户端内无效** | Electron 37 (Chromium 138) 在 X11 无头环境不上报窗口焦点，IC 的 `focus` 恒为 0 | 已知兼容性缺陷，fcitx5/ibus/XIM 均无效。改用剪贴板粘贴或浏览器网页版 |

剪贴板兜底：

```bash
printf '你想输入的中文' | xclip -selection clipboard
# 然后在 WorkBuddy 输入框按 Ctrl+V
```

## 进程操作陷阱

**不要用 **`pkill -f "关键字"`：命令行里含该关键字时会匹配到执行脚本的 shell 自身，导致自杀式退出。一律用 `pgrep -x 精确进程名` / `pkill -x`，或按端口找 PID。`stop.sh` 已按此实现。

## 存储

- 装软件（`apt` / `deb`）落在 125G 大卷，随便装
- 只有 `docker pull` 会写 9.8G 小卷，容易 `no space left on device`
- 改 `/etc/docker/daemon.json` 的 `data-root` 理论上能把 Docker 数据挪到大卷，但要重启平台托管的 `dockerd`（PID 1 的 `docker-init` 拉起，有看门狗），且配置在底座卷里可能随重置还原——不推荐
