#!/usr/bin/env bash
# CloudTop 一键部署：缺什么装什么 + 中文环境 + 启动 + 自检（幂等）
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$DIR" || exit 1

PKGS="xvfb xfce4 xfce4-terminal thunar x11vnc novnc websockify \
fcitx5 fcitx5-chinese-addons fcitx5-frontend-gtk3 fcitx5-frontend-gtk4 im-config \
arc-theme papirus-icon-theme fonts-noto-cjk locales dbus-x11 \
python3 python3-pil xclip xdotool zenity"

if [ "${1:-}" = "--check" ]; then
  echo "===== 依赖检查 ====="
  for p in $PKGS; do dpkg -s "$p" >/dev/null 2>&1 && echo "  ✅ $p" || echo "  ❌ 缺 $p"; done
  exit 0
fi

[ "$(id -u)" -eq 0 ] || { echo "需要 root"; exit 1; }
command -v apt-get >/dev/null 2>&1 || { echo "需要 apt-get"; exit 1; }

MISSING=""
for p in $PKGS; do dpkg -s "$p" >/dev/null 2>&1 || MISSING="$MISSING $p"; done
if [ -n "$MISSING" ]; then
  echo "安装缺失依赖:$MISSING"
  DEBIAN_FRONTEND=noninteractive apt-get update -qq
  # shellcheck disable=SC2086
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $MISSING
else echo "依赖齐全"; fi

# 中文 locale
if ! locale -a 2>/dev/null | grep -qi 'zh_CN.utf8'; then
  locale-gen zh_CN.UTF-8 2>/dev/null || true
fi

# config.env 不存在时从模板生成随机 12 位密码
if [ ! -f config.env ]; then
  PW=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 12)
  cat > config.env <<EOF
# 由 deploy.sh 首次部署时生成；请按需修改 CLOUDTOP_PASS 等配置项
CLOUDTOP_HOME=$DIR/../runtime
CLOUDTOP_WORKDIR=$DIR/../..
CLOUDTOP_RES=1280x720x24
CLOUDTOP_LANG=zh_CN.UTF-8
CLOUDTOP_PORT=3100
CLOUDTOP_VNC_PORT=3001
CLOUDTOP_USER=admin
CLOUDTOP_PASS=$PW
CLOUDTOP_DISPLAY=:99
CLOUDTOP_RESIZE=scale
CLOUDTOP_START_BROWSER=0
CLOUDTOP_START_WORKBUDDY=0
EOF
  chmod 600 config.env
  echo "已生成 config.env（随机密码）"
fi

chmod +x "$DIR"/*.sh
bash "$DIR/start.sh"
echo
bash "$DIR/status.sh"
