#!/usr/bin/env bash
# ============================================================================
#  断电(电池供电)时保持帧时间稳定 —— 只掉帧率, 不抖动
#
#  背景 (实测, i5-13500H + RTX 4050 Laptop):
#    断电时 GPU 功耗墙从 80W 掉到 55W -> 40W (随电量继续下调),
#    GPU 实耗被死钉在 40.00W (39.94~40.06, 几乎零波动)。
#    -> 这一项**只掉帧率, 不造成抖动**, 属正常行为, 无需修。
#
#  真正的抖动源是 CPU 的深 C-state:
#    state3 C3_ACPI 的唤醒延迟 = **1048 us = 1.05 ms**
#    而 127.8 FPS 时每帧只有 7.8 ms 预算 -> 1ms 唤醒延迟 = 0.13 帧的抖动。
#    空闲核掉进 C3, 负载来了要 1ms 才醒, 且**不可预测** -> 就是"卡一下"。
#    实测 C3 累计驻留 68.5 亿 us, 是所有 state 里占比最大的。
#
#  做法: 游戏运行时禁用 C3 (保留 C1/C2, 它们延迟只有 1us / 127us, 可忽略)
#  代价: 略耗电(空闲核不再深度睡眠), 但换帧时间稳定。
#
#  用法:
#     sudo scripts/battery-stable.sh on     # 禁用 C3 (游戏前执行)
#     sudo scripts/battery-stable.sh off    # 恢复
#     sudo scripts/battery-stable.sh status # 看当前状态
# ============================================================================
set -uo pipefail

# 延迟超过 500us 的 C-state 才算"会造成可见抖动"的
LATENCY_THRESHOLD_US=500

find_deep_states() {
  local c=$1 s
  for s in /sys/devices/system/cpu/cpu$c/cpuidle/state*; do
    [ -d "$s" ] || continue
    local lat
    lat=$(cat "$s/latency" 2>/dev/null || echo 0)
    if [ "$lat" -gt "$LATENCY_THRESHOLD_US" ] 2>/dev/null; then
      echo "$s"
    fi
  done
}

all_cpus() { ls -d /sys/devices/system/cpu/cpu[0-9]* 2>/dev/null | sed 's#.*/cpu##' | grep -E '^[0-9]+$'; }

case "${1:-status}" in
  on)
    [ "$(id -u)" -eq 0 ] || { echo "需要 root: sudo $0 on"; exit 1; }
    n=0
    for c in $(all_cpus); do
      for s in $(find_deep_states "$c"); do
        if [ -w "$s/disable" ]; then
          echo 1 > "$s/disable" 2>/dev/null && n=$((n+1))
        fi
      done
    done
    echo "已禁用 $n 个深 C-state (延迟 > ${LATENCY_THRESHOLD_US}us)"
    echo "验证: $0 status"
    ;;
  off)
    [ "$(id -u)" -eq 0 ] || { echo "需要 root: sudo $0 off"; exit 1; }
    n=0
    for c in $(all_cpus); do
      for s in /sys/devices/system/cpu/cpu$c/cpuidle/state*; do
        [ -w "$s/disable" ] && echo 0 > "$s/disable" 2>/dev/null && n=$((n+1))
      done
    done
    echo "已恢复 $n 个 C-state"
    ;;
  status)
    echo "C-state 状态 (延迟 > ${LATENCY_THRESHOLD_US}us 的会被 on 禁用):"
    c=${2:-0}
    for s in /sys/devices/system/cpu/cpu$c/cpuidle/state*; do
      [ -d "$s" ] || continue
      nm=$(cat "$s/name" 2>/dev/null)
      lat=$(cat "$s/latency" 2>/dev/null)
      dis=$(cat "$s/disable" 2>/dev/null)
      flag=""
      [ "$lat" -gt "$LATENCY_THRESHOLD_US" ] 2>/dev/null && flag="  <-- 抖动源"
      [ "$dis" = "1" ] && flag="$flag  [已禁用]"
      printf "  cpu%s %-10s latency=%-6sus disable=%s%s\n" "$c" "$nm" "$lat" "$dis" "$flag"
    done
    ;;
  *)
    echo "用法: $0 [on|off|status]"
    exit 1
    ;;
esac
