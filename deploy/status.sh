#!/usr/bin/env bash
# CloudTop 健康检查 + 打印登录信息（对应指南 3.2）
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$DIR/config.env"
SID="${AGENT_RUNTIME_SANDBOX_ID:-<在沙箱内执行以自动填入>}"

ok()  { echo "  ✅ $1"; }
bad() { echo "  ❌ $1"; }
chk() { if eval "$2" >/dev/null 2>&1; then ok "$1"; else bad "$1"; fi; }

echo "===== CloudTop 状态 ====="
echo "[进程]（容器沙箱内可能看不到，属正常，以端口/认证/分辨率为准）"
for p in Xvfb xfce4-session xfwm4 fcitx5 x11vnc websockify auth_proxy.py; do
  if pgrep -f "$p" >/dev/null 2>&1; then ok "$p"; else bad "$p（容器内不可见时忽略）"; fi
done

echo "[端口]"
chk "$CLOUDTOP_PORT 认证入口监听"      "ss -tln | grep -q ':$CLOUDTOP_PORT '"
chk "$CLOUDTOP_VNC_PORT noVNC 网桥监听" "ss -tln | grep -q ':$CLOUDTOP_VNC_PORT '"
chk "5900 VNC 仅回环监听"             "ss -tln | grep -q '127.0.0.1:5900 '"

echo "[认证层]"
C1=$(curl -s --noproxy '*' -o /dev/null -w '%{http_code}' -m 5 "http://127.0.0.1:$CLOUDTOP_PORT/" || echo 000)
C2=$(curl -s --noproxy '*' -o /dev/null -w '%{http_code}' -m 5 -u "$CLOUDTOP_USER:$CLOUDTOP_PASS" "http://127.0.0.1:$CLOUDTOP_PORT/vnc.html" || echo 000)
[ "$C1" = "401" ] && ok "无凭据返回 401" || bad "无凭据返回 $C1（期望 401）"
[ "$C2" = "200" ] && ok "带凭据访问 vnc.html 返回 200" || bad "带凭据返回 $C2（期望 200）"

echo "[分辨率]"
if command -v xdpyinfo >/dev/null 2>&1; then
  DIM=$(timeout 5 xdpyinfo -display "$CLOUDTOP_DISPLAY" 2>/dev/null | grep dimensions | head -1)
  [ -n "$DIM" ] && ok "$DIM" || bad "无法读取 $CLOUDTOP_DISPLAY"
else bad "xdpyinfo 未安装"; fi

echo
echo "===== 登录信息 ====="
echo "访问链接（方式 B · 平台预览网关，必须带全参数）:"
echo "https://webview.e2b.ap-nanjing.agentos-run.net/?x-cs-sandbox-id=$SID&x-cs-sandbox-port=$CLOUDTOP_PORT"
echo "用户名: $CLOUDTOP_USER"
echo "密码:   $CLOUDTOP_PASS"
echo "进去后点 Connect。桌面文件管理器初始目录: $CLOUDTOP_WORKDIR"
echo "日志: $CLOUDTOP_HOME/*.log"
