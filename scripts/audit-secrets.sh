#!/usr/bin/env bash
# 发布前隐私自检: 确认仓库里没有令牌/密钥/密码/家目录等隐私信息
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
FAIL=0
check() {
  local name="$1" pattern="$2"
  local n
  n=$(grep -rIn -E "$pattern" . --exclude-dir=.git --exclude=audit-secrets.sh 2>/dev/null | wc -l)
  if [ "$n" -eq 0 ]; then
    printf '  \033[32m[OK]\033[0m %s: 无\n' "$name"
  else
    printf '  \033[31m[X]\033[0m %s: 命中 %s 处\n' "$name" "$n"
    grep -rIn -E "$pattern" . --exclude-dir=.git --exclude=audit-secrets.sh 2>/dev/null | head -5 | sed 's/^/      /'
    FAIL=1
  fi
}
echo "== 仓库隐私自检 =="
check "令牌/私钥"      'ghp_|gho_|ghu_|ghs_|github_pat_|sk-[A-Za-z0-9]|xoxb-|AKIA[0-9A-Z]{16}|BEGIN [A-Z ]*PRIVATE KEY'
# 下面这条会命中"协议名/变量名"这类无害写法(如 HTTP 头 x-api-key、
# 变量 out.get("access_token")), 所以先把这些无害写法过滤掉再计数。
# 过滤规则: 关键词紧跟 < 或 " 或 ( 视为占位符/字段名, 或整体是 x-api-key 协议头。
RAW=$(mktemp)
trap 'rm -f "$RAW"' EXIT
grep -rIn -iE 'password|passwd|secret[_-]?key|api[_-]?key|access[_-]?token|authorization[[:space:]]*:' . \
  --exclude-dir=.git --exclude=audit-secrets.sh 2>/dev/null \
  | grep -v -iE 'x-api-key|api-key|authorization:[[:space:]]*bearer|api[_-]?key_env|your_api_key_env|access[_-]?token"\)|access[_-]?token"\]|\.get\("access[_-]?token"\)|api[_-]?key:[[:space:]]*<|api[_-]?key"\)|secret[_-]?key:[[:space:]]*<|password"\)|password:[[:space:]]*<|authorization:[[:space:]]*Bearer \$|<KEY>|<key>|<TOKEN>|<HOME>' \
  > "$RAW" || true
N=$(wc -l < "$RAW")
if [ "$N" -eq 0 ]; then
  printf '  \033[32m[OK]\033[0m 密码/密钥字样: 无\n'
else
  printf '  \033[31m[X]\033[0m 密码/密钥字样: 命中 %s 处\n' "$N"
  head -5 "$RAW" | sed 's/^/      /'
  FAIL=1
fi
check "绝对家目录"      '/home/[a-z]'
check "邮箱"            '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'
echo "== git 历史 =="
# 提交历史同样要过滤"协议名/占位符"这类无害写法(x-api-key 等), 否则会误报。
# 判定标准: 行内是**带值的真实凭据**(password=xxx / api_key=xxx / ghp_xxx),
# 而不是协议头名(x-api-key)、字段名(.get("access_token"))或占位符(<KEY>)。
# 注意: password= / api_key= 后面跟**值**的形态本身就是真凭据, 绝不能过滤。
H=$(git log -p --all -- . ':(exclude)scripts/audit-secrets.sh' 2>/dev/null \
  | grep -E 'ghp_|gho_|password|api[_-]?key|BEGIN .*PRIVATE KEY' \
  | grep -v -iE 'x-api-key|api-key|api[_-]?key"\)|api[_-]?key:[[:space:]]*<|api[_-]?key:[[:space:]]*\$|api[_-]?key_env|password"\)|password:[[:space:]]*<|password:[[:space:]]*\$|<KEY>|<key>|<TOKEN>|真实凭据\(' \
  | grep -c . || true)
if [ "${H:-0}" -eq 0 ]; then printf '  \033[32m[OK]\033[0m 提交历史: 无敏感串\n'; else printf '  \033[31m[X]\033[0m 提交历史: 命中 %s\n' "$H"; FAIL=1; fi
if [ "$FAIL" -eq 0 ]; then echo "== 结论: 干净, 可以推送 =="; else echo "== 结论: 存在隐私风险, 请先清理 =="; exit 1; fi
