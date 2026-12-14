# phase0 ex5：KVM 框架结构取证

> crash live 结构取证实验（五段式）。设计来源：[`phase11-debugging/crash-live-experiments.md`](../../../phase11-debugging/crash-live-experiments.md)；
> 方法论与生产纪律：[`crash-live.md`](../../../phase11-debugging/crash-live.md)。只读，合规 AGENTS #15/#20。

## 验证的理论
VM 全局链表 vm_list、created/online vcpus、memslot 双缓冲（__memslots[NR][2] + RCU 指针）、vcpu->requests。

## 运行
```bash
sudo ./run.sh            # 完整五段式
sudo ./run.sh --dry-run  # 只看理论与预测
```

## 环境
任一运行中的 KVM VM。

## 判据与反馈
见 `run.sh` 输出（预测先行 → 观察 → ✓/✗/~ 对照 → PASS/FAIL/INCONCLUSIVE → 下一问）。
探针命令在 `probe.cmd`；原始 crash 日志路径在运行结尾打印。
