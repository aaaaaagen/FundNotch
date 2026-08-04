#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
EXPORT_ROOT="$ROOT_DIR/public-export"
TARGET_DIR="${1:-$EXPORT_ROOT/FundNotch}"

if [[ -e "$TARGET_DIR" ]]; then
  echo "目标目录已存在，请更换目录或先手工处理：$TARGET_DIR" >&2
  exit 2
fi

mkdir -p "$TARGET_DIR"

rsync -a \
  --exclude '.git/' \
  --exclude '.build/' \
  --exclude '.backups/' \
  --exclude '.design-audit/' \
  --exclude 'DesignQA/' \
  --exclude 'design-qa.md' \
  --exclude 'dist/' \
  --exclude 'public-export/' \
  --exclude '.DS_Store' \
  --exclude 'Data/holdings.json' \
  --exclude 'Data/*.private.json' \
  "$ROOT_DIR/" "$TARGET_DIR/"

UNEXPECTED_IMAGES="$(
  find "$TARGET_DIR" -type f \( -name '*.png' -o -name '*.jpg' -o -name '*.jpeg' \) -print |
    grep -Ev '/Sources/FundNotch/Resources/traffic-(red|yellow|green)\.png$' || true
)"
if [[ -n "$UNEXPECTED_IMAGES" ]]; then
  printf '%s\n' "$UNEXPECTED_IMAGES" >&2
  echo "公开副本中发现截图，请在上传前人工确认是否脱敏。" >&2
  exit 3
fi

if rg -n --hidden \
  --glob '!**/prepare_public_export.sh' \
  '(/Users/[^/]+/|/var/folders/|AKIA[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9_]{20,}|-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----)' \
  "$TARGET_DIR"; then
  echo "公开副本可能包含本机路径或凭据，请先检查以上结果。" >&2
  exit 4
fi

if [[ "$(tr -d '[:space:]' < "$TARGET_DIR/Sources/FundNotch/Resources/holdings.json")" != '[]' ]]; then
  echo "应用内置持仓不是空数组，已停止导出。" >&2
  exit 5
fi

echo "公开副本已生成：$TARGET_DIR"
echo "下一步：检查内容后，在该目录中创建一个全新的 Git 仓库。"
