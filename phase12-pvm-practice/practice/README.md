# Phase 12 实践练习：PVM 取证实验

> 四个**只读**实验，串成一条取证链：
> **准入门（ex1）→ 抽象边界（ex2）→ 观测口径（ex3）→ 工程交付（ex4）**。
> 每个实验按 `COURSE_FRAMEWORK.md` §3.5 五段式组织：理论 → 预测 → 操作 → 对照 → 反馈。
>
> **本机可直接跑**，不需要 PVM 模块、不需要重启、不改宿主任何配置。

---

## 0. 环境准备

| 依赖 | 用途 | 缺失时 |
|---|---|---|
| `/proc/cpuinfo`、`/proc/cmdline` | ex1 准入门 | 必有 |
| PVM 源码检出 | ex1 窗口复算 / ex2 / ex3 / ex4 | ex1/ex2/ex3 给克隆命令后 `exit 2`；ex4 仅在缺 `pvm-context` 时退出 |
| 课程主线源码 `/root/code/linux-6.12.93` | ex2 交叉核对 | 相关项标 INCONCLUSIVE |
| `pvm-context` 检出 | ex4 | 脚本报错退出 |
| `python3` | ex1 地址窗口复算 | 必有 |
| tracefs 可读（root） | ex3 P6 | 标 INCONCLUSIVE |

### 取 PVM 源码（blobless + sparse，只拉需要的目录）

```bash
mkdir -p /root/code/pvm-src-check && cd /root/code/pvm-src-check
git clone --depth 1 --filter=blob:none --sparse -b pvm-612 \
    https://github.com/virt-pvm/linux pvm-612
cd pvm-612
git sparse-checkout set arch/x86/kvm arch/x86/include/asm \
    arch/x86/include/uapi/asm Documentation/virt \
    Documentation/arch/x86/x86_64 arch/x86/boot/compressed arch/x86/kernel
# 核对本章基线 commit
git rev-parse HEAD    # 期望 32a6eea92b84e9a00edf3c2d6cc95c950804a93a
```

> **版本纪律**：本章行号基于 commit `32a6eea`（Linux **6.12.33**）。
> `--depth 1` 拉到的是分支 tip，**可能已经前进**。若 HEAD 不等于上述 commit，
> 行号可能漂移：先 `git log -1` 记录实际 commit，再按函数名（而非行号）定位。

路径可用环境变量覆盖：`PVM_SRC`、`BASE_SRC`、`CTX`。

## 1. 实验总览

| 实验 | 验证的理论 | 预测（先押注） | 对照判据 | 需要 root |
|---|---|---|---|---|
| [`ex1-host-admission.sh`](ex1-host-admission.sh) | `annotations.md` A2 + `host-environment.md` §1/§3 | FSGSBASE/RDTSCP/CX16 过门；**KPTI 与 KASLR 两门拦住**；窗口起点 == PVM 声明的 KASAN 常量；4 级窗口 == 上游整个 shadow 区（两端点）、5 级不重合 | 逐门 PASS/FAIL + 算术自动判定 + P5 总判定 | 否（读 `/boot/config-*` 时可能要） |
| [`ex2-ops-coverage.sh`](ex2-ops-coverage.sh) | `annotations.md` A1 | 函数 op 103 vs 82（初始化项 109 vs 85）、差 26 项=23 op+3 数据字段、PVM 独有 2；跨树成员集**不同** | 集合运算自动判定（28 项，含变异测试验证可证伪） | 否 |
| [`ex3-trace-isa.sh`](ex3-trace-isa.sh) | `annotations.md` A7 + AGENTS.md 性能硬约束 #3 | isa=1/2/3；ERETU=196608；**FAILED_VMENTRY=1025 是例外**；文本打符号名 | 常量+算术+本机 tracefs `format` | 读 tracefs 时需要 |
| [`ex4-packaging-factcheck.sh`](ex4-packaging-factcheck.sh) | `vmm-integration.md` §1–4 + `host-environment.md` §6 | 本仓 0 个 `.patch`；同名 base 不同 commit；`nokaslr` 双向对上；`nopti` 缺失 | 交叉引用逐条判定 | 否 |

### ex1 的 PASS/FAIL 读法（容易误解）

**PASS = 该准入门放行；FAIL = 该门拦住 PVM。**
ex1 预测的就是"KPTI 与 KASLR 两门 FAIL"，所以**看到 2 个 FAIL 是实验成功**，
不是脚本出错。实验成败看【对照 3】的 P5 总判定是否与预测一致。

## 2. 运行

```bash
cd phase12-pvm-practice/practice
./ex1-host-admission.sh
./ex2-ops-coverage.sh
./ex3-trace-isa.sh          # 想让 P6 也判定：sudo ./ex3-trace-isa.sh
./ex4-packaging-factcheck.sh
```

记录到 `reports/`（脚本与报告分离，§5 规则 4）：

```bash
mkdir -p reports
for e in ex1-host-admission ex2-ops-coverage ex3-trace-isa ex4-packaging-factcheck; do
    ./$e.sh > reports/$e-$(date +%Y%m%d).log 2>&1
done
```

## 3. 本机最近一次运行结果（只读实验，2026-12-25）

宿主：`6.8.0-51-generic`，x86_64。原始输出留档在 [`reports/`](reports/)
（`ex<N>-*-20261225.log`，已去色码）。

| 实验 | PASS | FAIL | INCONCLUSIVE | 说明 |
|---|---|---|---|---|
| ex1 | 11 | 2 | 0 | 2 个 FAIL = KPTI 门 + KASLR 门，**与预测一致**；含上游 KASAN **整段区间**对比（4 级完全重合 / 5 级不重合） |
| ex2 | 28 | 0 | 0 | 函数 op 103/82、差集 26=23+3、跨树差异 set_dr6 全部核对通过 |
| ex3 | 20 | 0 | 0 | 6.12.93 **源码**无 `exit_reason_full`/无 `PVM=3`；**运行内核** tracefs 另有 `isa`（两组证据分开） |
| ex4 | 14 | 0 | 1 | INCONCLUSIVE = 工程配置未写 `nopti`；另已识别 Firecracker 判据可放行 `kvm_amd` |

**这些是"源码/配置一致性"的判定结果，不是性能数字。**
按 AGENTS.md 性能单一来源规则，它们不进 `phase10/index.md` 的 A/B 级性能表。

## 4. 清理纪律

**本章四个实验不需要清理**——它们不改任何系统/内核状态。
唯一的写操作是 ex2 在 `/tmp` 建一个 `mktemp -d` 临时目录存放集合，退出时自动删除
（`trap 'rm -rf "${TMPD:?}"' EXIT`，变量为空即报错不删）。除此之外：

- 不 `insmod` / `modprobe`，不碰 `/dev/kvm`。
- **不写 tracefs 任何文件**。ex3 只 `cat` `events/kvm/kvm_exit/format`。
  按 AGENTS.md：`set_event` / `set_ftrace_filter` / `set_event_pid` 三个文件上带
  `O_TRUNC` 的写会清掉**全局**已有配置，所以本章一律不写。
  规则唯一来源：[`../../phase10-performance/measurement.md`](../../phase10-performance/measurement.md) §5 第 3 条。
- 不执行 `pvm-context` 的任何脚本（它们会建 VM、装 RPM、**卸载 vendor 模块**）。
  特别是 `scripts/cubesandbox-pvm-test.sh` 会 `modprobe -r kvm_amd kvm_intel kvm_pvm kvm`
  ——见 `vmm-integration.md` §4.3 的风险提示与 AGENTS.md 陷阱 #15。

## 5. 待实测（诚实留白）

需要 `kvm-pvm.ko` + PVM guest kernel 才能做的观测，**本章一律标「待实测」**：

| 缺口 | 为什么现在做不了 | 补齐后去哪 |
|---|---|---|
| PVM guest 的 `kvm_exit` 事件流与 reason 分布 | ex1 已判定本机不可加载 PVM | `phase10/index.md` 分级 |
| 影子页表 vs EPT 的缺页/同步开销 | 同上 | 同上 |
| 每次中断注入的 exit 代价（对比 PI 零 exit） | 同上 | 同上 |
| 直切命中率（`SWITCH_FLAGS_NO_DS_*` 生效比例） | 同上 | 同上 |
| Kata / CubeSandbox 验证是否真的通过 | `pvm-context` 只有脚本，结果在 gitignore 的 artifacts 里 | `corrections.md` 待核实 |

**禁止**把机制推断写成实测数字。机制上可预期的开销来源属 **C 级推算**
（`phase10/index.md` §0 分级定义），只能当待验证假设。

若要在 VM 内真搭 PVM 环境：PVM 不需要 VMX，**理论上可以在课程 VM 里跑**
（这正是它的卖点，源码里也有"跑在 L1"的优化注释，`pvm.c:3045-3056`）。
但需要编译 PVM 内核（6.12.33 线，非课程的 6.12.93）、带 `nokaslr nopti` 启动。
本章未做，登记在 `corrections.md`。

## 6. 下一步

- 实验结论回到理论 → [`../annotations.md`](../annotations.md)
- 缺口与待核实登记 → [`../corrections.md`](../corrections.md)
- 测量纪律 → [`../../phase10-performance/measurement.md`](../../phase10-performance/measurement.md)