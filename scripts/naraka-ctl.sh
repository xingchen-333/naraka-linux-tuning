#!/bin/bash
# naraka-linux-tuning / naraka-ctl.sh
# ================================================
# 永劫无间的一体化 CLI: 操控 + 读窗口 + 读监控。
#
# 用法:
#   scripts/naraka-ctl.sh status              # 一次快照(场景/GC/内存/GPU/对象数)
#   scripts/naraka-ctl.sh watch [秒] [次数]   # 持续监控
#   scripts/naraka-ctl.sh shot [输出.png]     # 抓游戏画面(自动隐藏 IDE 再恢复)
#   scripts/naraka-ctl.sh fps [次数]           # HUD 帧率取证拼图
#   scripts/naraka-ctl.sh keepawake <命令...>  # 屏幕不熄灭地跑命令
#   scripts/naraka-ctl.sh restart              # 经 Steam 重启游戏
#   scripts/naraka-ctl.sh config <gc值>        # 改 boot.config 的 gc-max-time-slice
#   scripts/naraka-ctl.sh assets               # 运行时资产驻留
#   scripts/naraka-ctl.sh keys                 # 引擎键表与内部旋钮
#   scripts/naraka-ctl.sh inject <click|key>   # 桌面操控(**需用户授权 Plasma 输入设备权限**)

set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO" || exit 1
export PATH="$REPO/scripts:$PATH"

case "${1:-status}" in
  status)
    python3 scripts/snapshot.py "$@"
    ;;
  watch)
    python3 scripts/memcurve.py --interval "${2:-10}" --minutes "${3:-5}" --out /tmp
    ;;
  shot)
    OUT="${2:-/tmp/naraka-ctl-shot.png}"
    python3 scripts/kwin-game.py hide-ide >/dev/null 2>&1; sleep 2
    timeout 40 spectacle -b -n -f -o "$OUT" >/dev/null 2>&1
    python3 scripts/kwin-game.py show-ide >/dev/null 2>&1
    echo "$OUT"
    ;;
  fps)
    python3 scripts/hudfps.py sample "${2:-12}"
    echo "拼图: /tmp/naraka_hud_montage.png (由 AI 代理直接读图取数)"
    ;;
  keepawake)
    shift
    exec systemd-inhibit --what=idle:sleep --mode=block --who=naraka-ctl --why="测量需要屏幕常亮" "$@"
    ;;
  restart)
    bash scripts/steam-restart.sh restart
    ;;
  config)
    python3 - "$2" <<PYEOF
import json, os, re, shutil, sys
G = os.path.expanduser("~/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/common/NARAKA BLADEPOINT")
P = os.path.join(G, "NarakaBladepoint_Data/boot.config")
v = sys.argv[1]
shutil.copy2(P, P + ".naraka-ctl-bak")
s = open(P, encoding="utf-8").read()
s = re.sub(r"^gc-max-time-slice=.*$", "gc-max-time-slice=" + v, s, flags=re.M)
open(P, "w", encoding="utf-8").write(s)
print("gc-max-time-slice =", v, "(已备份)")
PYEOF
    ;;
  assets)
    python3 scripts/assetresidency.py
    ;;
  keys)
    PID=$(pgrep -f "[N]arakaBladepoint.exe" | head -1)
    [ -n "$PID" ] && python3 scripts/unity_keys.py --pid "$PID" --out docs/evidence/rea || echo "游戏没在跑"
    ;;
  inject)
    python3 scripts/desktop-input.py "${2:-status}" ${3:+} ${4:+}
    ;;
  *)
    grep "^#" "$0" | sed "s/^# //"
    ;;
esac