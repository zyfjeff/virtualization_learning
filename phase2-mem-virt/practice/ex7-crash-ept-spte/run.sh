#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# phase2 ex7: crash live 直读 EPT SPTE 做位解码（补练习1不可行的 GDB 节）
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
source "$ROOT/scripts/crash/experiment-lib.sh"
case "${1:-}" in --dry-run) DRY=1 ;; *) DRY=0 ;; esac
cat <<'EOF'
── phase2 ex7: EPT SPTE 直读位解码 ──
【理论来源】kvm_mmu_page.role/gfn/spt（mmu_internal.h:52/80/83）；SPTE 硬件位
  R/W/X=bit0/1/2；shadow_dirty_mask（spte.c:33）A/D 关闭时软件脏位。
【预测】① sp0.tdp_mmu_page=true；② role.level∈{3,4,5}、direct=1；
  ③ 从 spt rd 出的 SPTE[0] present(bit0)=1；④ shadow_dirty_mask 反映 A/D 模式。
【操作】tdp_mmu_roots → sp0 → spt[0]/spt[1] 直读真实 SPTE。
EOF
[ "$DRY" = 1 ] && { echo "（dry-run）"; exit 0; }
[ "$(id -u)" -eq 0 ] || { echo "✗ 需要 root" >&2; exit 1; }
WORK=$(mktemp -d /tmp/ex7-ept.XXXXXX)
SNAP=$(get_chain_snapshot "$WORK/chain.env") || { echo "✗ 无运行中 VM" >&2; exit 1; }
run_probe "$SCRIPT_DIR/probe.cmd" "$WORK/p" "$SNAP" || exit 1
role=$sp0_role_word; level=$(( role & 0xf )); direct=$(( (role>>7)&1 ))
echo "【观察】role.word=$role(level=$level,direct=$direct) gfn=$sp0_gfn spt=$sp0_spt SPTE[0]=$sp0_spt_0 shadow_dirty_mask=$shadow_dirty_mask"
echo "【对照判据】"
ck "sp0.tdp_mmu_page" "$sp0_tdp_mmu_page" "true" || true
ck_range "role.level ∈ [3,5]" "$level" 3 5 || true
ck "role.direct（TDP 直映射）" "$direct" "1" || true
ck "SPTE[0] present(bit0)" "$(( sp0_spt_0 & 1 ))" "1" || true
echo "  · SPTE[0]=$sp0_spt_0 解码: R=$((sp0_spt_0&1)) W=$(((sp0_spt_0>>1)&1)) X=$(((sp0_spt_0>>2)&1)) A=$(((sp0_spt_0>>8)&1)) 物理页=$(( sp0_spt_0 & 0x0000fffffffff000 ))（EPT 物理位 51:12）"
echo "  · shadow_dirty_mask=$shadow_dirty_mask（非0=A/D关闭软件脏位；0=硬件A/D）"
verdict ex7-crash-ept-spte
echo "【结论与反馈】真实 SPTE 从 spt 直读位解码——练习1的可行版。多根遍历/脏页"
echo "  bitmap 为扩展。→ phase3 ex5 IOMMU 页表（设备侧类比）"
exp_summary; echo "原始日志: $WORK/p.log"
