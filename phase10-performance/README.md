# Phase 10｜性能测量与跨机制开销

> 核心问题：一个性能结论怎么才能信？本章是全仓测量可信性 + 参数默认值 + 结论索引的唯一来源。
> 基于 Linux 6.12.93 源码 | 实测宿主：96 线程裸金属，内核 6.8.0-51-generic，
> QEMU 10.1.0-rc2。★ 宿主与参考内核**不是同一棵树**，参数默认值可能不同 ——
> 每次引用默认值前先做 [`measurement.md`](measurement.md) §5 第 2 条的"参数实存性自检"。
>
> 横切变体（COURSE_FRAMEWORK §6.3）：保留 measurement/parameters/index 单一来源地位。

---

## 📚 前置与衔接

本阶段假设你已经完成 Phase 0-9，掌握了：
- ✅ halt-polling 机制（Phase 0/8）
- ✅ PLE 退出机制（Phase 1）
- ✅ EPT A/D 位与 PML（Phase 2）
- ✅ Posted Interrupts（Phase 5）与定时器（Phase 8）
- ✅ VFIO 直通与中断（Phase 7）

如果你还没有完成 Phase 9（毕业建造），建议先学习 `../phase9-capstone/README.md`。

---

## 0. 本章只负责三件事

| 职责 | 载体 | 为什么归这里 |
|---|---|---|
| **① 测量的可信性规范** | [`measurement.md`](measurement.md) | 全仓唯一一份"这个性能结论能不能信"的判据：对照组、样本量、噪声控制、观测手段的分辨率与**自身扰动**、归因纪律、报告规范。工具用法与排查树在 `../phase11-debugging/`，两章的分工见 `measurement.md` §0 |
| **② 三个独占机制** | [`annotations.md`](annotations.md) §1/§2/§3 + [`parameters.md`](parameters.md) | 只收"**只有跨机制权衡视角才看得清**"的东西：PLE 的价值 = 超卖调度、PML 的成本 = 迁移与退出的交叉、主时钟 = 调度迁移与时钟的耦合。判据与"为什么别的机制不在这"见 `annotations.md` §4 |
| **③ 跨 phase 性能结论索引** | [`index.md`](index.md) | 各章实测数字统一登记 + A/B/C/D 评级。规则是**别处只写指针、不复制数字**（副本会随重测过期），见 `index.md` §6 |

发现本章或别处写错的性能事实，一律记进 [`corrections.md`](corrections.md)
（A 机制错 / B 数字无据 / C 源码核查纠正 / D 命令在本版本上不可执行 / E 结构性问题），
并同步改原文。

## 1. 文件清单与建议读序

| 顺序 | 文件 | 内容 |
|---|---|---|
| 1 | [`measurement.md`](measurement.md) | §1 一个结论的最小可辩护形态 → §2 重复与统计纪律 → §3 噪声控制 → §4 观测分辨率与扰动预算（★ 表待 E5 填）→ §5 开跑前自检 → §6 归因纪律 → §7 本仓踩过的陷阱 → §8 报告规范 |
| 2 | [`parameters.md`](parameters.md) | halt-polling / PLE / 定时器 / TSC / MMU 与大页 / APICv 的参数、默认值、**权限**（PLE 一组全只读）、能否在一轮实验里连续扫 |
| 3 | [`annotations.md`](annotations.md) | 三个独占机制的 6.12.93 源码走读；§4 是"旧版内容 → 现在归哪个 phase"的去处对照 |
| 4 | [`practice/`](practice/README.md) | 五个实验 E1–E5，各带一个可跑脚本；目录、通用前置与负载模块见该页 |
| 5 | [`index.md`](index.md) | 全仓性能结论的索引与评级，§5 列出"关心但完全没有数据"的空白 |

## 2. 本章的当前状态

**本轮决定不上机**：五个实验全部产出"设计 + 可跑脚本"，效果数字一律标 *待实测*。
已经落地的非实测成果有两类 —— 源码核查纠正（`corrections.md` C16/C17、D1–D8），
以及 preflight / 自测能自己抓住的那批静默错数缺陷。

三条硬规矩，在实测补齐之前不得绕过：

1. **禁止写"开 trace 的代价可以忽略"** —— 扰动预算表（`measurement.md` §4(b)）
   还整张待填，E5 就是为填它而设计的（`index.md` §6 规则 4）。
2. **`tracing_on=0` 不是零开销基线** —— static key 只在注册/注销探针时翻，
   记录路径照样跑一遍触发检查与缓冲预留（`corrections.md` C17）。
3. **引用默认值前先实读** —— 本仓已被三个"看着像默认值"的错绊倒
   （`halt_poll_ns` 400000、`ple_window_shrink` 2、`ple_window_max` 16384，
   见 `corrections.md` D 级与 `index.md` §4）。

## 3. 上手

```bash
cd practice
./bench-observer-cost.sh --preflight     # 只读：环境是否满足硬前置
./bench-observer-cost.sh --all --dry-run # 打印整条时间线，不碰系统
sudo ./bench-observer-cost.sh --arms O0,O2,O3,O0e --sample-s 20
```

五个脚本一律支持 `--preflight` / `--dry-run`，参数看 `-h`；guest 负载模块
`ple-load/` 在宿主编译后经 9p 送进 guest。VM 用
`../scripts/vm/boot-vm.sh`（默认带 `-enable-kvm -cpu host` 并自检 ——
缺 `-enable-kvm` 时 QEMU **静默**回退 TCG，所有退出类测量都会归零）。

---

## ✅ 阶段检验清单

完成本阶段后，你应该能够回答以下问题：

- [ ] 解释 PLE（Pause Loop Exiting）的工作原理和 SDM 约束
- [ ] 理解 PML（Page Modification Logging）的代价模型
- [ ] 解释主时钟失效的连锁反应
- [ ] 区分观测者成本与实际开销
- [ ] 使用 ftrace 测量 VM-Exit 延迟分布
- [ ] 解释 halt-polling 的参数调优策略
- [ ] 理解 TSC scaling 对性能的影响
- [ ] 使用 perf kvm stat 分析 VM-Exit 分布

深度自测（答不出 = 没学会）：

- [ ] **反事实**：如果观测手段自身扰动和被测开销同量级，测出的数字还能用吗？怎么判？
- [ ] **不可简化**：为什么"tracing_on=0"不能当零开销基线？static key 省了哪段、没省哪段？
- [ ] **推导**：从"副本会随重测过期"推出"别处只写指针、数字单一来源"的规则。

---

## 🚀 下一步

- **Phase 11（调试诊断）**：性能瓶颈定位的场景化方法（工具用法 + 排查树）
- **本章进阶**：补齐 E1–E5 实测，填扰动预算表（measurement.md §4）
- **★ 实战对照组**：[phase12 PVM](../phase12-pvm-practice/README.md) —— 两件事与本章直接相关：
  ① **参数口径**：`tdp_mmu`（经 `kvm_configure_mmu(false,…)`）、`enable_apicv`、`enable_pmu`
  在 PVM 下是 **vendor 模块初始化时强制改写**的，不是模块参数能调的。
  读 `parameters.md` 的"存在吗 / 运行时可改吗"时要区分这一层。
  ② **数据缺口**：PVM 相关性能结论目前**全部属"本仓空白"**（已登记进 `index.md` §5），
  没有实测不得进 A/B 级；机制上可预期的开销（影子页表同步、每次中断注入 exit、
  缺 EPT 大页与 PML）只能算 **C 级推算**。
  → 缺口清单见 [phase12 corrections W4](../phase12-pvm-practice/corrections.md)
