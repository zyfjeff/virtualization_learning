#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# KVM 黄金链取证（只读）：QEMU fd → struct kvm → kvm_vcpu → vcpu_vmx
#                        → loaded_vmcs / pi_desc / EPT 根 / TDP MMU / xarray
#
# 用法:
#   sudo ./kvm-chain.sh                 # 自动检测一个 QEMU 进程
#   sudo ./kvm-chain.sh <pid>           # 指定 QEMU 进程
#   sudo ./kvm-chain.sh <pid> --out P   # 快照写 P.env，原始日志 P.s1.log/P.s2.log
#
# 输出: KEY=VALUE 快照（stdout + .env 文件）。两次 crash 会话：
#   s1 = files <pid> 取 fd 对应的 struct file 地址
#   s2 = mod -s + gdb 表达式链取结构字段
# 同一快照供所有判据使用，避免 live 状态在多次会话间漂移。
#
# 源码依据（Linux 6.12.93；宿主实测内核版本见快照 KERNEL_RELEASE）:
#   kvm-vm fd 的 private_data=kvm:  virt/kvm/kvm_main.c:5511
#   kvm-vcpu fd 的 private_data=vcpu: virt/kvm/kvm_main.c:4175-4181 (create_vcpu_fd)
#   vcpu 存入 xarray:               virt/kvm/kvm_main.c:4290-4301
#   xarray 节点指针 tag:            include/linux/xarray.h (xa_mk_node/xa_to_node),
#                                   lib/xarray.c:616-617
#   struct vmcs 只有 hdr/abort 可解释: arch/x86/kvm/vmx/vmcs.h:15-24

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

PID=""
OUT=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --out) OUT="$2"; shift 2 ;;
        -h|--help) grep '^#' "$0" | head -16; exit 0 ;;
        *) PID="$1"; shift ;;
    esac
done

[ "$(id -u)" -eq 0 ] || { echo "✗ 需要 root" >&2; exit 1; }
command -v crash >/dev/null || { echo "✗ crash 未安装" >&2; exit 1; }
VMLINUX_FOUND=$(crash_find_vmlinux) || { echo "✗ 无匹配 vmlinux（见 crash-live.sh 提示）" >&2; exit 1; }

KASLR_ARGS=()
if KOFF=$(crash_kaslr_offset); then
    KASLR_ARGS=(--kaslr "$KOFF")
fi

if [ -z "$PID" ]; then
    # 不用 `| head -1`：多匹配时 head 提前关管道，pipefail 下 SIGPIPE 杀脚本
    PIDS=$(crash_detect_qemu)
    [ -n "$PIDS" ] || { echo "✗ 未检测到持有 kvm-vm fd 的 QEMU 进程，先启动一个 VM" >&2; exit 1; }
    PID=${PIDS%%$'\n'*}
    if [ "$PIDS" != "$PID" ]; then
        echo "# 多个 VM，选 $PID；其余: $(echo "$PIDS" | tail -n +2 | tr '\n' ' ')（可传 pid 参数指定）" >&2
    fi
fi
[ -d "/proc/$PID" ] || { echo "✗ 进程 $PID 不存在" >&2; exit 1; }

WORK=$(mktemp -d /tmp/kvm-chain.XXXXXX)
SYM_CACHE="$PROJECT_ROOT/images/crash-symbols/$(uname -r)"
crash_prep_mod_symbols "$SYM_CACHE" > "$WORK/mods.cmd"

# ── 会话 1：fd 表 → struct file 地址 ──
# crash 必须 < /dev/null：继承串口 tty 时 gdb/readline 会发终端查询转义序列，
# 响应（如 ^[[24;5R）混入输入流，crash 永久等待输入（2026-12-01 VM 实测挂死）
echo "files $PID" > "$WORK/s1.cmd"
echo "quit" >> "$WORK/s1.cmd"
timeout 300 crash "$VMLINUX_FOUND" /proc/kcore "${KASLR_ARGS[@]}" -i "$WORK/s1.cmd" < /dev/null > "$WORK/s1.log" 2>&1 || {
    echo "✗ crash 会话 1 失败，见 $WORK/s1.log" >&2; exit 1; }

eval "$(awk '
    $6 == "kvm-vm"           { print "KVM_VM_FILE=" $2 }
    $6 ~ /^kvm-vcpu:[0-9]+$/ { split($6, a, ":"); print "VCPU" a[2] "_FILE=" $2 }
    $6 == "[vfio-device]"    { print "VFIO_DEV_FILE=" $2 }
    $6 == "/dev/vhost-net"   { print "VHOST_NET_FILE=" $2 }
    $6 == "/dev/kvm"         { print "KVM_DEV_FD=" $1 }
' "$WORK/s1.log")"

[ -n "${KVM_VM_FILE:-}" ] || { echo "✗ fd 表里没有 kvm-vm（进程 $PID 不是 KVM VMM？）" >&2; exit 1; }
[ -n "${VCPU0_FILE:-}" ] || { echo "✗ fd 表里没有 kvm-vcpu:0" >&2; exit 1; }
VCPU_COUNT=0
while [ -n "$(eval echo "\${VCPU${VCPU_COUNT}_FILE:-}")" ]; do
    VCPU_COUNT=$((VCPU_COUNT + 1))
done

# ── 会话 2：结构链 ──
{
    cat "$WORK/mods.cmd"
    cat <<EOF
gdb set \$kvm = (struct kvm *)((struct file *)0x$KVM_VM_FILE)->private_data
p \$kvm
p \$kvm->userspace_pid
p \$kvm->mm
p \$kvm->irq_routing
gdb set \$vcpu0 = (struct kvm_vcpu *)((struct file *)0x$VCPU0_FILE)->private_data
p \$vcpu0
p \$vcpu0->vcpu_id
p \$vcpu0->cpu
p \$vcpu0->mode
p \$vcpu0->kvm
p \$vcpu0->wait.task
p \$vcpu0->preempted
gdb set \$vmx0 = (struct vcpu_vmx *)((char *)\$vcpu0 - (unsigned long)&((struct vcpu_vmx *)0)->vcpu)
p \$vmx0->loaded_vmcs
p \$vmx0->loaded_vmcs->cpu
p \$vmx0->loaded_vmcs->launched
p \$vmx0->loaded_vmcs->vmcs
p \$vmx0->loaded_vmcs->vmcs->hdr.revision_id
p \$vmx0->loaded_vmcs->vmcs->abort
p/x ((unsigned long *)\$vmx0->loaded_vmcs->vmcs->data)[0]
p/x ((unsigned long *)\$vmx0->loaded_vmcs->vmcs->data)[1]
p \$vmx0->loaded_vmcs->controls_shadow.pin
p \$vmx0->loaded_vmcs->controls_shadow.exec
p \$vmx0->loaded_vmcs->controls_shadow.secondary_exec
p \$vmx0->pi_desc.nv
p \$vmx0->pi_desc.ndst
p \$vmx0->pi_desc.control
p \$vmx0->pi_desc.pir[0]
p \$vcpu0->arch.root_mmu.root.hpa
p \$vcpu0->arch.root_mmu.root.pgd
p \$kvm->vcpu_array.xa_head
p ((struct xa_node *)((unsigned long)\$kvm->vcpu_array.xa_head - 2))->shift
p ((struct xa_node *)((unsigned long)\$kvm->vcpu_array.xa_head - 2))->count
p ((struct xa_node *)((unsigned long)\$kvm->vcpu_array.xa_head - 2))->slots[0]
p ((struct xa_node *)((unsigned long)\$kvm->vcpu_array.xa_head - 2))->slots[1]
p &\$kvm->arch.tdp_mmu_roots
p \$kvm->arch.tdp_mmu_roots.next
p \$kvm->arch.tdp_mmu_roots.prev
gdb set \$sp0 = (struct kvm_mmu_page *)((char *)\$kvm->arch.tdp_mmu_roots.next - (unsigned long)&((struct kvm_mmu_page *)0)->link)
p \$sp0->gfn
p \$sp0->role.word
p \$sp0->tdp_mmu_page
p \$sp0->spt
p page_offset_base
p \$sp0->tdp_mmu_root_count.refs.counter
p \$sp0->root_count
whatis struct kvm
EOF
    # 其余 vCPU（上限 8 个，够实验用；更多用 tree -t xarray）
    i=1
    while [ "$i" -lt "$VCPU_COUNT" ] && [ "$i" -lt 8 ]; do
        f=$(eval echo "\${VCPU${i}_FILE}")
        cat <<EOF
gdb set \$vcpu$i = (struct kvm_vcpu *)((struct file *)0x$f)->private_data
p \$vcpu$i
p \$vcpu$i->vcpu_id
p \$vcpu$i->cpu
EOF
        i=$((i + 1))
    done
    echo "quit"
} > "$WORK/s2.cmd"

timeout 300 crash "$VMLINUX_FOUND" /proc/kcore "${KASLR_ARGS[@]}" -i "$WORK/s2.cmd" < /dev/null > "$WORK/s2.log" 2>&1 || {
    echo "✗ crash 会话 2 失败，见 $WORK/s2.log" >&2; exit 1; }

# ── 解析：p 表达式 → 值 → KEY ──
declare -A SNAP
norm_val() {
    local v="$1"
    if [[ "$v" =~ (0x[0-9a-fA-F]+) ]]; then echo "${BASH_REMATCH[1]}"
    else echo "$v" | awk '{print $1}'; fi
}
while IFS=$'\t' read -r e v; do
    [ -n "$e" ] || continue
    val=$(norm_val "$v")
    k=""
    case "$e" in
        '$kvm')                                        k=KVM_ADDR ;;
        '$kvm->userspace_pid')                         k=USERSPACE_PID ;;
        '$kvm->mm')                                    k=KVM_MM ;;
        '$kvm->irq_routing')                           k=IRQ_ROUTING ;;
        '$vcpu0')                                      k=VCPU0_ADDR ;;
        '$vcpu0->vcpu_id')                             k=VCPU0_ID ;;
        '$vcpu0->cpu')                                 k=VCPU0_CPU ;;
        '$vcpu0->mode')                                k=VCPU0_MODE ;;
        '$vcpu0->kvm')                                 k=KVM_VIA_VCPU ;;
        '$vcpu0->wait.task')                           k=VCPU0_WAIT_TASK ;;
        '$vcpu0->preempted')                           k=VCPU0_PREEMPTED ;;
        '$vmx0->loaded_vmcs')                          k=LOADED_VMCS ;;
        '$vmx0->loaded_vmcs->cpu')                     k=LV_CPU ;;
        '$vmx0->loaded_vmcs->launched')                k=LV_LAUNCHED ;;
        '$vmx0->loaded_vmcs->vmcs')                    k=VMCS_REGION ;;
        '$vmx0->loaded_vmcs->vmcs->hdr.revision_id')   k=VMCS_REV ;;
        '$vmx0->loaded_vmcs->vmcs->abort')             k=VMCS_ABORT ;;
        *'->data)[0]')                                 k=VMCS_DATA0 ;;
        *'->data)[1]')                                 k=VMCS_DATA1 ;;
        '$vmx0->loaded_vmcs->controls_shadow.pin')     k=CTRL_PIN ;;
        '$vmx0->loaded_vmcs->controls_shadow.exec')    k=CTRL_EXEC ;;
        '$vmx0->loaded_vmcs->controls_shadow.secondary_exec') k=CTRL_SECONDARY ;;
        '$vmx0->pi_desc.nv')                           k=PI_NV ;;
        '$vmx0->pi_desc.ndst')                         k=PI_NDST ;;
        '$vmx0->pi_desc.control')                      k=PI_CONTROL ;;
        '$vmx0->pi_desc.pir[0]')                       k=PI_PIR0 ;;
        '$vcpu0->arch.root_mmu.root.hpa')              k=ROOT_HPA ;;
        '$vcpu0->arch.root_mmu.root.pgd')              k=ROOT_PGD ;;
        '$kvm->vcpu_array.xa_head')                    k=XA_HEAD ;;
        *'xa_head - 2))->shift')                       k=XA_SHIFT ;;
        *'xa_head - 2))->count')                       k=XA_COUNT ;;
        *'xa_head - 2))->slots[0]')                    k=XA_SLOT0 ;;
        *'xa_head - 2))->slots[1]')                    k=XA_SLOT1 ;;
        '&$kvm->arch.tdp_mmu_roots')                   k=TDP_HEAD ;;
        '$kvm->arch.tdp_mmu_roots.next')               k=TDP_NEXT ;;
        '$kvm->arch.tdp_mmu_roots.prev')               k=TDP_PREV ;;
        '$sp0->gfn')                                   k=SP0_GFN ;;
        '$sp0->role.word')                             k=SP0_ROLE ;;
        '$sp0->tdp_mmu_page')                          k=SP0_TDP ;;
        '$sp0->spt')                                   k=SP0_SPT ;;
        'page_offset_base')                            k=PAGE_OFFSET_BASE ;;
        '$sp0->tdp_mmu_root_count.refs.counter')       k=SP0_ROOT_COUNT ;;
        '$sp0->root_count')                            k=SP0_ROOT_COUNT ;;
        '$vcpu'?)                                      k="VCPU${e#\$vcpu}_ADDR" ;;
        '$vcpu'*'->vcpu_id')                           k="VCPU${e#\$vcpu}"; k="${k%%->*}_ID" ;;
        '$vcpu'*'->cpu')                               k="VCPU${e#\$vcpu}"; k="${k%%->*}_CPU" ;;
    esac
    [ -n "$k" ] && SNAP["$k"]="$val"
done < <(awk '
    /^crash> p/ { e=$0; sub(/^crash> p(\/x)? /,"",e); pend=e; next }
    /^p: gdb request failed/ { pend=""; next }
    /^\$[0-9]+ = / { if (pend != "") { v=$0; sub(/^\$[0-9]+ = /,"",v); printf "%s\t%s\n", pend, v; pend="" } }
    /^[a-zA-Z_][a-zA-Z_0-9]* = \$[0-9]+ = / { if (pend != "") { v=$0; sub(/^[^=]*= \$[0-9]+ = /,"",v); printf "%s\t%s\n", pend, v; pend="" } }
' "$WORK/s2.log")

SNAP[QEMU_PID]="$PID"
SNAP[KERNEL_RELEASE]="$(uname -r)"
SNAP[VMLINUX]="$VMLINUX_FOUND"
SNAP[SNAPSHOT_TIME]="$(date '+%F %T')"
SNAP[VCPU_COUNT]="$VCPU_COUNT"
SNAP[KVM_VM_FILE]="0x$KVM_VM_FILE"
SNAP[KVM_DEV_FD]="${KVM_DEV_FD:-}"
SNAP[VFIO_DEV_FILE]="${VFIO_DEV_FILE:+0x$VFIO_DEV_FILE}"
SNAP[VHOST_NET_FILE]="${VHOST_NET_FILE:+0x$VHOST_NET_FILE}"
i=0
while [ "$i" -lt "$VCPU_COUNT" ]; do
    SNAP["VCPU${i}_FILE"]="0x$(eval echo "\${VCPU${i}_FILE}")"
    i=$((i + 1))
done
if grep -q "vcpu_array" <(sed -n '/whatis struct kvm/,/^crash> quit/p' "$WORK/s2.log"); then
    SNAP[WHATIS_VCPU_ARRAY]=y
else
    SNAP[WHATIS_VCPU_ARRAY]=n
fi

# ON/SN 从 control 位解码（6.12 的 pi_desc 是 u16 notifications 位域，
# 没有 on/sn 成员；6.8 是独立 u8——统一读 control 兼容两版，posted_intr.h:12）
if [ -n "${SNAP[PI_CONTROL]:-}" ]; then
    SNAP[PI_ON]=$(( SNAP[PI_CONTROL] & 1 ))
    SNAP[PI_SN]=$(( (SNAP[PI_CONTROL] >> 1) & 1 ))
fi

# sp->spt 是直接映射虚拟地址，物理地址 = spt - page_offset_base
# （bash 算术按 2^64 回绕，两个大地址相减结果仍正确；无符号结果用 printf 转回 hex）
if [ -n "${SNAP[SP0_SPT]:-}" ]; then
    pob="${SNAP[PAGE_OFFSET_BASE]:-0xffff888000000000}"
    SNAP[SP0_SPT_PHYS]=$(printf '0x%x' $(( SNAP[SP0_SPT] - pob )))
fi

# ── 交叉验证（同一快照内部自洽性）──
cross() { # name a b
    if [ -n "${SNAP[$2]:-}" ] && [ "${SNAP[$2]}" = "${SNAP[$3]:-}" ]; then
        SNAP["CROSS_$1"]=PASS
    else
        SNAP["CROSS_$1"]=FAIL
    fi
}
cross USERSPACE_PID USERSPACE_PID QEMU_PID
cross KVM_VIA_VCPU KVM_VIA_VCPU KVM_ADDR
cross LV_CPU LV_CPU VCPU0_CPU
# xa_head 是节点指针（tag=10 且 >4096）时 slot0 才应等于 vcpu0
xa_head="${SNAP[XA_HEAD]:-0x0}"
if [ $(( xa_head & 3 )) -eq 2 ] && [ "${#xa_head}" -gt 6 ]; then
    cross XA_SLOT0 XA_SLOT0 VCPU0_ADDR
else
    SNAP[CROSS_XA_SLOT0]=SKIP   # 直接条目/多层节点，见 ex4.5
fi

# root sp 的页表物理地址应等于 vcpu0 当前 EPT 根（单根时；多根见 ex4.4 判据）
if [ -n "${SNAP[SP0_SPT_PHYS]:-}" ] && [ -n "${SNAP[ROOT_HPA]:-}" ]; then
    if [ $(( SNAP[SP0_SPT_PHYS] )) -eq $(( SNAP[ROOT_HPA] )) ]; then
        SNAP[CROSS_SP0_ROOT]=PASS
    else
        SNAP[CROSS_SP0_ROOT]=FAIL
    fi
fi

# ── 输出 ──
ENV_OUT="${OUT:-$WORK/chain}.env"
: > "$ENV_OUT"
for k in $(echo "${!SNAP[@]}" | tr ' ' '\n' | sort); do
    printf '%s="%s"\n' "$k" "${SNAP[$k]}" | tee -a "$ENV_OUT"
done
if [ -n "$OUT" ]; then
    cp "$WORK/s1.log" "$OUT.s1.log"
    cp "$WORK/s2.log" "$OUT.s2.log"
    cp "$WORK/s2.cmd" "$OUT.s2.cmd"
fi
echo "# 原始日志: $WORK/s1.log $WORK/s2.log" >&2
