#!/usr/bin/env bash
# CloudTop 一键启动（幂等）：按资料库《WorkBuddy云桌面部署与使用指南》5.2 的顺序。
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# config.env 里的凭据必须 export 给 auth_proxy.py 等子进程
set -a
# shellcheck disable=SC1091
source "$DIR/config.env"
set +a

export DISPLAY="$CLOUDTOP_DISPLAY"
export LANG="$CLOUDTOP_LANG" LC_ALL="$CLOUDTOP_LANG"
# 指南 6：Ubuntu 24.04 的模块名是 fcitx5，且必须在桌面会话启动之前 export。
export GTK_IM_MODULE=fcitx5 QT_IM_MODULE=fcitx5 XMODIFIERS=@im=fcitx
export XDG_RUNTIME_DIR=/tmp/xdg-runtime-0
mkdir -p "$CLOUDTOP_HOME" "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"

log() { echo "[start] $*"; }
spawn() { # spawn <name> <cmd...>
  local name=$1; shift
  if pgrep -x "$name" >/dev/null 2>&1; then log "$name 已在运行，跳过"; return; fi
  setsid nohup "$@" >"$CLOUDTOP_HOME/$name.log" 2>&1 </dev/null &
  sleep 1
  log "$name 已启动"
}

# 1) 统一 D-Bus 会话总线（指南硬约束 1）
if [ -f "$CLOUDTOP_HOME/dbus.env" ]; then
  # shellcheck disable=SC1090
  source "$CLOUDTOP_HOME/dbus.env"
  if ! kill -0 "${DBUS_SESSION_BUS_PID:-0}" 2>/dev/null; then rm -f "$CLOUDTOP_HOME/dbus.env"; fi
fi
if [ ! -f "$CLOUDTOP_HOME/dbus.env" ]; then
  dbus-launch --sh-syntax >"$CLOUDTOP_HOME/dbus.env"
  # shellcheck disable=SC1090
  source "$CLOUDTOP_HOME/dbus.env"
  log "D-Bus 会话总线已建立"
fi
export DBUS_SESSION_BUS_ADDRESS DBUS_SESSION_BUS_PID

# 2) 虚拟显示器
spawn Xvfb Xvfb "$CLOUDTOP_DISPLAY" -screen 0 "$CLOUDTOP_RES" -nolisten tcp
for i in $(seq 1 15); do [ -e "/tmp/.X11-unix/X99" ] && break; sleep 1; done

# 3) XFCE 桌面会话
if ! pgrep -x xfce4-session >/dev/null 2>&1; then
  setsid nohup xfce4-session >"$CLOUDTOP_HOME/xfce4-session.log" 2>&1 </dev/null &
  sleep 3
  log "xfce4-session 已启动"
else log "xfce4-session 已在运行，跳过"; fi

# 窗口管理器与桌面背景（xfce4-session 在部分沙箱里不会自动拉起）
if ! pgrep -x xfwm4 >/dev/null 2>&1; then
  setsid nohup xfwm4 --display "$CLOUDTOP_DISPLAY" >"$CLOUDTOP_HOME/xfwm4.log" 2>&1 </dev/null & sleep 1
  log "xfwm4 已启动"
fi
if ! pgrep -x xfdesktop >/dev/null 2>&1; then
  setsid nohup xfdesktop --display "$CLOUDTOP_DISPLAY" >"$CLOUDTOP_HOME/xfdesktop.log" 2>&1 </dev/null & sleep 1
  log "xfdesktop 已启动"
fi

# 主题与图标
if command -v xfconf-query >/dev/null 2>&1; then
  xfconf-query -c xsettings -p /Net/ThemeName -s 'Arc' 2>/dev/null || true
  xfconf-query -c xsettings -p /Net/IconThemeName -s 'Papirus' 2>/dev/null || true
fi

# 4) 中文输入法
if command -v fcitx5 >/dev/null 2>&1; then spawn fcitx5 fcitx5 -d; fi

# 5) 终端与文件管理器（工作目录指向 /workspace，方便直接看到目标地图文件）
if ! pgrep -x xfce4-terminal >/dev/null 2>&1; then
  (cd "$CLOUDTOP_WORKDIR" && setsid nohup xfce4-terminal >"$CLOUDTOP_HOME/terminal.log" 2>&1 </dev/null &) ; sleep 1
  log "xfce4-terminal 已启动"
fi
if ! pgrep -x thunar >/dev/null 2>&1; then
  (cd "$CLOUDTOP_WORKDIR" && setsid nohup thunar "$CLOUDTOP_WORKDIR" >"$CLOUDTOP_HOME/thunar.log" 2>&1 </dev/null &) ; sleep 1
  log "thunar 已启动"
fi

# 6) VNC 采集：仅回环、无密码（指南硬约束 3）
if ! pgrep -x x11vnc >/dev/null 2>&1; then
  setsid nohup x11vnc -display "$CLOUDTOP_DISPLAY" -nopw -localhost -forever -shared \
    -rfbport 5900 >"$CLOUDTOP_HOME/x11vnc.log" 2>&1 </dev/null &
  sleep 2
  log "x11vnc 已启动（127.0.0.1:5900）"
else log "x11vnc 已在运行，跳过"; fi

# 7) noVNC 网桥（webroot 是运行时生成物，不纳入版本库；缺则从系统 novnc 包自动重建）
WEBROOT="$DIR/webroot"
if [ ! -f "$WEBROOT/vnc.html" ]; then
  mkdir -p "$WEBROOT"
  cp -a /usr/share/novnc/. "$WEBROOT/" 2>/dev/null || true
  # 根路径自动进入 noVNC，并带上自动连接与等比缩放参数
  cat > "$WEBROOT/index.html" <<'HTML'
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<title>WorkBuddy 云桌面</title>
<meta http-equiv="refresh" content="0; url=vnc.html?autoconnect=true&resize=scale">
</head>
<body>
<p>正在进入云桌面… 若未自动跳转，请<a href="vnc.html?autoconnect=true&amp;resize=scale">点此打开 noVNC</a>。</p>
</body>
</html>
HTML
fi
if [ "$CLOUDTOP_RESIZE" = "scale" ] && [ -f "$WEBROOT/app/ui.js" ]; then
  sed -i "s/UI.initSetting('resize', 'off')/UI.initSetting('resize', 'scale')/" "$WEBROOT/app/ui.js" 2>/dev/null || true
fi
if ! pgrep -f "websockify.*$CLOUDTOP_VNC_PORT" >/dev/null 2>&1; then
  setsid nohup websockify --web="$WEBROOT" "0.0.0.0:$CLOUDTOP_VNC_PORT" 127.0.0.1:5900 \
    >"$CLOUDTOP_HOME/websockify.log" 2>&1 </dev/null &
  sleep 2
  log "websockify 已启动（0.0.0.0:$CLOUDTOP_VNC_PORT）"
else log "websockify 已在运行，跳过"; fi

# 8) 唯一对外入口：认证代理
if ! pgrep -f "auth_proxy.py" >/dev/null 2>&1; then
  setsid nohup python3 "$DIR/auth_proxy.py" >"$CLOUDTOP_HOME/auth_proxy.log" 2>&1 </dev/null &
  sleep 1
  log "auth_proxy 已启动（0.0.0.0:$CLOUDTOP_PORT）"
else log "auth_proxy 已在运行，跳过"; fi

log "完成。运行 bash $DIR/status.sh 查看验收结果与登录凭据。"
