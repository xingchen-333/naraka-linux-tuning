#!/usr/bin/env bash
# 永劫无间 Linux 环境体检报告
APPID=1203220
say()  { printf '\033[1;36m==\033[0m %s\n' "$*"; }
ok()   { printf '  \033[32m[OK]\033[0m %s\n' "$*"; }
warn() { printf '  \033[33m[!]\033[0m %s\n' "$*"; }
bad()  { printf '  \033[31m[X]\033[0m %s\n' "$*"; }

MEM_AVAIL=$(free -m | awk 'NR==2{print $7}')
SWAP_USED=$(free -m | awk 'NR==3{print $3}')
PL=$(nvidia-smi -q -d POWER 2>/dev/null | awk '/Current Power Limit/{print $(NF-1); exit}')

say "硬件"
ok "CPU: $(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2- | xargs)"
ok "内存: $(awk '/MemTotal/{printf "%d GB", $2/1048576}' /proc/meminfo) | 可用 $MEM_AVAIL MB | swap 已用 $SWAP_USED MB"
if command -v nvidia-smi >/dev/null 2>&1; then
  ok "GPU: $(nvidia-smi --query-gpu=name --format=csv,noheader)"
  echo "     功耗上限 $PL W  (插电 80W, 电池供电会掉到 ~55W)"
  for d in /sys/class/drm/card[0-9]*; do
    [ -e "$d/device/uevent" ] || continue
    DRV=$(grep -m1 DRIVER "$d/device/uevent" 2>/dev/null | cut -d= -f2)
    CONN=""
    for c in "$d"-*/status; do
      [ -e "$c" ] && [ "$(cat $c)" = connected ] && CONN=" <- 内屏接在这里"
    done
    echo "     $(basename $d): 驱动 $DRV$CONN"
  done
fi

say "供电(最容易踩的坑)"
if [ "$(cat /sys/class/power_supply/ADP0/online 2>/dev/null)" = "1" ]; then
  ok "已插电 (电池 $(cat /sys/class/power_supply/BAT0/capacity 2>/dev/null)%)"
else
  bad "未插电! 电池供电时 GPU 功耗上限从 80W 掉到 ~55W, 帧率明显下滑"
fi

say "Steam / Proton"
ROOT=""
for c in "$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam" "$HOME/.local/share/Steam" "$HOME/.steam/root"; do
  [ -d "$c/steamapps/common" ] && { ROOT="$c"; break; }
done
[ -n "$ROOT" ] && ok "Steam: $ROOT" || bad "找不到 Steam"
LOGDIR="$ROOT/steamapps/compatdata/$APPID/pfx/drive_c/users/steamuser/AppData/LocalLow/24Entertainment/Naraka"
if [ -f "$LOGDIR/Player.log" ]; then
  R=$(grep -a -A6 '^Direct3D:' "$LOGDIR/Player.log" | grep -a 'Renderer:' | head -1 | sed 's/^ *//')
  case "$R" in
    *NVIDIA*) ok "渲染器: $R" ;;
    *Intel*)  bad "渲染器: $R  <- 跑在核显上, 会闪退" ;;
    *) [ -n "$R" ] && warn "渲染器: $R" ;;
  esac
  API=$(grep -a -m1 -oE 'Direct3D 1[12]' "$LOGDIR/Player.log" | head -1)
  [ -n "$API" ] && ok "API: $API  (DX11=DXVK 快; DX12=vkd3d 慢但理论上支持 Reflex)"
  DEV=$(grep -c "device removed" "$LOGDIR/Player.log" 2>/dev/null)
  [ "$DEV" != "0" ] && bad "本次会话出现 device removed (GPU 挂起)" || ok "本次会话无 device removed"
fi

say "已生效的调优"
if [ -f "$ROOT/steamapps/common/NARAKA BLADEPOINT/dxvk.conf" ]; then
  echo "  dxvk.conf:"; grep -vE '^#|^$' "$ROOT/steamapps/common/NARAKA BLADEPOINT/dxvk.conf" | sed 's/^/    /'
else
  warn "没有 dxvk.conf"
fi
if [ -f /etc/ananicy.d/00-naraka.rules ]; then ok "ananicy 规则已安装"; else warn "ananicy 规则未安装"; fi
systemctl is-active ananicy-cpp >/dev/null 2>&1 && ok "ananicy-cpp 运行中" || warn "ananicy-cpp 未运行"
systemctl --user is-active gamemoded >/dev/null 2>&1 && ok "gamemoded 运行中" || warn "gamemoded 未运行(游戏不会自动拿优先级)"
if grep -P '"EnableShaderBackgroundProcessing"\s+"0"' "$ROOT/config/config.vdf" >/dev/null 2>&1; then
  ok "Steam 着色器后台处理已关闭(客户端启动不再搬 GB 级缓存)"
else
  warn "Steam 着色器后台处理仍开启, 客户端启动会很慢"
fi

say "进程状态"
GP=$(pgrep -f '[N]arakaBladepoint' | head -1)
if [ -n "$GP" ]; then
  ok "游戏运行中 nice=$(ps -o ni= -p $GP | tr -d ' ') RSS=$(awk '/VmRSS/{printf "%dMB", $2/1024}' /proc/$GP/status)"
  echo "     缺页 minor=$(awk '/^min_flt/{print $2}' /proc/$GP/stat) major=$(awk '/^maj_flt/{print $2}' /proc/$GP/stat)  <- major 高 = 在从 swap 换页, 卡顿主因"
else
  warn "游戏未运行"
fi

say "最近一次游戏日志里的 GC 停顿(每次都是主线程冻结)"
grep -oE "Total: [0-9.]+ ms" "$LOGDIR/Player.log" 2>/dev/null | tail -8 | sed 's/^/  /'
