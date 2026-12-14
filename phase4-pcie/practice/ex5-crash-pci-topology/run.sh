#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# phase4 ex5: crash live 取证 PCIe 拓扑的内核结构（bus 号递归 / ACS cap / PF-VF）
# 五段式；只读。设计来源 phase11-debugging/crash-live-experiments.md。
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
source "$ROOT/scripts/crash/experiment-lib.sh"

case "${1:-}" in
    --dry-run) DRY=1 ;;
    *) DRY=0 ;;
esac

cat <<'EOF'
── phase4 ex5: PCIe 拓扑内核结构取证 ──
【理论来源】bus 号递归分配（pci_bus->busn_res / pci_dev->subordinate）；
  ACS cap 缓存（pci_dev->acs_cap，无 cap 的 Intel RCiEP 走 quirk，AGENTS #11）；
  PF/VF（is_virtfn/physfn）。源码 pci.h:336/662/672。
【预测】① 根 bus number=0；② bridge 的 subordinate 指针 == 其下游子 bus
  （6.8 里 subordinate 是 pci_bus*，不是总线号）；③ subordinate bus 号 ≥
  secondary bus 号；④ bridge 挂在根 bus（bus->number=0）；⑤ acs_cap 对照 lspci。
【操作】crash-probe 读 pci_root_buses → 子 bus → bridge pci_dev；dev -p 原始树。
EOF
[ "$DRY" = 1 ] && { echo "（dry-run：未执行 crash）"; exit 0; }

[ "$(id -u)" -eq 0 ] || { echo "✗ 需要 root" >&2; exit 1; }
WORK=$(mktemp -d /tmp/ex5-pci.XXXXXX)
run_probe "$SCRIPT_DIR/probe.cmd" "$WORK/p" || exit 1

echo "【观察】根bus=$bus0_number 范围末=$bus0_busn_res_end 子bus=$cb_number bridge devfn=$cb_self_devfn acs_cap=$cb_self_acs_cap"
echo "【对照判据】"
ck "根 bus number == 0" "$bus0_number" "0" || true
ck "bridge->subordinate == 子 bus 指针" "$cb_self_subordinate" "$cb" || true
if [ "$cb_self_subordinate_number" -ge "$cb_number" ] 2>/dev/null; then
    echo "  ✓ subordinate($cb_self_subordinate_number) ≥ secondary($cb_number)"; PASS_N=$((PASS_N+1))
else echo "  ✗ subordinate < secondary"; FAIL_N=$((FAIL_N+1)); fi
ck "bridge 挂在根 bus" "$cb_self_bus_number" "0" || true
if [ "$cb_self_acs_cap" = 0 ]; then
    echo "  · acs_cap=0：该 bridge 无 ACS capability，Intel 平台隔离判定走 quirk（AGENTS #11）——预期值，对照 lspci -vvv"
else
    echo "  · acs_cap=$cb_self_acs_cap：对照 lspci -vvv 的 ACS capability 偏移应一致"
fi
verdict ex5-crash-pci-topology
echo "【结论与反馈】bus 号递归与 bridge→subordinate 关系在内核结构里直证。"
echo "  dev -p 原始树对照 lspci -t（$WORK/p.log）。下一问：设备的隔离域怎么定？→ phase3 ex5"
exp_summary
echo "原始日志: $WORK/p.log"
