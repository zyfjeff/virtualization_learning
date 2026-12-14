# scripts/crash/ —— crash live 结构状态取证

方法论与生产纪律：[`phase11-debugging/crash-live.md`](../../phase11-debugging/crash-live.md)；
**全 12 phase 实验设计矩阵**：[`phase11-debugging/crash-live-experiments.md`](../../phase11-debugging/crash-live-experiments.md)；
入门五段式实验：[`phase11-debugging/practice/ex4-crash-live/`](../../phase11-debugging/practice/ex4-crash-live/README.md)。

| 脚本 | 用途 |
|---|---|
| `crash-live.sh` | 交互式会话封装：自动找匹配 vmlinux、解压并预加载 KVM 模块调试符号（Ubuntu dbgsym 的 `.ko.zst` crash 不认，须先解压） |
| `kvm-chain.sh` | 非交互黄金链取证：QEMU fd → kvm → vcpu → vcpu_vmx → VMCS/PI/EPT/xarray，输出 KEY=VALUE 快照 + 交叉验证（CROSS_*） |
| `crash-probe.sh` | 通用探针：执行 crash 命令文件，`p EXPR` 自动解析为 KEY=VALUE，`@KEY@` 占位符从快照替换，`--mods` 追加模块符号（vfio/vhost 等类型在各自 .ko） |
| `experiment-lib.sh` | 各 phase 实验共享：五段式判据（ck/ck_range/ck_inc/verdict）+ get_chain_snapshot / run_probe / find_vm_with_fd |
| `common.sh` | 公共函数：vmlinux 探测 / 模块符号准备 / KASLR 偏移 / QEMU 进程检测 |

```bash
sudo ./crash-live.sh                 # 进入交互 crash（符号已加载）
sudo ./kvm-chain.sh                  # 自动检测一个 QEMU，取证快照
sudo ./kvm-chain.sh <pid> --out /tmp/x   # 指定进程，快照+日志写 /tmp/x.*
sudo ./crash-probe.sh probe.cmd --env /tmp/x.env --mods "vfio_pci_core vfio" --out /tmp/p
VMLINUX=/path/to/vmlinux sudo -E ./crash-live.sh   # 手动指定符号
# 各 phase 实验：sudo phaseN-*/practice/ex*-crash-*/run.sh
```

**只读纪律**（AGENTS.md 陷阱 #20）：永不 `wr`；`rd -p` 禁止落设备 BAR 物理
地址（陷阱 #15）；live 状态两次读之间会漂移，判据用同一快照。

符号解压缓存：`scripts/images/crash-symbols/<内核版本>/`（gitignore）。
