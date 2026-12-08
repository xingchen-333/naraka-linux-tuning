#!/usr/bin/env bash
# 永劫内存预算监控: 验证"游戏+系统 <= 6GB"这类预算目标
APPID=1203220
INTERVAL=3
echo "按 Ctrl+C 结束。每 $INTERVAL 秒采样一次。"
printf '%-8s %-10s %-10s %-10s %-8s %-8s\n' 时刻 游戏RSS 游戏Swap 工作集 系统可用 总Swap
while true; do
  PID=$(pgrep -f '[N]arakaBladepoint' | head -1)
  if [ -n "$PID" ]; then
    RSS=$(awk '/^VmRSS/{printf "%d", $2/1024}' /proc/$PID/status 2>/dev/null)
    SWP=$(awk '/^VmSwap/{printf "%d", $2/1024}' /proc/$PID/status 2>/dev/null)
    WS=$((RSS+SWP))
  else
    RSS=0; SWP=0; WS=0
  fi
  AVAIL=$(free -m | awk 'NR==2{print $7}')
  TSW=$(free -m | awk 'NR==3{print $3}')
  printf '%-8s %-10s %-10s %-10s %-8s %-8s\n' "$(date +%H:%M:%S)" "$RSS"MB "$SWP"MB "$WS"MB "$AVAIL"MB "$TSW"MB
  sleep $INTERVAL
done
