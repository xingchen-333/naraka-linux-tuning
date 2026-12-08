#!/usr/bin/env bash
# ============================================================================
#  永劫无间 (Naraka: Bladepoint) on Linux - 一键调优
#  作者: 用 Arch/CachyOS + Steam Flatpak + Proton 实测得出
#  用法:
#     ./install.sh                 # 自动按内存选预设
#     ./install.sh --preset ultra-low
#     ./install.sh --preset balanced
#     ./install.sh --preset quality
#     ./install.sh --uninstall     # 还原所有备份
# ============================================================================
set -uo pipefail

APPID=1203220
GAME_DIRNAME="NARAKA BLADEPOINT"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PRESET=""
MODE="install"

for a in "$@"; do
  case "$a" in
    --preset) PRESET=""; PRESET_NEXT=1 ;;
    --preset=*) PRESET="${a#*=}" ;;
    --uninstall) MODE="uninstall" ;;
  esac
done
if [ "${PRESET_NEXT:-0}" = "1" ]; then PRESET="$2"; fi

say()  { printf '\033[1;36m==\033[0m %s\n' "$*"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '  \033[33m!\033[0m %s\n' "$*"; }
err()  { printf '  \033[31m✗\033[0m %s\n' "$*"; }

# ---------------------------------------------------------------- Steam 路径
detect_steam() {
  for c in "$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam" \
           "$HOME/.local/share/Steam" "$HOME/.steam/root"; do
    [ -d "$c/steamapps/common" ] && { echo "$c"; return 0; }
  done
  return 1
}
STEAM_ROOT="$(detect_steam)"
if [ -z "$STEAM_ROOT" ]; then
  err "找不到 Steam 目录, 请确认 Steam 已安装"
  exit 1
fi
IS_FLATPAK=0
case "$STEAM_ROOT" in *".var/app/com.valvesoftware.Steam"*) IS_FLATPAK=1 ;; esac

GAME_DIR="$STEAM_ROOT/steamapps/common/$GAME_DIRNAME"
QCFG="$GAME_DIR/NarakaBladepoint_Data/QualitySettingsData.txt"
DXVKCONF="$GAME_DIR/dxvk.conf"
BACKUP_DIR="$STEAM_ROOT/steamapps/compatdata/$APPID/tuning-backup-$(date +%Y%m%d-%H%M%S)"
STAMP="$(date +%Y%m%d-%H%M%S)"

# ---------------------------------------------------------------- 内存/预设
RAM_GB="$(awk '/MemTotal/{printf "%d", $2/1048576}' /proc/meminfo)"
if [ -z "$PRESET" ]; then
  if   [ "$RAM_GB" -le 8  ]; then PRESET="ultra-low"
  elif [ "$RAM_GB" -le 16 ]; then PRESET="balanced"
  else                           PRESET="quality"; fi
fi
PRESET_FILE="$HERE/presets/$PRESET.json"
[ -f "$PRESET_FILE" ] || { err "预设不存在: $PRESET (可选: ultra-low / balanced / quality)"; exit 1; }

# ---------------------------------------------------------------- 卸载
if [ "$MODE" = "uninstall" ]; then
  say "还原备份"
  LAST="$(ls -dt "$STEAM_ROOT/steamapps/compatdata/$APPID"/tuning-backup-* 2>/dev/null | head -1)"
  if [ -n "$LAST" ]; then
    [ -f "$LAST/QualitySettingsData.txt" ] && cp -p "$LAST/QualitySettingsData.txt" "$QCFG" && ok "已还原游戏画质配置"
    [ -f "$LAST/dxvk.conf" ] && cp -p "$LAST/dxvk.conf" "$DXVKCONF" && ok "已还原 dxvk.conf"
    [ -f "$LAST/config.vdf" ] && cp -p "$LAST/config.vdf" "$STEAM_ROOT/config/config.vdf" && ok "已还原 Steam config.vdf"
  else
    warn "没有找到备份, 请手动检查"
  fi
  [ -f /etc/ananicy.d/00-naraka.rules ] && warn "ananicy 规则仍在 /etc/ananicy.d/00-naraka.rules, 请 sudo rm 它"
  exit 0
fi

say "环境检测"
ok "Steam: $STEAM_ROOT$([ $IS_FLATPAK = 1 ] && echo ' (Flatpak)')"
ok "内存: ${RAM_GB} GB"
ok "预设: $PRESET"
if [ ! -d "$GAME_DIR" ]; then err "没找到游戏目录: $GAME_DIR"; exit 1; fi
ok "游戏目录: $GAME_DIR"

# ---------------------------------------------------------------- 备份
say "备份现有配置"
mkdir -p "$BACKUP_DIR"
[ -f "$QCFG" ] && cp -p "$QCFG" "$BACKUP_DIR/QualitySettingsData.txt" && ok "QualitySettingsData.txt"
[ -f "$DXVKCONF" ] && cp -p "$DXVKCONF" "$BACKUP_DIR/dxvk.conf" && ok "dxvk.conf"
[ -f "$STEAM_ROOT/config/config.vdf" ] && cp -p "$STEAM_ROOT/config/config.vdf" "$BACKUP_DIR/config.vdf" && ok "config.vdf"
ok "备份目录: $BACKUP_DIR"

# ---------------------------------------------------------------- 游戏画质
say "应用画质预设 ($PRESET)"
if [ ! -f "$QCFG" ]; then
  warn "游戏还没跑过, 没有 QualitySettingsData.txt; 请先启动一次游戏再重新执行本脚本"
else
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
print("  已合并画质预设")
PY
  ok "QualitySettingsData.txt 已更新"
fi

# ---------------------------------------------------------------- DXVK
say "写入 DXVK 配置"
python3 - "$PRESET_FILE" > /tmp/naraka_dxvk.conf <<'PY'
import json, sys
p = json.load(open(sys.argv[1], encoding="utf-8"))
print("# 永劫无间 - DXVK 调优 (由 install.sh 生成)")
print("# 锁帧让帧时间恒定; hideIntegratedGraphics 强制走独显")
for k, v in p.get("dxvk", {}).items():
    print("%s = %s" % (k, v))
PY
cat /tmp/naraka_dxvk.conf > "$DXVKCONF"
ok "dxvk.conf 已写入"

# ---------------------------------------------------------------- ananicy
say "调度优先级 (ananicy-cpp)"
if [ -f /etc/ananicy.d/00-naraka.rules ]; then
  sudo install -m644 "$HERE/config/00-naraka.rules" /etc/ananicy.d/00-naraka.rules 2>/dev/null \
    && sudo systemctl restart ananicy-cpp 2>/dev/null && ok "ananicy 规则已安装并重载" \
    || warn "写入 /etc/ananicy.d 失败, 请手动执行: sudo install -m644 config/00-naraka.rules /etc/ananicy.d/"
elif command -v ananicy-cpp >/dev/null 2>&1; then
  warn "请手动安装 ananicy 规则(需要 root):"
  echo "     sudo install -m644 $HERE/config/00-naraka.rules /etc/ananicy.d/ && sudo systemctl restart ananicy-cpp"
else
  warn "未安装 ananicy-cpp(可选, Arch: sudo pacman -S ananicy-cpp cachyos-ananicy-rules)"
fi

# ---------------------------------------------------------------- GameMode / 覆盖层
if [ $IS_FLATPAK = 1 ]; then
  say "Steam Flatpak 集成"
  flatpak override --user --talk-name=com.feralinteractive.GameMode \
                   --env=DXVK_HUD=1 --env=MALLOC_ARENA_MAX=2 com.valvesoftware.Steam 2>/dev/null && ok "已授权 GameManager 总线 + DXVK 帧率覆盖层 + 限制 malloc arena(省内存)"
  echo "     (改完要重启 Steam 客户端才生效)"
fi
systemctl --user enable --now gamemoded 2>/dev/null && ok "gamemoded 已启用(游戏自动获得调度优先级)" \
  || warn "gamemoded 启用失败, 可手动: sudo pacman -S gamemode lib32-gamemode && systemctl --user enable --now gamemoded"

# ---------------------------------------------------------------- Steam 启动加速
say "Steam 客户端启动加速"
if [ -f "$STEAM_ROOT/config/config.vdf" ]; then
  if grep -q '"EnableShaderBackgroundProcessing"\s+"1"' "$STEAM_ROOT/config/config.vdf"; then
    python3 - "$STEAM_ROOT/config/config.vdf" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8", errors="ignore").read()
s = s.replace('"EnableShaderBackgroundProcessing"\t\t"1"', '"EnableShaderBackgroundProcessing"\t\t"0"')
open(p, "w", encoding="utf-8").write(s)
PY
    ok "已关闭着色器后台处理(原来每次启动都要搬几个 GB 的着色器缓存)"
  else
    ok "着色器后台处理已是关闭状态"
  fi
fi

# ---------------------------------------------------------------- 验证
say "验证"
GPID="$(pgrep -f '[N]arakaBladepoint' | head -1)"
if [ -n "$GPID" ]; then
  ok "游戏正在运行 (pid $GPID), nice=$(ps -o ni= -p $GPID | tr -d ' ')"
  RENDER="$(grep -a -A6 '^Direct3D:' "$N" 2>/dev/null | grep -a 'Renderer:' | head -1 | sed 's/^ *//')"
  [ -n "$RENDER" ] && ok "渲染器: $RENDER"
  LOGDIR="$STEAM_ROOT/steamapps/compatdata/$APPID/pfx/drive_c/users/steamuser/AppData/LocalLow/24Entertainment/Naraka"
  RENDER2="$(grep -a -A6 '^Direct3D:' "$LOGDIR/Player.log" 2>/dev/null | grep -a 'Renderer:' | head -1 | sed 's/^ *//')"
  [ -n "$RENDER2" ] && ok "当前渲染器: $RENDER2"
  case "$RENDER2" in *NVIDIA*) ok "确认: 正在使用 NVIDIA 独显" ;; *Intel*) warn "游戏跑在 Intel 核显上! 会闪退, 见 README 的独显章节" ;; esac
else
  warn "游戏未运行(配置会在下次启动生效)"
fi
echo "  显存/内存: $(nvidia-smi --query-gpu=memory.used --format=csv,noheader 2>/dev/null) | swap 已用 $(free -m | awk 'NR==3{print $3}')MB / 内存可用 $(free -m | awk 'NR==2{print $7}')MB"

# ---------------------------------------------------------------- 建议项
say "以下是建议项(软件改不动, 只能靠硬件/固件)"
echo "  1) 内存: 游戏工作集实测约 10GB, 16GB 机器会持续换页 -> UE 每次垃圾回收停顿 0.15~1.5 秒。"
echo "     这是'卡顿'的头号原因, 建议 32GB。"
echo "  2) 独显直连: 内屏挂在核显上时, 每帧都要经 CPU 中转, 延迟多 1~3ms。"
echo "     ASUS TUF F15 可在 BIOS(Advanced -> ASUS Multiplexer) 或 Armory Crate 切'Ultimate/独显直连'。"
echo "  3) 插电玩: 电池供电时 NVIDIA 功耗上限会从 80W 掉到 55W, 实测帧率明显下滑。"
echo "  4) [必须手做] 游戏内关闭'其他玩家服装/武器特效': 该开关存在反作弊加密的 PlayerPrefs 里, 外部改不了。"
echo "     路径: 图像设置 -> 特效/其它 -> 关闭他人服装与武器特效(不同版本文案略有差异)。"
echo
ok "完成。重启 Steam 客户端后全部生效。诊断报告: scripts/diagnose.sh"
echo ""
echo "  [给 AI 代理] 完整流程见 AGENTS.md; 完成后必须核对游戏日志里的生效值:"
echo "     grep -o '{"preset".*}' "<prefix>/pfx/drive_c/users/steamuser/AppData/LocalLow/24Entertainment/Naraka/Player.log" | tail -1"
echo "  [给人类用户] 请不要手动修改游戏内画质: 游戏退出会把菜单设置写回配置文件, 覆盖预设, 混合状态反而更慢。"
