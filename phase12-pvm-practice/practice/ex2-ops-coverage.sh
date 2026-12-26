#!/usr/bin/env bash
# ex2-ops-coverage.sh — 量化 kvm_x86_ops 的 vendor 抽象边界
#
# 五段式（COURSE_FRAMEWORK §3.5）：理论 → 预测 → 操作 → 对照 → 反馈
#
# 【理论来源】
#   annotations.md A1：vt_x86_ops（vmx/main.c:19）vs
#   pvm_x86_ops（pvm/pvm.c:3135）。函数 op 103 vs 82（初始化项 109 vs 85，
#   含数据字段）；差集 26 项 = 23 函数 op + 3 数据字段，按硬件特性成簇缺失。
#   核心结论：kvm_x86_ops 的边界 ≈ 硬件特性的边界；框架层 op 全部实现。
#
# 【预测】（先押注，再看证据）
#   P1: 同一棵 PVM 树内：初始化项 109 vs 85；**函数指针 op** 103 vs 82
#   P2: 差集（VT 有 PVM 无）= 26 个，且**必然**包含：
#       sync_pir_to_irr / pi_update_irte（phase5 Posted Interrupts）
#       cpu_dirty_log_size / update_cpu_dirty_logging（phase2/10 PML）
#       set_hv_timer / cancel_hv_timer（phase8 VMX preemption timer）
#   P3: 反向差集（PVM 有 VT 无）= 2 个：disallowed_va / vcpu_gpc_refresh
#   P4: 这 2 个 PVM 独有 op 在课程主线 6.12.93 的 kvm_host.h 里**不存在**
#       （证明是 PVM 新增，不是 6.12.33→6.12.93 的版本差异）
#   P4c: 跨树 vt_x86_ops 成员集**不同**（PVM 树多 set_dr6；6.12.93 多一个
#        **非函数**成员 HOST_OWNED_DEBUGCTL）。计数可能巧合相同 ⇒ 必须比集合。
#        ⇒ 结论：109 vs 85 的对照只在**同一棵 PVM 树内**成立。
#   P5: 框架层 op 必然存在：vcpu_run / handle_exit / inject_irq / set_msr / get_segment
#   P6: "缺失"与"空实现"是两个不同集合：refresh_apicv_exec_ctrl 存在于 PVM 但函数体为空
#
# 用法：./ex2-ops-coverage.sh
# 全程只读：只 grep/sed 源码，不编译、不加载模块。

set -uo pipefail
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
divider() { echo "════════════════════════════════════════════════════════════════"; }

PVM_SRC=${PVM_SRC:-/root/code/pvm-src-check/pvm-612}
BASE_SRC=${BASE_SRC:-/root/code/linux-6.12.93}

divider
echo -e "${GREEN}  ex2 kvm_x86_ops 覆盖度：vendor 抽象的边界${NC}"
divider
echo -e "${CYAN}【理论】${NC} annotations A1：抽象边界 ≈ 硬件特性边界。"
echo -e "${CYAN}【预测】${NC} P1 函数 op 103 vs 82（初始化项 109 vs 85）；P2 差 26=23fn+3data；P3 独有 2；"
echo "        P4 这 2 个在 6.12.93 不存在；P4c 跨树成员集不同（须比集合非计数）；"
echo "        P5 框架 op 全在；P6 缺失≠空实现。"
echo

pass=0; fail=0; incon=0
ok()  { echo -e "  ${GREEN}PASS${NC} $1"; pass=$((pass+1)); }
bad() { echo -e "  ${RED}FAIL${NC} $1"; fail=$((fail+1)); }
inc() { echo -e "  ${YELLOW}INCONCLUSIVE${NC} $1"; incon=$((incon+1)); }

VT_F=$PVM_SRC/arch/x86/kvm/vmx/main.c
PV_F=$PVM_SRC/arch/x86/kvm/pvm/pvm.c
if [[ ! -r $VT_F || ! -r $PV_F ]]; then
    echo -e "${RED}需要 PVM 源码检出。设 PVM_SRC=<path>，或按 README 重新克隆：${NC}"
    echo "  git clone --depth 1 --filter=blob:none --sparse -b pvm-612 \\"
    echo "      https://github.com/virt-pvm/linux <dir>"
    echo "  cd <dir> && git sparse-checkout set arch/x86/kvm arch/x86/include/asm \\"
    echo "      arch/x86/include/uapi/asm Documentation/virt \\"
    echo "      Documentation/arch/x86/x86_64 arch/x86/boot/compressed arch/x86/kernel"
    exit 2
fi

# ── 【操作】提取两个结构体的成员名 ──────────────────────────────────
echo -e "${CYAN}【操作】${NC} 在同一棵 PVM 树内提取两个 ops 结构体成员（apples-to-apples）。"
echo "  PVM 树: $PVM_SRC"
echo "  基线树: $BASE_SRC"
echo

# 提取必须区分**函数指针 op** 与**数据字段**：struct kvm_x86_ops 两者混装
# （name / vm_size / nested_ops / cpu_dirty_log_size / required_apicv_inhibits /
#  x2apic_icr_is_split 都是数据，不是 op）。只数初始化项会把它们算成 op。
#
# 开发/复核时实测踩过的四个坑，都会产生"看起来对"的假结果：
#   ① tr -d ' .' 不删 TAB ⇒ 前导 \t 让精确匹配全失配；
#   ② tr -d '[:space:].' 连换行一起删 ⇒ 名字挤成一行；
#   ③ 正则只写 [a-z_0-9] 漏掉大写成员（6.12.93 的 .HOST_OWNED_DEBUGCTL），
#      grep -o 输出空串但 wc -l 仍计一行 ⇒ 计数虚高、集合错；
#   ④ 用 `(*name)` 找函数指针会漏掉 typedef 形式
#      （cpu_emergency_virt_cb *emergency_disable_virtualization_cpu）。
# 因此改用 python 按**声明类型**分类，而不是靠正则猜。
# 唯一的写操作：在 /tmp 建临时目录存集合，退出时删除。
# ${TMPD:?} 保证变量为空/未设时直接报错而不会执行删除，避免误删。
TMPD=$(mktemp -d) || exit 2
trap 'rm -rf "${TMPD:?}"' EXIT
PVM_KH=$PVM_SRC/arch/x86/include/asm/kvm_host.h
BASE_KH=$BASE_SRC/arch/x86/include/asm/kvm_host.h
[[ -r $PVM_KH ]] || { echo -e "${RED}需要 $PVM_KH${NC}"; exit 2; }

python3 - "$PVM_SRC" "$BASE_SRC" "$TMPD" <<'PY'
import re,sys,os
PVM,BASE,OUT=sys.argv[1:4]
def classify(kh):
    body=re.search(r'^struct kvm_x86_ops \{(.*?)^\};',open(kh).read(),re.S|re.M).group(1)
    fn=set();data=set()
    for line in body.splitlines():
        s=line.strip()
        m=re.search(r'\(\*([a-z_0-9]+)\)',s)
        if m: fn.add(m.group(1)); continue
        m=re.match(r'^([A-Za-z_][A-Za-z_0-9 ]*?)\s*\*?([A-Za-z_0-9]+);',s)
        if m:
            typ,name=m.group(1),m.group(2)
            (fn if typ.endswith('_cb') else data).add(name)
    return fn,data
def inits(path,startpat):
    b=re.search(startpat+r'(.*?)^\};',open(path).read(),re.S|re.M).group(1)
    return set(re.findall(r'^\s*\.([A-Za-z_0-9]+)\s*=',b,re.M))
pfn,pdata=classify(PVM+'/arch/x86/include/asm/kvm_host.h')
vt=inits(PVM+'/arch/x86/kvm/vmx/main.c',r'^struct kvm_x86_ops vt_x86_ops[^\n]*\{')
pv=inits(PVM+'/arch/x86/kvm/pvm/pvm.c',r'^static struct kvm_x86_ops pvm_x86_ops[^\n]*\{')
sets={'vt_all':vt,'vt_fn':vt&pfn,'vt_data':vt&pdata,
      'pv_all':pv,'pv_fn':pv&pfn,'pv_data':pv&pdata,
      'missing':vt-pv,'missing_fn':(vt-pv)&pfn,'missing_data':(vt-pv)&pdata,
      'extra':pv-vt,'decl_fn':pfn,'decl_data':pdata}
if os.path.isfile(BASE+'/arch/x86/kvm/vmx/main.c'):
    bfn,bdata=classify(BASE+'/arch/x86/include/asm/kvm_host.h')
    bv=inits(BASE+'/arch/x86/kvm/vmx/main.c',r'^struct kvm_x86_ops vt_x86_ops[^\n]*\{')
    sets.update(base_all=bv,base_fn=bv&bfn,base_data=bv&bdata,
                only_base=bv-vt,only_pvm=vt-bv,base_decl_fn=bfn)
for k,v in sets.items():
    open(os.path.join(OUT,k),'w').write('\n'.join(sorted(v))+'\n')
PY

# grep -c 对"存在但空"的文件会**既打印 0 又返回 1**，
# 写成 `grep -c … || echo 0` 会得到 "0\n0"，让后续算术比较报错。取命令输出即可。
rd() { local n; n=$(grep -c . "$TMPD/$1" 2>/dev/null); echo "${n:-0}"; }
st() { cat "$TMPD/$1" 2>/dev/null; }
VT=$(st vt_all); PV=$(st pv_all)
NVT=$(rd vt_all); NPV=$(rd pv_all)
NVT_FN=$(rd vt_fn); NPV_FN=$(rd pv_fn)
MISSING=$(st missing); EXTRA=$(st extra)
NMISS=$(rd missing); NEXTRA=$(rd extra)

echo -e "${CYAN}【对照】${NC}"
# P1：两个口径都给，避免"op 数"含义不清
[[ $NVT -eq 109 ]] && ok "P1a vt_x86_ops 初始化项 = 109" || bad "P1a vt 初始化项 = $NVT（预期 109）"
[[ $NPV -eq 85 ]]  && ok "P1b pvm_x86_ops 初始化项 = 85" || bad "P1b pvm 初始化项 = $NPV（预期 85）"
[[ $NVT_FN -eq 103 ]] && ok "P1c vt **函数指针 op** = 103（另 $(rd vt_data) 个数据字段）" \
                      || bad "P1c vt 函数 op = $NVT_FN（预期 103）"
[[ $NPV_FN -eq 82 ]]  && ok "P1d pvm **函数指针 op** = 82（另 $(rd pv_data) 个数据字段）" \
                      || bad "P1d pvm 函数 op = $NPV_FN（预期 82）"
# P2
[[ $NMISS -eq 26 ]] && ok "P2a 差集 = 26 项" || bad "P2a 差集 = $NMISS（预期 26）"
[[ $(rd missing_fn) -eq 23 && $(rd missing_data) -eq 3 ]] \
    && ok "P2a' 差集拆分 = 23 函数 op + 3 数据字段（$(st missing_data | tr '\n' ' '))" \
    || bad "P2a' 差集拆分 = $(rd missing_fn) fn + $(rd missing_data) data（预期 23+3）"
for op in sync_pir_to_irr pi_update_irte cpu_dirty_log_size update_cpu_dirty_logging set_hv_timer cancel_hv_timer; do
    grep -qx "$op" <<< "$MISSING" && ok "P2b 差集含 $op" || bad "P2b 差集不含 $op → 理论需修正"
done
# P3
[[ $NEXTRA -eq 2 ]] && ok "P3a PVM 独有 = 2" || bad "P3a PVM 独有 = $NEXTRA（预期 2）"
for op in disallowed_va vcpu_gpc_refresh; do
    grep -qx "$op" <<< "$EXTRA" && ok "P3b PVM 独有含 $op" || bad "P3b PVM 独有不包含 $op"
done
# P5
for op in vcpu_run handle_exit inject_irq set_msr get_segment; do
    grep -qx "$op" <<< "$PV" && ok "P5 框架层 op 存在：$op" || bad "P5 框架层 op 缺失：$op"
done
echo

# P4：与课程主线交叉核对
echo -e "${CYAN}【对照 P4】${NC} 这 2 个 PVM 独有 op 是否为 PVM 新增（而非版本差异）"
KH=$BASE_SRC/arch/x86/include/asm/kvm_host.h
if [[ -r $KH ]]; then
    for op in disallowed_va vcpu_gpc_refresh; do
        if grep -q "$op" "$KH"; then
            bad "P4 $op 在 6.12.93 kvm_host.h 中存在 ⇒ 不能断定是 PVM 新增"
        else
            ok "P4 $op 在 6.12.93 kvm_host.h 中不存在 ⇒ 确认 PVM 新增"
        fi
    done
    # P4c：跨树必须比**集合**，不能比计数。计数相同可能纯属巧合
    # （实测：两树初始化项都 109，但成员集不同——见下方差集）。
    BVT=$(st base_all); NBVT=$(rd base_all)
    ONLY_BASE=$(st only_base); ONLY_PVM=$(st only_pvm)
    echo "      6.12.93 vt 初始化项 = $NBVT（函数 op $(rd base_fn)）；PVM 树 = $NVT（函数 op $NVT_FN）"
    # 预测 P4c 是"成员集不同"。相同则**证伪**，必须 FAIL——
    # 两个分支都 ok() 的写法不可证伪（COURSE_FRAMEWORK §3.5）。
    if [[ -z $ONLY_BASE && -z $ONLY_PVM ]]; then
        bad "P4c 两树成员集竟完全相同 ⇒ 证伪预测；annotations A1/Q1.1 的版本差异结论需重写"
    else
        ok "P4c 两树成员集**不同**（计数巧合相同）⇒ 跨树须按成员名比，不能按计数/行号"
        [[ -n $ONLY_BASE ]] && echo "        仅 6.12.93 有: $(tr '\n' ' ' <<< "$ONLY_BASE")"
        [[ -n $ONLY_PVM ]]  && echo "        仅 PVM 树有: $(tr '\n' ' ' <<< "$ONLY_PVM")"
        grep -qx "set_dr6" <<< "$ONLY_PVM" \
            && ok "P4d 差异含 set_dr6（PVM 树新增，6.12.93 的 kvm_x86_ops 无此成员）" \
            || bad "P4d 差异不含 set_dr6 ⇒ annotations A1/Q1.1 需修正"
    fi
    # 非函数成员必须被排除，否则计数虚高
    if sed -n '/^struct kvm_x86_ops vt_x86_ops/,/^};/p' "$BASE_SRC/arch/x86/kvm/vmx/main.c" \
         | grep -q "HOST_OWNED_DEBUGCTL"; then
        # 注意查的是**函数 op 集合** base_fn，不是 base_all（后者本就该含数据字段）
        grep -qx "HOST_OWNED_DEBUGCTL" <<< "$(st base_fn)" \
            && bad "P4e 数据成员 HOST_OWNED_DEBUGCTL 混进了函数 op 集合（过滤失效）" \
            || ok "P4e 函数 op 集合已正确排除 HOST_OWNED_DEBUGCTL（const u64，不是 op）"
    fi
else
    inc "P4 未找到 $KH（设 BASE_SRC=<path>）"
fi
echo

# P6：缺失 vs 空实现
echo -e "${CYAN}【对照 P6】${NC} \"未实现(NULL)\" 与 \"实现了但空函数\" 是两个不同集合"
if grep -qx "refresh_apicv_exec_ctrl" <<< "$PV"; then
    ok "P6a refresh_apicv_exec_ctrl **存在**于 pvm_x86_ops（不在差集里）"
    # 取其函数体，判断是否为空
    BODY=$(sed -n '/^static void pvm_refresh_apicv_exec_ctrl/,/^}/p' "$PV_F")
    if [[ -z $BODY ]]; then
        bad "P6b 未能定位 pvm_refresh_apicv_exec_ctrl 函数体（签名/位置变了？）——**不能**当作空实现"
        BODY_FOUND=0
    else
        BODY_FOUND=1
    fi
    # 排除：空行、函数签名行、单独的 { 和 }。剩下的才是函数体语句。
    if [[ ${BODY_FOUND:-0} -eq 1 && $(grep -cve '^[[:space:]]*$' -e '^static void' -e '^{' -e '^}' <<< "$BODY") -eq 0 ]]; then
        ok "P6b 其函数体为空 ⇒ 空实现是安全的（enable_apicv=0 保证无人依赖）"
    elif [[ ${BODY_FOUND:-0} -eq 1 ]]; then
        bad "P6b 函数体非空，与 annotations A1/Q1.3 描述不符"
    fi
else
    bad "P6a refresh_apicv_exec_ctrl 不在 pvm_x86_ops 中 → 理论需修正"
fi
if grep -qx "sync_pir_to_irr" <<< "$PV"; then
    bad "P6c sync_pir_to_irr 竟被实现 ⇒ 与 A1/Q1.3 的\"诚实缺失\"论证矛盾"
else
    ok "P6c sync_pir_to_irr 未实现(NULL) ⇒ 通用层走存在性判断，语义诚实"
fi
echo

echo -e "${CYAN}【附】${NC} 完整差集（26 个，按 phase 归类见 annotations A1/Q1.2）："
sed 's/^/    /' <<< "$MISSING"

divider
echo -e "${CYAN}【结论与反馈】${NC} PASS=$pass FAIL=$fail INCONCLUSIVE=$incon"
echo "  · 确认：vendor 抽象的边界可以用数字划出来，且缺失成簇对应硬件特性。"
echo "  · 确认：抽象不是完美闭合的——PVM 反过来往通用接口加了 2 个 op。"
echo "  · 引出下一个问题：既然 ops 层面只差 26 个，为什么通用 MMU 代码也要改？"
echo "    → annotations A1/Q1.5（mmu.c 里 10 处 PVM 钩子）。"
echo "  · 回 phase0：用这个差集重写你对\"vendor 抽象\"的理解。"
echo "  · 下一实验：ex3-trace-isa.sh（同一个 tracepoint 怎么区分三个后端）。"
divider