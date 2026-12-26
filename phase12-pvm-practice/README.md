# Phase 12｜PVM 实战：把 VT-x 从 KVM 里拿掉之后

> 用一个**真实上游项目**检验前 11 章的每一个抽象：PVM 是 KVM 的第三个 vendor 后端
> （`kvm-pvm.ko`），**不需要 VT-x/AMD-V**，guest 内核跑在**硬件 CPL=3**，用
> **影子页表 + PCID** 替代 EPT。前 11 章讲的"硬件提供了什么"，在这里全部要软件自己造。
>
> 前置：phase0（KVM 框架/`kvm_x86_ops`）、phase1（VMX/CPU 虚拟化）、phase2（EPT/影子页表）、
> phase5（APICv/Posted Interrupts）、phase8（TSC/kvmclock）；phase10/11 提供测量与观测纪律。
>
> **版本基线（三个，不要混）**：
> | 材料 | 基线 | 位置 |
> |---|---|---|
> | 课程主线 | Linux **6.12.93** | `/root/code/linux-6.12.93/` |
> | PVM 内核源码 | `virt-pvm/linux` 分支 `pvm-612`，Linux **6.12.33**，commit `32a6eea92b84e9a00edf3c2d6cc95c950804a93a` | 本地检出 `/root/code/pvm-src-check/pvm-612/` |
> | PVM 打包/验证工程 | `pvm-context` commit `276edd0cb249ac2ad892e9296f9e566a8db3bd97` | `/root/code/pvm-context/` |
>
> 本章所有 `pvm/…` 行号均指 **6.12.33 的 PVM 分支**，不是 6.12.93。
> **⚠️ 两棵树的接口并不完全相同**：`vt_x86_ops` 初始化项都是 109，但成员集不同
> （PVM 树多函数 op `set_dr6`；6.12.93 多一个**数据字段** `HOST_OWNED_DEBUGCTL`）。
> 计数相同纯属巧合。所以 **109/85 的对照只在同一棵 PVM 树内成立**，
> 跨树必须按成员名比集合、不能比计数或行号（见 §问题链 A1/Q1.1）。

---

## 📋 学习目标

**本章的核心问题**：*KVM 里哪些东西是"硬件给的"，哪些是"框架给的"？*

前 11 章一直把两者混在一起讲——因为你手上只有一种后端（VMX），无法把它们分开。
PVM 提供了缺失的**对照组**：同一个 `kvm.ko`、同一套 `/dev/kvm` ioctl、同一个 Firecracker
二进制，换掉 vendor 模块，看什么塌了、什么没塌。

学完能做到：

- [ ] 用**数字**说清 vendor 抽象的边界（同一棵 PVM 树内）：
      **函数指针 op** `vt_x86_ops` **103** vs `pvm_x86_ops` **82**
      （初始化项 109 vs 85，差额是 `name`/`vm_size`/`nested_ops` 等**数据字段**）。
      差的 26 项 = **23 函数 op + 3 数据字段**，能按 phase 归类
      （APICv 11 项、VT-d PI 2、EPT 3、PML 2、preemption timer 3、其它硬件 5）。
- [ ] 说清为什么"数 op"必须先分清函数指针与数据字段——`struct kvm_x86_ops` 两者混装。
- [ ] 解释 PVM 为什么**必须**要求宿主 `nokaslr` + 关 KPTI，并从 `host_mmu.c` 的地址窗口
      推导出这个约束（不是"文档说要这样"）。
- [ ] 回答 phase2 已有的自测题"如果用影子页表代替 EPT 会怎样"——用真实实现而非想象。
- [ ] 说清 PVM 的"零 VM-Exit"和 Posted Interrupts 的"零 VM-Exit"**不是一回事**
      （一个是软件 switcher 直切，一个是硬件自动投递）。
- [ ] 判断一条 `kvm:kvm_exit` 记录属于哪个后端，并正确翻译它的 `exit_reason`。
- [ ] 读懂一个真实项目的**工程约束**：OOT 模块、版本矩阵、 pinned 源码、分级 CI（`vmm-integration.md`）。

## 📚 前置与衔接

| 你已有的经验 | 本章把它变成什么 |
|---|---|
| phase0：`kvm_x86_ops` 是"vendor 抽象" | 从"书上这么说"变成"103 vs 82 函数 op 的差集就是抽象的边界" |
| phase1：VMCS/VM-Exit 是 CPU 虚拟化的载体 | 没有 VMCS 时长什么样：`tss_extra` + switcher + 异常向量当 exit reason |
| phase2：EPT 是"硬件二维翻译" | 影子页表回归：两套 root（user/kernel）+ 线性地址切分 + PCID 当 VPID |
| phase5：Posted Interrupts 零 VM-Exit | `pvm_deliver_interrupt()` 只有 set_irr + kick，**每个中断都要 exit** |
| phase8：TSC offset/scaling | `pvm_write_tsc_offset()` 把 offset 硬写 0，guest 只能用 kvmclock |
| phase9：自己写最小 VMM | 只依赖 KVM ABI 的 minivmm，**VMM 侧**零改动即可换后端（但 guest 内核须是 PVM guest kernel） |
| phase11：`kvm:kvm_exit` 的 reason 翻译 | 同一个 tracepoint，`isa=3` 时换一张符号表 |

**VMM 侧经验对齐**：如果你用过 Firecracker/Kata，本章的 `vmm-integration.md` 就是
"为什么这些 VMM 能原封不动跑在 PVM 上"的工程答案。

## 📂 本章文件

**问题接力图**（每站：回答什么 → 引出什么 → 去哪）：

```
README（本章）
  │ 核心问题：硬件给的 vs 框架给的，边界在哪？
  ├─→ pvm-vs-vmx.md      回答：逐维度谁替代了谁
  │     └─ 引出：这些替代各自的代价是什么？ → annotations.md
  ├─→ annotations.md     回答：源码里怎么实现的（7 条问题链）
  │     └─ 引出：为什么宿主必须 nokaslr/nopti？ → host-environment.md
  ├─→ host-environment.md 回答：准入条件 + 从地址窗口推导约束
  │     └─ 引出：真项目怎么把它交付到 6 个发行版？ → vmm-integration.md
  ├─→ vmm-integration.md  回答：OOT 打包/版本矩阵/分级验证
  │     └─ 引出：哪些结论还没实测？ → practice/ + corrections.md
  └─→ practice/           取证：4 个只读实验（本机可跑）
        └─ 引出：运行类数据缺口 → phase10 index.md「本仓空白」
```

| 文件 | 回答什么 | 引出什么 → 去哪 |
|---|---|---|
| `pvm-vs-vmx.md` | 12 个维度上 PVM 用什么替代了 VMX 的什么 | 每个替代的实现细节 → `annotations.md` |
| `annotations.md` | 7 条问题链：准入门 / ops 覆盖 / 进出 guest / 直切 / 影子 MMU+PCID / 事件与中断 / 时钟 | 地址窗口约束 → `host-environment.md` |
| `host-environment.md` | 6 道准入门 + 为什么是 KASAN shadow hole | 交付到发行版 → `vmm-integration.md` |
| `vmm-integration.md` | `pvm-context` 的 OOT 打包、版本矩阵、Firecracker/Kata/CubeSandbox 验证链 | 数据缺口 → `practice/`、`corrections.md` |
| `corrections.md` | 本章陷阱证据 + 待核实登记 | — |
| `practice/README.md` | 4 个五段式只读实验总览 | 运行类待实测 → phase10 |

## 📖 学习路线

按 `COURSE_FRAMEWORK.md` §3 的八步循环：

1. **定位**（10 min）：读本章 §学习目标。先押注：你觉得 103 个函数 op 里 PVM 能实现多少个？（注意别把数据字段算成 op）
2. **第一性原理**（30 min）：读下面 §四问 + `pvm-vs-vmx.md` 的维度表。
   *想*：如果没有 VT-x，x86 上还剩哪些隔离原语可用？
3. **VMM 对比**（20 min）：读 §VMM视角对比。*想*：Firecracker 为什么不用改代码？
4. **问题链精读**（2–3 h）：`annotations.md` A1→A7，配 PVM 源码检出。
   *做*：每条链先自己答，再看源码答案。
5. **动手取证**（1 h）：`practice/` ex1→ex4，本机只读可跑。
   *做*：ex1 先预测本机会在哪道门失败，再跑。
6. **性能与测量**：只看指针 → phase10。**本章不产出性能数字**。
7. **陷阱与勘误**（20 min）：读 §陷阱与勘误 + `corrections.md`。
8. **自测与衔接**：过 §阶段检验清单的 3 条深度自测；再回 phase2 重做那道影子页表自测题。

## 🏗️ 第一性原理与技术全景

### 1. 根本问题

**用户态 VMM 需要 KVM，但很多环境没有 VT-x。**

Firecracker/Kata 这类轻量 VMM 的启动延迟与内存开销优势，建立在"guest 代码直接在物理 CPU
上跑"之上。纯软件模拟（TCG）能兼容但慢一个量级。而现实里大量场景**拿不到 VT-x**：
云厂商的普通云 VM 默认不暴露嵌套虚拟化；开了嵌套也要付出 L0 的额外开销。

于是问题变成：**能不能不要 VT-x，但仍然让 guest 指令原生执行、仍然复用 KVM 框架？**

### 2. 不可变约束

| 约束 | 为什么改不了 |
|---|---|
| **guest 用户态 ABI 不能改** | 要跑现成容器镜像；改 libc/应用就不叫"透明"了 |
| **`/dev/kvm` ABI 不能改** | Firecracker/Kata/Cloud Hypervisor 是既有二进制，不重编 |
| **没有 root/non-root 正交维度** | VT-x 提供的"第二个特权轴"不存在了，只剩 x86 原生的 ring 0–3 |
| **宿主必须活下来** | guest 与 host 共用同一套物理页表机制，隔离必须另找依据 |
| **性能预算** | 不能逐条指令模拟，否则退化成 TCG，失去存在意义 |
| **页级特权只有 U/S 一档** | 分页把地址分成 supervisor / user 两类（U/S 位，见 intel-vmx.pdf 提取文本 "Paging maps a linear address as a supervisor-mode address if the U/S flag (bit 2) is 0 in at least one of the paging-structure entries…"）。**没有第三档**可用来同时隔离"宿主 vs guest"和"guest 内核 vs guest 用户" |

最后一条是 PVM 全部设计的起点：**一个 U/S 位要承担两层隔离，不够用**。
PVM 的选择是把它**全部用于宿主/guest 隔离**——guest 跑在 CPL=3，
所以 guest 的每一页都必须是 U=1；guest 内部的内核/用户隔离只好交给软件（两套影子表）。

### 3. 设计空间

| 候选 | 隔离依据 | 为什么不行 / 行 |
|---|---|---|
| TCG 全模拟 | 无需隔离，逐条翻译 | 兼容但慢，达不到性能预算（phase0/1 已列为设计空间） |
| VMX/SVM | 硬件 root/non-root + EPT | 本场景**前提就是没有它** |
| guest 内核跑 ring1（"ring 压缩"） | 靠 ring 号 | **方向正好相反于直觉**：CPL<3 对分页而言仍算 supervisor，guest 内核因此能触及**宿主的** supervisor 映射 ⇒ 隔离不成立。（x86 "CPL 0/1/2 皆为分页 supervisor" 的规范原文在 SDM Vol.3A §4.6，本地 VMX PDF 未含，已登记待核实） |
| **PVM：guest 内核跑 CPL=3 + 影子页表 + 地址空间切分** | **软件构造的页表 + 线性地址分区 + PCID** | 选中 |

PVM 把 CPL=3 写成硬约束（spec:10-11："The PVM guest is only running on the
underlying CPU with underlying CPL=3."），guest supervisor 的底层 CS 就是
`__USER_CS`（spec:163-164；`pvm.c:2770` 校验 `hw_cs != __USER_CS` 即 triple fault）。

PVM 的关键取舍：**放弃硬件 U/S 语义，用两套影子页表把它重建出来**。
规范原文（`Documentation/virt/kvm/x86/pvm-spec.rst:539-546`）：

> The hypervisor manages two underlying shadow page tables for each guest
> pagetable ... with no kernel page-table-entry shadowed into the underlying
> user pagetables. Both the underlying user page and kernel page are shadowed
> as user pages (with the U bit).

即：**硬件看到的每一页都是 user 页**（因为 guest 在 CPL=3，否则根本取不到指令），
"内核页 vs 用户页"的区分完全由 hypervisor 维护的两套影子表承担。

### 4. 取舍与选择

**得到**：

- 无 VT-x 可用；可以跑在云 VM 内部（PVM 源码里就有为"PVM 跑在 L1"做的优化，
  见 `pvm.c:3045-3056` 的 PKU/xcr0 注释）。
- 复用 KVM 框架的**接口与语义**：memslot、irqchip、ioeventfd/irqfd、virtqueue 协议照用。
  （**不是"一行不改"**：`kvm.ko` 要重编，通用 KVM 代码也确有改动——见 `corrections.md` §12.17。）
- VMM 侧零改动：`pvm-context` 用**官方 Firecracker 二进制**直接验证（`vmm-integration.md`）。

**代价**（每一条都在源码里能指出来）：

| 代价 | 证据 |
|---|---|
| guest 内核必须改（PVM guest kernel） | 需要 `PVM_SYNTHETIC_CPUID`、PVCS、EVENT_RETURN_USER；`arch/x86/kernel/pvm.c` |
| 失去 EPT / TDP MMU | `pvm.c:3070` → `kvm_configure_mmu(false, 0, 0, 0)` |
| 失去 APICv / Posted Interrupts | `pvm.c:3072` → `enable_apicv = 0`；`pvm_refresh_apicv_exec_ctrl()` 空函数 |
| 失去 PML 硬件脏页跟踪 | `pvm_x86_ops` 无 `.cpu_dirty_log_size` / `.update_cpu_dirty_logging` |
| 失去 PMU 虚拟化 | `pvm.c:3312` → `enable_pmu = false`；`dummy_pmu_ops` |
| SMAP 不可用，SMEP 靠 NX 模拟 | `pvm.c:3006` 清 SMAP；`:3012-3013` 有 NX 才置 SMEP |
| TSC 不稳定，必须用 kvmclock | `pvm.c:855-865` offset 硬写 0；spec:294-300 |
| 宿主必须 `nokaslr` + 关 KPTI | `host_mmu.c:57-60`、`pvm.c:3271-3274`（详见 `host-environment.md`） |

### 机制全景（一屏）

```
        Firecracker / Kata / Cloud Hypervisor / 你的 minivmm
                     │  ioctl(/dev/kvm) —— 完全不变
        ┌────────────┴────────────┐
        │      kvm.ko（通用层）    │  memslot / irqchip / vhost / tracepoints
        └────────────┬────────────┘
                     │  kvm_x86_ops（82/103 函数 op）
        ┌────────────┴────────────┐
        │  kvm-pvm.ko             │  pvm.c + host_mmu.c
        │   · 影子 MMU（两套 root）│
        │   · PCID/ASID 当 VPID    │
        │   · PVCS 事件 ABI        │
        └────────────┬────────────┘
                     │  switcher_enter_guest()
        ┌────────────┴────────────┐
        │ arch/x86/entry/          │  entry_64_switcher.S
        │   entry_64_pvm.S         │  guest 在硬件 CPL=3 原生执行
        └─────────────────────────┘
```

## 🔍 VMM视角对比

沿用 phase0/1/2 的三列体例，但这里加一列做**三方对照**——这正是本章的价值：

| 方面 | 用户态 VMM（QEMU/Firecracker） | KVM + VMX（前 11 章） | KVM + PVM（本章） |
|------|------------------------------|---------------------|------------------|
| 进入 guest | `ioctl(KVM_RUN)` | `vmx_vcpu_run()` → VMLAUNCH/VMRESUME | `pvm_vcpu_run()` → `switcher_enter_guest()` |
| 特权级载体 | 不感知 | VMX non-root，guest CPL=0 | **硬件 CPL=3**，guest "supervisor" 是软件概念 |
| 地址翻译 | `mmap` 出 HVA | EPT/NPT 二维，硬件走表 | 影子页表一维，软件维护；线性地址切分做隔离 |
| TLB 标签 | 不感知 | VPID（VMX）/ ASID（SVM） | **PCID**：`(asid<<3) \| guest_pcid`，见 `pvm.c:597-608` |
| 中断投递 | irqfd / `KVM_INTERRUPT` | Posted 路径硬件自动，**0 VM-Exit** | `set_irr` + `KVM_REQ_EVENT` + kick，**每次都要 exit** |
| 退出原因 | `kvm_run->exit_reason` | VMCS 编号（如 **32**=MSR_WRITE、31=MSR_READ） | **异常向量**（14=#PF）+ 合成原因（`1<<16`=SYSCALL） |
| 快速路径 | 不感知 | `EXIT_FASTPATH_REENTER_GUEST` | 恒返回 `EXIT_FASTPATH_NONE`；但有**软件直切**（见下） |
| 时钟 | 设 TSC 频率/迁移通知 | TSC offset/scaling + kvmclock | offset 恒 0，**只能靠 kvmclock** |

**为什么这样分工**：VMM 那一列**三行完全一样**——这就是 KVM ABI 的设计目标。
差异全部被 `kvm_x86_ops` 吸收在内核里。反过来，`kvm_x86_ops` 吸收不掉的部分
（EPT、APICv、PML、PMU）就直接**消失**，而不是被模拟出来：PVM 选择"不做"，
而不是"慢速地做"。这是理解 vendor 抽象最有价值的一课。

**注意一个反直觉点**：PVM 也有"不返回 hypervisor 的模式切换"——guest 用户态↔内核态
可以在 switcher 里**直切**（`tss_ex.smod_cr3`/`umod_cr3`，`pvm.c:698-739`）。
但它和 Posted Interrupts 的零 VM-Exit **机理相反**：PI 是**硬件**绕过软件（AGENTS.md 核心原则：
代码里看不见），PVM 直切是**软件**自己短路（代码里看得见）。别把两者混为一谈。

## 📖 问题链精读入口

完整链 + 源码答案在 `annotations.md`。这里只给入口问题：

| 链 | 入口问题 | 关键引申 | 源码入口 |
|---|---|---|---|
| **A1** | `kvm_x86_ops` 说是 vendor 抽象，边界到底在哪？ | 少的 26 项（23 op + 3 数据字段）能按 phase 归类吗？PVM 自己**加**了几个 op？ | `pvm.c:3135`、`vmx/main.c:19` |
| **A2** | 没有 VMXON，"启用虚拟化"这一步在做什么？ | 为什么 6 道准入门里偏偏卡 KPTI 和 KASLR？ | `pvm.c:2917`、`:3260`、`host_mmu.c:104` |
| **A3** | 没有 VMCS，guest 寄存器存哪？ | 为什么借用 `tss_struct` 的空白区？ | `pvm.c:2602`、`asm/switcher.h:63-108` |
| **A4** | guest 用户态→内核态也要 VM-Exit 吗？ | 直切的两个 CR3 从哪来？什么时候必须禁用直切？ | `pvm.c:680-739`、`switcher.h:24-43` |
| **A5** | 影子页表回来了，`load_mmu_pgd` 还干什么？ | 为什么它几乎是个空函数？两套 root 怎么切？ | `pvm.c:762-779`、`:2745-2748` |
| **A6** | 没有 IDT/TSS，中断和异常怎么送进 guest？ | 为什么 PVM 的中断注入**不能撤销**？ | `pvm.c:1681-1721`、spec:634-704 |
| **A7** | 同一个 `kvm:kvm_exit`，怎么区分三个后端？ | `reason` 在 trace 文本和 BPF 里分别是什么？ | `trace.h:288-300`、`pvm.c:2397` |

## 🔬 实践练习

总览与运行说明见 [`practice/README.md`](practice/README.md)。**全部只读**，本机可直接跑。

| 实验 | 验证的理论 | 预测 | 判据 |
|---|---|---|---|
| `ex1-host-admission.sh` | A2：6 道准入门（`pvm.c:3260` + `host_mmu.c:43`） | 本机 `pti` 开启且 cmdline 无 `nokaslr` → 至少 2 道门 FAIL | 逐门 PASS/FAIL，总数一致 |
| `ex2-ops-coverage.sh` | A1：函数 op 103 vs 82（初始化项 109 vs 85），差集按硬件特性聚类 | 差集含 `sync_pir_to_irr`/`pi_update_irte`/`cpu_dirty_log_size`；PVM 独有 `disallowed_va`/`vcpu_gpc_refresh` | 集合运算自动判定 |
| `ex3-trace-isa.sh` | A7：`isa=3` 换符号表；reason 是符号不是数字 | `KVM_ISA_PVM=3`；ERETU 数值 = `3<<16` = 196608 | 源码常量 + 算术 + 本机 trace format |
| `ex4-packaging-factcheck.sh` | `vmm-integration.md`：打包工程与内核源码一致 | `pvm-context` 的 `nokaslr` 要求能在 `host_mmu.c` 找到对应判断 | 交叉引用逐条 PASS/FAIL |

**运行类实验（需要 `kvm-pvm.ko` + PVM guest kernel）一律标「待实测」**，
按 AGENTS.md 性能单一来源规则，本章不产出任何性能数字。缺口登记在 `corrections.md`。

## ⚡ 性能与测量

**本章不复制任何数字。** 只给指针：

- 测量纪律（重复/噪声/观测者扰动/清场）→ [`phase10/measurement.md`](../phase10-performance/measurement.md)
- 模块参数默认值与权限 → [`phase10/parameters.md`](../phase10-performance/parameters.md)
  （注意 PVM 下的**参数归属**：`enable_pmu`（`x86.c:191`）与 `tdp_mmu`（`mmu/mmu.c:112`）
  **是 kvm.ko 的模块参数**（均 `0444`，只能加载时设），PVM 在 vendor 初始化时**改写其变量**
  （`pvm.c:3312`、`:3070`）——参数存在但被覆盖；而 `enable_apicv` 是 **kvm_intel** 的参数
  （`vmx/vmx.c:114`），PVM 下该 sysfs 文件**根本不存在**。见 `annotations.md` A2/Q2.4）
- 跨章结论索引与 A/B/C/D 分级 → [`phase10/index.md`](../phase10-performance/index.md)

**PVM 相关性能结论目前全部是"本仓空白"**：没有实测，按分级规则不得进 A/B 级。
机制上可预期的开销来源（**属于 C 级推算，禁止当结论引用**）：影子页表同步、
每次中断注入的 VM-Exit、缺 EPT 大页与 PML。要引用先按 measurement.md 实测。

## ⚠️ 陷阱与勘误

本章 top 6（证据与完整登记见 [`corrections.md`](corrections.md)，共 21 条概念陷阱 + 11 项待核实）：

1. **`pvm-context` 里没有 PVM 内核源码**。它是**打包/验证工程**（77 个文件，全是脚本/配置/CI）。
   要核查 PVM 实现必须另取 `virt-pvm/linux`。把两者当同一份材料会得出无源之证。
2. **PVM 不是"什么硬件都不要"**。它不要 VT-x/AMD-V，但**要求** FSGSBASE、RDTSCP、CMPXCHG16B，
   且**禁止** KPTI、FRED、KASLR memory（`pvm.c:3260-3297`、`host_mmu.c:53-60`）。
3. **`cpuid_intercept` 默认是 0**（`pvm.c:35`）。所以"CPUID faulting 是硬性要求"是错的——
   只有显式打开该模块参数时才要求（`:3291`）。默认 guest CPUID **不被拦截**，
   这正是需要 `PVM_SYNTHETIC_CPUID` 合成指令的原因。
4. **PVM 的"零 exit"≠ Posted Interrupts 的"零 exit"**。前者是软件 switcher 直切，
   后者是硬件自动投递。相关全局陷阱：AGENTS.md #6。
5. **`update_exception_bitmap` 在 PVM 里根本不碰 bitmap**（`pvm.c:1398-1405`），
   它改的是单步调试的直切禁用标志。**同名 op 语义可以完全不同**——照名字推断会错。
6. **"数 op" 必须先分清函数指针与数据字段**：`struct kvm_x86_ops` 两者混装
   （`name`/`vm_size`/`nested_ops`/`cpu_dirty_log_size`/… 都是数据）。
   本章头条数字因此有两个口径：**函数 op 103 vs 82**、初始化项 109 vs 85。
   而且**两棵树的 109 是巧合**——成员集不同（PVM 树多 `set_dr6`，6.12.93 多数据字段
   `HOST_OWNED_DEBUGCTL`）。本章初稿曾因正则漏掉大写成员而得出"两树接口一致"的
   **假 PASS**，由独立复核抓出。→ `corrections.md` §12.10。

相关全局陷阱：AGENTS.md #6（PI 零 exit）、#7（`-enable-kvm` 静默回退 TCG）、
#18（迁移不写 IRTE；对比 PVM 迁移**会**失效 ASID，`pvm.c:798-799`）、
性能硬约束 #3（trace 文本打符号名）。

## ✅ 阶段检验清单

**操作性验收**：

- [ ] 能说出三个版本基线各是什么，以及为什么不能混用行号。
- [ ] 跑通 ex1–ex4，并解释每个 FAIL 的原因（不是"脚本红了"）。
- [ ] 能在 PVM 源码里指出 `kvm_configure_mmu(false,…)` 与 `enable_apicv = 0` 两行，
      并说明它们分别关掉了 phase2/phase5 的什么。
- [ ] 能解释 `pvm-context` 为什么用**官方** Firecracker 二进制而不是打补丁的版本。

**深度自测**（`COURSE_FRAMEWORK.md` §3.4，答不出＝没学会）：

- [ ] **反事实**：如果 PVM 不维护"两套"影子页表，只维护一套，会具体坏在哪？
      （提示：guest 在 CPL=3，硬件只有一个 U/S 位；想想 guest 用户态能不能读到 guest 内核页。）
- [ ] **不可简化**：`pvm_load_mmu_pgd()` 看起来几乎什么都没做（`pvm.c:762-779`），
      为什么不能直接删掉这个 op？它保留的那段 dummy-root 检查防的是什么具体故障？
- [ ] **推导**：合上代码，从"guest 在 CPL=3 + 宿主内核也要用高半区地址"这两个约束，
      推出"为什么必须给 guest 划一段宿主不用的线性地址窗口"，并进一步推出
      "为什么这段窗口必须地址固定 → 为什么必须关 KASLR"。
- [ ] **迁移对照**：phase5 说 vCPU 迁移**不写 IRTE**（AGENTS.md #18），
      而 PVM 迁移**会**做 TLB 相关失效（`pvm.c:798-799`）。为什么两者结论相反？
      （提示：一个的信息在设备侧 IRTE/PID，一个的信息在本 CPU 的 TLB。）

## 🚀 下一步

- **回到 phase2**：重做 README 里"如果用影子页表代替 EPT"那道自测题——现在有真实实现可对照。
- **回到 phase0**：用 103 vs 82 函数 op 的差集重写你对"vendor 抽象"的理解。
- **本章进阶**：`vmm-integration.md` 的 OOT 交付工程；`corrections.md` 的待核实清单。
- **跨章缺口**：PVM 运行类实测 → 按 [`phase10/measurement.md`](../phase10-performance/measurement.md)
  补齐后汇入 [`phase10/index.md`](../phase10-performance/index.md)。