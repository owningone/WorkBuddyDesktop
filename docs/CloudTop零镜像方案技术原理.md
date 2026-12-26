# CloudTop零镜像方案技术原理

# CloudTop 零镜像方案技术原理

CloudTop 是一种**零镜像云桌面**方案：在 Ubuntu 24.04 容器／沙箱／普通主机上，不依赖 Docker、不拉取预构建镜像，直接用标准 apt 组件搭建可通过浏览器远程访问的中文 XFCE 桌面。

以下数据来自实际运行环境（Ubuntu 24.04 容器，5 vCPU / 8.2GB 内存）。

## 1. 存储模型：系统盘与数据盘分离

```
/dev/vde       ext4     125G  6.8G  112G   6% /ags/workbuddy-data
overlay        overlay  125G  6.8G  112G   6% /
overlay2       overlay  9.8G  3.5M  9.3G   1% /.oldroot
```

| 存储池 | 角色 | 写入内容 |
| --- | --- | --- |
| 125G 数据卷 | 可写数据层 | `/workspace`、apt 安装的软件、`/opt`、用户配置与日志 |
| 9.8G 小卷 `/.oldroot` | 系统底座模板 | 基础系统文件、`/etc`、`/var/lib/docker` |

根文件系统 `/` 为 overlay，其 `upperdir` / `workdir` 位于 125G 数据卷上，因此**常规写入都落在大卷**。`/.oldroot` 自身也是分层只读模板（`lowerdir` + 独立 `upperdir`）。

这是一种**系统盘／数据盘分离**结构：底层系统可重置，数据与已装软件可持久保留。CloudTop 把全部运行产物放在 125G 数据卷，沙箱休眠唤醒或实例重建后，配置与工作文件不受影响。

## 2. 为什么采用零镜像

在沙箱这类嵌套容器环境中，使用 Docker 镜像会同时遇到两个硬限制：

- **存储驱动受限**：嵌套 overlay 上 dockerd 只能用 vfs 驱动。vfs 不做层共享，镜像每增加一层都要把前面内容完整复制一份，占用随层数快速膨胀。
- **数据目录空间受限**：`/var/lib/docker` 位于 9.8G 的 `/.oldroot` 小卷，而 125G 大卷无法被它借用。几百 MB 的压缩镜像解压落地（多层复制 + 峰值占用）即可触发 `no space left on device`。

CloudTop 因此完全不引入镜像层：

| 维度 | CloudTop 做法 |
| --- | --- |
| 组件来源 | 全部为标准 apt 包，直接装到 125G 数据卷 |
| 分发 | 复制脚本目录即可部署，无需镜像仓库、`docker pull` |
| 容量 | 只占用实际安装体积，无镜像层冗余复制 |
| 维护 | 升级／替换组件即 `apt` 操作，可读可查 |

## 3. 进程模型与访问链路

不使用 systemd，所有组件由普通进程与脚本管理：

```
浏览器
  → 平台预览网关 443 / 自建 Nginx HTTPS 反代
  → auth_proxy.py（0.0.0.0:3000，HTTP Basic Auth + WebSocket 透传）
  → websockify + noVNC（0.0.0.0:3001，webroot/）
  → x11vnc（127.0.0.1:5900，-nopw 无密码）
  → Xvfb :99（1280x720x24）
  → xfce4-session / xfwm4 / xfce4-panel / xfdesktop + Fcitx5
```

设计要点：

- **认证集中在入口层**：只有 3000 端口对外做 Basic Auth；5900 仅监听回环且无密码，外部无法绕过认证直连 VNC。
- **单层密码**：浏览器一次登录后即可连接 noVNC，不再设置第二层 VNC 密码。
- **无 systemd 依赖**：`start.sh` 负责拉起全部进程，`stop.sh` 负责停止。
- **脚本幂等**：每个组件启动前先 `pgrep -x <精确进程名>` 判活，可反复执行；`stop.sh` 用 `pkill -x` 并按端口定位 auth\_proxy，避免误杀。
- **可自检**：`status.sh` 逐项检查进程、端口、认证（401/200）与分辨率。

## 4. 配置与运行时状态

| 内容 | 位置 | 说明 |
| --- | --- | --- |
| 运行配置 | `config.env`（权限 600） | 分辨率、语言、端口、用户名密码、缩放模式、自启项集中管理 |
| 配置模板 | `config.env.example` | 首次部署时生成 `config.env` 并写入随机 12 位密码 |
| 运行时文件 | `$CLOUDTOP_HOME`（默认 `/workspace/cloudtop-desktop`） | 各服务日志、`dbus.env` |
| 前端资源 | `webroot/` | noVNC 页面与默认缩放设置（`CLOUDTOP_RESIZE` 写入 `ui.js`） |
| D-Bus 会话 | `dbus-launch` 单次创建并写入 `dbus.env` | 桌面会话、输入法、应用共用同一条总线 |

## 5. 面向自动部署的设计

- **无镜像仓库依赖**：不做 `docker pull`，不受镜像仓库可达性与限速影响。
- **幂等脚本 + 明确验收**：`deploy.sh` 缺什么装什么、已有配置不覆盖；`status.sh` 给出逐项 ✅/❌，可自检重试。
- **数据持久**：脚本、配置、软件全部在可写数据卷，休眠恢复不丢。
- **标准组件**：全部为 Ubuntu 官方 apt 包，迁移到普通主机只需 `sudo` 权限，适配成本低。

## 6. 三条不能破坏的硬约束

1. **统一 D-Bus 会话总线**：Fcitx5 与 XFCE／应用必须共享同一条 `DBUS_SESSION_BUS_ADDRESS`。总线分裂时 GTK 输入法模块连接不上 Fcitx5，会静默退回为直接输入字母。
2. **Ubuntu 24.04 模块名是 **`fcitx5`：`GTK_IM_MODULE=fcitx5`、`QT_IM_MODULE=fcitx5`、`XMODIFIERS=@im=fcitx`，且必须在桌面会话启动之前 export，后启动的应用才能继承。
3. **VNC 层 **`-nopw -localhost`：由 3000 端口的 Basic Auth 统一承担认证，5900 仅听回环，避免两层密码混淆，也避免 VNC 直接暴露。
