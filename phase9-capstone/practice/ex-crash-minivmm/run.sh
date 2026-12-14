#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# phase9: crash live 把毕业作品 minivmm 的 ioctl 序列在活内核指认
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
source "$ROOT/scripts/crash/experiment-lib.sh"
case "${1:-}" in --dry-run) DRY=1 ;; *) DRY=0 ;; esac
cat <<'EOF'
── phase9: minivmm ioctl 序列的内核落点 ──
【理论来源】CREATE_VM→kvm（userspace_pid==minivmm pid）；CREATE_IRQCHIP→
  arch.vpic/vioapic（asm/kvm_host.h:1344/1345）；ioeventfd 下沉→kvm->ioeventfds
  （kvm_host.h:823）；SET_GSI_ROUTING→irq_routing。
【预测】① userspace_pid == minivmm pid；② vpic/vioapic 非空（in-kernel irqchip）；
  ③ created_vcpus≥1；④ ioeventfds 视 project 阶段可空（project1 boot 无 ioeventfd）。
【环境】宿主跑 minivmm：scripts/shared/minivmm -k scripts/images/bzImage -i ... &
EOF
[ "$DRY" = 1 ] && { echo "（dry-run）"; exit 0; }
[ "$(id -u)" -eq 0 ] || { echo "✗ 需要 root" >&2; exit 1; }
PID=$(pgrep -x minivmm | head -1) || { echo "✗ 先跑 minivmm（见理论来源）" >&2; exit 1; }
WORK=$(mktemp -d /tmp/ex9-minivmm.XXXXXX)
SNAP=$(get_chain_snapshot "$WORK/chain.env" "$PID") || exit 1
source "$SNAP"
run_probe "$SCRIPT_DIR/probe.cmd" "$WORK/p" "$SNAP" || exit 1
echo "【观察】pid=$kvm_userspace_pid(minivmm=$PID) vcpus=$kvm_created_vcpus vpic=$kvm_arch_vpic vioapic=$kvm_arch_vioapic"
echo "【对照判据】"
ck "userspace_pid == minivmm pid" "$kvm_userspace_pid" "$PID" || true
ck_ne "vpic 非空（8259）" "$kvm_arch_vpic" "0x0" || true
ck_ne "vioapic 非空（IOAPIC）" "$kvm_arch_vioapic" "0x0" || true
ck_ne "created_vcpus ≥ 1" "$kvm_created_vcpus" "0" || true
if [ "$kvm_ioeventfds_next" = "$kvm_ioeventfds" ]; then
    echo "  · ioeventfds 空（project1 boot 阶段无 ioeventfd 下沉，预期）"
else
    echo "  · ioeventfds 非空（project2 virtio-mmio 下沉）"
fi
verdict ex-crash-minivmm
echo "【结论与反馈】自己写的 VMM 的每个 ioctl 都能在活内核指认落点。"
echo "  与 QEMU VM 对比（同 KVM 不同 VMM）；VM 主轨里 minivmm 是 L2，可在 L1 内取证。"
exp_summary; echo "原始日志: $WORK/p.log"
