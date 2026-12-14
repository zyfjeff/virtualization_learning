#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# crash live 公共函数：vmlinux 检测 / KVM 模块调试符号准备 / QEMU 进程检测
#
# 生产纪律（详见 phase11-debugging/crash-live.md）：
#   1. 符号版本三匹配：vmlinux、模块 .ko、运行内核必须完全一致（版本号不够，
#      发行版会回迁补丁——以 DWARF 为准）。
#   2. 只读：永不 wr；rd -p 禁止落在设备 BAR 物理地址（AGENTS.md 陷阱 #15）。
#   3. STRICT_DEVMEM=y 时 /dev/mem 读不了内核 RAM，统一走 /proc/kcore。

# 找与运行内核匹配的 vmlinux（带 DWARF）。可用 VMLINUX 环境变量覆盖。
crash_find_vmlinux() {
    local krel c
    krel=$(uname -r)
    for c in "${VMLINUX:-}" \
             "/usr/lib/debug/boot/vmlinux-$krel" \
             "/usr/lib/debug/lib/modules/$krel/vmlinux" \
             "/boot/vmlinux-$krel"; do
        if [ -n "$c" ] && [ -f "$c" ]; then
            echo "$c"
            return 0
        fi
    done
    return 1
}

# 准备已加载 KVM 模块的调试符号，输出 crash 预加载命令（mod -s ...）。
# Ubuntu: 模块 debuginfo 在 dbgsym 包 /usr/lib/debug/lib/modules/<ver>/ 下，
#         且是 .ko.zst —— crash 不认压缩格式，必须先解压。
# RHEL:   kernel-debuginfo 包把符号放在 /usr/lib/debug/lib/modules/<ver>/。
# 参数: $1 = 解压缓存目录；$2... = 模块名（缺省 kvm kvm_intel kvm_amd）。
# vfio/vhost 等模块的结构体类型在各自 .ko 的 debuginfo 里，不在 vmlinux——
# 探针需要它们时显式传入模块名（如 crash-probe.sh --mods "vfio_pci_core vhost"）。
crash_prep_mod_symbols() {
    local cache="$1"; shift
    local mods=("$@")
    [ ${#mods[@]} -gt 0 ] || mods=(kvm kvm_intel kvm_amd)
    local krel m base found dst
    krel=$(uname -r)
    mkdir -p "$cache"

    for m in "${mods[@]}"; do
        # 只处理已加载的模块（/proc/modules 不依赖 kmod 工具；单命令避免管道 SIGPIPE）
        grep -q "^$m " /proc/modules 2>/dev/null || continue
        base="${m//_/-}"    # kvm_intel → kvm-intel.ko
        # debuginfo 优先（dbgsym 包），其次运行模块树（可能已 strip）
        found=$(find "/usr/lib/debug/lib/modules/$krel" "/lib/modules/$krel" \
                    -name "$base.ko" -o -name "$base.ko.zst" -o -name "$base.ko.gz" \
                    -o -name "$base.ko.xz" 2>/dev/null | head -1)
        if [ -z "$found" ]; then
            echo "[WARN] 找不到 $m 模块文件，跳过符号加载" >&2
            continue
        fi

        dst="$cache/$base.ko"
        case "$found" in
            *.zst) zstd -dqf "$found" -o "$dst" ;;
            *.gz)  gzip -dcf "$found" > "$dst" ;;
            *.xz)  xz -dcf "$found" > "$dst" ;;
            *)     cp -f "$found" "$dst" ;;
        esac

        #  stripped 模块没有 .debug_info —— 加载了也解释不了结构体
        if command -v readelf >/dev/null && \
           ! readelf -S "$dst" 2>/dev/null | grep -q debug_info; then
            echo "[WARN] $dst 无 .debug_info（被 strip）。Ubuntu 需安装 linux-image-unsigned-$krel-dbgsym；RHEL 需 kernel-debuginfo" >&2
            continue
        fi
        echo "mod -s $m $dst"
    done
}

# 计算 KASLR 偏移（运行时 _text - 链接 _text）。
# crash 8.0.4 在 6.12 内核上自动检测失败（seek error: page_offset_base，
# 2026-12-01 实测），显式 --kaslr 可解；9.0.3 自动检测正常，显式传也兼容。
# 需要 kptr_restrict=0（root 下 kallsyms 可见真实地址）；失败时返回 1，
# 调用方回退到 crash 自动检测。链接地址优先取 System.map，缺省用 x86_64
# 默认 0xffffffff81000000（CONFIG_PHYSICAL_START 默认值）。
crash_kaslr_offset() {
    local rt link
    rt=$(grep -w _text /proc/kallsyms 2>/dev/null | awk '{print $1}')
    [ -n "$rt" ] && [ "$rt" != "0000000000000000" ] || return 1
    link=$(grep -w _text "/boot/System.map-$(uname -r)" 2>/dev/null | awk '{print $1}')
    [ -n "$link" ] || link="ffffffff81000000"
    printf '0x%x' $(( 0x$rt - 0x$link ))
}

# 检测持有 /dev/kvm + kvm-vm fd 的 QEMU 进程（可能多个，逐行输出 pid）
crash_detect_qemu() {
    local pid fd has_kvm has_vm
    for pid in $(ls /proc | grep -E '^[0-9]+$'); do
        [ -r "/proc/$pid/fd" ] || continue
        has_kvm=false; has_vm=false
        for fd in /proc/"$pid"/fd/*; do
            case "$(readlink "$fd" 2>/dev/null)" in
                /dev/kvm)          has_kvm=true ;;
                anon_inode:kvm-vm) has_vm=true ;;
            esac
        done
        if $has_kvm && $has_vm; then echo "$pid"; fi
    done
}
