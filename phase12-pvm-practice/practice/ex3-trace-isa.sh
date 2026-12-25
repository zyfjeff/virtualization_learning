#!/usr/bin/env bash
# ex3-trace-isa.sh — 同一个 kvm:kvm_exit，三个后端怎么区分与翻译
#
# 五段式（COURSE_FRAMEWORK §3.5）：理论 → 预测 → 操作 → 对照 → 反馈
#
# 【理论来源】
#   annotations.md A7：trace.h:288-300 的 isa 分支 + PVM_EXIT_REASONS（pvm.h:28-59）。
#   AGENTS.md 性能硬约束 #3：trace 文本打符号名，BPF 里 args->exit_reason 才是数字；
#   6.12.93 没有 exit_reason_full 字段。
#   字段与译名链路唯一来源：phase11-debugging/annotations.md §1.1。
#
# 【预测】（先押注，再看证据）
#   P1: KVM_ISA_VMX=1, KVM_ISA_SVM=2, KVM_ISA_PVM=3
#   P2: PVM_EXIT_REASONS_SHIFT=16，合成原因数值：
#       SYSCALL=65536 HYPERCALL=131072 ERETU=196608 INTERRUPT=262144 INT80=327680
#   P3: FAILED_VMENTRY **不走** <<16 规则，等于 1025（switcher.h:9）
#       —— 这是最容易算错的一个
#   P4: 内部 PVM_SYSCALL_VECTOR=1024 ≠ 上报的 SYSCALL=65536（两个不同的数）
#   P5: TP_printk 用 __print_symbolic，格式是 "reason %s"（空格非等号）
#       ⇒ 按 reason=[0-9] grep 零命中（AGENTS.md #3 成立）。
#       **但**未列入 PVM_EXIT_REASONS 的向量（如 NP=11）走 0x%lx 十六进制回退，
#       所以"文本一定是符号名"不成立。
#   P6: **6.12.93 源码**无 exit_reason_full 且只有 VMX=1/SVM=2（无 PVM=3）；
#       **运行内核**的 tracefs 另有 isa 字段、无 exit_reason_full —— 两个内核的证据分开记
#
# 用法：./ex3-trace-isa.sh   （读 tracefs format 可能需要 root）
# 全程只读：**绝不**写 tracefs 任何文件（AGENTS.md：set_event/set_ftrace_filter/
# set_event_pid 带 O_TRUNC 的写会清掉全局配置）。本脚本只 cat format。

set -uo pipefail
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
divider() { echo "════════════════════════════════════════════════════════════════"; }

PVM_SRC=${PVM_SRC:-/root/code/pvm-src-check/pvm-612}
BASE_SRC=${BASE_SRC:-/root/code/linux-6.12.93}

divider
echo -e "${GREEN}  ex3 kvm:kvm_exit 的 isa 分支与 reason 翻译${NC}"
divider
echo -e "${CYAN}【理论】${NC} annotations A7 + AGENTS.md 性能硬约束 #3。"
echo -e "${CYAN}【预测】${NC} P1 isa 1/2/3；P2 ERETU=196608；P3 FAILED_VMENTRY=1025（例外）；"
echo "        P4 内部 1024 ≠ 上报 65536；P5 格式用空格故 reason= 抓不到（但未列向量走 0x 回退）；"
echo "        P6 6.12.93 源码无 exit_reason_full/无 PVM=3；运行内核 tracefs 另有 isa —— 两者分开。"
echo

pass=0; fail=0; incon=0
ok()  { echo -e "  ${GREEN}PASS${NC} $1"; pass=$((pass+1)); }
bad() { echo -e "  ${RED}FAIL${NC} $1"; fail=$((fail+1)); }
inc() { echo -e "  ${YELLOW}INCONCLUSIVE${NC} $1"; incon=$((incon+1)); }

TR_H=$PVM_SRC/arch/x86/kvm/trace.h
PVM_H=$PVM_SRC/arch/x86/kvm/pvm/pvm.h
SW_H=$PVM_SRC/arch/x86/include/asm/switcher.h
if [[ ! -r $TR_H || ! -r $PVM_H || ! -r $SW_H ]]; then
    echo -e "${RED}需要 PVM 源码检出（设 PVM_SRC=<path>，克隆命令见 ex2 头部）${NC}"; exit 2
fi

# ── 【操作 1】isa 常量 ──────────────────────────────────────────────
echo -e "${CYAN}【操作 1】${NC} 从 trace.h 读 isa 常量（只读）。"
echo -e "${CYAN}【对照 1】${NC} P1"
for pair in VMX:1 SVM:2 PVM:3; do
    name=${pair%%:*}; want=${pair##*:}
    got=$(sed -n "s/^#define KVM_ISA_$name[[:space:]]\+\([0-9]\+\).*/\1/p" "$TR_H" | head -1)
    [[ $got == "$want" ]] && ok "KVM_ISA_$name = $got" || bad "KVM_ISA_$name = ${got:-未找到}（预期 $want）"
done
echo

# ── 【操作 2】合成 reason 数值 ──────────────────────────────────────
echo -e "${CYAN}【操作 2】${NC} 从 pvm.h 读 SHIFT 与各 reason 的序号，算出数值。"
SHIFT=$(sed -n 's/^#define PVM_EXIT_REASONS_SHIFT[[:space:]]\+\([0-9]\+\).*/\1/p' "$PVM_H" | head -1)
echo "  PVM_EXIT_REASONS_SHIFT = ${SHIFT:-未找到}"
echo
echo -e "${CYAN}【对照 2】${NC} P2：合成原因 = 序号 << SHIFT"
[[ $SHIFT == 16 ]] && ok "SHIFT = 16" || bad "SHIFT = ${SHIFT:-?}（预期 16）"
for pair in SYSCALL:1:65536 HYPERCALL:2:131072 ERETU:3:196608 INTERRUPT:4:262144 INT80:5:327680; do
    name=$(cut -d: -f1 <<< "$pair"); n=$(cut -d: -f2 <<< "$pair"); want=$(cut -d: -f3 <<< "$pair")
    # 源码形如: #define PVM_EXIT_REASONS_SYSCALL (1UL << PVM_EXIT_REASONS_SHIFT)
    srcn=$(sed -n "s/^#define PVM_EXIT_REASONS_$name[[:space:]]\+(\([0-9]\+\)UL.*/\1/p" "$PVM_H" | head -1)
    if [[ -z $srcn ]]; then bad "$name 定义未找到"; continue; fi
    calc=$(( srcn << SHIFT ))
    [[ $srcn == "$n" && $calc == "$want" ]] \
        && ok "$name = ${srcn}UL << $SHIFT = $calc" \
        || bad "$name 实算 $calc（源码序号 $srcn，预期 $want）"
done
echo

# ── 【对照 3】两个例外 ──────────────────────────────────────────────
echo -e "${CYAN}【对照 3】${NC} P3/P4：最容易算错的两处"
FV=$(sed -n 's/^#define SWITCH_EXIT_REASONS_FAILED_VMETNRY[[:space:]]\+\([0-9]\+\).*/\1/p' "$SW_H" | head -1)
SV=$(sed -n 's/^#define SWITCH_EXIT_REASONS_SYSCALL[[:space:]]\+\([0-9]\+\).*/\1/p' "$SW_H" | head -1)
[[ $FV == 1025 ]] \
    && ok "P3 FAILED_VMENTRY = $FV（**不是** 6<<16=393216）" \
    || bad "P3 FAILED_VMENTRY = ${FV:-未找到}（预期 1025）"
[[ $SV == 1024 ]] \
    && ok "P4 内部 PVM_SYSCALL_VECTOR = $SV ≠ 上报 SYSCALL 65536" \
    || bad "P4 内部 SYSCALL vector = ${SV:-未找到}（预期 1024）"
# 拼写陷阱：宏名里是 VMETNRY（源码 typo）
if grep -q "VMETNRY" "$SW_H"; then
    ok "P3b 宏名拼写确为 VMETNRY（源码 typo）——grep VMENTRY 会漏"
else
    bad "P3b 未找到 VMETNRY 拼写，annotations A7/Q7.2 需修正"
fi
echo

# ── 【对照 4】文本是符号还是数字 ────────────────────────────────────
echo -e "${CYAN}【对照 4】${NC} P5：TP_printk 的渲染方式"
if sed -n '/#define kvm_print_exit_reason/,/^$/p' "$TR_H" | grep -q "__print_symbolic(exit_reason, PVM_EXIT_REASONS)"; then
    ok "P5a PVM 分支用 __print_symbolic(exit_reason, PVM_EXIT_REASONS) ⇒ 文本打符号名"
else
    bad "P5a 未找到 PVM 的 __print_symbolic 分支"
fi
if sed -n '/#define kvm_print_exit_reason/,/^$/p' "$TR_H" | grep -q "__print_symbolic(exit_reason & 0xffff, VMX_EXIT_REASONS)"; then
    ok "P5b VMX 分支有 & 0xffff 掩码，PVM 分支没有（合成原因就在高位）"
else
    bad "P5b VMX 掩码分支与文档描述不符"
fi
echo -e "  ${CYAN}推论（已收窄，勿过度概括）${NC}"
echo "        · TP_printk 格式是 \"reason %s\"（**空格，不是等号**），所以 \`reason=[0-9]\`"
echo "          这种 grep 在任何后端都零命中——AGENTS.md 性能硬约束 #3 成立。"
echo "        · 但\"文本一定是符号名\"**不成立**：PVM_EXIT_REASONS 未列全 0..31，"
echo "          未列出的向量会走 __print_symbolic 的**十六进制回退**。"
# 可证伪：PVM_EXIT_REASONS 是否漏了 NP_VECTOR(11)
if grep -q "NP_VECTOR" "$PVM_SRC/arch/x86/kvm/pvm/pvm.h"; then
    bad "P5c PVM_EXIT_REASONS 竟含 NP_VECTOR ⇒ 未列出向量的举例需改"
else
    ok "P5c PVM_EXIT_REASONS **不含** NP_VECTOR(11) ⇒ #NP 退出会渲染成 0xb 而非符号名"
fi
if grep -q 'trace_seq_printf(p, "0x%lx", val)' "$BASE_SRC/kernel/trace/trace_output.c" 2>/dev/null; then
    ok "P5d 回退机制在 6.12.93 核实：trace_print_symbols_seq 未匹配时打 0x%lx（trace_output.c:119）"
else
    inc "P5d 未能核实 6.12.93 的十六进制回退（设 BASE_SRC=<path>，需含 kernel/trace/）"
fi
echo "        · 要十进制数字必须在 BPF 里读 args->exit_reason，并同时读 args->isa 才能正确翻译。"
echo

# ── 【操作 5】本机 tracefs format（只读！） ─────────────────────────
echo -e "${CYAN}【操作 5】${NC} 读本机 kvm:kvm_exit 的 format（**只 cat，不写任何 tracefs 文件**）。"
TFMT=""
for d in /sys/kernel/tracing /sys/kernel/debug/tracing; do
    [[ -r $d/events/kvm/kvm_exit/format ]] && { TFMT=$d/events/kvm/kvm_exit/format; break; }
done
echo -e "${CYAN}【对照 5】${NC} P6 —— 注意区分**两个不同内核**的证据"
# 5a 先给 6.12.93 的**源码**证据（这才是 AGENTS.md #3 所依据的基线）
BTR=$BASE_SRC/arch/x86/kvm/trace.h
if [[ -r $BTR ]]; then
    if grep -q "exit_reason_full" "$BTR"; then
        bad "P6-源码 6.12.93 trace.h 竟有 exit_reason_full ⇒ AGENTS.md #3 需更新"
    else
        ok "P6-源码 **6.12.93** trace.h 无 exit_reason_full（AGENTS.md #3 的基线证据）"
    fi
    grep -q "KVM_ISA_PVM" "$BTR" \
        && bad "P6-源码 6.12.93 竟有 KVM_ISA_PVM ⇒ 版本归属需重写" \
        || ok "P6-源码 6.12.93 **只有** VMX=1/SVM=2，无 PVM=3（PVM=3 仅存在于 PVM 树）"
else
    inc "P6-源码 未找到 $BTR（设 BASE_SRC=<path>）"
fi
# 5b 再给**运行内核**的观测（本机是发行版内核，≠ 6.12.93，不可混为一谈）
echo -e "  ${YELLOW}注意${NC} 下面是**运行内核 $(uname -r)** 的 tracefs 观测，**不是** 6.12.93 的证据。"
if [[ -n $TFMT ]]; then
    echo "  format: $TFMT"
    grep -q "field:.*\bisa;" "$TFMT" && ok "P6a 运行内核($(uname -r)) kvm_exit 有 isa 字段" \
                                     || bad "P6a 本机 kvm_exit 无 isa 字段"
    if grep -q "exit_reason_full" "$TFMT"; then
        bad "P6b 运行内核竟有 exit_reason_full（发行版回迁？）⇒ 需单独记录"
    else
        ok "P6b 运行内核($(uname -r)) 无 exit_reason_full（与 6.12.93 源码结论一致，但属独立观测）"
    fi
    echo "  字段列表："
    sed -n 's/^[[:space:]]*field:\([^;]*\);.*/    \1/p' "$TFMT"
else
    inc "P6 无法读取 tracefs format（需 root，或 tracefs 未挂载）"
fi
echo

# ── 运行类：诚实标待实测 ────────────────────────────────────────────
echo -e "${CYAN}【运行类：待实测】${NC}"
echo -e "  ${YELLOW}待实测${NC} 真实 PVM guest 的 kvm_exit 事件流（需 kvm-pvm.ko + PVM guest kernel）。"
echo "    本机 ex1 已判定不可加载 PVM；本章不产出任何运行数据或性能数字。"
echo "    采集时应同时记录 isa 与 exit_reason，判据：isa==3 且 reason 落在"
echo "    {异常向量 0..31} ∪ {65536,131072,196608,262144,327680,1025}。"
echo "    缺口登记：corrections.md；补齐后汇入 phase10/index.md 并分级。"

divider
echo -e "${CYAN}【结论与反馈】${NC} PASS=$pass FAIL=$fail INCONCLUSIVE=$incon"
echo "  · 确认：tracepoint 是复用的，差异被 isa 字段吸收——这是 KVM 框架资产的一部分。"
echo "  · 确认：FAILED_VMENTRY 是 <<16 规则的例外，照规则外推会算错。"
echo "  · 引出下一个问题：既然 trace 复用，kvm_stat 的计数器也复用吗？"
echo "    → annotations A6/Q6.3 末尾：irq_window_exits 复用但成因不同（hypercall 而非硬件退出）。"
echo "  · 下一实验：ex4-packaging-factcheck.sh（工程配置与内核源码是否对得上）。"
divider