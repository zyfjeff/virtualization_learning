#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# phase3 ex5: crash live 直读 IOMMU 硬件 root/context entry（RID 选表取证）
# 五段式；只读内核 RAM 中的页表（不碰设备 BAR，AGENTS #15/#20）。
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
source "$ROOT/scripts/crash/experiment-lib.sh"
case "${1:-}" in --dry-run) DRY=1 ;; *) DRY=0 ;; esac

cat <<'EOF'
── phase3 ex5: IOMMU root/context entry 直证 ──
【理论来源】RID 选表：root_entry[bus] → context_entry[devfn] → SSPTPTR 指向
  dmar_domain->pgd（intel/iommu.h:559/575/601）。这是只有 crash 能直读的硬件表。
【预测】① intel_iommu->agaw ∈ [1,4]；② 设备 4b:00.0 的 root_entry[0x4b]
  present(bit0)=1；③ context_entry[0] present=1；④ context 的 SSPTPTR
  (lo & 0xfffffffffffff000) 非 0 = 该设备域的页表物理地址。
【操作】dmar_drhd_units → intel_iommu → root_entry[0x4b] → context_entry[0]。
【注意】BDF 0x4b 是本机 VFIO 设备；换机器改 probe.cmd 的 [0x4b] 索引。
EOF
[ "$DRY" = 1 ] && { echo "（dry-run）"; exit 0; }
[ "$(id -u)" -eq 0 ] || { echo "✗ 需要 root" >&2; exit 1; }
grep -q "dmar_drhd_units" /proc/kallsyms 2>/dev/null || { echo "✗ 需要 VT-d（intel_iommu，物理宿主）" >&2; exit 1; }

WORK=$(mktemp -d /tmp/ex5-iommu.XXXXXX)
run_probe "$SCRIPT_DIR/probe.cmd" "$WORK/p" || exit 1
echo "【观察】agaw=$drhd_iommu_agaw root_entry[0x4b].lo=$drhd_iommu_root_entry_0x4b_lo context[0].lo=$ctx_0_lo hi=$ctx_0_hi"
echo "【对照判据】"
ck_range "agaw ∈ [1,4]" "$drhd_iommu_agaw" 1 4 || true
ck "root_entry[0x4b] present" "$(( drhd_iommu_root_entry_0x4b_lo & 1 ))" "1" || true
ck "context_entry[0] present" "$(( ctx_0_lo & 1 ))" "1" || true
ck_ne "context SSPTPTR（域页表物理地址）非 0" "$(( ctx_0_lo & 0xfffffffffffff000 ))" "0" || true
verdict ex5-crash-iommu-tables
echo "【结论与反馈】RID→root→context→域页表 链路在硬件表里直证。SSPTPTR 即"
echo "  dmar_domain->pgd；逐级 rd 可得 IOVA→HPA（对照 iommu:map tracepoint）。→ phase7 ex4 VFIO 映射"
exp_summary
echo "原始日志: $WORK/p.log"
