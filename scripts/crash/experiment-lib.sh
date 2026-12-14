#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# crash live 实验共享库：五段式判据工具 + 探针/快照运行封装。
# 各 phase 的 exN-crash-*/run.sh source 本文件，保持判据口径一致。
# 用法见 phase11-debugging/crash-live-experiments.md（设计矩阵）。

PASS_N=0; FAIL_N=0; INC_N=0
declare -a RESULTS

ck() { # 描述 实际 期望
    if [ "$2" = "$3" ]; then echo "  ✓ $1: $2"; PASS_N=$((PASS_N+1)); return 0
    else echo "  ✗ $1: 实际=$2 期望=$3"; FAIL_N=$((FAIL_N+1)); return 1; fi
}
ck_ne() { # 描述 实际 不应等于
    if [ "$2" != "$3" ]; then echo "  ✓ $1: $2 (≠$3)"; PASS_N=$((PASS_N+1)); return 0
    else echo "  ✗ $1: $2 不应等于 $3"; FAIL_N=$((FAIL_N+1)); return 1; fi
}
ck_inc() { # 描述 说明
    echo "  ~ $1: INCONCLUSIVE（$2）"; INC_N=$((INC_N+1))
}
ck_range() { # 描述 实际 下界 上界
    if [ "$2" -ge "$3" ] && [ "$2" -le "$4" ] 2>/dev/null; then
        echo "  ✓ $1: $2 ∈ [$3,$4]"; PASS_N=$((PASS_N+1)); return 0
    else echo "  ✗ $1: $2 不在 [$3,$4]"; FAIL_N=$((FAIL_N+1)); return 1; fi
}
verdict() { # 实验名
    local v
    if [ "$FAIL_N" -gt 0 ]; then v=FAIL
    elif [ "$INC_N" -gt 0 ]; then v=INCONCLUSIVE
    else v=PASS; fi
    RESULTS+=("$1 $v")
    echo "  【判定】$v"
    PASS_N=0; FAIL_N=0; INC_N=0
}
exp_summary() {
    echo "=== 总结 ==="
    local r
    for r in "${RESULTS[@]}"; do echo "  $r"; done
}

# 取一个 KVM 黄金链快照（若已有缓存则复用）。echo 快照 env 路径。
# $1=缓存路径 $2=可选 pid
get_chain_snapshot() {
    local cache="$1" pid="${2:-}"
    if [ -f "$cache" ]; then echo "$cache"; return 0; fi
    local libdir; libdir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    if [ -n "$pid" ]; then
        "$libdir/kvm-chain.sh" "$pid" --out "${cache%.env}" >/dev/null 2>&1
    else
        "$libdir/kvm-chain.sh" --out "${cache%.env}" >/dev/null 2>&1
    fi
    [ -f "$cache" ] && echo "$cache" || return 1
}

# 找持有指定 fd 的 VM 进程（如 /dev/vhost-net、anon_inode:kvm-vfio）。echo pid。
find_vm_with_fd() {
    local want="$1" pid fd
    for pid in $(ls /proc | grep -E '^[0-9]+$'); do
        [ -r "/proc/$pid/fd" ] || continue
        for fd in /proc/"$pid"/fd/*; do
            case "$(readlink "$fd" 2>/dev/null)" in
                "$want") echo "$pid"; return 0 ;;
            esac
        done
    done
    return 1
}

# 运行探针并 source 结果。$1=probe.cmd $2=输出前缀 $3=可选env $4=可选mods
run_probe() {
    local probe="$1" out="$2" env="${3:-}" mods="${4:-}"
    local libdir; libdir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    local args=("$probe" --out "$out")
    [ -n "$env" ] && args+=(--env "$env")
    [ -n "$mods" ] && args+=(--mods "$mods")
    "$libdir/crash-probe.sh" "${args[@]}" >/dev/null 2>"$out.err" || {
        echo "✗ 探针失败: $(tail -2 "$out.err")" >&2; return 1; }
    # shellcheck disable=SC1090
    source "$out.env"
}
