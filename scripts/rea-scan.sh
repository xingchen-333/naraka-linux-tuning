#!/bin/bash
# naraka-linux-tuning / rea-scan.sh
# ============================================
# 用 rea (morluto/rea) + Ghidra 后端对游戏二进制做**代码级**取证。
#
# 为什么需要: 此前只能靠"日志是否打印"猜配置有没有被读;
# 有 Ghidra 后端后, 可以直接检索引擎二进制里有哪些键/旋钮, 并做交叉引用。
#
# 前置: bash scripts/setup-rea.sh   (装 rea + JDK25 + Ghidra 12.2)
#       Ghidra 12.2 要求 **JDK 25+** (JDK 21 会被 rea 判为 unsupported_version)
#
# 用法:
#   bash scripts/rea-scan.sh            # 三层全跑(GameAssembly 那层很慢)
#   bash scripts/rea-scan.sh --quick    # 只跑前两层
#   bash scripts/rea-scan.sh --unity    # 只跑引擎层(最快, 出结论最快)

set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$REPO/docs/evidence/rea"
mkdir -p "$OUT"

# --- 定位 rea ---
# 优先用环境变量; 否则在几个常见位置找(装在 workspace 里也算)
REA="${REA_BIN:-}"
if [ -z "$REA" ]; then
  for c in "$HOME/.local/opt/rea-tool/node_modules/.bin/rea" \
           "$HOME/.local/opt/rea/node_modules/.bin/rea" \
           "$REPO/../rea-tool/node_modules/.bin/rea" \
           "$HOME"/.local/opt/*/node_modules/.bin/rea; do
    [ -x "$c" ] && REA="$c" && break
  done
fi
[ -z "$REA" ] && { echo "找不到 rea —— 先跑 bash scripts/setup-rea.sh, 或设 REA_BIN=<路径>"; exit 1; }

# --- 后端环境 ---
if [ -x "$HOME/.local/opt/jdk-25/bin/java" ]; then export JAVA_HOME="$HOME/.local/opt/jdk-25"; fi
[ -z "${JAVA_HOME:-}" ] && { echo "缺 JAVA_HOME"; exit 1; }
export PATH="$JAVA_HOME/bin:$PATH"
export GHIDRA_INSTALL_DIR="${GHIDRA_INSTALL_DIR:-$HOME/.local/opt/ghidra_12.2_PUBLIC}"
[ -d "$GHIDRA_INSTALL_DIR" ] || { echo "缺 Ghidra: $GHIDRA_INSTALL_DIR"; exit 1; }

GAME="${NARAKA_GAME_DIR:-$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/common/NARAKA BLADEPOINT}"
BOOT="$GAME/NarakaBladepoint_Data/boot.config"

echo "rea      : $REA"
echo "java    : $("$JAVA_HOME/bin/java" -version 2>&1 | head -1)"
echo "ghidra  : $GHIDRA_INSTALL_DIR"
echo "输出    : $OUT"

# ---------- 第 1 层: IL2CPP 元数据 ----------
echo ""
echo "===== 第 1 层: IL2CPP global-metadata.dat ====="
META="$GAME/NarakaBladepoint_Data/il2cpp_data/Metadata/global-metadata.dat"
if [ -f "$META" ]; then
  echo "magic: $(xxd -l 8 -p "$META")  (标准 IL2CPP 应为 af1bb1fa 小端)"
  timeout 900 "$REA" inspect-il2cpp-metadata "$META" --detail complete \
      --format json --evidence_output "$OUT/il2cpp-metadata.json" \
      > "$OUT/il2cpp-metadata.stdout.json" 2> "$OUT/il2cpp-metadata.stderr.txt"
  echo "  退出码 $? (预期非 0: 本游戏元数据加密, 这是**可复核的证伪证据**)"
fi

# ---------- 第 2 层: 原生引擎 UnityPlayer.dll ----------
echo ""
echo "===== 第 2 层: UnityPlayer.dll (原生引擎) ====="
UNITY="$GAME/UnityPlayer.dll"
if [ -f "$UNITY" ] && [ "${1:-}" != "--unity" ]; then :; fi
if [ -f "$UNITY" ]; then
  KEYS=$(grep -oE "^[A-Za-z0-9_-]+=" "$BOOT" 2>/dev/null | tr -d "=" | paste -sd"|")
  echo "(a) boot.config 的 $(echo "$KEYS" | tr "|" "\n" | wc -l) 个键, 一条正则一次检索"
  timeout 3000 "$REA" search "$UNITY" --pattern "$KEYS" --mode regex --kind strings \
      --format json \
      > "$OUT/unityplayer-bootconfig-keys.json" 2> "$OUT/unityplayer-bootconfig-keys.stderr.txt"
  echo "  退出码 $?"
  echo "(b) 引擎级内存旋钮候选"
  KNOBS="gc-max-time-slice|job-worker-count|job-worker-max-count|customized-thread-max|incremental-gc|gc-incremental|streamingMipmapsActive|asyncUploadTimeSlice|asyncUploadBufferSize|maxQueuedFrames|texture-memory-budget|streamingMemoryBudget|mipmapStreaming|TextureStreaming|gcMaxTimeSlice|gc-max-time-slice-ms|force-gc|gcIncremental"
  timeout 3000 "$REA" search "$UNITY" --pattern "$KNOBS" --mode regex --kind strings \
      --format json \
      > "$OUT/unityplayer-memory-knobs.json" 2> "$OUT/unityplayer-memory-knobs.stderr.txt"
  echo "  退出码 $?"
  echo "(c) PE 导入表(不依赖 Ghidra)"
  timeout 600 "$REA" inspect-pe-imports "$UNITY" --format md > "$OUT/unityplayer-pe-imports.md" 2>&1
  echo "  -> $OUT/unityplayer-pe-imports.md"
fi

# ---------- 第 3 层: 游戏侧 GameAssembly.dll ----------
if [ "${1:-}" != "--quick" ] && [ "${1:-}" != "--unity" ]; then
  echo ""
  echo "===== 第 3 层: GameAssembly.dll (游戏侧, 128MB, 慢) ====="
  GA="$GAME/GameAssembly.dll"
  if [ -f "$GA" ]; then
    GKN="QualitySettingsData|TextureStreaming|mipmap|MemoryBudget|RuntimeManager|UnloadUnusedAssets|GC\.Collect|gc-max|AssetBundle|LoadAsset"
    timeout 5400 "$REA" search "$GA" --pattern "$GKN" --mode regex --kind strings \
        --format json \
        > "$OUT/gameassembly-memory-knobs.json" 2> "$OUT/gameassembly-memory-knobs.stderr.txt"
    echo "  退出码 $?"
  fi
fi

echo ""
echo "产出目录: $OUT"
ls -la "$OUT"
