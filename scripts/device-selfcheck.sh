#!/bin/sh
# 设备端部署前自检（R12E，macOS/Linux）：以显式参数模式启动 npc，在观察
# 窗口内等待 ready（显式 -ws/-key 模式连接成功后 npc 向 stdout 打印一行
# ready），验证中继可达且设备密钥鉴权通过。-target 固定为丢弃端口
# 127.0.0.1:9：npc 只在收到 OPEN 流后才拨号，自检期间不会触碰该地址。
# 用法：sh scripts/device-selfcheck.sh <npc二进制路径> <wss地址> <密钥64hex> [观察秒数=8]
# 退出码：0 通过；1 失败（附最后 5 行输出）；2 参数错误。
# 输出到终端；过程数据仅在系统临时目录暂存并于退出时删除，不写日志文件。
# 不联网自测（FAIL 快速退出路径）：sh scripts/device-selfcheck.sh ./npc 127.0.0.1:1 <64位合成hex>
set -u

NPC="${1:-}"
ADDR="${2:-}"
KEY="${3:-}"
WATCH="${4:-8}"

die2() { echo "$1" >&2; exit 2; }

[ -n "$NPC" ] || die2 "用法：sh scripts/device-selfcheck.sh <npc二进制路径> <wss地址> <密钥64hex> [观察秒数=8]"
[ -n "$ADDR" ] || die2 "缺少 wss 地址"
[ -n "$KEY" ] || die2 "缺少设备密钥"
case "$KEY" in *[!0-9a-f]*) die2 "密钥应为 64 位小写十六进制" ;; esac
[ "${#KEY}" -eq 64 ] || die2 "密钥应为 64 位十六进制"
[ -f "$NPC" ] || die2 "npc 二进制不存在：$NPC"
[ -x "$NPC" ] || die2 "npc 二进制不可执行：$NPC"
case "$WATCH" in ''|*[!0-9]*) die2 "观察秒数应为正整数" ;; esac
[ "$WATCH" -ge 1 ] || die2 "观察秒数应为正整数"

TMP="$(mktemp 2>/dev/null)" || { echo "FAIL：无法创建临时文件" >&2; exit 1; }
PID=""
cleanup() {
  if [ -n "$PID" ]; then
    kill "$PID" 2>/dev/null
    wait "$PID" 2>/dev/null
  fi
  rm -f "$TMP"
}
trap cleanup EXIT
trap 'exit 1' INT TERM

echo "自检：$NPC 连接 ${ADDR}（-target 127.0.0.1:9，观察 ${WATCH}s，密钥已隐去）"
"$NPC" -ws "$ADDR" -key "$KEY" -target 127.0.0.1:9 >"$TMP" 2>&1 &
PID=$!

waited=0
while :; do
  if ! kill -0 "$PID" 2>/dev/null; then
    wait "$PID"
    status=$?
    echo "FAIL：npc 提前退出（退出码 ${status}），最后 5 行输出："
    tail -n 5 "$TMP"
    exit 1
  fi
  if grep -q '^ready$' "$TMP" && kill -0 "$PID" 2>/dev/null; then
    echo "PASS：已观察到 ready 且进程存活（中继可达、鉴权通过）"
    exit 0
  fi
  [ "$waited" -lt "$WATCH" ] || break
  sleep 1
  waited=$((waited + 1))
done

echo "FAIL：${WATCH}s 内未观察到 ready，最后 5 行输出："
tail -n 5 "$TMP"
exit 1
