#!/usr/bin/env bash
# ============================================================================
#  把 MiniMax 接进 Craft Anything (让这个仓库的二进制取证走 MiniMax)
#
#  背景与坑: 见 docs/AI-BACKENDS.md
#  核心问题: MiniMax 的 Anthropic 端点只认 "Authorization: Bearer",
#            而 Craft Anything 的 anthropic 后端发的是 "x-api-key" ->
#            直连 401; 换 openai_compatible 则 503 (该 token 只开了 Anthropic 路由)。
#  解法: 起一个本地代理做认证头转换, 其余原样透传。
#
#  用法:
#     scripts/setup-craft-anything.sh start     # 起代理 + 注册后端 + 验证
#     scripts/setup-craft-anything.sh stop      # 停代理
#     scripts/setup-craft-anything.sh status    # 看状态
# ============================================================================
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PORT="${NARAKA_CA_PROXY_PORT:-18765}"
MODEL="${NARAKA_CA_MODEL:-MiniMax-M3.1-Flash}"
NAME="${NARAKA_CA_BACKEND:-MiniMax}"
PROXY_PID_FILE="/tmp/craft-anything-minimax-proxy.pid"
LOG_FILE="/tmp/craft-anything-minimax-proxy.log"

say()  { printf '\033[1;36m==\033[0m %s\n' "$*"; }
ok()   { printf '  \033[0;32m[OK]\033[0m %s\n' "$*"; }
warn() { printf '  \033[0;33m[!]\033[0m %s\n' "$*"; }
bad()  { printf '  \033[0;31m[X]\033[0m %s\n' "$*"; }

stop_proxy() {
  if [ -f "$PROXY_PID_FILE" ]; then
    PID="$(cat "$PROXY_PID_FILE")"
    if kill -0 "$PID" 2>/dev/null; then
      kill "$PID" 2>/dev/null && ok "已停止代理 (pid $PID)"
    else
      warn "代理进程已不在 (pid $PID)"
    fi
    rm -f "$PROXY_PID_FILE"
  else
    warn "没有记录的代理进程"
  fi
}

start_proxy() {
  if [ -f "$PROXY_PID_FILE" ] && kill -0 "$(cat "$PROXY_PID_FILE")" 2>/dev/null; then
    ok "代理已在运行 (pid $(cat "$PROXY_PID_FILE"))"
    return 0
  fi
  command -v python3 >/dev/null || { bad "需要 python3"; return 1; }
  nohup python3 "$HERE/minimax-anthropic-proxy.py" --port "$PORT" > "$LOG_FILE" 2>&1 &
  echo $! > "$PROXY_PID_FILE"
  sleep 2
  if curl -s -m 8 "http://127.0.0.1:$PORT/health" | grep -q '"ok"'; then
    ok "代理已启动 (pid $(cat "$PROXY_PID_FILE"), http://127.0.0.1:$PORT)"
  else
    bad "代理启动失败, 见 $LOG_FILE"; tail -5 "$LOG_FILE"; return 1
  fi
}

register() {
  command -v craft-anything-cli >/dev/null || { bad "没装 craft-anything-cli"; return 1; }
  craft-anything-cli ai remove "$NAME" >/dev/null 2>&1
  # key 从环境变量读, 永远不进命令行; 代理本身会换成真正的 Bearer token
  export MINIMAX_CA_TOKEN="local-proxy"
  if craft-anything-cli ai add "$NAME" --kind anthropic \
       --base-url "http://127.0.0.1:$PORT" --model "$MODEL" \
       --key-env MINIMAX_CA_TOKEN >/dev/null 2>&1; then
    ok "已注册后端 '$NAME' -> http://127.0.0.1:$PORT ($MODEL)"
  else
    bad "注册后端失败"; return 1
  fi
  echo
  say "连通性验证 (version_only=false 才是真的通了)"
  craft-anything-cli ai test "$NAME"
}

case "${1:-start}" in
  start)
    say "启动代理"; start_proxy || exit 1
    echo; say "注册后端"; register
    ;;
  stop)  stop_proxy ;;
  status)
    say "代理进程"
    if [ -f "$PROXY_PID_FILE" ] && kill -0 "$(cat "$PROXY_PID_FILE")" 2>/dev/null; then
      ok "运行中 (pid $(cat "$PROXY_PID_FILE"))"
    else
      warn "未运行"
    fi
    echo; say "已配置后端"
    craft-anything-cli ai list 2>/dev/null | python3 -c "
import json,sys
try:
    for b in json.load(sys.stdin):
        print('  %-16s kind=%-18s model=%-22s url=%s' % (
            b.get('name'), b.get('kind'), b.get('model'), b.get('base_url')))
except Exception as e:
    print('  (读取失败: %s)' % e)
"
    ;;
  *) echo "用法: $0 [start|stop|status]"; exit 1 ;;
esac
