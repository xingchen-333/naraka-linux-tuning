#!/usr/bin/env bash
# ============================================================================
#  内存削减: 把实测有效的杠杆做成可执行动作
#
#  背景(实测, 见 docs/FINDINGS.md 13.11):
#    游戏 RSS 8.8 GB, 系统 15.6 GB, 桌面端另占 2.4 GB
#    断电时 MemAvailable 只剩 1.8 GB -> 换页 -> 卡顿
#
#  已经**实测证明无效**的杠杆(不要再试):
#    - 降分辨率:      渲染目标总共才 38 MB, 降到 720p@0.5 只省 27 MB (0.3%)
#    - 删非中文语音:  游戏根本不读(atime 停在安装时), 只省磁盘不省内存
#    - 画质 12 项:    已经全 0
#
#  真正有效(按收益排序):
#    A. 桌面端减负   最多 2.4 GB   electron 1402 + plasmashell 501 + kwin 311
#    B. 关游戏音频   ~3 GB        但会没声音
#    C. renderScale  ~8 MB 内存 + 显存/帧率
#
#  用法:
#     scripts/mem-slim.sh report          # 只报告, 不动任何东西
#     scripts/mem-slim.sh desktop         # 关掉桌面端后台(会关掉 MCode 自己!)
#     scripts/mem-slim.sh scale 0.6       # 降 renderScale
#     scripts/mem-slim.sh audio-off       # 关游戏音频(无声)
#     scripts/mem-slim.sh audio-on        # 恢复音频
# ============================================================================
set -uo pipefail

GAME="$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/common/NARAKA BLADEPOINT"
QCFG="$GAME/NarakaBladepoint_Data/QualitySettingsData.txt"
AUDIO="$GAME/NarakaBladepoint_Data/StreamingAssets/Audio/GeneratedSoundBanks/Windows"
BACKUP="$HOME/naraka-tuning-backups"

mkdir -p "$BACKUP"

report() {
  echo "===== 内存现状 ====="
  free -m | head -3
  echo
  echo "===== 桌面端占用(可减负) ====="
  ps -eo comm,rss | awk '
    $1 ~ /electron/    { e += $2; en++ }
    $1 ~ /plasmashell/ { p += $2 }
    $1 ~ /kwin/        { k += $2 }
    $1 ~ /fcitx/       { f += $2 }
    END {
      printf "  electron      %2d 个  %5.0f MB\n", en, e/1024
      printf "  plasmashell          %5.0f MB\n", p/1024
      printf "  kwin                 %5.0f MB\n", k/1024
      printf "  fcitx5               %5.0f MB\n", f/1024
      printf "  合计                 %5.0f MB\n", (e+p+k+f)/1024
    }'
  echo
  echo "===== 游戏 ====="
  GPID=$(pgrep -f '[N]arakaBladepoint' | head -1)
  if [ -n "$GPID" ]; then
    grep -E 'VmRSS|VmSwap' /proc/$GPID/status | sed 's/^/  /'
  else
    echo "  游戏未运行"
  fi
  echo
  echo "===== 已实测无效的杠杆(别再试) ====="
  echo "  - 降分辨率: 渲染目标仅 38 MB, 省不到 0.3%"
  echo "  - 删非中文语音: 游戏不读(atime 停在安装时), 只省磁盘"
  echo "  - 画质 12 项: 已全 0"
}

slim_desktop() {
  echo "!!! 这会关掉 MCode 自己(electron), 你可能看不到后续输出 !!!"
  echo "    建议在终端里跑, 或确认后按 Ctrl+C 取消"
  read -r -p "继续? [y/N] " a
  [ "$a" = "y" ] || { echo "已取消"; return; }
  # 只关后台的 electron(非当前会话主进程)
  pkill -f '[e]lectron43/electron --type=' 2>/dev/null && echo "已关闭 electron 子进程"
  echo "完成。重开应用即可恢复。"
}

set_scale() {
  local v="$1"
  [ -f "$QCFG" ] || { echo "找不到 $QCFG"; return 1; }
  cp -p "$QCFG" "$BACKUP/QualitySettingsData.$(date +%Y%m%d-%H%M%S).txt"
  python3 - "$QCFG" "$v" <<'PY'
import json, sys
p, v = sys.argv[1], float(sys.argv[2])
d = json.load(open(p, encoding="utf-8"))
d["l22SystemQualitySetting"]["renderScale"] = v
json.dump(d, open(p, "w", encoding="utf-8"), ensure_ascii=False, separators=(",", ":"))
print("  renderScale ->", v)
PY
  echo "  重启游戏后生效"
}

audio_off() {
  echo "!!! 关闭音频: 游戏会没有声音, 省约 3 GB 内存 !!!"
  [ -d "$AUDIO" ] || { echo "找不到音频目录"; return 1; }
  mkdir -p "$BACKUP/audio-disabled"
  n=0
  for f in "$AUDIO"/*.pck; do
    b=$(basename "$f")
    [ "$b" = "Init.pck" ] && continue   # Init 是必需的, 保留
    mv "$f" "$BACKUP/audio-disabled/" 2>/dev/null && n=$((n+1))
  done
  echo "  已移走 $n 个 pck 到 $BACKUP/audio-disabled/"
  echo "  恢复: scripts/mem-slim.sh audio-on"
  echo "  注意: Steam 校验完整性时可能重新下载"
}

audio_on() {
  [ -d "$BACKUP/audio-disabled" ] || { echo "没有备份可恢复"; return; }
  n=0
  for f in "$BACKUP/audio-disabled"/*.pck; do
    [ -f "$f" ] || continue
    mv "$f" "$AUDIO/" && n=$((n+1))
  done
  echo "  已恢复 $n 个 pck"
}

case "${1:-report}" in
  report)     report ;;
  desktop)    slim_desktop ;;
  scale)      set_scale "${2:-0.6}" ;;
  audio-off)  audio_off ;;
  audio-on)   audio_on ;;
  *) echo "用法: $0 [report|desktop|scale <值>|audio-off|audio-on]"; exit 1 ;;
esac
