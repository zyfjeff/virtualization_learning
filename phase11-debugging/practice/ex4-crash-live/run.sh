#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# ex4: crash live 结构状态取证（只读）
# 五段式（COURSE_FRAMEWORK §3.5）：理论 → 预测 → 操作 → 对照 → 反馈
#
# 用法:
#   sudo ./run.sh --preflight          # 检查环境（符号/VM/kcore）
#   sudo ./run.sh --dry-run            # 只打印理论与预测，不跑 crash
#   sudo ./run.sh [ex4.1|ex4.2|ex4.3|ex4.4|ex4.5|all] [--save]
#
# 原理: scripts/crash/kvm-chain.sh 一次取证生成快照（两次 crash 会话），
#       所有判据用同一快照，避免 live 状态在实验间漂移。
# 纪律: 全程只读 /proc/kcore；不写内核内存；不碰设备（AGENTS.md 陷阱 #15）。

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PHASE_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
PROJECT_ROOT="$(dirname "$PHASE_DIR")"
CRASH_SCRIPTS="$PROJECT_ROOT/scripts/crash"
source "$CRASH_SCRIPTS/common.sh"

SEL="all"
PREFLIGHT=false
DRY_RUN=false
SAVE=false
for arg in "$@"; do
    case "$arg" in
        --preflight) PREFLIGHT=true ;;
        --dry-run)   DRY_RUN=true ;;
        --save)      SAVE=true ;;
        ex4.[1-6]|all) SEL="$arg" ;;
        -h|--help)   grep '^#' "$0" | head -14; exit 0 ;;
        *) echo "未知参数: $arg" >&2; exit 1 ;;
    esac
done

# ── 判据工具 ──
PASS_N=0; FAIL_N=0; INC_N=0
declare -a RESULTS
ck() { # 描述 实际 期望 → ✓/✗
    if [ "$2" = "$3" ]; then echo "  ✓ $1: $2"; PASS_N=$((PASS_N+1)); return 0
    else echo "  ✗ $1: 实际=$2 期望=$3"; FAIL_N=$((FAIL_N+1)); return 1; fi
}
ck_inc() { # 描述 说明 → ~ INCONCLUSIVE
    echo "  ~ $1: INCONCLUSIVE（$2）"; INC_N=$((INC_N+1))
}
verdict() { # 实验名 硬失败数 软疑数
    local v
    if [ "$2" -gt 0 ]; then v=FAIL
    elif [ "$3" -gt 0 ]; then v=INCONCLUSIVE
    else v=PASS; fi
    RESULTS+=("$1 $v")
    echo "  【判定】$v"
}

# ── Preflight ──
preflight() {
    echo "=== ex4 环境检查 ==="
    local ok=true
    [ "$(id -u)" -eq 0 ] && echo "✓ root" || { echo "✗ 需要 root"; ok=false; }
    command -v crash >/dev/null && echo "✓ crash: $(crash --version 2>/dev/null | grep -m1 "^crash")" \
        || { echo "✗ crash 未安装"; ok=false; }
    local vm
    if vm=$(crash_find_vmlinux); then echo "✓ vmlinux: $vm"
    else echo "✗ 无匹配 vmlinux（Ubuntu: linux-image-unsigned-$(uname -r)-dbgsym）"; ok=false; fi
    local mods
    mods=$(crash_prep_mod_symbols "$PROJECT_ROOT/images/crash-symbols/$(uname -r)" 2>/dev/null)
    if [ -n "$mods" ]; then echo "✓ KVM 模块调试符号:"; echo "$mods" | sed 's/^/    /'
    elif grep -q "^kvm " /proc/modules 2>/dev/null; then
        echo "✗ KVM 是模块但无调试符号（dbgsym 包 / 解压工具 zstd）"; ok=false
    elif grep -q kvm_dev_ioctl /proc/kallsyms; then
        echo "✓ KVM 内建（=y），结构符号在 vmlinux 里，无需模块符号"
    else echo "✗ KVM 不可用"; ok=false; fi
    [ -r /proc/kcore ] && echo "✓ /proc/kcore 可读" || { echo "✗ /proc/kcore 不可读"; ok=false; }
    local pids
    pids=$(crash_detect_qemu)
    if [ -n "$pids" ]; then echo "✓ 运行中的 KVM VM (QEMU pid): $(echo "$pids" | tr '\n' ' ')"
    else echo "✗ 没有运行中的 KVM VM（先 ./scripts/vm/boot-vm.sh ubuntu --net user）"; ok=false; fi
    $ok && echo "=== 环境就绪 ===" || { echo "=== 环境不满足 ==="; return 1; }
}

# ── 各实验：理论 + 预测（dry-run 也打印）──
theory_ex4_1() {
cat <<'EOF'
── ex4.1 三层 fd 模型 → struct kvm / kvm_vcpu（phase0）──
【理论来源】kvm-vm fd 的 private_data=kvm（kvm_main.c:5511）；kvm-vcpu fd 的
  private_data=vcpu（create_vcpu_fd, kvm_main.c:4175-4181）；vCPU 按 vcpu_idx
  存入 kvm->vcpu_array（kvm_main.c:4290-4301, kvm_host.h:785）。
【预测】① fd 表有 kvm-vm 与 kvm-vcpu:0..N-1；② kvm->userspace_pid == QEMU pid；
  ③ vcpu_id == fd 后缀；④ 两条路径（VM fd→kvm 与 vcpu->kvm）得到同一地址；
  ⑤ xarray slot0 == vcpu0 地址。
EOF
}
theory_ex4_2() {
cat <<'EOF'
── ex4.2 VMCS 的宿主视角（phase1）──
【理论来源】struct vmcs 只有 hdr/abort 是架构可见的，data[] 不透明
  （vmx/vmcs.h:15-24）；vmcs_clear 用 __pa(vmcs)（vmx_ops.h:287-290）；
  loaded_vmcs 记录 cpu/launched（vmcs.h:61）；controls_shadow 是 KVM 对
  VMCS 控制字段的软件 write-through 缓存（vmcs.h:33-46）。
【预测】① loaded_vmcs->cpu == vcpu->cpu（VMCS 绑定 pCPU）；② 运行中的 VM
  launched=true；③ VMCS 内存首 4 字节 = revision ID，与 IA32_VMX_BASIC[30:0]
  一致；④ pin-based 控制 bit7（process posted interrupts）=1 当 PI 在用；
  ⑤ data[] 内容无法按 VMCS 字段解释（反事实：若布局是架构的，硬件就不需要
  vmread/vmwrite 了）。
【嵌套注意】VM 主轨里 L1 的 vmwrite 被 L0 截获模拟到 L0 的 vmcs02，L1 的
  VMCS 区域只有软件写入的 revision（vmx.c:2918），data[] 不反映硬件状态。
EOF
}
theory_ex4_3() {
cat <<'EOF'
── ex4.3 PI Descriptor 现场（phase5）──
【理论来源】pi_desc 布局（asm/posted_intr.h:12）；vCPU blocking 时 NV 切到
  POSTED_INTR_WAKEUP_VECTOR=0xf1（posted_intr.c:166），load 时恢复 0xf2
  （posted_intr.c:116）；向量值（irq_vectors.h:87-89，AGENTS.md 陷阱 #19）；
  NDST 是物理 APIC ID，vCPU 迁移只更新 NDST 不写 IRTE（陷阱 #18）。
【预测】① nv ∈ {0xf2=242, 0xf1=241}；② blocking（wait.task≠0）时 nv=0xf1，
  否则 0xf2；③ ndst == APIC ID（x2APIC）或 APIC ID<<8（xAPIC 模式，
  posted_intr.c:97-99：dest=(dest<<8)&0xFF00）；④ on/sn ∈ {0,1}。
【注意】live 系统两次读之间 vCPU 可能迁移/唤醒 → ②③ 不一致判 INCONCLUSIVE
  而非 FAIL；要一致快照需先暂停 VM（virsh suspend / QEMU stop）。
【版本漂移】6.12 的 pi_desc 是 u16 notifications 位域（ON=bit0, SN=bit1），
  没有 on/sn 成员；6.8 是独立 u8。脚本统一读 control 解码（posted_intr.h:12）。
EOF
}
theory_ex4_4() {
cat <<'EOF'
── ex4.4 EPT 根与 TDP MMU（phase2）──
【理论来源】root_mmu.root 是 kvm_mmu_root_info{pgd,hpa}（asm/kvm_host.h:425,460）；
  tdp_mmu_roots 链表（:1474）；kvm_mmu_page.link 是首成员（mmu_internal.h:52）；
  role 位布局（asm/kvm_host.h:337）：level bits0:3、direct bit7。
【预测】① root.hpa 页对齐且非 INVALID_PAGE；② tdp_mmu_roots 非空；
  ③ 首 sp 是 tdp_mmu_page=true、role.direct=1、level∈{3,4,5}；
  ④ 单根时 sp->spt 的物理地址（spt - page_offset_base）== root.hpa。
EOF
}
theory_ex4_5() {
cat <<'EOF'
── ex4.5 xarray 指针 tag 与版本纪律（横切）──
【理论来源】xa_mk_node 给节点指针置 bit1（xarray.h；lib/xarray.c:616-617）；
  xa_is_node = 内部条目(tag=10)且 >4096；xa_to_node 减 2 还原。
【预测】① xa_head 低位=10 且 >4096 → 节点指针，减 2 后 shift=0（≤64 vCPU）、
  count==vCPU 数、slots 与 fd 链得到的 vcpu 地址一致；② whatis struct kvm
  里成员名是 vcpu_array（DWARF 为准）。
【版本纪律】Ubuntu 6.8.0-51 回迁了 6.9+ 的 KVM 特性（xarray vcpu_array、
  kvm_mmu_root_info）——版本号≠结构布局。凭记忆猜成员（vcpus/root_hpa）
  在 2026-12-01 实测中两次都错；正确做法：whatis / struct -o 对着 DWARF 核。
EOF
}

# ── 各实验：对照判据（需要快照）──
judge_ex4_1() {
    echo "【操作】kvm-chain.sh 快照（$SNAPSHOT_TIME，内核 $KERNEL_RELEASE）"
    echo "【观察】kvm=$KVM_ADDR userspace_pid=$USERSPACE_PID vcpu0=$VCPU0_ADDR (id=$VCPU0_ID, cpu=$VCPU0_CPU)"
    echo "【对照判据】"
    local f=0 s=0
    ck "kvm->userspace_pid == QEMU pid" "$USERSPACE_PID" "$QEMU_PID" || f=$((f+1))
    ck "vcpu->kvm == VM fd 路径的 kvm" "$KVM_VIA_VCPU" "$KVM_ADDR" || f=$((f+1))
    local i=0
    while [ "$i" -lt "$VCPU_COUNT" ] && [ "$i" -lt 8 ]; do
        local id; id=$(eval echo "\${VCPU${i}_ID:-}")
        ck "vcpu$i 的 vcpu_id == fd 后缀" "$id" "$i" || f=$((f+1))
        i=$((i+1))
    done
    if [ "${CROSS_XA_SLOT0:-SKIP}" = "PASS" ]; then
        ck "xarray slot0 == vcpu0 地址" "$XA_SLOT0" "$VCPU0_ADDR" || f=$((f+1))
    else
        ck_inc "xarray slot0 对照" "xa_head 非单层节点（直接条目/多层），见 ex4.5"; s=$((s+1))
    fi
    verdict ex4.1 "$f" "$s"
    echo "【结论与反馈】三层 fd 模型在内核侧的落点被当场指认 → 下一问：vCPU 的"
    echo "  硬件状态（VMCS）存在哪、能不能直接读？→ ex4.2"
}
judge_ex4_2() {
    echo "【操作】快照 + rdmsr IA32_VMX_BASIC（若 msr-tools 可用）"
    echo "【观察】loaded_vmcs=$LOADED_VMCS cpu=$LV_CPU launched=$LV_LAUNCHED vmcs_region=$VMCS_REGION"
    echo "        revision_id=$VMCS_REV abort=$VMCS_ABORT data[0..1]=$VMCS_DATA0 $VMCS_DATA1"
    echo "        controls_shadow: pin=$CTRL_PIN exec=$CTRL_EXEC secondary=$CTRL_SECONDARY"
    echo "【对照判据】"
    local f=0 s=0
    ck "loaded_vmcs->cpu == vcpu->cpu" "$LV_CPU" "$VCPU0_CPU" || f=$((f+1))
    ck "launched（运行中的 VM）" "$LV_LAUNCHED" "true" || f=$((f+1))
    if [ "${VMCS_REV:-0}" -gt 0 ] 2>/dev/null; then
        echo "  ✓ VMCS revision_id 非零: $VMCS_REV"
        local basic
        if basic=$(rdmsr -p 0 0x480 2>/dev/null); then
            ck "revision_id == IA32_VMX_BASIC[30:0]" "$VMCS_REV" "$(( 0x$basic & 0x7fffffff ))" || f=$((f+1))
        else
            ck_inc "revision_id vs IA32_VMX_BASIC" "无 msr-tools/msr 模块，装 msr-tools 后重跑"; s=$((s+1))
        fi
    else
        echo "  ✗ VMCS revision_id 读取失败"; f=$((f+1))
    fi
    # PI 在用（nv 合法）⟺ pin bit7 = 1
    if { [ "${PI_NV:-0}" = "241" ] || [ "${PI_NV:-0}" = "242" ]; } && [ -n "${CTRL_PIN:-}" ]; then
        ck "PI 在用 → controls_shadow.pin bit7=1" "$(( (CTRL_PIN >> 7) & 1 ))" "1" || f=$((f+1))
    fi
    echo "  · data[] 样本 $VMCS_DATA0/$VMCS_DATA1：不是架构字段，无法解释为"
    echo "    guest RIP/CR3 等——VMCS 字段只能 vmread（反事实见理论⑤）"
    verdict ex4.2 "$f" "$s"
    echo "【结论与反馈】VMCS 本体不透明，但 KVM 的软件缓存（controls_shadow/"
    echo "  host_state）可读 → 下一问：中断相关的硬件状态（PI Descriptor）呢？→ ex4.3"
}
judge_ex4_3() {
    echo "【操作】快照 + /proc/cpuinfo 的 processor→apicid 映射"
    echo "【观察】pi_desc: nv=$PI_NV ndst=$PI_NDST on=${PI_ON:-?} sn=${PI_SN:-?} pir[0]=${PI_PIR0:-?}"
    echo "        vcpu0: cpu=$VCPU0_CPU wait.task=$VCPU0_WAIT_TASK mode=$VCPU0_MODE"
    echo "【对照判据】"
    local f=0 s=0
    if [ "${PI_NV:-0}" = "242" ] || [ "${PI_NV:-0}" = "241" ]; then
        echo "  ✓ nv ∈ {0xf2, 0xf1}: $PI_NV"
    else
        echo "  ✗ nv 非法（PI 未启用或读错结构）: $PI_NV"; f=$((f+1))
    fi
    local expect_nv=242
    [ "${VCPU0_WAIT_TASK:-0x0}" != "0x0" ] && expect_nv=241
    if [ "${PI_NV:-0}" = "$expect_nv" ]; then
        echo "  ✓ blocking 状态与 nv 一致（wait.task≠0 → 0xf1）"
    else
        ck_inc "blocking vs nv" "live 漂移：读 wait.task 与 nv 之间 vCPU 唤醒/阻塞了"; s=$((s+1))
    fi
    local apicid="${APICID[$VCPU0_CPU]:-}"
    local ndst="${PI_NDST:-}"
    if [ -n "$apicid" ] && { [ "$ndst" = "$apicid" ] || [ "$ndst" = "$(( apicid << 8 ))" ]; }; then
        echo "  ✓ ndst 与 cpu$VCPU0_CPU 的 APIC ID 一致（apicid=$apicid，xAPIC 编码=$(( apicid << 8 ))，实际=$ndst）"
    elif [ -n "$apicid" ]; then
        ck_inc "ndst vs APIC ID" "ndst=$PI_NDST ≠ apicid[$VCPU0_CPU]=$apicid：两次读之间 vCPU 迁移（陷阱 #18：迁移只更新 NDST）"; s=$((s+1))
    else
        ck_inc "ndst vs APIC ID" "cpuinfo 无 cpu$VCPU0_CPU 的 apicid"; s=$((s+1))
    fi
    if [ "${PI_ON:-2}" -le 1 ] && [ "${PI_SN:-2}" -le 1 ]; then
        echo "  ✓ on/sn ∈ {0,1}"
    else
        echo "  ✗ on/sn 越界"; f=$((f+1))
    fi
    verdict ex4.3 "$f" "$s"
    echo "【结论与反馈】PI 的宿主侧状态可当场指认；nv=0xf1 是 blocking 的正常"
    echo "  现象而非错误 → 下一问：guest 物理内存的翻译根在哪？→ ex4.4"
}
judge_ex4_4() {
    echo "【操作】快照（root_mmu / tdp_mmu_roots / sp0 / page_offset_base）"
    echo "【观察】root.hpa=$ROOT_HPA root.pgd=$ROOT_PGD tdp_roots: head=$TDP_HEAD next=$TDP_NEXT"
    echo "        sp0: gfn=$SP0_GFN role.word=$SP0_ROLE tdp=$SP0_TDP spt=$SP0_SPT spt_phys=$SP0_SPT_PHYS"
    echo "【对照判据】"
    local f=0 s=0
    if [ "${ROOT_HPA:-0}" != "18446744073709551615" ] && [ $(( ${ROOT_HPA:-1} & 0xfff )) -eq 0 ]; then
        echo "  ✓ root.hpa 页对齐且非 INVALID_PAGE"
    else
        echo "  ✗ root.hpa 非法: $ROOT_HPA"; f=$((f+1))
    fi
    if [ "${TDP_NEXT:-}" != "${TDP_HEAD:-}" ] && [ -n "${TDP_NEXT:-}" ]; then
        echo "  ✓ tdp_mmu_roots 非空"
    else
        echo "  ✗ tdp_mmu_roots 为空（TDP MMU 未启用？检查 tdp_mmu 参数）"; f=$((f+1))
    fi
    ck "sp0.tdp_mmu_page" "${SP0_TDP:-}" "true" || f=$((f+1))
    local role="${SP0_ROLE:-0}" level direct
    level=$(( role & 0xf )); direct=$(( (role >> 7) & 1 ))
    if [ "$level" -ge 3 ] && [ "$level" -le 5 ]; then
        echo "  ✓ role.level=$level（EPT 页表级数）"
    else
        echo "  ✗ role.level 非法: $level"; f=$((f+1))
    fi
    ck "role.direct（TDP 直映射）" "$direct" "1" || f=$((f+1))
    echo "  · role 解码: level=$level direct=$direct access=$(( (role>>8)&7 )) guest_mode=$(( (role>>17)&1 ))"
    if [ "${TDP_NEXT:-}" = "${TDP_PREV:-}" ]; then
        ck "单根: sp0.spt 物理地址 == root.hpa" "${SP0_SPT_PHYS:-}" "$(printf '0x%x' "${ROOT_HPA:-0}")" || f=$((f+1))
    else
        ck_inc "sp0 vs root.hpa" "多根链表，首 sp 未必是 vcpu0 当前根"; s=$((s+1))
    fi
    verdict ex4.4 "$f" "$s"
    echo "【结论与反馈】EPT 根从 vcpu->arch.root_mmu.root.hpa 与 TDP 链表两条"
    echo "  路径互证 → 下一问：这些指针本身可靠吗（xarray tag/版本漂移）？→ ex4.5"
}
judge_ex4_5() {
    echo "【操作】快照 xa_head 低位分析 + whatis struct kvm（DWARF）"
    echo "【观察】xa_head=$XA_HEAD shift=${XA_SHIFT:-?} count=${XA_COUNT:-?} slot0=${XA_SLOT0:-?} slot1=${XA_SLOT1:-?}"
    echo "【对照判据】"
    local f=0 s=0
    local head="${XA_HEAD:-0x0}"
    local tag=$(( head & 3 ))
    # 内核地址 >2^63，bash 有符号算术会变负数；>4096 的节点指针 hex 串必 ≥7 字符
    # （小内部条目 0x2/0x402/0x406 都 ≤6 字符）——用长度判断，避免依赖 gawk strtonum
    if [ "$tag" -eq 2 ] && [ "${#head}" -gt 6 ]; then
        echo "  ✓ xa_head tag=10 且 >4096 → 节点指针（xa_mk_node, xarray.c:616）"
        if [ "${XA_SHIFT:-99}" = "0" ]; then
            ck "xa_node.count == vCPU 数" "${XA_COUNT:-}" "$VCPU_COUNT" || f=$((f+1))
            ck "slot0 == vcpu0" "${XA_SLOT0:-}" "$VCPU0_ADDR" || f=$((f+1))
            if [ "$VCPU_COUNT" -ge 2 ]; then
                ck "slot1 == vcpu1" "${XA_SLOT1:-}" "${VCPU1_ADDR:-}" || f=$((f+1))
            fi
        else
            ck_inc "多层 xarray" "shift=$XA_SHIFT >0（>64 vCPU），用 tree -t xarray 遍历"; s=$((s+1))
        fi
    elif [ "$tag" -eq 0 ]; then
        echo "  · xa_head 是直接条目（仅 index 0 有值）"
        ck "直接条目 == vcpu0" "$head" "$VCPU0_ADDR" || f=$((f+1))
        ck "单 vCPU" "$VCPU_COUNT" "1" || f=$((f+1))
    else
        echo "  ✗ xa_head 既非节点也非普通指针: $XA_HEAD"; f=$((f+1))
    fi
    ck "whatis struct kvm 含 vcpu_array（DWARF 为准）" "${WHATIS_VCPU_ARRAY:-n}" "y" || f=$((f+1))
    verdict ex4.5 "$f" "$s"
    echo "【结论与反馈】指针低位编码与版本漂移是 crash 取证的两大静默坑。"
    echo "  生产转移：符号三匹配 + 只读纪律 + live 一致性 → crash-live.md §5"
}

theory_ex4_6() {
cat <<'EOF'
── ex4.6 vCPU 卡死的状态判据（phase11 诊断场景）──
【理论来源】vcpu->mode（IN_GUEST=1/OUTSIDE=0/EXITING=2）、requests（KVM_REQ_*
  位掩码）、wait.task（rcuwait 阻塞）、preempted（kvm_host.h:335/343/350）。
【预测】① mode∈{0,1,2}；② blocking（wait.task≠0）时 mode=OUTSIDE(0)；
  ③ preempted 布尔。卡死 vCPU 表现为 mode=0 持续 + requests 有未处理位。
EOF
}
judge_ex4_6() {
    echo "【操作】链快照 mode/wait.task/preempted"
    echo "【观察】mode=$VCPU0_MODE wait.task=$VCPU0_WAIT_TASK preempted=$VCPU0_PREEMPTED cpu=$VCPU0_CPU"
    echo "【对照判据】"
    local f=0 s=0
    ck_range "mode ∈ [0,2]" "$VCPU0_MODE" 0 2 || f=$((f+1))
    if [ "$VCPU0_WAIT_TASK" != "0x0" ]; then
        if [ "$VCPU0_MODE" = "0" ]; then
            echo "  ✓ blocking（wait.task≠0）且 mode=OUTSIDE(0) 一致"; PASS_N=$((PASS_N+1))
        else
            ck_inc "blocking vs mode" "live 漂移：读 wait.task 与 mode 之间 vCPU 被唤醒"; s=$((s+1))
        fi
    else
        echo "  · wait.task=0（非阻塞），mode=$VCPU0_MODE"
    fi
    if [ "$VCPU0_PREEMPTED" = true ] || [ "$VCPU0_PREEMPTED" = false ]; then
        echo "  ✓ preempted 布尔: $VCPU0_PREEMPTED"; PASS_N=$((PASS_N+1))
    else echo "  ✗ preempted 非布尔"; f=$((f+1)); fi
    verdict ex4.6 "$f" "$s"
    echo "【结论与反馈】mode+wait.task+requests 是 vCPU 卡死的结构级判据，"
    echo "  补 README 决策树的结构取证分支。requests 位解码见 kvm_host.h KVM_REQ_*。"
}

# ── 主流程 ──
if $PREFLIGHT; then preflight; exit $?; fi

EXPS="ex4.1 ex4.2 ex4.3 ex4.4 ex4.5 ex4.6"
[ "$SEL" != "all" ] && EXPS="$SEL"

if $DRY_RUN; then
    for e in $EXPS; do "theory_${e//./_}"; echo; done
    echo "（dry-run：未执行 crash。实际运行去掉 --dry-run）"
    exit 0
fi

preflight || exit 1
echo
WORK=$(mktemp -d /tmp/ex4-crash.XXXXXX)
echo "=== 取证：kvm-chain.sh（两次 crash 会话，约 1-2 分钟）==="
"$CRASH_SCRIPTS/kvm-chain.sh" --out "$WORK/chain" > "$WORK/chain.stdout" 2>"$WORK/chain.err" || {
    cat "$WORK/chain.err" >&2; exit 1; }
# shellcheck disable=SC1091
source "$WORK/chain.env"
for req in KVM_ADDR VCPU0_ADDR USERSPACE_PID LV_CPU PI_NV ROOT_HPA XA_HEAD; do
    [ -n "${!req:-}" ] || { echo "✗ 快照缺 $req —— 符号不匹配或结构漂移？见 $WORK/chain.s2.log" >&2; exit 1; }
done

# processor → apicid 映射
declare -A APICID
while IFS='=' read -r c a; do APICID[$c]="$a"; done \
    < <(awk '/^processor/{c=$3} /^apicid/{print c"="$3}' /proc/cpuinfo)

echo "=== 快照: QEMU $QEMU_PID, 内核 $KERNEL_RELEASE, $VCPU_COUNT vCPU, $SNAPSHOT_TIME ==="
echo
for e in $EXPS; do
    "theory_${e//./_}"
    "judge_${e//./_}"
    echo
done

echo "=== 总结 ==="
for r in "${RESULTS[@]}"; do echo "  $r"; done
echo "快照与原始日志: $WORK/chain.env $WORK/chain.s1.log $WORK/chain.s2.log"
echo "清理纪律: 本实验只读，无内核侧状态需要清理；临时文件在 $WORK（可 rm -rf）"

if $SAVE; then
    mkdir -p "$SCRIPT_DIR/reports"
    R="$SCRIPT_DIR/reports/ex4-${KERNEL_RELEASE}-$(date +%F).md"
    {
        echo "# ex4 crash live 取证报告 — $KERNEL_RELEASE — $(date '+%F %T')"
        echo; echo '```'
        cat "$WORK/chain.env"
        echo '```'; echo
        for r in "${RESULTS[@]}"; do echo "- $r"; done
    } > "$R"
    echo "报告已保存: $R"
fi
