#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# phase7 ex4: crash live 取证 VFIO 三层结构 + DMA ownership + 域接管
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
source "$ROOT/scripts/crash/experiment-lib.sh"
case "${1:-}" in --dry-run) DRY=1 ;; *) DRY=0 ;; esac
cat <<'EOF'
── phase7 ex4: VFIO 结构与域接管取证 ──
【理论来源】vfio_device->group/kvm（vfio.h:37）；vfio_pci_core_device->pdev
  （vfio_pci_core.h:58，vdev 是首成员）；iommu_group->domain vs default_domain
  （iommu.c:57/59/61）——sysfs type 读 default_domain，观测不到 VFIO 接管（勘误3）。
【预测】① vfio_device->kvm == 链快照 kvm；② pdev 指向直通设备 BDF；
  ③ iommu_group->owner_cnt>0（已认领）；④ domain ≠ default_domain（VFIO 接管）。
【环境】需 VFIO 直通 VM。BDF 判据按本机 4b:00.0（bus=75,devfn=0），换机器改判据。
EOF
[ "$DRY" = 1 ] && { echo "（dry-run）"; exit 0; }
[ "$(id -u)" -eq 0 ] || { echo "✗ 需要 root" >&2; exit 1; }
PID=$(find_vm_with_fd "anon_inode:kvm-vfio") || { echo "✗ 需 VFIO 直通 VM" >&2; exit 1; }
WORK=$(mktemp -d /tmp/ex4-vfio.XXXXXX)
SNAP=$(get_chain_snapshot "$WORK/chain.env" "$PID") || exit 1
source "$SNAP"
run_probe "$SCRIPT_DIR/probe.cmd" "$WORK/p" "$SNAP" "vfio_pci_core vfio" || exit 1
echo "【观察】vdev.kvm=$vdev_kvm pdev bus=$core_pdev_bus_number devfn=$core_pdev_devfn msix_size=$core_msix_size owner_cnt=$grp_iommu_group_owner_cnt"
echo "【对照判据】"
ck "vfio_device->kvm == 链快照 kvm" "$vdev_kvm" "$KVM_ADDR" || true
ck "pdev bus == 0x4b(75)" "$core_pdev_bus_number" "75" || true
ck "pdev devfn == 0" "$core_pdev_devfn" "0" || true
ck_ne "iommu_group owner_cnt > 0（DMA ownership 认领）" "$grp_iommu_group_owner_cnt" "0" || true
ck_ne "domain ≠ default_domain（VFIO 接管，勘误3 直证）" "$grp_iommu_group_domain" "$grp_iommu_group_default_domain" || true
echo "  · msix_size=$core_msix_size msix_offset=$core_msix_offset；group=$vdev_group iommu_group=$grp_iommu_group"
verdict ex4-crash-vfio
echo "【结论与反馈】VFIO 三层 + 域接管在结构里直证——domain≠default_domain 正是"
echo "  sysfs type 看不到的真相（勘误3）。vfio_iommu->dma_list 的 IOVA→HPA 为扩展。→ phase3 ex5 硬件页表"
exp_summary; echo "原始日志: $WORK/p.log"
