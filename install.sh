#!/usr/bin/env bash
# ============================================================================
#  永劫无间 (Naraka: Bladepoint) on Linux - 一键调优
#  面向 AI 代理: 人类请把仓库链接交给你的 AI, 不要自己手动改游戏画质(会被游戏覆盖)
#
#  用法:
#     ./install.sh                          自动按(内存 x 有无独显)选预设
#     ./install.sh --preset dgpu-16g        手动指定预设
#     ./install.sh --preset igpu-8g --path /path/to/NARAKA   指定游戏目录(官网版/Proton)
#     ./install.sh --uninstall              还原
# ============================================================================
set -uo pipefail

APPID=1203220
GAMEDIRNAME="NARAKA BLADEPOINT"
DATADIRNAME="NarakaBladepoint_Data"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PRESET=""
GAME_PATH=""
MODE="install"

while [ $# -gt 0 ]; do
  case "$1" in
    --preset) PRESET="$2"; shift 2 ;;
    --preset=*) PRESET="${1#*=}"; shift ;;
    --path) GAME_PATH="$2"; shift 2 ;;
    --path=*) GAME_PATH="${1#*=}"; shift ;;
    --uninstall) MODE="uninstall"; shift ;;
    -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
    *) echo "未知参数: $1"; exit 1 ;;
  esac
done

say()  { printf '\033[1;36m==\033[0m %s\n' "$*"; }
ok()   { printf '  \033[32m[OK]\033[0m %s\n' "$*"; }
warn() { printf '  \033[33m[!]\033[0m %s\n' "$*"; }
bad()  { printf '  \033[31m[X]\033[0m %s\n' "$*"; }

# ---------------------------------------------------------------- 硬件判定
RAM_GB="$(awk '/MemTotal/{printf "%d", $2/1048576}' /proc/meminfo)"
HAS_DGPU=0
if command -v nvidia-smi >/dev/null 2>&1 && [ -e /dev/nvidiactl ]; then HAS_DGPU=1; fi
if [ "$HAS_DGPU" = "0" ] && lspci 2>/dev/null | grep -qiE "VGA.*(AMD|Radeon).*(Display|3D)"; then HAS_DGPU=1; fi

if [ -z "$PRESET" ]; then
  if [ "$HAS_DGPU" = "1" ]; then
    if [ "$RAM_GB" -ge 15 ]; then PRESET="dgpu-16g"; else PRESET="dgpu-8g"; fi
  else
    PRESET="igpu-8g"
  fi
fi
PRESET_FILE="$HERE/presets/$PRESET.json"
if [ ! -f "$PRESET_FILE" ]; then
  bad "预设不存在: $PRESET (可选: dgpu-16g / dgpu-8g / igpu-8g)"
  exit 1
fi

# ---------------------------------------------------------------- 找游戏目录
find_game() {
  local c d
  # 1) Steam (flatpak / 原生 / root 软链)
  for c in "$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/common/$GAMEDIRNAME" \
           "$HOME/.local/share/Steam/steamapps/common/$GAMEDIRNAME" \
           "$HOME/.steam/root/steamapps/common/$GAMEDIRNAME"; do
    [ -d "$c/$DATADIRNAME" ] && { echo "$c"; return 0; }
  done
  # 2) 官网版 / WeGame (Linux 下跑 Windows 版, 位于 Proton 前缀内)
  for c in "$HOME/protonprefix/drive_c/Program Files/Netease" \
           "$HOME/.protonprefix/drive_c/Program Files/Netease" \
           "$HOME/Games" "$HOME/.local/share/Naraka" \
           "$HOME/.wine/drive_c/Program Files/Netease"; do
    [ -d "$c" ] || continue
    d=$(find "$c" -maxdepth 5 -type d -name "$DATADIRNAME" 2>/dev/null | head -1)
    [ -n "$d" ] && { echo "$(dirname "$d")"; return 0; }
  done
  # 3) 兜底: 家目录浅层搜索
  d=$(find "$HOME" -maxdepth 6 -type d -name "$DATADIRNAME" \
        -not -path "*/.cache/*" -not -path "*/node_modules/*" -not -path "*/.git/*" 2>/dev/null | head -1)
  [ -n "$d" ] && { echo "$(dirname "$d")"; return 0; }
  return 1
}

if [ -n "$GAME_PATH" ]; then
  GAME_DIR="$GAME_PATH"
else
  GAME_DIR="$(find_game)"
fi
if [ -z "$GAME_DIR" ] || [ ! -d "$GAME_DIR/$DATADIRNAME" ]; then
  bad "找不到游戏目录(Steam 版 / 官网版 / Proton 前缀都没搜到)"
  bad "用 --path 指定, 例如: ./install.sh --path '/path/to/NARAKA BLADEPOINT'"
  exit 1
fi
QCFG="$GAME_DIR/$DATADIRNAME/QualitySettingsData.txt"
DXVKCONF="$GAME_DIR/dxvk.conf"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$GAME_DIR/tuning-backup-$STAMP"

# ---------------------------------------------------------------- 卸载
if [ "$MODE" = "uninstall" ]; then
  say "还原备份"
  LAST="$(ls -dt "$GAME_DIR"/tuning-backup-* 2>/dev/null | head -1)"
  if [ -n "$LAST" ]; then
    [ -f "$LAST/QualitySettingsData.txt" ] && cp -p "$LAST/QualitySettingsData.txt" "$QCFG" && ok "已还原 QualitySettingsData.txt"
    [ -f "$LAST/dxvk.conf" ] && cp -p "$LAST/dxvk.conf" "$DXVKCONF" && ok "已还原 dxvk.conf"
  else
    warn "没找到备份目录"
  fi
  exit 0
fi

say "环境判定"
ok "内存: ${RAM_GB} GB"
if [ "$HAS_DGPU" = "1" ]; then DGPU_DESC="有"; else DGPU_DESC="无(纯核显)"; fi
ok "独显: $DGPU_DESC"
ok "预设: $PRESET"
ok "游戏目录: $GAME_DIR"

say "备份"
mkdir -p "$BACKUP_DIR"
[ -f "$QCFG" ] && cp -p "$QCFG" "$BACKUP_DIR/QualitySettingsData.txt" && ok "QualitySettingsData.txt"
[ -f "$DXVKCONF" ] && cp -p "$DXVKCONF" "$BACKUP_DIR/dxvk.conf" && ok "dxvk.conf"
ok "备份目录: $BACKUP_DIR"

say "应用画质预设 ($PRESET)"
if [ ! -f "$QCFG" ]; then
  warn "没有 QualitySettingsData.txt(游戏还没跑过?); 先启动一次游戏再执行"
  exit 1
fi
python3 - "$QCFG" "$PRESET_FILE" <<'PY'
import json, sys
cfg, preset = sys.argv[1], sys.argv[2]
d = json.load(open(cfg, encoding="utf-8"))
p = json.load(open(preset, encoding="utf-8"))
d["preset"] = p["preset"]
q = d.setdefault("l22GraphicQualityLevel", {})
for k, v in p["quality"].items():
    q[k] = v
s = d.setdefault("l22SystemQualitySetting", {})
for k, v in p["system"].items():
    s[k] = v
json.dump(d, open(cfg, "w", encoding="utf-8"), ensure_ascii=False, separators=(",", ":"))
print("  已合并(保留未涉及的字段)")
PY
ok "QualitySettingsData.txt 已更新"

say "写入 DXVK 配置"
python3 - "$PRESET_FILE" > /tmp/naraka_dxvk.conf <<'PY'
import json, sys
p = json.load(open(sys.argv[1], encoding="utf-8"))
print("# 永劫无间 - DXVK 调优 (由 install.sh 生成)")
for k, v in p.get("dxvk", {}).items():
    print("%s = %s" % (k, v))
print("dxvk.numCompilerThreads = 4")
PY
cat /tmp/naraka_dxvk.conf > "$DXVKCONF"
ok "dxvk.conf 已写入"

say "调度与集成"
if command -v ananicy-cpp >/dev/null 2>&1; then
  if sudo -n install -m644 "$HERE/config/00-naraka.rules" /etc/ananicy.d/00-naraka.rules 2>/dev/null; then
    sudo -n systemctl restart ananicy-cpp 2>/dev/null && ok "ananicy 规则已安装并重载"
  else
    warn "请手动: sudo install -m644 config/00-naraka.rules /etc/ananicy.d/ && sudo systemctl restart ananicy-cpp"
  fi
fi
systemctl --user enable --now gamemoded 2>/dev/null && ok "gamemoded 已启用" || warn "gamemoded 未启用(可选: sudo pacman -S gamemode lib32-gamemode)"
if [ -d "$HOME/.var/app/com.valvesoftware.Steam" ]; then
  flatpak override --user --talk-name=com.feralinteractive.GameMode \
                   --env=DXVK_HUD=1 --env=MALLOC_ARENA_MAX=2 \
                   com.valvesoftware.Steam 2>/dev/null && ok "Steam Flatpak: GameManager 总线 + DXVK HUD + malloc arena"
fi

say "验证"
GPID="$(pgrep -f '[N]arakaBladepoint' | head -1)"
if [ -n "$GPID" ]; then
  ok "游戏运行中 pid=$GPID nice=$(ps -o ni= -p $GPID | tr -d ' ')"
fi
echo "  核对游戏实际生效值: grep -o '{"preset".*}' '$QCFG' | tail -1"

say "建议项(软件改不了)"
echo "  1) 内存: 游戏工作集实测约 10GB"
echo "  2) 独显直连: BIOS -> Advanced -> ASUS Multiplexer -> Ultimate"
echo "  3) 插电玩: 电池供电时 GPU 功耗上限 80W -> 55W"
echo "  4) [必须手做] 游戏内关闭'其他玩家服装/武器特效'(加密 PlayerPrefs, 脚本改不了)"
echo ""
echo "  [人类] 不要手动改游戏内画质: 退出时游戏会把菜单设置写回配置文件, 覆盖预设。"
echo "  [AI 代理] 完整流程见 AGENTS.md; 改完必须核对游戏日志里的生效值。"
