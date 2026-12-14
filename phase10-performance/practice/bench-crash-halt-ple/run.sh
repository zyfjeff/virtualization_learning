#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# phase10 E6: crash live 结构级取证 halt-polling / PLE 窗口 / PML 门控
# 默认值唯一来源仍是 parameters.md；本实验只读"实际值/存在性"并互证。
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
source "$ROOT/scripts/crash/experiment-lib.sh"
case "${1:-}" in --dry-run) DRY=1 ;; *) DRY=0 ;; esac
cat <<'EOF'
── phase10 E6: halt-polling/PLE 结构取证 ──
【理论来源】halt_poll_ns 全局（kvm_main.c:78）vs per-vcpu（kvm_host.h:355）；
  ple_window per-vcpu 几何增长（vmx.h:332）vs 全局默认（vmx.c:206）；
  nr_memslots_dirty_logging 门控 PML（kvm_host.h:790）；halt stat（generic）。
【预测】① 全局 halt_poll_ns 内存值 == /sys/module 实读；② per-vcpu halt_poll_ns
  ≤ max（max=0 无上限）；③ vmx->ple_window ≥ 全局 ple_window；
  ④ halt_successful_poll ≤ halt_attempted_poll。
EOF
[ "$DRY" = 1 ] && { echo "（dry-run）"; exit 0; }
[ "$(id -u)" -eq 0 ] || { echo "✗ 需要 root" >&2; exit 1; }
WORK=$(mktemp -d /tmp/ex10-halt.XXXXXX)
SNAP=$(get_chain_snapshot "$WORK/chain.env") || { echo "✗ 无运行中 VM" >&2; exit 1; }
run_probe "$SCRIPT_DIR/probe.cmd" "$WORK/p" "$SNAP" "kvm_intel" || exit 1
SYS=$(cat /sys/module/kvm/parameters/halt_poll_ns 2>/dev/null || echo NA)
echo "【观察】全局halt_poll_ns=$halt_poll_ns(sysfs=$SYS) grow=$halt_poll_ns_grow shrink=$halt_poll_ns_shrink vcpu=$vcpu0_halt_poll_ns ple:vmx=$vmx0_ple_window/global=$ple_window"
echo "【对照判据】"
ck "全局 halt_poll_ns 内存值 == sysfs" "$halt_poll_ns" "$SYS" || true
if [ "$kvm_max_halt_poll_ns" = 0 ] || [ "$vcpu0_halt_poll_ns" -le "$kvm_max_halt_poll_ns" ]; then
    echo "  ✓ per-vcpu($vcpu0_halt_poll_ns) ≤ max($kvm_max_halt_poll_ns，0=无上限)"; PASS_N=$((PASS_N+1))
else echo "  ✗ per-vcpu > max"; FAIL_N=$((FAIL_N+1)); fi
if [ "$vmx0_ple_window" -ge "$ple_window" ]; then
    echo "  ✓ vmx ple_window($vmx0_ple_window) ≥ 全局($ple_window)"; PASS_N=$((PASS_N+1))
else echo "  ✗ vmx ple_window < 全局"; FAIL_N=$((FAIL_N+1)); fi
if [ "$vcpu0_stat_generic_halt_successful_poll" -le "$vcpu0_stat_generic_halt_attempted_poll" ]; then
    echo "  ✓ successful($vcpu0_stat_generic_halt_successful_poll) ≤ attempted($vcpu0_stat_generic_halt_attempted_poll)"; PASS_N=$((PASS_N+1))
else echo "  ✗ successful > attempted"; FAIL_N=$((FAIL_N+1)); fi
echo "  · shrink=$halt_poll_ns_shrink（0 可能是残留值，parameters.md 单一来源）；dirty_logging=$kvm_nr_memslots_dirty_logging_counter"
verdict bench-crash-halt-ple
echo "【结论与反馈】参数实际值与 per-vcpu 自适应窗口结构级取证，与 E1/E5 的"
echo "  perf/bpftrace 测量互证。→ phase11 ex4.6 卡死诊断"
exp_summary; echo "原始日志: $WORK/p.log"
