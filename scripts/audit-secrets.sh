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
check "密码/密钥字样"  '(?i)password|passwd|secret[_-]?key|api[_-]?key|access[_-]?token|authorization[[:space:]]*:'
check "绝对家目录"      '/home/[a-z]'
check "邮箱"            '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'
echo "== git 历史 =="
H=$(git log -p --all -- . ':(exclude)scripts/audit-secrets.sh' 2>/dev/null | grep -c -E 'ghp_|gho_|password|api[_-]?key|BEGIN .*PRIVATE KEY' || true)
if [ "${H:-0}" -eq 0 ]; then printf '  \033[32m[OK]\033[0m 提交历史: 无敏感串\n'; else printf '  \033[31m[X]\033[0m 提交历史: 命中 %s\n' "$H"; FAIL=1; fi
if [ "$FAIL" -eq 0 ]; then echo "== 结论: 干净, 可以推送 =="; else echo "== 结论: 存在隐私风险, 请先清理 =="; exit 1; fi
