# phase3 ex5：IOMMU root/context entry 直证

> crash live 结构取证实验（五段式）。设计来源：[`phase11-debugging/crash-live-experiments.md`](../../../phase11-debugging/crash-live-experiments.md)；
> 方法论与生产纪律：[`crash-live.md`](../../../phase11-debugging/crash-live.md)。只读，合规 AGENTS #15/#20。

## 验证的理论
RID 选表：root_entry[bus]→context_entry[devfn]→SSPTPTR 指向域页表。只有 crash 能直读的硬件表。

## 运行
```bash
sudo ./run.sh            # 完整五段式
sudo ./run.sh --dry-run  # 只看理论与预测
```

## 环境
物理 VT-d 宿主；BDF 0x4b 为本机 VFIO 设备（换机器改 probe.cmd 索引）。

## 判据与反馈
见 `run.sh` 输出（预测先行 → 观察 → ✓/✗/~ 对照 → PASS/FAIL/INCONCLUSIVE → 下一问）。
探针命令在 `probe.cmd`；原始 crash 日志路径在运行结尾打印。
