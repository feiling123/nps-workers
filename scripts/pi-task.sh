#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
case "${1:-}" in
  mac|worker|report) role=$1 ;;
  *) echo '用法 sh scripts/pi-task.sh mac|worker|report [--print-task]' >&2; exit 2 ;;
esac
[ "$#" -le 2 ] || exit 2
case "${2:-}" in ''|--print-task) ;; *) exit 2 ;; esac
if [ -f coordination/HERDR_MANAGED ]; then
    batch=$(cat coordination/HERDR_MANAGED)
    case "$batch" in ''|*[!A-Z0-9]*) echo '批次无效' >&2; exit 2 ;; esac
    if [ "${2:-}" = --print-task ]; then
        cat "coordination/$batch/BOARD.md" "coordination/$batch/$role.md"
        exit
    fi
    echo "当前 $batch 已由 Herdr 统一管理，避免重复派单。查看 coordination/BOARD.md" >&2
    exit 2
fi
if [ ! -s "coordination/$role.md" ]; then
    echo "当前没有 $role 的待执行任务，请查看 coordination/BOARD.md" >&2
    exit 2
fi
prompt="你负责 ${role}。只执行以下本地任务，先检查已有实现与前人改动，不覆盖他人工作，不提交 Git，不安装依赖，不读取凭证、环境文件、其他会话、云端数据或无关源码，不启动其他 Agent。不扩大文件范围。不得执行远程部署或修改云端。遇到跨模块问题写 BLOCKED。仅将结果写到 coordination/reports/${role}.md，不超过八行，按以下报告模板。测试日志如有放 build/pi/${role}。终端最后只给一行结论。

$(cat coordination/BOARD.md)

$(cat "coordination/${role}.md")

$(sed -n '/^## 报告模板/,$p' coordination/README.md)"
if [ "${2:-}" = --print-task ]; then printf '%s\n' "$prompt"; exit; fi
command -v pi >/dev/null || { echo '找不到 Pi CLI' >&2; exit 1; }
mkdir -p "build/pi/${role}" coordination/reports
exec pi --model zai/glm-5.3 --no-session --no-context-files --no-mcp --no-skills --no-extensions --no-prompt-templates --no-approve "$prompt"
