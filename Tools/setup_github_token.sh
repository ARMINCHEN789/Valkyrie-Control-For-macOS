#!/bin/bash
# 把 GitHub Personal Access Token 安全存入 macOS 钥匙串。
# 输入不回显；token 不写入任何文件、不进入 shell 历史、不进入仓库。
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO"

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "错误：$REPO 不是 git 仓库" >&2
    exit 1
fi

echo "=== GitHub 推送凭据配置 ==="
echo "仓库: $REPO"
echo "远端: $(git remote get-url origin 2>/dev/null || echo '(未设置)')"
echo
echo "请先在 https://github.com/settings/personal-access-tokens 生成 token"
echo "（Fine-grained：只授权本仓库 + Contents: Read and write；或 Classic：勾 repo）"
echo

read -r -p "GitHub 用户名 [ARMINCHEN789]: " GH_USER
GH_USER="${GH_USER:-ARMINCHEN789}"

# -s 静默输入，token 不会显示在终端，也不会进入 history
read -r -s -p "粘贴 Personal Access Token（输入不回显）: " GH_TOKEN
echo

if [[ -z "$GH_TOKEN" ]]; then
    echo "错误：token 为空，已取消。" >&2
    exit 1
fi
if [[ "$GH_TOKEN" == *" "* ]]; then
    echo "错误：token 不应包含空格，请重新复制完整字符串。" >&2
    exit 1
fi

# 仅对本仓库启用钥匙串助手，不改动全局 git 配置
git config credential.helper osxkeychain

printf 'protocol=https\nhost=github.com\nusername=%s\npassword=%s\n' \
    "$GH_USER" "$GH_TOKEN" | git credential approve

# 立刻从内存变量中清除
unset GH_TOKEN

echo
echo "--- 验证钥匙串 ---"
FILL="$(printf 'protocol=https\nhost=github.com\n' | git credential fill 2>/dev/null || true)"
if printf '%s' "$FILL" | grep -q '^password='; then
    echo "OK：凭据已存入 macOS 钥匙串，git push 将自动取用。"
else
    echo "警告：未能验证，请手动检查（钥匙串可能被拒绝访问）。" >&2
fi
echo
echo "现在可以回复「已存好」，由 WorkBuddy 执行：git push -u origin main"
