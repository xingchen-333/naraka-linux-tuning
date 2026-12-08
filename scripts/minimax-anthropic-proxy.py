#!/usr/bin/env python3
"""
minimax-anthropic-proxy.py
==========================
把 MiniMax 的 Anthropic 协议端点包装成 Craft Anything 能直接用的 Anthropic 后端。

为什么需要这个代理
------------------
Craft Anything 的 --kind anthropic 走标准 Anthropic SDK, 认证头是:
    x-api-key: <KEY>
    anthropic-version: 2023-06-01
但 MiniMax 的 Anthropic 兼容端点只认:
    Authorization: Bearer <TOKEN>
用 x-api-key 直连会被拒: 401 {"code":401,"message":"token is required"}

两种解法:
  A) 直接用 --kind openai_compatible  -> 不行, MiniMax 这条路由返回
     503 direct_route_not_configured (该 token 只开通了 Anthropic 路由)
  B) 起一个本地代理做头转换 -> 本文件, 通用且不碰 Craft Anything 内部

用法:
    python3 scripts/minimax-anthropic-proxy.py --port 18765
    然后:
      craft-anything-cli ai add MiniMax --kind anthropic \
        --base-url "http://127.0.0.1:18765" \
        --model "MiniMax-M3.1-Flash" --key-env MINIMAX_CA_TOKEN

安全性:
  * 只监听 127.0.0.1
  * token 从 MCode 的本地凭据文件现读, 不落盘、不进命令行、不打日志
  * token 过期会自动用 refresh_token 续期
"""

import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

AUTH_FILE = os.path.expanduser(
    "~/.minimax/auth/prod/cn/mcode-public/auth.json")
UPSTREAM = "https://agent.minimax.cn/mavis/api/v1/llm/v1/messages"
REFRESH_URL = "https://agent.minimax.cn/mavis/api/v1/oauth/token"

# 提前 120 秒认为过期, 避免边界失败
SKEW_MS = 120_000


def _records():
    with open(AUTH_FILE, encoding="utf-8") as f:
        data = json.load(f)
    for _, v in (data.get("records") or {}).items():
        if v.get("accessToken"):
            return v
    return None


# 刷新后的 token 只缓存在内存里, **不写回** MCode 的凭据文件。
# (凭据文件属于运行中的 MCode 自己的状态, 本进程无权修改。)
_CACHE = {"token": None, "exp_ms": 0}


def current_token():
    """取当前 access token; 过期则用 refresh_token 续期(只缓存在内存)"""
    now_ms = int(time.time() * 1000)
    if _CACHE["token"] and _CACHE["exp_ms"] - SKEW_MS > now_ms:
        return _CACHE["token"]

    rec = _records()
    if not rec:
        raise RuntimeError("读不到 MiniMax 凭据: " + AUTH_FILE)
    exp = int(rec.get("expiresAtMs") or 0)
    if exp and exp - SKEW_MS > now_ms:
        _CACHE["token"] = rec["accessToken"]
        _CACHE["exp_ms"] = exp
        return rec["accessToken"]

    # 需要续期
    rt = rec.get("refreshToken")
    if not rt:
        return rec["accessToken"]
    body = json.dumps({
        "grant_type": "refresh_token",
        "refresh_token": rt,
        "client_id": rec.get("clientId", "mcode-public"),
    }).encode()
    req = urllib.request.Request(
        REFRESH_URL, data=body,
        headers={"Content-Type": "application/json"},
        method="POST")
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            out = json.loads(r.read().decode())
        new = out.get("access_token") or out.get("accessToken")
        if new:
            _CACHE["token"] = new
            _CACHE["exp_ms"] = (now_ms + int(out.get("expires_in", 3600)) * 1000)
            sys.stderr.write("[proxy] token refreshed, valid for %s s\n"
                             % out.get("expires_in", "?"))
            return new
    except Exception as e:
        sys.stderr.write("[proxy] refresh failed: %s\n" % e)
    return rec["accessToken"]


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *a):
        # 不记录任何含 token 的内容
        sys.stderr.write("[proxy] " + (fmt % a) + "\n")

    def _send(self, code, body: bytes, ctype="application/json"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path.rstrip("/") in ("/health", "/v1/health"):
            self._send(200, json.dumps({"ok": True,
                                        "upstream": UPSTREAM}).encode())
        else:
            self._send(404, b'{"error":"not found"}')

    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b"{}"
        try:
            payload = json.loads(raw.decode("utf-8"))
        except Exception:
            payload = {}

        # 透传模型与全部参数, 只替换认证头
        token = current_token()
        req = urllib.request.Request(
            UPSTREAM, data=raw,
            headers={
                "Content-Type": "application/json",
                "Authorization": "Bearer " + token,
                "anthropic-version": "2023-06-01",
            },
            method="POST")
        try:
            with urllib.request.urlopen(req, timeout=300) as r:
                body = r.read()
                self._send(r.status, body)
        except urllib.error.HTTPError as e:
            body = e.read()
            try:
                msg = json.loads(body.decode("utf-8"))
            except Exception:
                msg = {"raw": body.decode("utf-8", "replace")[:500]}
            # 401 说明 token 真失效了, 提示但不泄露
            if e.code == 401:
                msg = {"error": {"type": "authentication_error",
                                 "message": "MiniMax token rejected"}}
            self._send(e.code, json.dumps(msg).encode())
        except Exception as e:
            self._send(502, json.dumps(
                {"error": {"type": "upstream_error",
                           "message": str(e)[:300]}}).encode())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=18765)
    ap.add_argument("--host", default="127.0.0.1")
    a = ap.parse_args()
    srv = ThreadingHTTPServer((a.host, a.port), Handler)
    sys.stderr.write("[proxy] listening on http://%s:%d -> %s\n"
                     % (a.host, a.port, UPSTREAM))
    srv.serve_forever()


if __name__ == "__main__":
    main()
