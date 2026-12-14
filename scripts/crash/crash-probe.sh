#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# 通用 crash 探针运行器：执行一个 crash 命令文件，输出解析后的 KEY=VALUE + 原始日志。
#
# 用法:
#   sudo ./crash-probe.sh <cmdfile> [--env snapshot.env] [--out PREFIX]
#
#   cmdfile: crash 命令，每行一条。`p EXPR` 行的结果自动解析为 KEY=VALUE，
#            KEY 由表达式规范化得到（去 $、-> 和 . 换 _、其余非字母数字换 _），
#            如 `p $kvm->arch.kvmclock_offset` → kvm_arch_kvmclock_offset。
#            其它命令（list/struct/dev/rd/whatis…）输出只进原始日志，供人工对照。
#   --env:   KEY=VALUE 快照（如 kvm-chain.sh 产物）；cmdfile 里的 @KEY@ 会被替换。
#   --out:   写 PREFIX.env（解析结果）与 PREFIX.log（原始输出）。
#
# 纪律: 只读；crash stdin 必须 /dev/null（串口 tty 会假死，crash-live.md §7.1）。
# 符号/KASLR 处理与 kvm-chain.sh 一致（common.sh）。

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

CMD=""
ENVF=""
OUT=""
MODS=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --env) ENVF="$2"; shift 2 ;;
        --out) OUT="$2"; shift 2 ;;
        --mods) MODS="$2"; shift 2 ;;
        -h|--help) grep '^#' "$0" | head -18; exit 0 ;;
        *) CMD="$1"; shift ;;
    esac
done
[ -n "$CMD" ] && [ -f "$CMD" ] || { echo "✗ 用法: crash-probe.sh <cmdfile> [--env f] [--out p]" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || { echo "✗ 需要 root" >&2; exit 1; }
command -v crash >/dev/null || { echo "✗ crash 未安装" >&2; exit 1; }
VMLINUX_FOUND=$(crash_find_vmlinux) || { echo "✗ 无匹配 vmlinux" >&2; exit 1; }

WORK=$(mktemp -d /tmp/crash-probe.XXXXXX)
SYM_CACHE="$PROJECT_ROOT/images/crash-symbols/$(uname -r)"
# 缺省 kvm 套件；探针可 --mods 追加（vfio/vhost 等类型在各自模块 debuginfo 里）
crash_prep_mod_symbols "$SYM_CACHE" kvm kvm_intel kvm_amd $MODS > "$WORK/mods.cmd"

KASLR_ARGS=()
if KOFF=$(crash_kaslr_offset); then KASLR_ARGS=(--kaslr "$KOFF"); fi

# 替换 @KEY@ 占位符
if [ -n "$ENVF" ]; then
    [ -f "$ENVF" ] || { echo "✗ env 文件不存在: $ENVF" >&2; exit 1; }
    cp "$CMD" "$WORK/probe.cmd"
    while IFS='=' read -r k v; do
        [ -n "$k" ] || continue
        v="${v%\"}"; v="${v#\"}"
        # 用 awk 做字面替换，避免 sed 特殊字符
        awk -v k="@$k@" -v v="$v" '{gsub(k,v)}1' "$WORK/probe.cmd" > "$WORK/probe.tmp" \
            && mv "$WORK/probe.tmp" "$WORK/probe.cmd"
    done < "$ENVF"
else
    cp "$CMD" "$WORK/probe.cmd"
fi

{ cat "$WORK/mods.cmd"; cat "$WORK/probe.cmd"; echo "quit"; } > "$WORK/full.cmd"
timeout 300 crash "$VMLINUX_FOUND" /proc/kcore "${KASLR_ARGS[@]}" -i "$WORK/full.cmd" \
    < /dev/null > "$WORK/probe.log" 2>&1 || {
    echo "✗ crash 会话失败，见 $WORK/probe.log" >&2; exit 1; }

# 解析 p 表达式 → 自动 KEY
autokey() {
    echo "$1" | sed 's/^\$//; s/->/_/g; s/\./_/g; s/[^a-zA-Z0-9_]/_/g; s/__*/_/g; s/^_//; s/_$//'
}
norm_val() {
    local v="$1"
    if [[ "$v" =~ (0x[0-9a-fA-F]+) ]]; then echo "${BASH_REMATCH[1]}"
    else echo "$v" | awk '{print $1}'; fi
}

declare -A RES
while IFS=$'\t' read -r e v; do
    [ -n "$e" ] || continue
    k=$(autokey "$e")
    RES["$k"]=$(norm_val "$v")
done < <(awk '
    /^crash> p/ { e=$0; sub(/^crash> p(\/x)? /,"",e); pend=e; next }
    /^p: gdb request failed/ { pend=""; next }
    /^\$[0-9]+ = / { if (pend != "") { v=$0; sub(/^\$[0-9]+ = /,"",v); printf "%s\t%s\n", pend, v; pend="" } }
    /^[a-zA-Z_][a-zA-Z_0-9]* = \$[0-9]+ = / { if (pend != "") { v=$0; sub(/^[^=]*= \$[0-9]+ = /,"",v); printf "%s\t%s\n", pend, v; pend="" } }
' "$WORK/probe.log")

ENV_OUT="${OUT:-$WORK/probe}.env"
: > "$ENV_OUT"
for k in $(echo "${!RES[@]}" | tr ' ' '\n' | sort); do
    printf '%s="%s"\n' "$k" "${RES[$k]}" | tee -a "$ENV_OUT"
done
if [ -n "$OUT" ]; then cp "$WORK/probe.log" "$OUT.log"; fi
echo "# 原始日志: $WORK/probe.log" >&2
