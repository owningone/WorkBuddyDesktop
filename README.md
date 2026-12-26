# WorkBuddyDesktop · 给 WorkBuddy 安装中文云桌面

零镜像方案：在 Ubuntu 24.04 上用标准 apt 组件（Xvfb + XFCE + Fcitx5 + x11vnc + noVNC + 认证代理）搭建可通过浏览器访问的中文桌面，不依赖 Docker 与镜像。一条 `bash deploy/deploy.sh` 完成部署，休眠或重启后 `bash deploy/start.sh` 恢复。

## 目录结构

```
WorkBuddyDesktop/
├── README.md                              本文件（工程总览）
├── deploy/                                可执行部署包
│   ├── deploy.sh                          一键部署：装依赖 + 生成配置 + 启动 + 自检
│   ├── start.sh                           一键启动（幂等）
│   ├── stop.sh                            停止全部组件
│   ├── status.sh                          健康检查 + 打印登录链接与凭据
│   ├── auth_proxy.py                      入口认证代理（HTTP Basic Auth + WebSocket 透传）
│   └── config.env.example                 配置模板（不含密码）
└── docs/                                  文档
    ├── WorkBuddy云桌面部署与使用指南.md     部署、验收、访问、运维
    ├── CloudTop零镜像方案技术原理.md        存储模型、进程模型、设计原理
    └── WorkBuddy云桌面故障排查手册.md       完整排错表
```

## 快速开始（分享给他人）

```bash
# 1. 复制整个仓库到目标机器（Ubuntu 24.04，需 root 或 sudo）
git clone <本仓库地址>
cd WorkBuddyDesktop

# 2. 一键部署（首次会自动生成 deploy/config.env，含随机 12 位密码，权限 600）
bash deploy/deploy.sh

# 3. 查看登录链接与凭据
bash deploy/status.sh
```

浏览器打开 `http://<主机IP>:<CLOUDTOP_PORT>/`（默认 3100），输入用户名密码后点 **Connect**。

- 只检查依赖、不启动服务：`bash deploy/deploy.sh --check`
- 休眠 / 重启后恢复：`bash deploy/start.sh`；停止：`bash deploy/stop.sh`
- 修改密码：编辑 `deploy/config.env` 的 `CLOUDTOP_USER` / `CLOUDTOP_PASS`，再 `bash deploy/stop.sh && bash deploy/start.sh`

## 安全提醒

- `deploy/config.env` 含明文登录密码、已被 `.gitignore` 忽略，**分享或提交前务必确认它不在版本库里**；对外演示前建议修改 `CLOUDTOP_PASS`。
- 只对外暴露认证入口端口（`CLOUDTOP_PORT`，默认 3100）；noVNC 网桥（3001）与 VNC（5900）不要直接映射到公网，5900 仅监听 `127.0.0.1`。
- 全部脚本使用相对自身目录定位，可放在任意路径；`CLOUDTOP_HOME` / `CLOUDTOP_WORKDIR` 可在 `config.env` 中改为绝对路径。
- `deploy/webroot/`（noVNC 前端静态资源）不纳入版本库：`deploy.sh` 会安装 `novnc` 包，`start.sh` 在缺少 `webroot/vnc.html` 时自动从 `/usr/share/novnc` 拷贝并生成根路径跳转页，属运行时生成物。

## 访问方式

- **方式 A（本机 / 局域网 / 自建反代）**：`http://<主机IP>:<CLOUDTOP_PORT>/`，公网 HTTPS 参照部署指南里的 Nginx 示例配置反代。
- **方式 B（WorkBuddy 平台预览网关）**：`https://webview.e2b.ap-nanjing.agentos-run.net/?x-cs-sandbox-id=<AGENT_RUNTIME_SANDBOX_ID>&x-cs-sandbox-port=<CLOUDTOP_PORT>`，仅适用于沙箱环境，把 `<AGENT_RUNTIME_SANDBOX_ID>` 替换为当前环境变量的值。

## 阅读导引

详细步骤见 `docs/WorkBuddy云桌面部署与使用指南.md`；原理见 `docs/CloudTop零镜像方案技术原理.md`；出问题先跑 `bash deploy/status.sh`，再对照 `docs/WorkBuddy云桌面故障排查手册.md`。
