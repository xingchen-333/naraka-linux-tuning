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

# 内存紧张检测: 物理内存 <= 16GB 时, 30 人混战的工作集会超出物理内存,
# 导致每秒一次的换页卡顿 -> 默认用 tight 档(压画质换内存)。
# 设 NARAKA_PRESET_FIXED=1 可强制用默认档。
MEM_TIGHT=0
if [ "$RAM_GB" -le 16 ]; then MEM_TIGHT=1; fi

if [ -z "$PRESET" ]; then
  if [ "$HAS_DGPU" = "1" ]; then
    if [ "$RAM_GB" -ge 15 ]; then
      if [ "$MEM_TIGHT" = "1" ]; then PRESET="dgpu-16g-tight"; else PRESET="dgpu-16g"; fi
    else
      PRESET="dgpu-8g"
    fi
  else
    PRESET="igpu-8g"
  fi
fi
PRESET_FILE="$HERE/presets/$PRESET.json"
if [ ! -f "$PRESET_FILE" ]; then
  bad "预设不存在: $PRESET (可选: dgpu-16g / dgpu-16g-tight / dgpu-8g / igpu-8g)"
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
if [ "$MEM_TIGHT" = "1" ]; then
  warn "内存 ${RAM_GB}GB 偏紧: 已选 $PRESET(压画质换内存)。"
  warn "30 人混战时工作集会超出物理内存, 换页会导致每秒一次卡顿。"
  echo "     若内存确实充足, 可用: ./install.sh --preset dgpu-16g"
fi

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
  # 注意: 绝对不要设置 MALLOC_ARENA_MAX。
  # glibc 每个 arena 有一把锁, 限成 2 个会让游戏里 152 个线程挤在 2 把锁上,
  # 实测 16 线程基准比默认值慢 16.8 倍 (1.68s vs 0.10s)。详见 docs/REASONING.md 第 3.2 节
  flatpak override --user --talk-name=com.feralinteractive.GameMode \
                   --unset-env=MALLOC_ARENA_MAX \
                   --env=DXVK_HUD=1 \
                   com.valvesoftware.Steam 2>/dev/null && ok "Steam Flatpak: GameMode 总线 + DXVK HUD (已排除 MALLOC_ARENA_MAX)"
fi

say "Unity Job Worker 线程数 (IntelCPU.cfg)"
# 游戏自带的表按 CPU 型号字符串匹配; 缺型号就退回默认 3 个 Worker,
# 30 人混战时 3 个 Worker 会把渲染线程饿死 (实测 UnityGfxDeviceW 93.7% -> 53.0%)。
# 详见 docs/REASONING.md 第 3.1 节
CPUCFG="$GAME_DIR/$DATADIRNAME/StreamingAssets/IntelCPU.cfg"
if [ -f "$CPUCFG" ]; then
  CPUBRAND="$(sed -n 's/^model name[[:space:]]*:[[:space:]]*//p' /proc/cpuinfo | head -1)"
  CPUVENDOR="$(sed -n 's/^vendor_id[[:space:]]*:[[:space:]]*//p' /proc/cpuinfo | head -1)"
  NCPU="$(grep -cE '^processor[[:space:]]*:' /proc/cpuinfo 2>/dev/null || echo 0)"
  # 性能核数 = 频率上限最高的那些核 (Intel 混合架构: P 核上限高于 E 核)
  FREQS=""
  for i in $(seq 0 $((NCPU-1))); do
    m="/sys/devices/system/cpu/cpu$i/cpufreq/cpuinfo_max_freq"
    [ -f "$m" ] && FREQS="$FREQS $(cat "$m")"
  done
  MAXALL="$(echo "$FREQS" | tr ' ' '\n' | grep -E '^[0-9]+$' | sort -rn | head -1)"
  [ -z "$MAXALL" ] && MAXALL=4700000
  PCORES="$(echo "$FREQS" | tr ' ' '\n' | grep -E '^[0-9]+$' | \
            awk -v mx="$MAXALL" '$1 >= mx - 100000 {c++} END {print c+0}')"
  [ -z "$PCORES" ] || [ "$PCORES" -eq 0 ] && PCORES=$(( NCPU / 3 ))
  if [ "$CPUVENDOR" != "GenuineIntel" ]; then
    warn "IntelCPU.cfg 是 Intel 专用的表; 当前 CPU 是 '$CPUVENDOR', 跳过"
  elif [ -n "$CPUBRAND" ] && ! grep -qF "$CPUBRAND" "$CPUCFG"; then
    # 经验值: 性能核数 + 2 (本机 4 P 核 -> 6)。给太多会让 E 核抢 P 核的活。
    JOBS=$(( PCORES + 2 ))
    [ "$JOBS" -gt 8 ] && JOBS=8
    [ "$JOBS" -lt 2 ] && JOBS=2
    cp -p "$CPUCFG" "$BACKUP_DIR/IntelCPU.cfg" 2>/dev/null || true
    printf '%s, %d\n' "$CPUBRAND" "$JOBS" >> "$CPUCFG"
    ok "已为 $CPUBRAND 设定 Job Worker = $JOBS (重启游戏后生效)"
    echo "     核对: 在 Player.log 里 grep numJobWorkerThreads"
  elif [ -n "$CPUBRAND" ]; then
    ok "$CPUBRAND 已在表中, 跳过"
  else
    warn "读不到 CPU 型号, 跳过 IntelCPU.cfg"
  fi
else
  warn "没有 IntelCPU.cfg (官网版可能没有), 跳过"
fi

say "zram 压缩算法 (zstd -> lz4)"
# 永劫这类大内存游戏在 16GB 机器上会把内存吃满, 被换到 zram。
# zram 默认用 zstd, **解压慢**: 每次换入一页主线程都要等解压 -> "每秒一次卡顿"。
# lz4 解压快 10-20 倍。代价: 压缩比略差(约 2:1 vs 3:1)。
# 详见 docs/FINDINGS.md 第 13 节
if [ -f /sys/block/zram0/comp_algorithm ]; then
  CUR="$(cat /sys/block/zram0/comp_algorithm | tr ' ' '\n' | grep -E '^\[')"
  if [ "$CUR" = "[lz4]" ]; then
    ok "zram 已是 lz4, 跳过"
  else
    echo "  需要 root 重建 zram(会清空当前 swap 内容)"
    if pkexec "$HERE/scripts/fix-zram.sh" lz4 2>/dev/null; then
      ok "zram 已切换到 lz4"
    else
      warn "切换失败, 请手动: sudo $HERE/scripts/fix-zram.sh lz4"
    fi
  fi
else
  warn "没有 zram0, 跳过(本机用磁盘 swap 的话卡顿会更明显)"
fi

if [ "${NARAKA_CPU_CAP:-0}" = "1" ]; then
  say "CPU 频率上限 3.6GHz (可选项)"
  echo "  需 root 授权; 装成 systemd 服务, 重启后仍然生效"
  if pkexec install -m644 "$HERE/config/naraka-cpufreq.service" /etc/systemd/system/naraka-cpufreq.service 2>/dev/null; then
    pkexec systemctl daemon-reload 2>/dev/null
    pkexec systemctl enable naraka-cpufreq.service 2>/dev/null && ok "naraka-cpufreq.service 已安装并启用"
    pkexec systemctl start naraka-cpufreq.service 2>/dev/null && ok "已立即应用"
  else
    warn "需要图形授权, 已跳过"
  fi
else
  echo "  [可选] 想要 core 级降频归零(帧时间更稳): NARAKA_CPU_CAP=1 ./install.sh"
  echo "          代价: 单核性能约 -14%"
fi

say "内存削减 (可选)"
# 实测结论(见 docs/FINDINGS.md 13.11):
#   - 降分辨率 只省 17~27 MB(渲染目标总共 38 MB), 相对 8.8GB 是 0.3% -> 无效
#   - 删非中文语音 游戏根本不读(atime 停在安装时) -> 只省磁盘, 不省内存
#   - 画质 12 项 已全 0
#   真正有效: 桌面端减负(最多 2.3 GB) / 关游戏音频(~3 GB, 无声)
echo "  查看内存现状与可用杠杆: scripts/mem-slim.sh report"
echo "  桌面端减负(会关掉 MCode 自己): scripts/mem-slim.sh desktop"
echo "  关游戏音频(省 3GB, 但无声): scripts/mem-slim.sh audio-off"
echo "  降 renderScale(省显存与帧率): scripts/mem-slim.sh scale 0.6"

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
