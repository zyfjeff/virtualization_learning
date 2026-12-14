#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# crash live 交互式会话封装：自动匹配 vmlinux + 预加载 KVM 模块调试符号
#
# 用法:
#   sudo ./crash-live.sh              # 进入交互式 crash（KVM 符号已加载）
#   sudo ./crash-live.sh --no-mod     # 不加载模块符号（只看内建结构）
#   sudo ./crash-live.sh --print-symbols  # 只打印符号准备结果，不启动
#   VMLINUX=/path/to/vmlinux sudo -E ./crash-live.sh   # 手动指定 vmlinux
#
# 进入会话后常用入口（详见 phase11-debugging/crash-live.md 黄金链）:
#   files <qemu-pid>                 → 找 anon_inode:kvm-vm / kvm-vcpu:N
#   struct file.private_data <FILE>  → struct kvm * / kvm_vcpu *
#   whatis struct kvm                → 以 DWARF 为准核对成员（别凭记忆！）
#
# 只读纪律: 永不 wr；rd -p 禁止落设备 BAR 物理地址（AGENTS.md 陷阱 #15）。

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

NO_MOD=false
PRINT_ONLY=false
for arg in "$@"; do
    case "$arg" in
        --no-mod)        NO_MOD=true ;;
        --print-symbols) PRINT_ONLY=true ;;
        -h|--help)       grep '^#' "$0" | head -20; exit 0 ;;
        *) echo "未知参数: $arg" >&2; exit 1 ;;
    esac
done

[ "$(id -u)" -eq 0 ] || { echo "✗ 需要 root（crash live 读 /proc/kcore）" >&2; exit 1; }
command -v crash >/dev/null || { echo "✗ crash 未安装" >&2; exit 1; }

VMLINUX_FOUND=$(crash_find_vmlinux) || {
    echo "✗ 找不到与运行内核 $(uname -r) 匹配的带 DWARF vmlinux" >&2
    echo "  Ubuntu: apt install linux-image-unsigned-$(uname -r)-dbgsym（需 ddebs 源）" >&2
    echo "  RHEL:   debuginfo-install kernel-$(uname -r)" >&2
    echo "  或 VMLINUX=/path 指定" >&2
    exit 1
}

PRELOAD=$(mktemp /tmp/crash-preload.XXXXXX)
trap 'rm -f "$PRELOAD"' EXIT
if ! $NO_MOD; then
    crash_prep_mod_symbols "$PROJECT_ROOT/images/crash-symbols/$(uname -r)" > "$PRELOAD"
fi

echo "KERNEL:  $(uname -r)"
echo "VMLINUX: $VMLINUX_FOUND"
echo "MEMSRC:  /proc/kcore（STRICT_DEVMEM 下 /dev/mem 不可用）"
if [ -s "$PRELOAD" ]; then
    echo "模块符号:"; sed 's/^/  /' "$PRELOAD"
else
    echo "模块符号: 无（--no-mod 或未找到 debuginfo）"
fi

if $PRINT_ONLY; then exit 0; fi

echo "── 只读纪律: 永不 wr；rd -p 不碰设备 BAR ──"
KASLR_ARGS=()
if KOFF=$(crash_kaslr_offset); then
    KASLR_ARGS=(--kaslr "$KOFF")
    echo "KASLR:   显式偏移 $KOFF"
fi
# -i 预加载 mod -s 后进入交互模式（文件里没有 quit）
exec crash "$VMLINUX_FOUND" /proc/kcore "${KASLR_ARGS[@]}" -i "$PRELOAD"
