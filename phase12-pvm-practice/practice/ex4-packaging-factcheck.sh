#!/usr/bin/env bash
# ex4-packaging-factcheck.sh — 打包工程的说法与内核源码是否对得上
#
# 五段式（COURSE_FRAMEWORK §3.5）：理论 → 预测 → 操作 → 对照 → 反馈
#
# 【理论来源】
#   vmm-integration.md §1（仓库职责边界）、§2（模块身份校验）、§3（版本矩阵）、
#   §4.1（Firecracker 官方二进制）、host-environment.md §6（nokaslr 交叉验证）。
#   核心结论：pvm-context 是打包/验证工程，不含内核源码；VMM 侧零改动。
#
# 【预测】（先押注，再看证据）
#   P1: pvm-context 里 .patch 文件数 = 0，且 tools/pvm-oot/ 目录不存在
#       ⇒ manifest 里的 profile= 路径指向 base 仓，不是本仓
#   P2: 6 个 target manifest；同名 base 对应**不同** base_commit
#   P3: manifest 键名不统一：**只有 ubuntu-26.04 缺 profile_commit**；amazon 两个键都有；
#       另有 boot_requirement / host_boot_argument 两种启动参数键名
#   P4: 工程要求 nokaslr，且能在 host_mmu.c 找到对应判断 ⇒ 双向对上
#   P5: 源码要求关 KPTI，但工程配置里**没有** nopti ⇒ INCONCLUSIVE（不伪造 PASS）
#   P6: Firecracker 下载地址是官方 releases，且安装脚本校验 --version
#   P7: guest config 文件名含 6.12.33，与 PVM 源码树 Makefile 的 6.12.33 一致
#
# 用法：./ex4-packaging-factcheck.sh
# 全程只读：只 grep/cat 文件，不执行 pvm-context 的任何脚本、不下载、不加载模块。

set -uo pipefail
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
divider() { echo "════════════════════════════════════════════════════════════════"; }

CTX=${CTX:-/root/code/pvm-context}
PVM_SRC=${PVM_SRC:-/root/code/pvm-src-check/pvm-612}

divider
echo -e "${GREEN}  ex4 打包工程 ↔ 内核源码 交叉核查${NC}"
divider
echo -e "${CYAN}【理论】${NC} vmm-integration §1-4 + host-environment §6。"
echo -e "${CYAN}【预测】${NC} P1 无补丁/无 tools/pvm-oot；P2 同名 base 不同 commit；P3 键名不统一；"
echo "        P4 nokaslr 双向对上；P5 nopti 缺失→INCONCLUSIVE；P6 官方 FC；P7 6.12.33 对齐。"
echo

pass=0; fail=0; incon=0
ok()  { echo -e "  ${GREEN}PASS${NC} $1"; pass=$((pass+1)); }
bad() { echo -e "  ${RED}FAIL${NC} $1"; fail=$((fail+1)); }
inc() { echo -e "  ${YELLOW}INCONCLUSIVE${NC} $1"; incon=$((incon+1)); }

[[ -d $CTX ]] || { echo -e "${RED}未找到 pvm-context（设 CTX=<path>）${NC}"; exit 2; }

# ── P1 仓库职责边界 ────────────────────────────────────────────────
echo -e "${CYAN}【操作 1】${NC} 统计 pvm-context 的补丁与 profile 目录。"
NPATCH=$(find "$CTX" -path "$CTX/.git" -prune -o -name "*.patch" -print 2>/dev/null | wc -l)
NFILE=$(cd "$CTX" && git ls-files 2>/dev/null | wc -l)
echo "  受版本控制文件数: $NFILE   .patch 文件数: $NPATCH"
echo -e "${CYAN}【对照 1】${NC} P1"
[[ $NPATCH -eq 0 ]] && ok "P1a .patch 文件数 = 0（本仓不含适配补丁）" \
                    || bad "P1a .patch 文件数 = $NPATCH（预期 0）"
[[ ! -d $CTX/tools/pvm-oot ]] && ok "P1b tools/pvm-oot/ 不存在 ⇒ profile= 路径指向 base 仓" \
                              || bad "P1b tools/pvm-oot/ 竟存在 ⇒ vmm-integration §1 需修正"
grep -q "out-of-tree (OOT) host modules" "$CTX/README.md" \
    && ok "P1c README 自述为 OOT 打包/验证工程" || bad "P1c README 自述与文档不符"
echo

# ── P2/P3 版本矩阵 ─────────────────────────────────────────────────
echo -e "${CYAN}【操作 2】${NC} 遍历 targets/*/*/manifest.txt。"
mapfile -t MANIFESTS < <(find "$CTX/targets" -name manifest.txt | sort)
echo -e "${CYAN}【对照 2】${NC} P2/P3"
[[ ${#MANIFESTS[@]} -eq 6 ]] && ok "P2a target 数 = 6" || bad "P2a target 数 = ${#MANIFESTS[@]}（预期 6）"

declare -A BASE_SEEN
DIFF_SAME_BASE=0
KEY_INCONSISTENT=0
for m in "${MANIFESTS[@]}"; do
    b=$(sed -n 's/^base=//p' "$m"); c=$(sed -n 's/^base_commit=//p' "$m")
    k=$(sed -n 's/^kernel_release=//p' "$m")
    printf "    %-28s %-24s %s\n" "$k" "$b" "${c:0:8}"
    if [[ -n ${BASE_SEEN[$b]:-} && ${BASE_SEEN[$b]} != "$c" ]]; then DIFF_SAME_BASE=1; fi
    BASE_SEEN[$b]=$c
    grep -q "^profile_commit=" "$m" || KEY_INCONSISTENT=1
done
[[ $DIFF_SAME_BASE -eq 1 ]] \
    && ok "P2b 同名 base 对应不同 base_commit ⇒ base 名只是\"线\"标签" \
    || bad "P2b 未发现同名 base 的 commit 分歧 ⇒ vmm-integration §3.1 需修正"
[[ $KEY_INCONSISTENT -eq 1 ]] \
    && ok "P3 存在缺少 profile_commit 的 manifest（键名不统一，解析脚本需注意）" \
    || bad "P3 所有 manifest 键名一致 ⇒ vmm-integration §3.1 ② 需修正"
echo

# ── P4/P5 宿主约束双向核对 ─────────────────────────────────────────
echo -e "${CYAN}【操作 3】${NC} 把工程配置里的宿主约束与内核源码判断对照。"
HM=$PVM_SRC/arch/x86/kvm/pvm/host_mmu.c
PV=$PVM_SRC/arch/x86/kvm/pvm/pvm.c
echo -e "${CYAN}【对照 3】${NC} P4/P5"
if grep -rq "PVM_HOST_CMDLINE=nokaslr" "$CTX/docs" "$CTX/configs" 2>/dev/null; then
    ok "P4a 工程配置要求 nokaslr"
    if [[ -r $HM ]] && grep -q "host_kaslr_enabled" "$HM"; then
        ok "P4b 源码有对应判断 host_kaslr_enabled()（host_mmu.c:43）⇒ 双向对上"
    else
        inc "P4b 未找到 host_mmu.c（设 PVM_SRC=<path>）"
    fi
else
    bad "P4a 工程配置未要求 nokaslr ⇒ host-environment §6 需修正"
fi
if grep -rqw "nopti" "$CTX/docs" "$CTX/configs" "$CTX/scripts" 2>/dev/null; then
    ok "P5 工程配置里出现 nopti（与源码要求一致）"
else
    if [[ -r $PV ]] && grep -q "X86_FEATURE_PTI" "$PV"; then
        inc "P5 源码要求关 KPTI（pvm.c:3271），但工程配置未写 nopti。"
        echo "        可能目标发行版默认已关 PTI —— **本机无法确认**，按 §3.5 标 INCONCLUSIVE。"
    else
        bad "P5 源码与配置均无 KPTI 相关内容 ⇒ 文档需修正"
    fi
fi
echo

# ── P6 Firecracker 官方二进制 ──────────────────────────────────────
echo -e "${CYAN}【操作 4】${NC} 检查 Firecracker 来源与安装校验。"
echo -e "${CYAN}【对照 4】${NC} P6"
FCENV=$CTX/configs/ubuntu-24.04-basic.env
if [[ -r $FCENV ]] && grep -q "github.com/firecracker-microvm/firecracker/releases/download" "$FCENV"; then
    ok "P6a 下载地址是官方 GitHub releases"
    grep -n "FIRECRACKER_VERSION" "$FCENV" | head -1 | sed 's/^/      /'
else
    bad "P6a 未找到官方 releases 地址 ⇒ vmm-integration §4.1 需修正"
fi
# --version 只能证明版本号，**不能**证明未打补丁。真正的完整性证据是 SHA256 pin。
if [[ -r $FCENV ]] && grep -qE "^FIRECRACKER_ARCHIVE_SHA256=" "$FCENV"; then
    ok "P6b 存在 FIRECRACKER_ARCHIVE_SHA256 pin（完整性证据；--version 只证版本号）"
    grep -nE "^FIRECRACKER_ARCHIVE_SHA256=" "$FCENV" | cut -c1-72 | sed 's/^/      /'
else
    bad "P6b 未找到 FIRECRACKER_ARCHIVE_SHA256 pin ⇒ 无完整性证据"
fi
FCINST=$CTX/scripts/firecracker/install-firecracker.sh
if [[ -r $FCINST ]] && grep -q -- '--version' "$FCINST"; then
    ok "P6b' 安装脚本另校验 firecracker --version 与 pin 版本一致"
else
    bad "P6b' 安装脚本无版本校验"
fi
FCTEST=$CTX/scripts/firecracker-pvm-test.sh
# 断言必须与实测一致：既要有 modinfo -n，也要有路径比较，光有路径字符串不算。
if [[ -r $FCTEST ]] && grep -q 'modinfo -n' "$FCTEST" && grep -q 'updates/pvm-oot' "$FCTEST"; then
    ok "P6c 测试脚本确实取 modinfo -n 并与 updates/pvm-oot 路径比较（防\"跑错对象\"）"
else
    bad "P6c 缺少 modinfo -n 或路径比较 ⇒ 模块身份校验不成立"
fi
# 反例：该判据仍可能放行非 PVM 后端——脚本把 kvm_amd 也当候选
if [[ -r $FCTEST ]] && grep -q 'for candidate in kvm_pvm kvm_amd' "$FCTEST"; then
    ok "P6d 已识别判据缺口：候选含 kvm_amd ⇒ 该测试**可在非 PVM 后端下通过**（vmm-integration §4.1 须注明）"
else
    bad "P6d 候选列表已变（不含 kvm_amd）⇒ vmm-integration §4.1 的缺口说明需更新"
fi
echo

# ── P7 guest/宿主版本对齐 ──────────────────────────────────────────
echo -e "${CYAN}【操作 5】${NC} 对照 guest config pin 与 PVM 源码树版本。"
echo -e "${CYAN}【对照 5】${NC} P7"
GCFG=$(sed -n 's/^PVM_GUEST_CONFIG_PATH=//p' "$CTX/pins/guest-config.env" 2>/dev/null)
echo "  guest config: ${GCFG:-未找到}"
if [[ -r $PVM_SRC/Makefile ]]; then
    V=$(sed -n 's/^VERSION = //p' "$PVM_SRC/Makefile" | head -1)
    P=$(sed -n 's/^PATCHLEVEL = //p' "$PVM_SRC/Makefile" | head -1)
    S=$(sed -n 's/^SUBLEVEL = //p' "$PVM_SRC/Makefile" | head -1)
    SRCVER="$V.$P.$S"
    echo "  PVM 源码树版本: $SRCVER"
    if [[ -n $GCFG && $GCFG == *"$SRCVER"* ]]; then
        ok "P7 guest config 文件名含 $SRCVER，与源码树一致 ⇒ 同一条开发线"
    else
        bad "P7 guest config($GCFG) 与源码树版本($SRCVER) 不一致 ⇒ 需核实"
    fi
else
    inc "P7 未找到 PVM 源码 Makefile（设 PVM_SRC=<path>）"
fi

divider
echo -e "${CYAN}【结论与反馈】${NC} PASS=$pass FAIL=$fail INCONCLUSIVE=$incon"
echo "  · 确认：本仓是打包/验证工程；核查 PVM 实现必须另取 virt-pvm/linux。"
echo "  · 确认：VMM 侧零改动有硬证据（官方 FC releases + --version 校验）。"
echo "  · 确认：\"能启动\"不等于\"跑的是被测对象\"——模块身份校验是必要判据。"
echo "  · INCONCLUSIVE 不是失败：nopti 一条诚实留白，已登记 corrections.md 待核实。"
echo "  · 引出下一个问题：Kata/CubeSandbox 的验证**结果**在哪？"
echo "    → 在被 gitignore 的 per-run artifacts 里，本仓只有脚本（vmm-integration §6）。"
echo "  · 取证链回到起点：ex1 的准入门 → ex2 的抽象边界 → ex3 的观测口径 → ex4 的工程交付。"
divider