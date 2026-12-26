#!/usr/bin/env bash
# ex1-host-admission.sh — 验证 PVM 的宿主准入门，并复算 guest 地址窗口
#
# 五段式（COURSE_FRAMEWORK §3.5）：理论 → 预测 → 操作 → 对照 → 反馈
#
# 【理论来源】
#   annotations.md A2：hardware_cap_check()（pvm.c:3260-3297）六个 CPU 特性门
#   + host_mmu.c:43-60 的 KASLR/KASAN 地址空间门。
#   host-environment.md §1 结论表、§3 窗口算术。
#   核心结论：PVM 不要 VT-x，但要求 FSGSBASE/RDTSCP/CX16，且禁止 KPTI/FRED/KASLR-memory。
#   窗口常量：host_mmu.c:26-32 + pvm.h:61-67（DEFAULT_RANGE = 32 * 2^39 / 32 * 2^48）。
#
# 【预测】（先押注，再看证据）
#   P1: FSGSBASE / RDTSCP / CMPXCHG16B 三门在本机 PASS（现代 x86_64 普遍具备）
#   P2: KPTI 门 FAIL —— /proc/cpuinfo 含 "pti"（X86_FEATURE_PTI 表示 PTI 已启用，
#       6.12.93 cpufeatures.h:203 + mm/pti.c:100 setup_force_cpu_cap）
#   P3: KASLR 门 FAIL —— /proc/cmdline 不含 nokaslr
#   P4: 复算窗口：L4_START == PVM_KASAN_L4_SHADOW_START，L5_START == PVM_KASAN_L5_SHADOW_START
#       （若不等，说明 host-environment.md §3 的算术错了 → 必须记勘误）
#   P5: 总判定 = 本机当前**不可**加载 PVM（至少 P2/P3 两处 FAIL）
#
# 用法：./ex1-host-admission.sh
# 全程只读：只读 /proc、/boot/config-*，不加载模块、不写任何文件。

set -uo pipefail
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
divider() { echo "════════════════════════════════════════════════════════════════"; }

PVM_SRC=${PVM_SRC:-/root/code/pvm-src-check/pvm-612}
BASE_SRC=${BASE_SRC:-/root/code/linux-6.12.93}

divider
echo -e "${GREEN}  ex1 PVM 宿主准入门 + 地址窗口复算${NC}"
divider
echo -e "${CYAN}【理论】${NC} pvm.c:3260 六个 CPU 门 + host_mmu.c:43-60 两个地址空间门。"
echo "        PVM 不需要 VT-x/AMD-V，但禁止 KPTI/FRED/KASLR-memory/KASAN。"
echo -e "${CYAN}【预测】${NC} P1 FSGSBASE/RDTSCP/CX16 PASS；P2 KPTI 门 FAIL；P3 KASLR 门 FAIL；"
echo "        P4 窗口起点 == KASAN shadow 起点；P5 本机不可加载 PVM。"
echo

pass=0; fail=0; incon=0
ok()   { echo -e "  ${GREEN}PASS${NC} $1"; pass=$((pass+1)); }
bad()  { echo -e "  ${RED}FAIL${NC} $1"; fail=$((fail+1)); }
inc()  { echo -e "  ${YELLOW}INCONCLUSIVE${NC} $1"; incon=$((incon+1)); }

# ── 【操作】1. CPU 特性门 ────────────────────────────────────────────
echo -e "${CYAN}【操作 1】${NC} 读 /proc/cpuinfo 与 /proc/cmdline（只读）。"
CPUINFO=$(cat /proc/cpuinfo)
CMDLINE=$(cat /proc/cmdline)
echo "  运行内核: $(uname -r)"
echo

has_flag() { grep -qm1 -- "$1" <<< "$CPUINFO"; }

# 注意：这里的 PASS 表示"该门通过"，不是"PVM 能跑"。
# 禁止类门（KPTI/FRED/KASAN/KASLR）取反判定。
echo -e "${CYAN}【对照 1】${NC} 逐个准入门（判据：源码判断式的取反）"
echo -e "  ${YELLOW}读法${NC} PASS = 该门放行；FAIL = 该门拦住 PVM。"
echo "        **FAIL 不等于实验失败**——P2/P3 预测的就是这两处 FAIL。"
echo "        实验成败看【对照 3】的 P5 是否与预测一致。"

# 门 5/6/7：必须具备
for pair in "fsgsbase:FSGSBASE:pvm.c:3279" "rdtscp:RDTSCP:pvm.c:3283" "cx16:CMPXCHG16B:pvm.c:3287"; do
    flag=${pair%%:*}; rest=${pair#*:}; name=${rest%%:*}; loc=${rest#*:}
    if has_flag "\b$flag\b"; then ok "门 $name 具备（$loc）"
    else bad "门 $name 缺失 → -EOPNOTSUPP（$loc）"; fi
done

# 门 3：KPTI 必须关
if has_flag "\bpti\b"; then
    bad "门 KPTI 必须关：cpuinfo 含 pti ⇒ PTI 已启用 → -EOPNOTSUPP（pvm.c:3271）"
    KPTI_BLOCKED=1
else
    ok "门 KPTI 必须关：cpuinfo 无 pti（pvm.c:3271）"; KPTI_BLOCKED=0
fi

# 门 4：FRED 必须关
if has_flag "\bfred\b"; then
    bad "门 FRED 必须关：cpuinfo 含 fred → -EOPNOTSUPP（pvm.c:3275）"
else
    ok "门 FRED 必须关：cpuinfo 无 fred（pvm.c:3275）"
fi

# 门 1：KASLR memory 必须关。
# 真实判据是 host_kaslr_enabled() = VMEMMAP_START != __VMEMMAP_BASE_L4/L5（host_mmu.c:43-49），
# 用户态看不到 VMEMMAP_START，所以用 "CONFIG_RANDOMIZE_MEMORY=y 且 cmdline 无 nokaslr" 逼近。
# 只查 cmdline 会在 CONFIG_RANDOMIZE_MEMORY=n 的内核上误报 FAIL。
KCFG0="/boot/config-$(uname -r)"
RANDMEM=""
[[ -r $KCFG0 ]] && grep -qE "^CONFIG_RANDOMIZE_MEMORY=y" "$KCFG0" && RANDMEM=y
if grep -qw "nokaslr" <<< "$CMDLINE"; then
    ok "门 KASLR 必须关：cmdline 含 nokaslr（host_mmu.c:57）"; KASLR_BLOCKED=0
elif [[ -r $KCFG0 && -z $RANDMEM ]]; then
    ok "门 KASLR 必须关：内核未启用 CONFIG_RANDOMIZE_MEMORY ⇒ 基址固定（host_mmu.c:43-49）"
    KASLR_BLOCKED=0
elif [[ -n $RANDMEM ]]; then
    bad "门 KASLR 必须关：CONFIG_RANDOMIZE_MEMORY=y 且 cmdline 无 nokaslr ⇒ memory randomization 生效（host_mmu.c:57）"
    KASLR_BLOCKED=1
else
    inc "门 KASLR：cmdline 无 nokaslr，且无法读 $KCFG0 确认 CONFIG_RANDOMIZE_MEMORY"
    KASLR_BLOCKED=0
fi

# 门 2：CONFIG_KASAN 必须关
KCFG="/boot/config-$(uname -r)"
if [[ -r $KCFG ]]; then
    if grep -qE "^CONFIG_KASAN=y" "$KCFG"; then
        bad "门 KASAN 必须关：$KCFG 有 CONFIG_KASAN=y（host_mmu.c:53）"
    else
        ok "门 KASAN 必须关：$KCFG 未启用 CONFIG_KASAN（host_mmu.c:53）"
    fi
else
    inc "门 KASAN：无法读取 $KCFG（需 root 或内核 config 未安装）"
fi

# 门 8：CPUID faulting —— 条件性，默认不要求
echo -e "  ${CYAN}NOTE${NC} 门 CPUID faulting 仅在模块参数 cpuid_intercept=1 时要求；"
echo "        默认 enable_cpuid_intercept=0（pvm.c:35，权限 0444）⇒ 本门默认不适用。"
if has_flag "\bcpuid_fault\b"; then
    echo "        （本机具备 cpuid_fault，即使打开该参数也能过门）"
fi
echo

# ── 【操作】2. 地址窗口复算 ──────────────────────────────────────────
echo -e "${CYAN}【操作 2】${NC} 按 host_mmu.c:26-32 + pvm.h:61-67 复算 guest 窗口。"
if [[ -r $PVM_SRC/arch/x86/kvm/pvm/host_mmu.c ]]; then
    echo "  源码检出: $PVM_SRC"
else
    inc "未找到 PVM 源码检出（设 PVM_SRC=<path>）；跳过源码存在性校验"
fi

# 常量必须**从源码解析**，不能在脚本里硬编码——否则源码改了仍 PASS（假 PASS）。
HM=$PVM_SRC/arch/x86/kvm/pvm/host_mmu.c
PH=$PVM_SRC/arch/x86/kvm/pvm/pvm.h
if [[ ! -r $HM || ! -r $PH ]]; then
    echo -e "${RED}需要 $HM 与 $PH 才能做窗口复算（设 PVM_SRC=<path>）${NC}"
    echo "  克隆命令见 practice/README.md §0"
    exit 2
fi
read -r L4S L4E L5S L5E K4 K5 I4S I4E I5S I5E < <(python3 - "$HM" "$PH" <<'PY'
import re,sys
hm=open(sys.argv[1]).read(); ph=open(sys.argv[2]).read()
def num(txt,name):
    m=re.search(r'#define\s+'+name+r'\s+_AC\((0x[0-9a-fA-F]+)',txt)
    if not m: raise SystemExit(f"cannot parse {name} from source")
    return int(m.group(1),16)
def shift(name):
    m=re.search(r'#define\s+'+name+r'\s+(\d+)',ph)
    if not m: raise SystemExit(f"cannot parse {name} from pvm.h")
    return int(m.group(1))
def range_mult(lvl):
    # DEFAULT_RANGE_Lx_SIZE = (32 * PT_Lx_SIZE)
    m=re.search(r'#define\s+DEFAULT_RANGE_L'+str(lvl)+r'_SIZE\s+\((\d+)\s*\*\s*PT_L'+str(lvl)+r'_SIZE\)',ph)
    if not m: raise SystemExit(f"cannot parse DEFAULT_RANGE_L{lvl}_SIZE")
    return int(m.group(1))
s4,s5=shift('PT_L4_SHIFT'),shift('PT_L5_SHIFT')
e4=num(hm,'PVM_GUEST_L4_MAPPING_END'); e5=num(hm,'PVM_GUEST_L5_MAPPING_END')
a4=e4-range_mult(4)*(1<<s4); a5=e5-range_mult(5)*(1<<s5)
print(hex(a4),hex(e4),hex(a5),hex(e5),
      hex(num(hm,'PVM_KASAN_L4_SHADOW_START')),hex(num(hm,'PVM_KASAN_L5_SHADOW_START')),
      (a4>>s4)&0x1ff,(e4>>s4)&0x1ff,(a5>>s5)&0x1ff,(e5>>s5)&0x1ff)
PY
) || { echo -e "${RED}源码常量解析失败${NC}"; exit 2; }
echo "  常量来源：host_mmu.c 的 *_MAPPING_END / *_SHADOW_START + pvm.h 的 PT_L*_SHIFT/DEFAULT_RANGE_*（已解析，非硬编码）"
echo "  L4 窗口: $L4S .. $L4E   （pml4 index $I4S..$I4E）"
echo "  L5 窗口: $L5S .. $L5E   （pml5 index $I5S..$I5E）"
echo
echo -e "${CYAN}【对照 2】${NC} P4：窗口起点 vs PVM 自己声明的 KASAN shadow 常量"
echo -e "  ${YELLOW}注意${NC} 这是**自洽性**检查（常量出自 host_mmu.c:26-27），不是独立推导。"
[[ $L4S == "$K4" ]] && ok "L4_START == PVM_KASAN_L4_SHADOW_START ($K4)" \
                    || bad "L4_START($L4S) != KASAN_L4_SHADOW_START($K4) → 记勘误"
[[ $L5S == "$K5" ]] && ok "L5_START == PVM_KASAN_L5_SHADOW_START ($K5)" \
                    || bad "L5_START($L5S) != KASAN_L5_SHADOW_START($K5) → 记勘误"

# 与**上游真正的** KASAN 宏对比（6.12.93 kasan.h:15-17 + page_64_types.h:57 + Kconfig:395）
echo
echo -e "${CYAN}【对照 2b】${NC} 与上游 KASAN shadow **整段区间**对比（结论分层级不同）"
BKCFG=$BASE_SRC/arch/x86/Kconfig
if [[ ! -r $BKCFG ]]; then
    inc "对照 2b：无法读 $BKCFG 取 CONFIG_KASAN_SHADOW_OFFSET 默认值（设 BASE_SRC=<path>）"
else
  # offset 也从源码解析，不硬编码（否则又是一处假 PASS）
  read -r UP4 UP4E UP5 UP5E < <(python3 - "$BKCFG" <<'PY'
import re,sys
t=open(sys.argv[1]).read()
m=re.search(r'config KASAN_SHADOW_OFFSET\s*\n\s*hex\s*\n(?:[^\n]*\n)*?\s*default\s+(0x[0-9a-fA-F]+)',t)
if not m: raise SystemExit("cannot parse KASAN_SHADOW_OFFSET default")
OFF=int(m.group(1),16)
def se(b):
    s=OFF + (((-1<<b)&((1<<64)-1))>>3)
    return hex(s), hex(s+(1<<(b-3)))
a,ae=se(47); b,be=se(56)
print(a,ae,b,be)
PY
  ) || { inc "对照 2b：KASAN_SHADOW_OFFSET 解析失败"; }
  if [[ -n ${UP4:-} ]]; then
    echo "  上游（offset 取自 6.12.93 arch/x86/Kconfig）:"
    echo "    4 级 START=$UP4  END=$UP4E"
    echo "    5 级 START=$UP5  END=$UP5E"
    # 4 级：整段窗口应完全重合
    if [[ $L4S == "$UP4" && $L4E == "$UP4E" ]]; then
        ok "4 级：PVM 窗口 == 整个上游 KASAN shadow 区（**两个端点都吻合**）"
    else
        bad "4 级：PVM[$L4S,$L4E) != 上游[$UP4,$UP4E) → host-environment §3 需修正"
    fi
    # 5 级：应不重合（W9 待核实其理由）
    if [[ $L5S == "$UP5" && $L5E == "$UP5E" ]]; then
        bad "5 级：竟完全重合 ⇒ host-environment §3 / corrections W9 需重写"
    else
        ok "5 级：PVM[$L5S,$L5E) != 上游[$UP5,$UP5E) ⇒ 确认不重合（W9 待核实理由）"
    fi
  fi
fi
[[ $I4S -eq 472 && $I4E -eq 504 ]] \
    && ok "pml4_index_start/end == 472/504（host-environment.md §3 表）" \
    || bad "pml4 index 与文档不符：实算 $I4S/$I4E"
echo

# ── 【对照】3. 总判定 ───────────────────────────────────────────────
echo -e "${CYAN}【对照 3】${NC} P5：本机当前能否加载 kvm-pvm.ko"
if [[ ${KPTI_BLOCKED:-0} -eq 1 || ${KASLR_BLOCKED:-0} -eq 1 ]]; then
    ok "P5 成立：至少一道地址空间/KPTI 门不通过 ⇒ 本机当前不可加载 PVM"
    echo "        （这是设计约束，不是配置疏忽——见 host-environment.md §2 推导）"
else
    bad "P5 不成立：所有已检门均通过，需进一步核实 KASAN 与 FRED"
fi
echo
echo -e "  ${CYAN}NOTE${NC} 本实验**没有**尝试 insmod。宿主准入是必要条件不是充分条件："
echo "        还需要 PVM guest kernel 与匹配的 kvm.ko（见 vmm-integration.md §3.2）。"

divider
echo -e "${CYAN}【结论与反馈】${NC} PASS=$pass FAIL=$fail INCONCLUSIVE=$incon"
echo "  · 确认：PVM 的\"不需要硬件虚拟化\"≠\"不需要任何硬件特性\"。"
echo "  · 确认：nokaslr 的要求可从 guest 地址窗口必须固定推导出来（host-environment.md §2）。"
echo "  · 引出下一个问题：这些门在源码里是\"每主机一次\"，而 VMX 是\"每 CPU 一次\"——"
echo "    为什么？→ annotations.md A2/Q2.2；对照 phase1 的 VMXON 路径。"
echo "  · 下一实验：ex2-ops-coverage.sh（vendor 抽象的边界量化）。"
echo "  · 若 P4 出现 FAIL：说明本章算术有误，按 AGENTS.md 记 corrections.md（概念性错误）。"
divider