#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# phase5 ex7: crash live 取证 irq_routing / irqfd irq_bypass 配对 / PI 描述符
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
source "$ROOT/scripts/crash/experiment-lib.sh"
case "${1:-}" in --dry-run) DRY=1 ;; *) DRY=0 ;; esac
cat <<'EOF'
── phase5 ex7: irq_routing 与 irqfd 配对接缝 ──
【理论来源】kvm_irq_routing_table.nr_rt_entries（kvm_host.h:695）；irqfd 的
  irq_bypass consumer/producer token=eventfd 配对（kvm_irqfd.h:39）；
  pi_desc（posted_intr.h:12，ex4.3 已覆盖 nv/ndst，本实验取 control 整体）。
【预测】① nr_rt_entries>0；② irqfd consumer.token == producer.token（同一
  eventfd，irq_bypass 配对成立）；③ gsi 合法。
【环境】需 VFIO 直通 VM（irq_bypass producer 来自 VFIO）。
EOF
[ "$DRY" = 1 ] && { echo "（dry-run）"; exit 0; }
[ "$(id -u)" -eq 0 ] || { echo "✗ 需要 root" >&2; exit 1; }
PID=$(find_vm_with_fd "anon_inode:kvm-vfio") || { echo "✗ 需 VFIO 直通 VM（setup-vfio-vm.sh）" >&2; exit 1; }
WORK=$(mktemp -d /tmp/ex7-irq.XXXXXX)
SNAP=$(get_chain_snapshot "$WORK/chain.env" "$PID") || exit 1
source "$SNAP"
run_probe "$SCRIPT_DIR/probe.cmd" "$WORK/p" "$SNAP" "kvm_intel" || exit 1
echo "【观察】nr_rt_entries=$kvm_irq_routing_nr_rt_entries irqfd gsi=$irqfd_gsi consumer=$irqfd_consumer_token producer=$irqfd_producer_token"
echo "【对照判据】"
ck_ne "nr_rt_entries > 0" "$kvm_irq_routing_nr_rt_entries" "0" || true
ck "irqfd consumer.token == producer.token（irq_bypass 配对）" "$irqfd_consumer_token" "$irqfd_producer_token" || true
ck_ne "consumer.token 非空" "$irqfd_consumer_token" "0x0" || true
echo "  · pi_desc.control=$vmx0_pi_desc_control（ON/SN/NV/NDST 位域，ex4.3 详解）"
verdict ex7-crash-irte-irqfd
echo "【结论与反馈】GSI 路由与 irqfd→VFIO 的 eventfd 接缝直证。IRTE pst 位与"
echo "  irq_2_iommu.posted_vcpu 可经 irq_desc→intel_ir_data 展开（扩展，对照 phase7 kprobe 基线）。→ phase7 ex4"
exp_summary; echo "原始日志: $WORK/p.log"
