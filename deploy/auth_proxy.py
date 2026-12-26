#!/usr/bin/env python3
"""CloudTop 入口认证代理（对应指南 1.1 的 :3000 auth_proxy.py，本部署改为 3100）。

职责：HTTP Basic Auth 认证 + 原始字节双向转发到 websockify。
WebSocket 升级天然透传（不做 HTTP 解析，只做首包头校验）。
"""
import base64
import os
import select
import socket
import threading
import time

PORT = int(os.environ.get('CLOUDTOP_PORT', '3100'))
VNC_PORT = int(os.environ.get('CLOUDTOP_VNC_PORT', '3001'))
USER = os.environ.get('CLOUDTOP_USER', 'admin')
PASS = os.environ.get('CLOUDTOP_PASS', '')
EXPECT = 'Basic ' + base64.b64encode(('%s:%s' % (USER, PASS)).encode()).decode()

# WebSocket 握手是浏览器新开的 TCP 连接，不保证携带 Authorization。
# 认证成功后按来源 IP 授予 30 分钟窗口，仅放行该 IP 的 Upgrade 请求。
authorized = {}
AUTH_TTL = 1800


def relay(client, upstream):
    try:
        while True:
            ready, _, _ = select.select([client, upstream], [], [], 120)
            if not ready:
                continue
            for sock in ready:
                data = sock.recv(65536)
                if not data:
                    return
                (upstream if sock is client else client).sendall(data)
    except Exception:
        pass
    finally:
        for sock in (client, upstream):
            try:
                sock.shutdown(socket.SHUT_RDWR)
            except Exception:
                pass
            try:
                sock.close()
            except Exception:
                pass


def unauthorized(conn):
    try:
        conn.sendall(
            b'HTTP/1.1 401 Unauthorized\r\n'
            b'WWW-Authenticate: Basic realm="CloudTop"\r\n'
            b'Content-Length: 0\r\nConnection: close\r\n\r\n'
        )
    except Exception:
        pass
    finally:
        try:
            conn.close()
        except Exception:
            pass


def handle(conn, peer_ip):
    try:
        conn.settimeout(10)
        buf = b''
        while b'\r\n\r\n' not in buf and len(buf) < 262144:
            chunk = conn.recv(65536)
            if not chunk:
                conn.close()
                return
            buf += chunk
        head, _, rest = buf.partition(b'\r\n\r\n')
        lines = head.split(b'\r\n')
        auth_ok = False
        is_upgrade = False
        for line in lines[1:]:
            low = line.lower()
            if low.startswith(b'authorization:') and line.split(b':', 1)[1].strip().decode('latin1') == EXPECT:
                auth_ok = True
            if low.startswith(b'upgrade:') and b'websocket' in low:
                is_upgrade = True
        if not auth_ok:
            now = time.time()
            ts = authorized.get(peer_ip, 0)
            if not (is_upgrade and now - ts < AUTH_TTL):
                unauthorized(conn)
                return
        if auth_ok:
            authorized[peer_ip] = time.time()

        upstream = socket.create_connection(('127.0.0.1', VNC_PORT), timeout=10)
        conn.settimeout(None)
        upstream.settimeout(None)
        upstream.sendall(buf)
        relay(conn, upstream)
    except Exception:
        try:
            conn.close()
        except Exception:
            pass


def main():
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(('0.0.0.0', PORT))
    srv.listen(100)
    print('auth_proxy listening on %d -> 127.0.0.1:%d' % (PORT, VNC_PORT), flush=True)
    while True:
        conn, addr = srv.accept()
        threading.Thread(target=handle, args=(conn, addr[0]), daemon=True).start()


if __name__ == '__main__':
    main()
