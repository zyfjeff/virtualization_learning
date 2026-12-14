#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# phase8 experiment4: crash live 宿主侧取证 kvmclock / TSC offset / LAPIC timer
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
source "$ROOT/scripts/crash/experiment-lib.sh"
case "${1:-}" in --dry-run) DRY=1 ;; *) DRY=0 ;; esac
cat <<'EOF'
── phase8 experiment4: kvmclock/TSC 宿主侧取证 ──
【理论来源】kvmclock_offset（asm/kvm_host.h:1367）；use_master_clock（:1389）；
  tsc_offset/scaling_ratio（:906/921，guest_TSC=host×ratio+offset）；
  hv_clock pvclock（kvm_vcpu_arch:892，pvclock-abi.h:26 seqlock version）；
  lapic_timer（lapic.h:45）。
【预测】① tsc_scaling_ratio≠0（2^48=ratio1.0）；② hv_clock.version 偶数
  （seqlock 稳定）；③ use_master_clock 布尔；④ timer_advance_ns≥0。
EOF
[ "$DRY" = 1 ] && { echo "（dry-run）"; exit 0; }
[ "$(id -u)" -eq 0 ] || { echo "✗ 需要 root" >&2; exit 1; }
WORK=$(mktemp -d /tmp/ex8-clock.XXXXXX)
SNAP=$(get_chain_snapshot "$WORK/chain.env") || { echo "✗ 无运行中 VM" >&2; exit 1; }
run_probe "$SCRIPT_DIR/probe.cmd" "$WORK/p" "$SNAP" || exit 1
echo "【观察】kvmclock_offset=$kvm_arch_kvmclock_offset master=$kvm_arch_use_master_clock ratio=$vcpu0_arch_tsc_scaling_ratio hv_ver=$vcpu0_arch_hv_clock_version advance=$vcpu0_arch_apic_lapic_timer_timer_advance_ns"
echo "【对照判据】"
ck_ne "tsc_scaling_ratio ≠ 0" "$vcpu0_arch_tsc_scaling_ratio" "0" || true
ck "hv_clock.version 偶数（seqlock 稳定）" "$(( vcpu0_arch_hv_clock_version % 2 ))" "0" || true
if [ "$kvm_arch_use_master_clock" = true ] || [ "$kvm_arch_use_master_clock" = false ]; then
    echo "  ✓ use_master_clock 布尔: $kvm_arch_use_master_clock"; PASS_N=$((PASS_N+1))
else echo "  ✗ use_master_clock 非布尔"; FAIL_N=$((FAIL_N+1)); fi
ck_range "timer_advance_ns ≥ 0" "$vcpu0_arch_apic_lapic_timer_timer_advance_ns" 0 100000000 || true
echo "  · tsc_offset=$vcpu0_arch_tsc_offset（guest_TSC=host_TSC×ratio+offset）"
echo "  · lapic_timer: period=$vcpu0_arch_apic_lapic_timer_period mode=$vcpu0_arch_apic_lapic_timer_timer_mode"
verdict experiment4-crash-kvmclock
echo "【结论与反馈】experiment1-3 在 guest 侧读，本实验宿主侧结构直证。"
echo "  KVM_SET_CLOCK 迁移补偿可对照 kvmclock_offset 跳变（扩展）。→ phase10 E4 主时钟"
exp_summary; echo "原始日志: $WORK/p.log"
