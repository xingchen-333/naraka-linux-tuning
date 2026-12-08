#!/bin/bash
# 永劫无间 正确启停脚本(必须让 Steam 感知退出, 否则启动会报 AppError_16)
#   naraka-restart.sh stop     停止(结束启动器链, 等 Steam 清状态)
#   naraka-restart.sh start    通过 Steam 启动
#   naraka-restart.sh restart  停止 -> 等 Steam 清状态 -> 启动
set -e
export DISPLAY=:0 WAYLAND_DISPLAY=wayland-1 XDG_RUNTIME_DIR=/run/user/$(id -u)
STEAM_LOGS="$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam/logs/console_log.txt"
APPID=1203220

steam_clear() {
  for i in $(seq 1 24); do
    n=$(ps -eo pid,args | grep -cE "[A]ppId=$APPID|[S]tartGame.exe|[N]arakaBladepoint.exe" || true)
    if [ "$n" -le 0 ]; then echo "  Steam 已清理应用状态"; return 0; fi
    sleep 2
  done
  echo "  仍有残留, 再等 Steam 回收"; return 1
}

stop_game() {
  echo "[停止] 结束游戏与启动器链"
  pkill -TERM -f "[N]arakaBladepoint.exe" 2>/dev/null || true
  pkill -TERM -f "[S]tartGame.exe" 2>/dev/null || true
  sleep 5
  pkill -KILL -f "[S]tartGame.exe" 2>/dev/null || true
  sleep 3
  steam_clear
}

start_game() {
  echo "[启动] steam://rungameid/$APPID"
  setsid xdg-open "steam://rungameid/$APPID" >/dev/null 2>&1 < /dev/null &
  for i in $(seq 1 24); do
    if pgrep -f "[N]arakaBladepoint.exe" >/dev/null; then echo "  游戏已启动 (等待 $((i*5)) 秒)"; return 0; fi
    sleep 5
  done
  echo "  未启动, 检查 Steam 日志:"; grep -a "$APPID" "$STEAM_LOGS" | tail -3 | cut -c1-140
  return 1
}

case "${1:-restart}" in
  stop) stop_game ;;
  start) start_game ;;
  restart) stop_game; start_game ;;
  *) echo "用法: naraka-restart.sh [stop|start|restart]"; exit 1 ;;
esac
