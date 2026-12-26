# WorkBuddy云桌面部署与使用指南

# WorkBuddy 云桌面部署与使用指南

> 在 Ubuntu 24.04 上使用标准 apt 组件搭建可通过浏览器访问的中文 XFCE 桌面（CloudTop 零镜像方案）。不依赖 Docker 与镜像，一条 `bash deploy.sh` 完成部署，休眠或重启后执行 `bash start.sh` 即可恢复。

**阅读导引**

| 目标 | 从这里开始 |
| --- | --- |
| 环境已部署，直接登录使用 | [4. 登录与桌面使用](#4-登录与桌面使用) |
| 在一台新 Ubuntu 机器上从零部署 | [2. 部署准备](#2-部署准备) → [3. 从零部署](#3-从零部署) |
| 修改分辨率/密码、查日志、排障 | [5. 日常运维](#5-日常运维) → [6. 故障速查](#6-故障速查) |

配套文档：`docs/CloudTop零镜像方案技术原理.md`（存储模型与设计原理）、`docs/WorkBuddy云桌面故障排查手册.md`（完整排错表）、`README.md`（工程总览）、`deploy/`（可执行部署包）。

## 1. 方案概览

### 1.1 访问链路

```
浏览器
  │
  ├─ 平台预览网关 :443（Cookie 鉴权）  或  自建 Nginx HTTPS 反向代理
  │
  ▼
:3000  auth_proxy.py     HTTP Basic Auth 认证 + WebSocket 透传
  │
  ▼
:3001  websockify        WebSocket ↔ VNC 桥，托管 noVNC 页面（webroot/）
  │
  ▼
:5900  x11vnc            仅监听 127.0.0.1，无密码
  │
  ▼
:99    Xvfb              虚拟显示器 1280x720x24
  │
  ▼
XFCE 4.18（xfwm4 / xfce4-panel / xfdesktop）+ Fcitx5 中文输入
```

| 端口 | 组件 | 监听范围 | 职责 |
| --- | --- | --- | --- |
| 3000 | `auth_proxy.py` | `0.0.0.0` | 唯一对外入口：HTTP Basic Auth 认证 + WebSocket 透传 |
| 3001 | `websockify` + noVNC | `0.0.0.0` | 提供浏览器页面，桥接 WebSocket 与 VNC |
| 5900 | `x11vnc` | `127.0.0.1` | 屏幕采集，无密码，仅本机可连 |
| `:99` | `Xvfb` | 本地套接字 | 虚拟显示器 |

### 1.2 设计要点

- **单层认证**：认证只在 3000 端口进行；VNC 层仅监听回环且不设密码。浏览器登录一次后点击 **Connect** 即可进入桌面，不会出现第二层密码框。
- **零镜像**：全部组件来自 Ubuntu 官方 apt 包，不依赖 Docker、不拉取镜像，不受嵌套 overlay 驱动与镜像目录空间限制（原因见 `docs/CloudTop零镜像方案技术原理.md`）。
- **无 systemd 依赖**：组件由普通进程与脚本管理，启动、停止、自检各对应一个脚本。
- **幂等脚本**：可反复执行，已运行的组件自动跳过。
- **数据持久**：脚本、配置、已装软件均位于 125 GB 数据卷，休眠唤醒或实例重建后不丢失。

## 2. 部署准备

### 2.1 环境要求

| 项目 | 要求 | 说明 |
| --- | --- | --- |
| 操作系统 | Ubuntu 24.04（Debian 12+ 可适配） | 依赖 `apt-get` 与 `dpkg` |
| 权限 | root 或 sudo | `deploy.sh` 会自动检测 |
| 磁盘 | 建议 ≥ 2 GB 可用 | 实测环境为 125 GB 数据卷 |
| 端口 | 3000 / 3001 / 5900 未被占用 | 5900 仅回环监听 |
| 网络 | 可访问 apt 源 | 公网访问见 3.3 的方式 A / B |

### 2.2 部署包内容（`deploy/`）

```
deploy/
├── deploy.sh            一键部署：依赖 + 配置 + 启动 + 自检
├── start.sh             一键启动（幂等）
├── stop.sh              停止全部组件
├── status.sh            健康检查 + 打印登录信息
├── auth_proxy.py        3000 端口认证反向代理
├── config.env.example   配置模板（首次部署时生成 config.env）
├── nginx.conf.example   自建 Nginx HTTPS 反向代理示例（可选）
├── webroot/             noVNC 前端静态资源
└── LICENSE
```

首次运行 `deploy.sh` 会在部署目录内生成运行时文件：

- `config.env`：运行配置（权限 600，含随机生成的登录密码）；
- `CLOUDTOP_HOME` 目录（默认 `/workspace/cloudtop-desktop/`）：组件日志与 `dbus.env`。

### 2.3 配置项（`config.env`）

| 变量 | 模板默认值 | 说明 |
| --- | --- | --- |
| `CLOUDTOP_HOME` | `${HOME}/.cloudtop` | 日志与 `dbus.env` 存放目录；沙箱内为 `/workspace/cloudtop-desktop` |
| `CLOUDTOP_WORKDIR` | `${HOME}` | 终端 / 文件管理器初始目录；沙箱内为 `/workspace` |
| `CLOUDTOP_RES` | `1280x720x24` | 虚拟屏分辨率（宽×高×色深），修改后重启生效 |
| `CLOUDTOP_LANG` | `zh_CN.UTF-8` | 桌面语言 |
| `CLOUDTOP_PORT` | `3000` | 对外认证端口；改动需同步访问链接的 `x-cs-sandbox-port` |
| `CLOUDTOP_USER` | `admin` | 网页登录用户名 |
| `CLOUDTOP_PASS` | `CHANGE_ME`（部署时替换） | 网页登录密码；首次部署生成 12 位随机字符串 |
| `CLOUDTOP_DISPLAY` | `:99` | X 显示号 |
| `CLOUDTOP_RESIZE` | `scale` | noVNC 缩放：`scale` 等比缩放 / `off` 固定像素 |
| `CLOUDTOP_START_BROWSER` | `1` | 启动桌面时自动打开 Chromium |
| `CLOUDTOP_START_WORKBUDDY` | `0` | 启动桌面时自动打开 WorkBuddy 客户端（未安装则跳过） |

> 文档不记录明文密码。查看当前凭据：运行 `bash status.sh`（会打印用户名、密码与访问链接），或查看 `config.env`。

## 3. 从零部署

### 3.1 一键部署

将 `deploy/` 目录复制到目标机器（可重命名为 `cloudtop`），执行：

```bash
cp -r deploy ~/cloudtop && cd ~/cloudtop
bash deploy.sh
```

`deploy.sh` 依次完成：

1. **前置检查**：确认具备 root 或 sudo，存在 `apt-get`。
2. **生成配置**：若没有 `config.env`，复制模板并写入随机 12 位密码，`chmod 600`；已存在则复用，不重置密码。
3. **安装依赖**：逐个检查，只安装缺失的包：
   ```
   xvfb xfce4 xfce4-terminal thunar x11vnc novnc websockify
   fcitx5 fcitx5-chinese-addons fcitx5-config-qt fcitx5-frontend-gtk3
   fcitx5-frontend-gtk4 fcitx5-frontend-qt5 im-config
   arc-theme papirus-icon-theme fonts-noto-cjk locales dbus-x11
   python3 python3-pil xclip xdotool zenity chromium
   ```
4. **配置中文环境**：生成 `zh_CN.UTF-8` locale，设置 Fcitx5 为输入法框架，写入拼音方案与候选框字体配置。
5. **启动并自检**：调用 `start.sh` 启动全部组件，随后运行 `status.sh`。

仅检查依赖而不启动服务：

```bash
bash deploy.sh --check
```

### 3.2 部署验收

```bash
bash status.sh
```

脚本会逐项检查并打印登录链接与凭据：

| 检查分组 | 内容 |
| --- | --- |
| 进程 | `Xvfb`、`xfwm4`、`xfce4-session`、`fcitx5` |
| 端口 | 5900、3001、3000 是否监听 |
| 认证层 | 无凭据访问返回 401；带凭据访问 `vnc.html` 返回 200 |
| 分辨率 | 读取当前 X 显示分辨率 |

> **容器沙箱注意**：桌面进程运行在宿主另一个 PID namespace 中，容器内 `ps` / `pgrep` 看不到，因此“进程”分组可能显示 ❌。只要端口、认证、分辨率三项为 ✅，桌面即可正常使用。

手工复核：

```bash
# 认证：无凭据应为 401，带凭据应为 200
curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:3000/
source /workspace/cloudtop/config.env
curl -s -o /dev/null -w "%{http_code}\n" -u "$CLOUDTOP_USER:$CLOUDTOP_PASS" http://127.0.0.1:3000/vnc.html

# 端口：3000 / 3001 监听 0.0.0.0，5900 仅监听 127.0.0.1
ss -tlnp | grep -E ':(3000|3001|5900) '

# 分辨率：1280x720
timeout 5 xdpyinfo -display :99 | grep dimensions

# noVNC 页面
curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:3001/vnc.html

# VNC 握手：应返回 RFB 003.008
timeout 3 bash -c 'exec 3<>/dev/tcp/127.0.0.1/5900; head -c 12 <&3'
```

### 3.3 访问方式

**方式 A：本机 / 局域网直连**（普通机器或内网环境）

浏览器打开 `http://<主机IP>:3000/`，输入用户名密码，进入 noVNC 页面后点击 **Connect**。

需要公网 HTTPS 时，参照 `deploy/nginx.conf.example` 配置 Nginx 反向代理（其中已包含 WebSocket 的 `Upgrade` / `Connection` 透传头），转发到 `127.0.0.1:3000`。不要把 3001 或 5900 直接暴露到公网。

**方式 B：WorkBuddy 平台预览网关**（沙箱环境）

```
https://webview.e2b.ap-nanjing.agentos-run.net/?x-cs-sandbox-id=<AGENT_RUNTIME_SANDBOX_ID>&x-cs-sandbox-port=3000
```

将 `<AGENT_RUNTIME_SANDBOX_ID>` 替换为当前环境变量 `AGENT_RUNTIME_SANDBOX_ID` 的值（注意不是会话 ID `AGENTOS_RUNTIME_ID`）。网关会以 302 将 `x-cs-sandbox-id` 写入 Cookie，再转发到 3000 端口，因此必须使用带参数的完整链接；直接访问 `vnc.html` 会提示缺少 Cookie。沙箱重建后该变量会变化，需要重新拼接链接。

### 3.4 可选：安装 WorkBuddy 客户端

桌面启动脚本会按 `CLOUDTOP_START_WORKBUDDY` 决定是否自动拉起 WorkBuddy 客户端；未安装时自动跳过，不影响桌面本身。

如需安装（安装包约 450 MB）：

```bash
sudo apt install -y /path/to/WorkBuddy-linux-x64-deb-*.deb
cd /workspace/cloudtop && bash stop.sh && bash start.sh
```

不使用时将 `CLOUDTOP_START_WORKBUDDY` 设为 `0`。

## 4. 登录与桌面使用

### 4.1 登录流程

| 步骤 | 操作 | 说明 |
| --- | --- | --- |
| 1 | 打开访问链接 | 方式 A 或方式 B，见 3.3 |
| 2 | 输入网页登录凭据 | 用户名 `CLOUDTOP_USER`（默认 `admin`）；密码 `CLOUDTOP_PASS` |
| 3 | 点击 **Connect** | VNC 层无密码，直接进入 XFCE 桌面 |

查看当前凭据：

```bash
bash /workspace/cloudtop/status.sh
# 或
grep -E '^CLOUDTOP_(USER|PASS)=' /workspace/cloudtop/config.env
```

### 4.2 修改登录凭据

编辑 `config.env` 中的 `CLOUDTOP_USER` / `CLOUDTOP_PASS`，然后重启组件：

```bash
cd /workspace/cloudtop
bash stop.sh && bash start.sh
```

修改后浏览器若仍带着旧凭据，按 `Ctrl+Shift+R` 强制刷新，或换用无痕窗口。

### 4.3 桌面环境

| 项目 | 配置 |
| --- | --- |
| 操作系统 | Ubuntu 24.04.5 LTS |
| 硬件（实测环境） | 5 vCPU AMD EPYC 9K65 / 8.2 GB 内存 / 125 GB 磁盘 |
| 桌面环境 | XFCE 4.18 完整套件，窗口管理器 xfwm4 |
| 主题 / 图标 | Arc / Papirus |
| 分辨率 | 1280×720（`1280x720x24`，16:9） |
| 画面缩放 | noVNC `resize=scale`，随浏览器窗口等比缩放（只缩放像素，不重排桌面） |
| 界面语言 | 简体中文 `zh_CN.UTF-8`（由启动脚本注入桌面进程；容器 shell 默认可能是 `en_US.UTF-8`） |
| 输入法 | Fcitx5 智能拼音，`Ctrl+Space` 切换中英文 |
| 常见应用 | Chromium、xfce4-terminal、Thunar、FeatherPad、PCManFM、Galculator、XArchiver |
| 字体 | Noto CJK |

桌面中的文件管理器默认打开 `/workspace`（`CLOUDTOP_WORKDIR`），与沙箱工作目录互通，可直接访问工程文件。

### 4.4 中文输入与已知限制

- 终端、Chromium、文件管理器等 GTK 应用可直接使用 Fcitx5 智能拼音，`Ctrl+Space` 切换中英文，空格上屏。
- **WorkBuddy 客户端例外**：其 Electron 37 / Chromium 138 在无头 X 环境下不上报窗口焦点（输入上下文 focus 恒为 0），`fcitx5` / `ibus` / `XIM` 均无法唤起候选框。这是已知兼容性限制，与配置无关。
- 替代输入方式：
  - 在桌面终端把文本写入剪贴板，再到输入框按 `Ctrl+V`：
    ```bash
    printf '要输入的中文' | xclip -selection clipboard
    ```
  - 或在桌面内用 Chromium 打开 WorkBuddy 网页版输入。

**三条硬约束**（迁移或重建时必须遵守）：

1. **统一 D-Bus 会话总线**：Fcitx5 与 XFCE 及各应用必须共用同一条 `DBUS_SESSION_BUS_ADDRESS`；总线分裂时输入法会静默失效（只能打出英文）。
2. **模块名必须是 **`fcitx5`：设置 `GTK_IM_MODULE=fcitx5`、`QT_IM_MODULE=fcitx5`、`XMODIFIERS=@im=fcitx`，且必须在桌面会话启动前 export，后续应用才能继承。
3. **VNC 层使用 **`-nopw -localhost`：认证统一由 3000 端口的 Basic Auth 负责，5900 只监听回环，避免出现两层密码和 VNC 直接暴露。

## 5. 日常运维

### 5.1 常用命令

```bash
bash /workspace/cloudtop/status.sh    # 健康检查 + 打印登录链接与凭据
bash /workspace/cloudtop/start.sh     # 启动 / 休眠恢复（幂等）
bash /workspace/cloudtop/stop.sh      # 停止全部组件
bash /workspace/cloudtop/deploy.sh    # 首次部署，或补齐缺失依赖
bash /workspace/cloudtop/deploy.sh --check   # 仅检查依赖
```

> 容器沙箱内 `ps aux | grep Xvfb` 看不到桌面进程，请以 `status.sh`、`ss -tlnp`、`xdpyinfo -display :99` 为准。

### 5.2 启动流程速览

`start.sh` 按以下顺序启动，已运行的组件自动跳过：

1. 加载 `config.env`，export 输入法相关环境变量；
2. 创建或复用 D-Bus 会话总线，地址写入 `$CLOUDTOP_HOME/dbus.env`；
3. `Xvfb :99` → `xfce4-session`（xfwm4）→ 写入 Arc 主题与 Papirus 图标设置；
4. 启动 `fcitx5 -d`；
5. 打开终端、Thunar，以及可选的 WorkBuddy 客户端和 Chromium；
6. `x11vnc`（5900，仅回环）→ `websockify`（3001，按 `CLOUDTOP_RESIZE` 写入 noVNC `ui.js`）→ `auth_proxy.py`（3000）。

### 5.3 常见变更

| 需求 | 操作 |
| --- | --- |
| 改分辨率 | 修改 `CLOUDTOP_RES`（如 `1920x1080x24`）→ `bash stop.sh && bash start.sh` |
| 改缩放模式 | 修改 `CLOUDTOP_RESIZE` 为 `scale` 或 `off` → 重新执行 `start.sh`；单次访问也可用 `?resize=scale` 覆盖 |
| 改登录密码 | 修改 `CLOUDTOP_PASS` → `bash stop.sh && bash start.sh` |
| 改对外端口 | 修改 `CLOUDTOP_PORT` → `bash stop.sh && bash start.sh`，并同步更新访问链接中的 `x-cs-sandbox-port` |
| 关闭自启项 | 将 `CLOUDTOP_START_BROWSER` / `CLOUDTOP_START_WORKBUDDY` 设为 `0` |
| 打开浏览器 | 在桌面终端执行 `chromium` |
| 查看运行日志 | `tail -f /workspace/cloudtop-desktop/xfce4.log`（其余见 5.4） |

### 5.4 日志位置

默认 `CLOUDTOP_HOME=/workspace/cloudtop-desktop/`：

| 文件 | 对应组件 |
| --- | --- |
| `xvfb.log` | Xvfb |
| `xfce4.log` | XFCE 会话 |
| `fcitx5.log` | 输入法 |
| `x11vnc.log` | VNC |
| `websockify.log` | noVNC 网桥 |
| `auth_proxy.log` | 认证代理 |
| `workbuddy.log`、`chromium.log` | 可选自启应用 |

## 6. 故障速查

先执行 `bash status.sh` 定位。以下是高频问题，完整排错表见 `docs/WorkBuddy云桌面故障排查手册.md`。

| 现象 | 常见原因 | 处理 |
| --- | --- | --- |
| 打开链接无响应 | 沙箱休眠，进程全停 | 执行 `bash start.sh`；不要执行 `reboot`（环境无 systemd） |
| 403 `authorization_failed` | 沙箱 ID 用错 | 使用 `AGENT_RUNTIME_SANDBOX_ID`，不是 `AGENTOS_RUNTIME_ID` |
| `missing required cookie: x-sandbox-id` | 直接访问 `vnc.html`，未携带参数 | 使用带 `x-cs-sandbox-id` 的完整链接先获取 Cookie |
| 反复弹出账号密码框 | 密码错误，或浏览器缓存了旧凭据 | 用 `status.sh` 核对凭据；强刷 `Ctrl+Shift+R` 或换无痕窗口 |
| 认证通过但页面空白 | 3001 网桥未运行 | 执行 `bash start.sh`；或手动启动 `websockify --web=./webroot 0.0.0.0:3001 localhost:5900 &` |
| 黑屏 / 窗口全黑 | xfwm4 未启动，或黑底窗口叠加 | 执行 `bash start.sh`；`pgrep -x xfwm4` 确认 |
| 界面显示英文 | locale 未生效 | 检查 `CLOUDTOP_LANG` 与 `locale -a` 是否含 `zh_CN.utf8`，重启组件 |
| 分辨率与预期不符 | 修改 `CLOUDTOP_RES` 后未重启 | `bash stop.sh && bash start.sh` |
| 画面不随浏览器窗口缩放 | noVNC 缩放被设为 `off`，或 `webroot` 不可用 | 确认 `CLOUDTOP_RESIZE=scale`；检查 `webroot/app/ui.js`；重启组件 |
| 某个应用无法输入中文 | 该应用启动时未继承输入法环境变量 | 环境变量需在桌面会话启动前 export；重启该应用或重启桌面 |
| 改密后旧密码仍能登录 | 旧认证进程尚未退出 | `bash stop.sh && bash start.sh` 使新配置生效 |

## 7. 安全与注意事项

- **凭据**：登录凭据只保存在 `config.env`（权限 600），密码由首次部署随机生成。对外分享工程或演示前，请先修改 `CLOUDTOP_PASS`。
- **端口暴露**：只对外提供 3000 端口。3001（noVNC 网桥）与 5900（VNC）不要直接映射到公网，否则会绕过认证。
- **休眠恢复**：沙箱或容器休眠、实例重启后组件会停止，执行 `bash start.sh` 即可。不要执行 `reboot`，环境没有 systemd。
- **数据位置**：脚本、配置与安装的软件在 125 GB 数据卷中，可长期保留；重要工作文件请放在 `/workspace` 等数据卷目录，避免放在会话级临时目录。
- **旧版入口**：`/workspace/desktop/start.sh` 与 `auth.conf` 属于历史脚本方案，仅作兼容保留。日常请统一使用 `/workspace/cloudtop/` 下的配置与脚本，避免两套凭据混淆。
