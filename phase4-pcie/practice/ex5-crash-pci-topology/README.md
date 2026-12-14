# phase4 ex5：PCIe 拓扑内核结构取证

> crash live 结构取证实验（五段式）。设计来源：[`phase11-debugging/crash-live-experiments.md`](../../../phase11-debugging/crash-live-experiments.md)；
> 方法论与生产纪律：[`crash-live.md`](../../../phase11-debugging/crash-live.md)。只读，合规 AGENTS #15/#20。

## 验证的理论
bus 号递归（pci_bus->busn_res）、bridge->subordinate 指针不变量、acs_cap/ats_cap、PF/VF。

## 运行
```bash
sudo ./run.sh            # 完整五段式
sudo ./run.sh --dry-run  # 只看理论与预测
```

## 环境
宿主 PCIe（无需 VM）。

## 判据与反馈
见 `run.sh` 输出（预测先行 → 观察 → ✓/✗/~ 对照 → PASS/FAIL/INCONCLUSIVE → 下一问）。
探针命令在 `probe.cmd`；原始 crash 日志路径在运行结尾打印。
