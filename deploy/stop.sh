#!/usr/bin/env bash
# CloudTop 停止全部组件
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$DIR/config.env"

# 按端口定位 auth_proxy，避免误杀目标地图的 node server.js（3000）
for pid in $(ss -tlnp 2>/dev/null | grep ":$CLOUDTOP_PORT " | sed -n 's/.*pid=\([0-9]*\).*/\1/p'); do
  echo "停止 auth_proxy pid=$pid"; kill "$pid" 2>/dev/null || true
done
for p in websockify x11vnc fcitx5 xfce4-terminal thunar xfce4-session xfwm4 Xvfb; do
  if pgrep -x "$p" >/dev/null 2>&1; then echo "停止 $p"; pkill -x "$p" 2>/dev/null || true; fi
done
rm -f "$CLOUDTOP_HOME/dbus.env"
echo "已停止。目标地图网站（3000）未受影响。"
