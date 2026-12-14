#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# phase2 ex7 补充：给定 GPA → 逐级走 EPT 页表定位 PTE → 确认 HPA，
# 并用「crash 读物理页内容 == /proc/<qemu>/mem 读 HVA 内容」独立交叉验证。
# 用法: sudo ./run-walk.sh [GPA] [PID]   （GPA 默认 0x1100000，须是已映射 GPA；
#       PID 默认取 VFIO 直通 VM——其 16MB+ 内核区已验证映射；可传任意 VM pid）
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
source "$ROOT/scripts/crash/experiment-lib.sh"
GPA="${1:-0x1100000}"
PID="${2:-$(find_vm_with_fd anon_inode:kvm-vfio || true)}"

cat <<EOF
── phase2 ex7 补充: GPA → EPT 走表 → HPA ──
【理论来源】EPT 四级翻译：EPTP(root.hpa) → PML4E[GPA>>39] → PDPTE[GPA>>30]
  → PDE[GPA>>21] → PTE[GPA>>12]，每级取 bits51:12 得下级表物理地址，
  叶 PTE bits51:12 + GPA 低 12 位 = HPA（SDM Vol.3C §29.3）。
【预测】① 四级条目 present(bit0)=1；② 非大页（PDPTE/PDE 的 PS bit7=0）；
  ③ HPA = (PTE & 0x0000fffffffff000) + (GPA & 0xfff)；
  ④ crash 读 HPA 物理内容 == /proc/<qemu>/mem 读对应 HVA 内容（同一物理页两视角）。
【操作】GPA=$GPA。memslot 双缓冲按 node_idx 取 id_node 偏移；扫描 id_hash 找含 GPA 的 slot 得 HVA。
EOF
[ "${1:-}" = "--dry-run" ] && { echo "（dry-run）"; exit 0; }
[ "$(id -u)" -eq 0 ] || { echo "✗ 需要 root" >&2; exit 1; }

WORK=$(mktemp -d /tmp/ex7-walk.XXXXXX)
SNAP=$(get_chain_snapshot "$WORK/chain.env" "$PID") || { echo "✗ 无运行中 VM" >&2; exit 1; }
source "$SNAP"
cp "$SNAP" "$WORK/gpa.env"; echo "GPA=\"$GPA\"" >> "$WORK/gpa.env"
run_probe "$SCRIPT_DIR/probe-gpa-walk.cmd" "$WORK/p" "$WORK/gpa.env" || exit 1

echo "【观察】GPA=$gpa PML4E=$pml4e PDPTE=$pdpte PDE=$pde PTE=$pte → HPA=$hpa"
echo "【对照判据】"
ck "PML4E present" "$(( pml4e & 1 ))" "1" || true
ck "PDPTE present" "$(( pdpte & 1 ))" "1" || true
ck "PDE present" "$(( pde & 1 ))" "1" || true
ck "PTE present" "$(( pte & 1 ))" "1" || true
ck "PDPTE 非大页(PS=0)" "$(( (pdpte >> 7) & 1 ))" "0" || true
ck "PDE 非大页(PS=0)" "$(( (pde >> 7) & 1 ))" "0" || true
ck "HPA == (PTE&phys_mask)+(GPA&0xfff)" "$hpa" "$(printf '0x%x' $(( (pte & 0x0000fffffffff000) + (gpa & 0xfff) )))" || true

# 找含 GPA 的 memslot（扫描 id_hash 128 桶）→ HVA
GFN=$(( GPA >> 12 )); HVA=""; FOUND=""
for i in $(seq 0 127); do
    bg=$(eval echo "\${mb${i}_base_gfn:-}"); np=$(eval echo "\${mb${i}_npages:-}")
    [ -n "$bg" ] && [ -n "$np" ] && [ "$np" -gt 0 ] 2>/dev/null || continue
    if [ "$GFN" -ge "$bg" ] && [ "$GFN" -lt $(( bg + np )) ]; then
        ua=$(eval echo "\${mb${i}_userspace_addr:-}")
        HVA=$(printf '0x%x' $(( ua + (GPA - bg*4096) ))); FOUND="mb$i"; break
    fi
done
if [ -z "$HVA" ]; then
    ck_inc "memslot 定位" "未在 id_hash 找到含 GPA 的 slot（GPA 可能在其它地址空间）";
else
    echo "  · 含 GPA 的 memslot=$FOUND base_gfn=$bg userspace_addr=$ua → HVA=$HVA"
    # 独立交叉验证：/proc/<qemu>/mem 读 HVA 内容 vs crash 读 HPA 物理内容
    if [ "$(( pte & 1 ))" != "1" ]; then
        ck_inc "内容交叉验证" "GPA=$GPA 在该 VM 未映射（PTE present=0）；换已映射 GPA 或指定 VM pid"
    else
    PM=$(dd if=/proc/"$QEMU_PID"/mem bs=1 skip=$(( HVA )) count=16 2>/dev/null | od -An -tx8 | head -1)
    PM0=$(echo "$PM" | awk '{print $1}'); PM1=$(echo "$PM" | awk '{print $2}')
    C0=$(printf '%016x' "${unsigned_long_hpa_pob:-0}"); C1=$(printf '%016x' "${unsigned_long_hpa_pob_8:-0}")
    echo "  · crash rd HPA: $C0 $C1"
    echo "  · /proc/mem HVA: $PM0 $PM1"
    if [ "$C0" = "$PM0" ] && [ "$C1" = "$PM1" ]; then
        echo "  ✓ 物理页内容 == QEMU 进程内存内容（GPA→HPA 映射独立确认）"; PASS_N=$((PASS_N+1))
    else
        echo "  ✗ 内容不一致（HPA 可能错误，或页在两次读间被改写）"; FAIL_N=$((FAIL_N+1))
    fi
    fi
fi
verdict ex7-gpa-walk
echo "【结论与反馈】GPA 经四级 EPT 定位到 PTE 并算出 HPA，且与 QEMU 进程内存"
echo "  内容互证。大页(GPA 落在 2MB/1GB 页)时 PDE/PDPTE 的 PS=1，HPA 用对应级掩码（扩展）。"
exp_summary; echo "原始日志: $WORK/p.log"
