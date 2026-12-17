#!/bin/sh
set -eu
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
export WRANGLER_SEND_METRICS=false
fail() { printf '%s\n' "$1" >&2; exit 1; }
command -v node >/dev/null || fail '需要安装 Node.js 24 或更新版本。'
command -v npm >/dev/null || fail '未找到 npm。'
node -e 'process.exit(+process.versions.node.split(".")[0]>=24?0:1)' || fail '需要 Node.js 24 或更新版本。'
[ "$#" -le 1 ] || fail '仅支持 check 或 publish。'
mode=${1:-check}
if [ "$#" -eq 0 ] && [ -t 0 ]; then
  printf '只读管理端 · 不含代理服务\n回车执行本地验证。输入 publish 才会进入发布流程。\n> '
  read -r choice
  case "$choice" in
    ''|check) mode=check ;;
    publish) mode=publish ;;
    *) fail '未识别的操作，已取消。' ;;
  esac
fi
case "$mode" in
  check) ;;
  publish) [ -f cloud/deploy/settings.local.json ] || fail '没有正式配置。请先查看 cloud/deploy/README.md。' ;;
  *) fail '仅支持 check 或 publish。' ;;
esac
mkdir -p build
for pair in worker:tsc deploy:wrangler; do
  dir="cloud/${pair%:*}"
  binary="${pair#*:}"
  if [ ! -x "$dir/node_modules/.bin/$binary" ] || [ "$dir/package-lock.json" -nt "$dir/node_modules/.package-lock.json" ]; then
    printf '安装 %s 锁定的 npm 依赖…\n' "$dir"
    npm ci --prefix "$dir" --ignore-scripts --no-fund --no-audit --cache "$PWD/build/npm-cache"
  fi
done
node --test cloud/deploy/*.test.mjs
exec node cloud/deploy/runner.mjs "$mode"
