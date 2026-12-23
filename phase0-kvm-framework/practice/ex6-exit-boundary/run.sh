#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# phase0 ex6：内核/用户态边界差分（① kvm_exit vs ② kvm_userspace_exit）
# 用法: sudo ./run.sh
# 宿主侧自动建 instance + hist trigger 并差分；guest 负载需你在串口手动执行（脚本会提示）。
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$(dirname "$(dirname "$SCRIPT_DIR")")")"
SHARED="$PROJECT_ROOT/scripts/shared"
T=/sys/kernel/tracing/instances/phase0-ex6

[ "$(id -u)" -eq 0 ] || { echo "✗ 需要 root" >&2; exit 1; }
pgrep -x qemu-system-x86 >/dev/null || { echo "✗ 先启动一个 KVM VM（boot-vm.sh）" >&2; exit 1; }

# 1. 编译负载并放到 guest 可见的共享目录
gcc -static -O2 -o "$SHARED/exitboundary" "$SCRIPT_DIR/exitboundary.c"
echo "✓ 负载已编译到 $SHARED/exitboundary（guest /mnt/shared/exitboundary）"

# 2. 独立 instance + hist trigger（不污染全局 set_event）
mkdir -p "$T"
echo 'hist:keys=exit_reason' > "$T/events/kvm/kvm_exit/trigger"
echo 'hist:keys=reason'      > "$T/events/kvm/kvm_userspace_exit/trigger"

snap() { grep -h "Hits:" "$T/events/kvm/kvm_exit/hist" "$T/events/kvm/kvm_userspace_exit/hist"; }
reason_hits() { grep -E "exit_reason: *$1 |reason: *$1 " "$T/events/kvm/$2/hist" | grep -oE 'hitcount: *[0-9]+' | grep -oE '[0-9]+'; }

echo; echo "═══ 阶段 A：CPUID（预测 ②≈0）═══"
read -rp "请在 guest 串口执行: /mnt/shared/exitboundary cpuid 100000  完成后回车> "
A1=$(reason_hits 10 kvm_exit); A2=$(grep "Hits:" "$T/events/kvm/kvm_userspace_exit/hist" | grep -oE '[0-9]+')
read -rp "负载跑完了吗？再回车采快照> "
B1=$(reason_hits 10 kvm_exit); B2=$(grep "Hits:" "$T/events/kvm/kvm_userspace_exit/hist" | grep -oE '[0-9]+')
echo "① kvm_exit reason10(CPUID) +$((B1-A1))   ② userspace_exit 总 +$((B2-A2))"
echo "判据：② 远小于 ① → 内核闭环（② 的少量增量来自串口输出）"

echo; echo "═══ 阶段 B：PIO（预测 ①:②=1:1）═══"
read -rp "请在 guest 串口执行: /mnt/shared/exitboundary pio 100000  完成后回车> "
C1=$(reason_hits 30 kvm_exit); C2=$(reason_hits 2 kvm_userspace_exit)
read -rp "负载跑完了吗？再回车采快照> "
D1=$(reason_hits 30 kvm_exit); D2=$(reason_hits 2 kvm_userspace_exit)
echo "① kvm_exit reason30(IO) +$((D1-C1))   ② userspace_exit reason2(IO) +$((D2-C2))"
[ "$((D1-C1))" -eq "$((D2-C2))" ] && echo "✓ ①:② 精确相等 → 每次 IO exit 都回用户态" || echo "~ 不完全相等（检查串口噪声/其它 IO）"

# 3. 清理本 instance 的 trigger（instance 可保留供复查）
echo '!hist:keys=exit_reason' > "$T/events/kvm/kvm_exit/trigger" 2>/dev/null || true
echo '!hist:keys=reason'      > "$T/events/kvm/kvm_userspace_exit/trigger" 2>/dev/null || true
echo; echo "完成。instance: $T（trigger 已清，目录保留）"