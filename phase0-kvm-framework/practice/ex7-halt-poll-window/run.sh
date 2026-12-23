#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# phase0 ex7：halt-polling 窗口自适应动态（tracepoint grow/shrink + 计数器差分）
# 用法: sudo ./run.sh
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$(dirname "$(dirname "$SCRIPT_DIR")")")"
SHARED="$PROJECT_ROOT/scripts/shared"
T=/sys/kernel/tracing/instances/phase0-ex7

[ "$(id -u)" -eq 0 ] || { echo "✗ 需要 root" >&2; exit 1; }
QPID=$(pgrep -x qemu-system-x86 | head -1) || { echo "✗ 先启动 KVM VM" >&2; exit 1; }
VD=$(ls -d /sys/kernel/debug/kvm/${QPID}-* 2>/dev/null | head -1)
[ -n "$VD" ] || { echo "✗ 找不到 KVM debugfs 目录（VM 没走 KVM？）" >&2; exit 1; }

gcc -static -O2 -o "$SHARED/shorthalt" "$SCRIPT_DIR/shorthalt.c"
echo "✓ 负载已编译到 $SHARED/shorthalt（guest /mnt/shared/shorthalt）"
echo "本机 halt_poll_ns_shrink=$(cat /sys/module/kvm/parameters/halt_poll_ns_shrink)（源码默认 2；0=瞬间归零）"

cnt() { cat "$VD/$1"; }
echo; echo "═══ 阶段 A：空闲基线（预测 attempted_poll≈0）═══"
a=$(cnt halt_attempted_poll); e=$(cnt halt_exits); sleep 5
a2=$(cnt halt_attempted_poll); e2=$(cnt halt_exits)
echo "空闲 5s：halt_exits +$((e2-e))，halt_attempted_poll +$((a2-a))（≈0 → 窗口 0 不轮询）"

echo; echo "═══ 阶段 B：短 halt 负载 + 窗口序列 ═══"
mkdir -p "$T"
echo 1 > "$T/tracing_on"                       # 关键：缓冲记录需要 tracing_on=1
echo 1 > "$T/events/kvm/kvm_halt_poll_ns/enable"
echo > "$T/trace"
read -rp "请在 guest 串口执行: /mnt/shared/shorthalt 20000 100  完成后回车> "
b=$(cnt halt_attempted_poll); s=$(cnt halt_successful_poll)
read -rp "负载跑完了吗？再回车采快照> "
b2=$(cnt halt_attempted_poll); s2=$(cnt halt_successful_poll)
echo "尝试 +$((b2-b))，成功 +$((s2-s))"
[ "$((b2-b))" -gt 0 ] && echo "成功率: $((s2-s))/$((b2-b))"
echo "--- 窗口 grow/shrink 序列（前 20 条）---"
grep "halt_poll_ns" "$T/trace" | head -20 | sed -E 's/.*(vcpu [0-9]+: halt_poll_ns [0-9]+ \([a-z]+ [0-9]+\)).*/\1/' || echo "(无事件：检查 tracing_on)"
echo 0 > "$T/events/kvm/kvm_halt_poll_ns/enable"
echo; echo "完成。instance: $T"