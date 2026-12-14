#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# phase6 ex2: crash live 取证 vhost 内核数据面（mm 共享 / 队列 / eventfd）
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
source "$ROOT/scripts/crash/experiment-lib.sh"
case "${1:-}" in --dry-run) DRY=1 ;; *) DRY=0 ;; esac
cat <<'EOF'
── phase6 ex2: vhost 内核数据面取证 ──
【理论来源】vhost_dev->mm == QEMU mm（kthread_use_mm 直访 guest，vhost.h:174）；
  nvqs/vqs 队列（vhost.h:93）；vhost_virtqueue->kick/call_ctx eventfd。
  /dev/vhost-net fd 的 private_data 是 vhost_net，其首成员即 vhost_dev（net.c:133）。
【预测】① vhost_dev->mm == kvm->mm（QEMU 进程 mm）；② nvqs≥2（TX+RX）；
  ③ vqs 非空；④ vq0.num>0。
【环境】需 vhost=on 的 VM（boot-vm.sh --net tap）。
EOF
[ "$DRY" = 1 ] && { echo "（dry-run）"; exit 0; }
[ "$(id -u)" -eq 0 ] || { echo "✗ 需要 root" >&2; exit 1; }
PID=$(find_vm_with_fd "/dev/vhost-net") || { echo "✗ 需 vhost=on 的 VM（--net tap）" >&2; exit 1; }
WORK=$(mktemp -d /tmp/ex2-vhost.XXXXXX)
SNAP=$(get_chain_snapshot "$WORK/chain.env" "$PID") || exit 1
source "$SNAP"
run_probe "$SCRIPT_DIR/probe.cmd" "$WORK/p" "$SNAP" "vhost" || exit 1
echo "【观察】vhost mm=$vdev_mm kvm mm=$KVM_MM nvqs=$vdev_nvqs vqs=$vdev_vqs vq0.num=$vq0_num"
echo "【对照判据】"
ck "vhost_dev->mm == kvm->mm（数据面共享 QEMU 地址空间）" "$vdev_mm" "$KVM_MM" || true
ck_range "nvqs ≥ 2" "$vdev_nvqs" 2 64 || true
ck_ne "vqs 非空" "$vdev_vqs" "0x0" || true
ck_ne "vq0.num > 0" "$vq0_num" "0" || true
echo "  · vq0: kick=$vq0_kick call_ctx=$vq0_call_ctx_ctx（idle VM 可能未武装）；umem=$vdev_umem（0=直接用 mm）"
verdict ex2-crash-vhost
echo "【结论与反馈】vhost 卸载的内核实体直证：worker 用 QEMU mm 直访 guest 内存。"
echo "  avail/used idx 可经 mm 读 guest 环（扩展）。→ phase7 ex4 VFIO 另一条卸载路径"
exp_summary; echo "原始日志: $WORK/p.log"
