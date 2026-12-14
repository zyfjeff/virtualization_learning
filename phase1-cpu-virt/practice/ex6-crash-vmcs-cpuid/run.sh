#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# phase1 ex6: crash live 取证 VMCS 软件缓存 / MSR 裁剪 / CPUID 过滤
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
source "$ROOT/scripts/crash/experiment-lib.sh"
case "${1:-}" in --dry-run) DRY=1 ;; *) DRY=0 ;; esac
cat <<'EOF'
── phase1 ex6: VMCS 软件缓存与 CPUID 取证 ──
【理论来源】非嵌套 loaded_vmcs==&vmcs01（vmx.h:291/292）；controls_shadow 是
  VMCS 控制字段软件缓存（vmcs.h:47），vmcs_config 是 MSR 交集裁剪产物
  （capabilities.h:56）；cpuid_entries 是 KVM_SET_CPUID2 过滤表（asm/kvm_host.h:858）。
【预测】① loaded_vmcs == &vmcs01；② controls_shadow.pin == vmcs_config.pin_based；
  ③ cpuid_nent>0；④ msr_bitmap 非空（4KB 打洞页）。
EOF
[ "$DRY" = 1 ] && { echo "（dry-run）"; exit 0; }
[ "$(id -u)" -eq 0 ] || { echo "✗ 需要 root" >&2; exit 1; }
WORK=$(mktemp -d /tmp/ex6-vmcs.XXXXXX)
SNAP=$(get_chain_snapshot "$WORK/chain.env") || { echo "✗ 无运行中 VM" >&2; exit 1; }
run_probe "$SCRIPT_DIR/probe.cmd" "$WORK/p" "$SNAP" "kvm_intel" || exit 1
echo "【观察】loaded_vmcs=$vmx0_loaded_vmcs vmcs01=$vmx0_vmcs01 pin=$vmx0_loaded_vmcs_controls_shadow_pin cpuid_nent=$vcpu0_arch_cpuid_nent"
echo "【对照判据】"
ck "非嵌套 loaded_vmcs == &vmcs01" "$vmx0_loaded_vmcs" "$vmx0_vmcs01" || true
ck "controls_shadow.pin == vmcs_config.pin_based" "$vmx0_loaded_vmcs_controls_shadow_pin" "$vmcs_config_pin_based_exec_ctrl" || true
ck_ne "cpuid_nent > 0" "$vcpu0_arch_cpuid_nent" "0" || true
ck_ne "msr_bitmap 非空" "$vmx0_loaded_vmcs_msr_bitmap" "0x0" || true
echo "  · cpuid_entries[0]: function=$vcpu0_arch_cpuid_entries_0_function eax=$vcpu0_arch_cpuid_entries_0_eax（对照 guest CPUID）"
echo "  · secondary_exec=$vmx0_loaded_vmcs_controls_shadow_secondary_exec vs config 2nd=$vmcs_config_cpu_based_2nd_exec_ctrl"
verdict ex6-crash-vmcs-cpuid
echo "【结论与反馈】VMCS 本体不透明，软件缓存与裁剪结果可读。msr_bitmap 逐位 rd"
echo "  可验证 TSC 放行/EFER 拦截（扩展）。→ phase2 ex7 EPT"
exp_summary; echo "原始日志: $WORK/p.log"
