# phase0 ex7：halt-polling 窗口自适应动态实验

> 五段式。用 `kvm:kvm_halt_poll_ns` tracepoint 抓窗口 **grow/shrink 序列** + debugfs
> 计数器差分，验证 halt-poll 窗口的自适应机制。负载源码 `shorthalt.c`，脚本 `run.sh`。
> 调优结论（数值/分级）唯一来源：[`phase10-performance/index.md`](../../../phase10-performance/index.md) §1.2。

## 验证的理论

- guest HLT → VM-Exit 后 KVM 先轮询一小段再 block，赌"中断马上来"省 block+wakeup 全套开销。
- 窗口 **per-vCPU**（`vcpu->halt_poll_ns`，`kvm_host.h:355`），自适应：
  - 短 halt（<max）且窗口太小 → **grow**（`kvm_main.c:3670`，×2，从 0 靠 `grow_start`=10μs 地板抬起）；
  - 长 halt（>max）或无效唤醒 → **shrink**（`:3690`）。
- grow 由"halt 短"触发，**独立于是否轮询**——窗口=0 时短 halt 照样把它抬到 10μs。
- 空闲全是长 halt → 窗口卡 0 → 不轮询。

## 预测（先写再测）

| 场景 | halt_attempted_poll | 窗口动态 |
|------|--------------------|---------|
| 空闲 | ≈0（窗口 0） | 无 grow |
| 短 halt 负载 | >0，成功率高 | 0→10→20→40→…→shrink |

## 操作

```bash
sudo ./run.sh        # 空闲基线 + 开 tracepoint + 提示 guest 跑负载 + 抓窗口序列
```

guest 内：`/mnt/shared/shorthalt 20000 100`（2万次×100μs 短睡眠制造短 halt）。

## 对照判据

- 空闲 `halt_attempted_poll` 增量 ≈ 0。
- 短 halt 负载：tracepoint 出现 `grow 0 → 10000` 起步、翻倍序列；尝试时成功率高。
- 本机若 `halt_poll_ns_shrink=0`：长 halt 把窗口**瞬间归零**（`shrink N → 0`），反复 bootstrap。

## 实测参考（2026-12-22，宿主 6.8.0-51）

- 空闲 5s：`halt_exits +1252`，`halt_attempted_poll +0`，`halt_wakeup +1252`（全 block）。
- 短 halt 负载：尝试时成功率 **94%（68/72）**。
- tracepoint 序列：`0→10000(grow)→20000→40000→80000→0(shrink)→10000(grow)→0(shrink)…`
- **版本漂移**：本机 `halt_poll_ns_shrink` 实读 **0**（6.12 源码默认 2，
  见 [parameters.md](../../../phase10-performance/parameters.md) §1）→ shrink 直接归零而非渐进减半。

## 陷阱

1. **`tracing_on=1` 才记录 trace 缓冲**：事件 `enable=1` 但 `tracing_on=0` → 缓冲 0 条
   （hist 计数不受影响）。上一轮实验留下的 `tracing_on=0` 会让本轮静默丢光。
2. **shrink=0 漂移**：源码默认值 ≠ 本机行为，归零更激进，窗口难稳定收敛。
3. **grow 从 0 恢复**靠 `grow_start` 地板（0×2=0 < 10μs → 抬到 10μs），不是靠"轮询成功"。

## 下一问

为什么"手动按负载调大窗口"对短 halt 买不到延迟？→ phase10 §1.2（窗口已自适应盖住典型 halt，
RTT 165.9 vs 165.7μs 无差别，CPU 反 +16pp）。