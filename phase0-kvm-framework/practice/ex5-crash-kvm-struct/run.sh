#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# phase0 ex5: crash live 取证 KVM 框架结构（VM 群体 / vCPU 计数 / memslot 双缓冲）
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
source "$ROOT/scripts/crash/experiment-lib.sh"
case "${1:-}" in --dry-run) DRY=1 ;; *) DRY=0 ;; esac

cat <<'EOF'
── phase0 ex5: KVM 框架结构取证 ──
【理论来源】VM 全局链表 vm_list；created/online vcpus（kvm_host.h:807/809）；
  memslot 双缓冲 __memslots[NR][2] + RCU 指针 memslots[]（kvm_host.h:782/784）。
【预测】① kvm->userspace_pid == QEMU pid；② created_vcpus ≥ online_vcpus；
  ③ RCU 指针 memslots[0] 指向 __memslots[0][0] 或 [0][1] 之一（双缓冲）；
  ④ node_idx 与活跃缓冲一致；⑤ vm_list 上的 kvm 数 == 运行中 VM 数。
【操作】kvm-chain 快照 + crash-probe；list 遍历 vm_list。
EOF
[ "$DRY" = 1 ] && { echo "（dry-run）"; exit 0; }
[ "$(id -u)" -eq 0 ] || { echo "✗ 需要 root" >&2; exit 1; }
WORK=$(mktemp -d /tmp/ex5-kvm.XXXXXX)
SNAP=$(get_chain_snapshot "$WORK/chain.env") || { echo "✗ 无运行中 VM" >&2; exit 1; }
source "$SNAP"   # QEMU_PID 等链字段
run_probe "$SCRIPT_DIR/probe.cmd" "$WORK/p" "$SNAP" || exit 1
echo "【观察】pid=$kvm_userspace_pid created=$kvm_created_vcpus online=$kvm_online_vcpus_counter memslots[0]=$kvm_memslots_0 node_idx=$kvm_memslots_0_node_idx gen=$kvm_memslots_0_generation"
echo "【对照判据】"
ck "userspace_pid == QEMU pid" "$kvm_userspace_pid" "$QEMU_PID" || true
if [ "$kvm_created_vcpus" -ge "$kvm_online_vcpus_counter" ]; then
    echo "  ✓ created($kvm_created_vcpus) ≥ online($kvm_online_vcpus_counter)"; PASS_N=$((PASS_N+1))
else echo "  ✗ created < online"; FAIL_N=$((FAIL_N+1)); fi
if [ "$kvm_memslots_0" = "$kvm_memslots_0_0" ]; then active=0
elif [ "$kvm_memslots_0" = "$kvm_memslots_0_1" ]; then active=1
else active=-1; fi
ck_ne "memslots[0] 指向双缓冲之一" "$active" "-1" || true
ck "node_idx == 活跃缓冲索引" "$kvm_memslots_0_node_idx" "$active" || true
NVM=$(grep -c "userspace_pid =" "$WORK/p.log")
source "$ROOT/scripts/crash/common.sh"
NDET=$(crash_detect_qemu | wc -l)
ck "vm_list 计数 == 检测到的 VM 数" "$NVM" "$NDET" || true
verdict ex5-crash-kvm-struct
echo "【结论与反馈】VM 群体、vCPU 计数、memslot 双缓冲在内核结构里直证。"
echo "  单个 memslot 的 base_gfn/npages 可经 id_hash/gfn_tree 展开（扩展）。→ phase2 ex7 SPTE"
exp_summary
echo "原始日志: $WORK/p.log（含 vm_list 遍历）"
