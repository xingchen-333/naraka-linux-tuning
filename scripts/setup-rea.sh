#!/bin/bash
# naraka-linux-tuning / setup-rea.sh
# ==========================================================
# 安装并验证 rea (morluto/rea) + Ghidra 后端 (纯用户态, 不需要 root)
#
# 为什么需要它
# ------------
# 仓库此前的结论只能靠"日志里有没有打印"来猜某个配置键有没有被引擎读取。
# rea 能对引擎二进制做**代码级**取证(字符串检索 + 交叉引用 + 反编译),
# 把"猜"变成"看代码"。
#
# 工具链(2026-12-09 实测踩出来的)
# --------------------------------
#   rea-agents  : npm 包, bin 名 rea           -> ~/.local/opt/rea-tool
#   Ghidra      : 必须是 **12.2+**, 否则 rea 判 unsupported_version
#   JDK         : Ghidra 12.2 要求 **JDK 25+** (用 JDK 21 会被判 unsupported_version)
#   全部用户态, 不碰系统包管理, 不需要 root
#
# 网络注意(本机实测)
# ------------------
#   - GitHub release 的 **HTTP/2 连接会卡死**(0 字节无响应), 必须加 --http1.1
#   - 直连 GitHub 常常不通, 走镜像更快; 但**必须用官方 sha256 校验**,
#     内容逐字节一致才算数(不信任镜像本身)
#   - 代理环境变量指向 127.0.0.1:7890, 代理没跑时会让非 GitHub 源全部失败
#     -> 下载时统一加 --noproxy '*' 直连
#
# 用法
#   bash scripts/setup-rea.sh          # 安装 + 体检
#   bash scripts/setup-rea.sh --check  # 只体检, 不安装
set -u

OPT="$HOME/.local/opt"
REA_HOME="$OPT/rea-tool"
GHIDRA_VERSION=12.2
GHIDRA_FILE=ghidra_12.2_PUBLIC_20261016.zip
GHIDRA_URL="https://github.com/NationalSecurityAgency/ghidra/releases/download/Ghidra_12.2_build/$GHIDRA_FILE"
GHIDRA_SHA256=2c2cd776db3c1f6a097ba418922378ac3649cadd5e844a6f5f088ae628a7be67
GHIDRA_MIRROR="https://gh-proxy.com/https://github.com/NationalSecurityAgency/ghidra/releases/download/Ghidra_12.2_build/$GHIDRA_FILE"
JDK_URL=$(curl --noproxy '*' --http1.1 -sSL "https://api.adoptium.net/v3/assets/latest/25/hotspot?architecture=x64&image_type=jdk&os=linux&vendor=eclipse" 2>/dev/null | python3 -c "import sys,json
try:
    print(json.load(sys.stdin)[0]['binary']['package']['link'])
except Exception:
    print('')" 2>/dev/null)

check_only=0
[ "${1:-}" = "--check" ] && check_only=1

say() { printf "%s\n" "$*"; }
step() { printf "\n=== %s ===\n" "$*"; }

mkdir -p "$OPT"

step "1/4 Node.js 运行时"
if ! command -v node >/dev/null; then
  say "  ✗ 没有 node。rea 要求 node ^22.23.4 || ^24.22.1 || >=26.12.1"
  say "    CachyOS: sudo pacman -S nodejs"; exit 1
fi
say "  ✓ node $(node -v)"

step "2/4 rea-agents (npm 包 rea-agents, bin 名 rea)"
if [ -x "$REA_HOME/node_modules/.bin/rea" ]; then
  say "  ✓ 已安装: $("$REA_HOME/node_modules/.bin/rea" --version 2>&1 | head -1)"
elif [ $check_only = 0 ]; then
  say "  安装中 (npm i rea-agents)..."
  mkdir -p "$REA_HOME"; cd "$REA_HOME" || exit 1
  [ -f package.json ] || echo '{"name":"rea-tool","private":true}' > package.json
  npm install rea-agents --no-audit --no-fund 2>&1 | tail -3
else
  say "  ✗ 未安装 (当前为 --check)"
fi

step "3/4 JDK 25 (Ghidra 12.2 要求 25+, JDK 21 不行)"
if [ -x "$OPT/jdk-25/bin/java" ]; then
  say "  ✓ $("$OPT/jdk-25/bin/java" -version 2>&1 | head -1)"
elif [ $check_only = 0 ] && [ -n "$JDK_URL" ]; then
  say "  下载 Temurin 25 ..."
  cd "$OPT" || exit 1
  curl --noproxy '*' --http1.1 -fL --retry 4 --retry-delay 3 -o jdk25.tar.gz "$JDK_URL" || { say "  ✗ 下载失败"; exit 1; }
  rm -rf jdk-25 && mkdir -p jdk-25
  tar -xzf jdk25.tar.gz -C jdk-25 --strip-components=1
  say "  ✓ $("$OPT/jdk-25/bin/java" -version 2>&1 | head -1)"
else
  say "  ✗ 未安装 (当前为 --check, 或拿不到下载地址)"
fi
export JAVA_HOME="$OPT/jdk-25"
export PATH="$JAVA_HOME/bin:$PATH"

step "4/4 Ghidra $GHIDRA_VERSION (字符串检索/交叉引用/反编译后端)"
GH="$OPT/ghidra_12.2_PUBLIC"
if [ -d "$GH" ]; then
  say "  ✓ 已安装: $GH"
elif [ $check_only = 0 ]; then
  say "  下载 Ghidra (约 545 MB; HTTP/2 会卡死, 用 --http1.1)..."
  cd "$OPT" || exit 1
  ok=0
  for U in "$GHIDRA_URL" "$GHIDRA_MIRROR"; do
    say "  尝试: ${U:0:60}..."
    if curl --noproxy '*' --http1.1 -fL --retry 4 --retry-delay 3 -o ghidra.zip "$U"; then
      GOT=$(sha256sum ghidra.zip | cut -d' ' -f1)
      if [ "$GOT" = "$GHIDRA_SHA256" ]; then ok=1; break; fi
      say "  sha256 不匹配 ($GOT), 换下一个源"
    fi
  done
  [ $ok = 1 ] || { say "  ✗ 下载或校验失败"; exit 1; }
  say "  ✓ sha256 校验通过"
  command -v unzip >/dev/null && unzip -q -o ghidra.zip || python3 -c "import zipfile;zipfile.ZipFile('ghidra.zip').extractall('.')"
  say "  ✓ 解压到 $GH"
else
  say "  ✗ 未安装 (当前为 --check)"
fi
export GHIDRA_INSTALL_DIR="$GH"

step "写 shell 环境"
ENVFILE="$HOME/.config/rea/env.sh"
mkdir -p "$(dirname "$ENVFILE")"
cat > "$ENVFILE" <<EOF
# 由 scripts/setup-rea.sh 生成
export JAVA_HOME="$OPT/jdk-25"
export GHIDRA_INSTALL_DIR="$OPT/ghidra_12.2_PUBLIC"
export PATH="$OPT/jdk-25/bin:$REA_HOME/node_modules/.bin:$PATH"
EOF
say "  ✓ $ENVFILE"
grep -q "rea/env.sh" "$HOME/.bashrc" 2>/dev/null || echo '[ -f "$HOME/.config/rea/env.sh" ] && . "$HOME/.config/rea/env.sh"' >> "$HOME/.bashrc"

step "体检 (rea doctor)"
"$REA_HOME/node_modules/.bin/rea" doctor --format md 2>&1 | grep -iE 'ghidra|java|healthy|environment_healthy' | head -12

say ""
say "下一步: bash scripts/rea-scan.sh --quick   (对游戏二进制做代码级检索)"
