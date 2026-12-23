# phase0 ex6：内核/用户态边界差分实验

> 五段式（COURSE_FRAMEWORK §3.5）。用 `kvm:kvm_exit`（① 硬件 VM-Exit）与
> `kvm:kvm_userspace_exit`（② ioctl 返回用户态）两个 tracepoint 的 **hist 计数差分**，
> 直接证明两层边界独立。负载源码 `exitboundary.c`，测量脚本 `run.sh`。

## 验证的理论

- **① VM-Exit**（guest→内核，硬件事件，不可选）≠ **② ioctl 返回**（内核→QEMU，软件决策，可选）。
- CPUID 内核闭环：`[EXIT_REASON_CPUID] = kvm_emulate_cpuid`（`vmx.c:6103`），②不发生。
- PIO 无内核 handler 时 1:1 转用户态：`kernel_pio` → `KVM_EXIT_IO`（`x86.c:8198`）。
- 判据一句话：**模拟所需状态在谁手里，就在谁那里闭环**。

## 预测（先写再测）

| 负载 | ① `kvm_exit` | ② `kvm_userspace_exit` |
|------|-------------|------------------------|
| CPUID 10万次 | reason=10 +≈10万 | +≈0（串口噪声除外） |
| PIO 10万次 | reason=30 +≈10万 | reason=2 +≈10万，且与①精确相等 |

## 操作

```bash
sudo ./run.sh        # 建 instance + hist trigger，提示在 guest 跑负载，自动差分
```

guest 内（串口）分别执行：

```bash
/mnt/shared/exitboundary cpuid 100000
/mnt/shared/exitboundary pio   100000
```

`run.sh` 把 `exitboundary.c` 静态编译后拷到 `scripts/shared/`（guest `/mnt/shared`）。

## 对照判据

- CPUID：②增量 ≈ 0（远小于①）→ 内核闭环 ✓
- PIO：①增量 == ②增量（1:1）→ 每次 IO exit 都回用户态 ✓
- ②里多出的少量 IO exit 来自**串口输出本身**（观测者效应，见下）。

## 实测参考（2026-12-22，宿主 6.8.0-51，2 vCPU 改 1 vCPU）

| 阶段 | ① kvm_exit | ② userspace_exit |
|------|-----------|------------------|
| CPUID 10万 | reason10 +100028，总 +102032 | +246（全 reason2，串口噪声） |
| PIO 10万 | reason30 +100226 | reason2 +100226（精确相等） |

guest `time` 计时：CPUID 1.85μs/次，PIO 5.76μs/次 → **②往返成本 ≈ 3.9μs/次**。

## 陷阱

1. **观测者效应**：串口控制台每个字符经 8250 UART PIO（读 LSR + 写 TX，≥2 exit/字符，
   `8250_port.c:3281`），CPUID 阶段的 ②≠0 正是串口输出制造的，不是 CPUID 本身。
2. **tracefs 全局状态**：用独立 instance 避免污染全局 `set_event`；hist trigger 计数
   **不受 `tracing_on` 影响**（关着也累计），但 trace 缓冲记录需要 `tracing_on=1`。
3. **VM 必须 `-enable-kvm`**：否则 TCG 静默回退，kvm:* 零事件（AGENTS #7）。

## 下一问

②往返的 3.9μs 花在哪？→ 第 2 站调用链 + function_graph（图根之上的用户态往返）。