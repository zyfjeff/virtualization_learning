# KVM 深度学习项目 - VMM专家版

> **面向用户态VMM专家**，深入理解KVM内核态实现
>
> 基于 Linux 6.12.93 内核源码的 KVM 虚拟化技术深度学习项目

## 🎯 课程定位

本课程专为**用户态VMM专家**设计，帮助你深入理解KVM内核态实现。

**你已熟悉的**：
- KVM API (ioctl接口)
- Virtio架构和vring协议
- 基本的虚拟化概念 (VM-Exit, VMCS)
- 用户态VMM实现 (QEMU/crosvm)

**本课程聚焦**：
- KVM框架层核心代码 (`kvm_main.c`, `x86.c`)
- 内核态VM-Exit处理 (快速路径 vs 慢速路径)
- EPT页表管理 (并发、大页、脏页跟踪)
- 中断虚拟化 (Posted Interrupts零VM-Exit)
- vhost内核态加速 (数据面卸载)
- ★ KVM性能优化技术：PLE 与超卖自救 (phase10) / halt-polling (phase0) / VPID (phase1) / APICv (phase5)
- ★ 性能测量方法论：观测者扰动预算 + 跨 phase 结论索引 (phase10)
- ★ KVM调试与测试 (ftrace, perf kvm stat, selftests, bpftrace)
- ★ **真实项目对照组 (phase12 PVM)**：KVM 的第三个 vendor 后端 `kvm-pvm.ko`，**不需要 VT-x**，
  guest 内核跑在硬件 CPL=3、用影子页表+PCID 替代 EPT。用它把前 11 章"硬件给的"与"框架给的"分开

## 环境信息

- **源码目录**: `/root/code/linux-6.12.93`
- **CPU特性**: VMX, EPT, VPID, EPT_AD, Posted Interrupts, APICv, FlexPriority
- **工具链**: ftrace, BPF/bpftrace, perf

## 项目结构

```
kvm-study/
├── README.md                    ← 本文件
├── COURSE_FRAMEWORK.md          ← ★ 统一课程框架：学习循环 + 章节骨架 + 迁移计划
├── templates/phase-template/    ← 各 phase 复用的 README/corrections/practice 模板
├── spec/                        ← ★ 硬件/协议规范 PDF（VMX/VT-d/Virtio/AMD-Vi/SMMUv3/PCIe）+ 索引
├── phase0-kvm-framework/        ← 第零阶段：KVM框架层深度解析
│   ├── README.md                ← 框架层核心概念 + 本章文件导航
│   ├── annotations.md           ← kvm_dev_ioctl→vcpu_enter_guest 全链路注释
│   ├── kvm-framework.md         ← VMM视角对比分析
│   └── practice/                ← 实战练习（手工步骤形式）
├── phase1-cpu-virt/           ← 第一阶段：VT-x + CPU虚拟化
│   ├── README.md                ← 学习指南 + VMM对比 + 性能优化 + 常见陷阱
│   ├── annotations.md           ← VT-x源码精读注释
│   ├── cpu-virtualization.md    ← ★ CPUID/MSR/指令虚拟化
│   └── practice/                ← 5 个 C 练习程序（make 构建）
├── phase2-mem-virt/             ← 第二阶段：内存虚拟化(EPT/TDP MMU)
│   ├── README.md                ← EPT原理 + SPTE格式 + 本章文件导航
│   ├── annotations.md           ← SPTE/缺页/TDP MMU 源码注释
│   ├── ept-violation-handling.md← ★ EPT Violation 完整处理流程
│   ├── tdp-mmu-concurrency.md   ← ★ TDP MMU 并发模型
│   ├── mmio-identification.md   ← ★ MMIO 识别与 IPAT（含核查报告）
│   └── practice/                ← 4 个 C 练习 + 2 个 EPT A/D 诊断工具（make 构建）
├── phase3-iommu/                ← 第三阶段：IOMMU 层（phase7 VFIO 的地基）
│   ├── README.md                ← 框架 + 概念 + 主流程 + 8 问清单
│   ├── translation/…/backends.md← 8 篇问题深入文档
│   ├── annotations.md           ← 源码注释
│   ├── corrections.md           ← 勘误
│   └── practice/                ← 4 个实验 + 引用核查脚本
├── phase4-pcie/                 ← 第四阶段：PCIe 总线与设备直通
│   ├── README.md                ← 第一性原理 + 全景 + 问题链入口
│   ├── basics.md                ← PCIe 硬件基础（拓扑/BDF/配置空间/BAR）
│   ├── acs-upstream-forwarding.md← ★ ACS UF 深入
│   ├── ats.md                   ← ★ ATS 深入
│   ├── annotations.md           ← 问题链精读（设备发现/ACS/配置访问）
│   └── corrections.md           ← 勘误
├── phase5-interrupts/           ← 第五阶段：中断虚拟化 + VT-d中断重映射
│   ├── README.md                ← 技术全景 + 中断路径 + 数据结构速览
│   ├── annotations.md           ← pi_desc + IRTE + PIR→IRR + PI调度
│   ├── posted-interrupts.md     ← ★ Posted 模式系统深入
│   ├── amd-avic.md              ← ★ AMD AVIC 系统深入（与 Intel PI 对比）
│   ├── vcpu-migration-affinity.md← ★ vCPU 迁移与中断亲和性变更
│   ├── msi-affinity-migration.md← ★ MSI 地址格式与亲和性迁移
│   └── practice/                ← 6 个实验脚本 + PI 演示内核模块
├── phase6-virtio/               ← 第六阶段：virtio / vhost / vhost-user
│   ├── README.md                ← 为什么需要vhost + 源码路线 + 本章文件导航
│   ├── annotations.md           ← vhost源码注释
│   ├── virtio-queue.md          ← ★ Virtqueue 深度解析
│   ├── vhost-architecture.md    ← ★ vhost 架构与数据结构
│   ├── vhost-net-datapath.md    ← ★ vhost-net 数据路径
│   ├── vhost-user-basics.md     ← ★ vhost-user 入门
│   ├── vhost-user-protocol-latest.md        ← 协议字段速查
│   ├── vhost-user-new-features-factcheck-v2.md ← 新特性核查(QEMU 11.1.0+DPDK)
│   ├── vhost-user-new-features-usecases.md  ← 新特性使用场景
│   └── practice/                ← 全部练习与实测数据
├── phase7-vfio/                 ← 第七阶段：VFIO设备直通
│   ├── README.md                ← 第一性原理 + 架构 + DMA/桥接
│   ├── group-division.md        ← ★ IOMMU group 划分（直通粒度）
│   ├── acs-ats.md               ← ★ ACS 与 ATS（直通依赖）
│   ├── corrections.md           ← 勘误（含事故复盘）
│   └── practice/                ← VFIO 认领/DMA映射/MSI-X 实测练习
├── phase8-timer-virt/           ← 第八阶段：时钟虚拟化
│   ├── README.md                ← 第一性原理 + 全景 + 问题链入口
│   ├── clock-basics.md          ← ★ Linux 时钟框架 + 硬件时钟源
│   ├── kvm-clock-virtualization.md← ★ kvmclock/pvclock/TSC 偏移/PTP
│   ├── annotations.md           ← 问题链精读
│   ├── corrections.md           ← 勘误
│   └── practice/                ← 3 个可运行实验（TSC/kvmclock/LAPIC Timer）
├── phase9-capstone/             ← ★ 第九阶段：毕业建造——最小 VMM
│   ├── README.md                ← 定位 + 项目阶梯 + 验收标准
│   ├── project1-minivmm-boot.md ← ★ 可启动最小 VMM（bzImage 引导）
│   ├── project2-minivmm-virtio.md← 自制 virtio-mmio 设备
│   ├── project3-minivmm-vfio.md ← VFIO 直通进自己的 VMM
│   ├── project4-minivmm-bench.md← 与 QEMU/Firecracker 性能对标
│   ├── corrections.md           ← 勘误（含直通实验事故复盘）
│   └── practice/                ← minivmm / msixdump / mini-kvm 内核模块 + bench 脚本
├── phase10-performance/          ← 第十阶段：性能测量方法论 + 独占机制 + 结论索引
│   ├── README.md                ← 本章定位 + 文件清单 + 三条硬性规则
│   ├── measurement.md           ← 测量纪律：重复/噪声/分辨率/观测者扰动/开跑前自检
│   ├── parameters.md            ← ★ 参数默认值与权限的唯一来源（含"能不能运行时改"）
│   ├── annotations.md           ← 三块独占机制：PLE与定向让出 / EPT粒度与PML / 主时钟
│   ├── index.md                 ← 跨 phase 性能结论索引（A/B/C/D 可信度分级）
│   ├── corrections.md           ← 本章勘误
│   └── practice/                ← E1–E5 五个实验（md + 可直接跑的 bench-*.sh）
├── phase11-debugging/           ← 第十一阶段：KVM运行时调试与诊断
│   ├── README.md                ← 场景驱动导航 + 决策树
│   ├── annotations.md           ← trace events目录 + 12个bpftrace脚本
│   ├── launch-failures.md       ← VM启动失败诊断
│   ├── vcpu-exit-diagnosis.md   ← vCPU异常退出诊断
│   ├── performance-analysis.md  ← 性能瓶颈定位
│   ├── case-studies.md          ← 3个端到端案例
│   ├── corrections.md           ← 11条常见错误
│   └── practice/                ← 3个场景实验
├── phase12-pvm-practice/        ← ★ 第十二阶段：PVM 实战——把 VT-x 从 KVM 里拿掉
│   ├── README.md                ← 第一性原理 + 三方 VMM 对比 + 问题链入口
│   ├── pvm-vs-vmx.md            ← ★ 12 维度对照（谁替代了谁，证据在哪）
│   ├── annotations.md           ← 7 条问题链（准入门/ops/进出guest/直切/MMU/事件/trace）
│   ├── host-environment.md      ← ★ 宿主准入条件 + 从地址窗口推导 nokaslr
│   ├── vmm-integration.md       ← ★ OOT 打包/版本矩阵/Firecracker·Kata·CubeSandbox 验证
│   ├── corrections.md           ← 21 条概念陷阱 + 11 项待核实登记
│   └── practice/                ← 4 个只读取证实验（本机可直接跑）
├── examples/                    ← 可运行示例代码 (★ 重点!)
│   ├── README.md                ← 示例索引（配合 phase / 构建运行 / 安全提示）
│   ├── kvm-api-demo/            ← KVM API用户空间演示 (C语言)
│   │   ├── kvm-demo.c           ← ★ 完整VM生命周期 (make && ./kvm-demo)
│   │   ├── kvm-demo-regs.c      ← ★ 寄存器操作演示 (make && ./kvm-demo-regs)
│   │   ├── Makefile
│   │   └── README.md
│   ├── cpuid-faulting-demo/     ← CPUID Faulting 演示（make 构建）
│   ├── minimal-vmx/             ← 最小VMX内核模块
│   │   ├── vmx-info/            ← ★ VMX能力检测 (安全,不会崩溃)
│   │   │   └── vmx-info.c
│   │   ├── vmx-demo.c           ← VMXON/VMCS配置演示
│   │   ├── Makefile
│   │   └── README.md
│   └── bpf-programs/            ← BPF/bpftrace追踪程序集
│       ├── trace-vmexit.c       ← VM-Exit追踪 (BCC)
│       ├── trace-ept-faults.bpf ← EPT页错误追踪
│       ├── trace-irq-latency.bpf← 中断延迟测量
│       ├── trace-vfio-dma.bpf   ← VFIO DMA追踪
│       ├── kvm-overview.bpf     ← KVM综合概览
│       └── README.md
└── scripts/                     ← 构建并启动实验 VM
    ├── README.md                ← ★ 实验环境唯一入口文档
    ├── vm/                      ← 构建与启动
    │   ├── build-kernel.sh          ← 内核编译
    │   ├── build-rootfs-ubuntu.sh   ← Ubuntu rootfs（推荐）
    │   ├── build-rootfs-allinone.sh ← busybox + 宿主工具
    │   ├── build-rootfs-minimal.sh  ← 最小 busybox initramfs
    │   ├── boot-vm.sh               ← VM 启动（默认启用 KVM）
    │   └── setup-vfio-vm.sh         ← VFIO 设备直通 VM
    ├── trace/                   ← 宿主侧观测 (trace-vmexit.sh, kvm-overview.sh 等)
    ├── images/                  ← 构建产物（已 gitignore）
    └── shared/                  ← 9p 共享暂存区 → guest /mnt/shared
```

## 实验 VM 环境

### 快速开始

```bash
cd scripts/vm

# 1. 编译内核（如果还没有）
./build-kernel.sh

# 2. 构建 Ubuntu rootfs（推荐，包含所有测试工具）
sudo ./build-rootfs-ubuntu.sh

# 3. 启动 VM
./boot-vm.sh ubuntu --memory 4G --cpus 4 --queues 4
```

### 特性

- ✅ **默认启用 KVM**：`-enable-kvm -cpu host`，宿主侧 `kvm:*` tracepoint 才有事件、guest 内才能看到 VMX
- ✅ **统一构建**：所有实验使用同一个基础镜像
- ✅ **预装工具**：iperf3, ethtool, perf, bpftrace, stress-ng 等
- ✅ **灵活配置**：内存、CPU、队列数、网络类型均可调，`--tcg` 可回退纯软件模拟
- ✅ **9p 共享**：`scripts/shared/` 直通 guest `/mnt/shared`，改完立即生效

### 详细文档

- [实验 VM 环境指南](scripts/README.md)

## 学习方法论

> 统一学习循环的权威定义见 [`COURSE_FRAMEWORK.md`](COURSE_FRAMEWORK.md)：
> **定位与目标 → 第一性原理与硬件全景 → VMM对比 → 问题链精读 → 动手取证 → 性能测量 → 陷阱勘误 → 自测衔接**。
> 每章从"为什么这么设计"（第一性原理）出发，用引申问题引导读码，实验按五段式取证。

面向VMM专家的快速学习路径：
**VMM对比 → 内核态深入 → 性能优化 → 实战调试**

每个阶段的学习流程：
1. **VMM对比** (30分钟): 理解用户态VMM vs KVM内核态的差异
2. **源码** (1-2小时): 按 `annotations.md` 注释精读关键函数
3. **性能优化** (30分钟): 学习KVM特有的性能优化技术
4. **追踪** (30分钟): 使用 ftrace/BPF 观察实际运行中的代码路径
5. **实践** (1小时): 运行 `examples/` 中的示例代码验证理解
6. **调试** (30分钟): 参考 `phase11-debugging/README.md` 排查问题

### 可运行示例快速入门

```bash
# ★ 示例1: KVM API演示 - 从用户空间创建和运行虚拟机
cd examples/kvm-api-demo/
make && ./kvm-demo

# ★ 示例2: VMX能力检测 - 安全查看CPU虚拟化特性
cd examples/minimal-vmx/vmx-info/
make && sudo insmod vmx-info.ko
dmesg | tail -20

# ★ 示例3: BPF追踪 - 实时观察VM-Exit
sudo bpftrace examples/bpf-programs/trace-vmexit.bpf
```

## 学习路线图

| 阶段 | 主题 | 预计时间 | 核心源码 | VMM对比 | 可运行示例 |
|------|------|---------|---------|---------|-----------|
| 0 | ★ KVM框架层 | 1-2周 | kvm_main.c, x86.c | ✓ | kvm-demo |
| 1 | VT-x + CPU虚拟化 | 1-2周 | vmx.c, cpuid.c, x86.c | ✓ | vmx-info.ko |
| 2 | 内存虚拟化(EPT) | 2-3周 | mmu.c, tdp_mmu.c, spte.c | ✓ | trace-ept-faults.bpf |
| 3 | ★ IOMMU 层（phase7 的地基） | 2-3周 | iommu.c, intel/iommu.c, dma-iommu.c | ✓ | iommu-analysis.sh |
| 4 | PCIe 总线与设备直通 | 1-2周 | pci/probe.c, pci.c, quirks.c | ✓ | ex1–ex4（拓扑/配置空间/ACS/group） |
| 5 | 中断虚拟化 + VT-d IR | 2-3周 | lapic.c, posted_intr.c, irq_remapping.c | ✓ | trace-irq-latency.bpf |
| 6 | ★ virtio / vhost 内核态加速 | 1周 | vhost.c, net.c | ✓ | iperf3+vhost |
| 7 | VFIO设备直通 | 2-3周 | vfio_main.c, vfio_pci_core.c | ✓ | trace-vfio-dma.bpf |
| 8 | 时钟虚拟化 | 1周 | i8254.c, lapic.c(timer), x86.c(kvmclock) | ✓ | 3 个 practice 实验 |
| 9 | ★ 毕业建造：最小 VMM | 持续 | 全部（KVM API 综合） | - | kvm-api-demo 起步 |
| 10 | ★ 性能测量方法论 + 独占机制 + 结论索引 | 1-2周 | vmx.c(PLE), mmu.c(大页/PML), x86.c(主时钟) | ✓ | bench-*.sh（E1–E5） |
| 11 | ★ KVM运行时调试与诊断 | 1周 | trace.h, vmx.c(exit), x86.c(exception) | - | 3个场景实验 + bpftrace脚本集 |
| 12 | ★ PVM 实战：拿掉 VT-x 的 KVM | 1周 | pvm/pvm.c, pvm/host_mmu.c, asm/switcher.h | ✓ | ex1–ex4（只读，本机可跑） |

> 建议阅读顺序（子系统间依赖）：phase2 → **phase3(IOMMU)** → phase4(PCIe) → phase5(中断) → phase7(VFIO)；
> phase3 同时是 phase7(VFIO) 的地基，phase4 提供 ACS/ATS 物理基础。phase9 毕业建造建议放在 0-8 之后。
> 统一学习循环（第一性原理→问题链→取证实验）见 [`COURSE_FRAMEWORK.md`](COURSE_FRAMEWORK.md)。

**新增特性**：
- ✓ 每章包含VMM视角对比，帮助理解KVM设计决策
- ✓ 每章包含性能优化技术，指导实际调优；**实测结论统一收在 phase10/index.md**，
  按可信度分级，其他章节只留指针、不复制数字
- ✓ 每章包含常见陷阱，避免踩坑
- ✓ ★ IOMMU 专题 (phase3)：与 EPT 同一心智模型，8 问深入 + 三后端对照
- ✓ ★ 毕业建造 (phase9)：从裸 KVM API 写可启动最小 VMM，逐级加 virtio/VFIO/性能对标
- ✓ ★ 性能专题 (phase10): 测量纪律与观测者扰动预算 + 三块独占机制源码走读
  （PLE 与定向让出 / EPT 粒度与 PML / 主时钟与 TSC offset）+ E1–E5 可跑实验
  + 参数默认值唯一来源 + 跨章结论索引
- ✓ ★ 调试与测试专题 (phase11): 场景驱动的运行时诊断（启动失败/vCPU退出/性能瓶颈）
  + 完整 trace events 目录 + 12 个 bpftrace 脚本 + 4 个场景实验（含 crash live
  结构状态取证）+ 27 条勘误
- ✓ ★ **PVM 实战对照 (phase12)**：引入真实上游项目 `virt-pvm/linux`（分支 `pvm-612`，
  Linux **6.12.33**）+ 打包工程 `pvm-context` 作为跨章对照组。
  用 `vt_x86_ops` **103** vs `pvm_x86_ops` **82** 个函数 op 的差集量化 vendor 抽象边界；
  phase0/1/2/5/6/7/8/9/10/11 各有指针小节。**注意这是与课程主线不同的版本基线**
- ✓ 所有 trace events 和函数行号均基于 6.12.93 实际源码验证
  （phase12 的 PVM 行号基于 6.12.33 的 `pvm-612` 分支，已在该章显式标注）

## 快速开始

```bash
# 1. 检查CPU虚拟化支持
cat /proc/cpuinfo | grep -E "vmx|ept|vpid"

# 2. 查看KVM模块参数
for f in /sys/module/kvm_intel/parameters/*; do
    echo "$(basename $f) = $(cat $f 2>/dev/null)"
done

# 3. 开始第一阶段学习
cd phase1-cpu-virt/
cat README.md

# 4. 运行第一个示例
cd ../examples/kvm-api-demo/
make && sudo ./kvm-demo
```

## 参考资料

- [Hypervisor 101 in Rust](https://tandasat.github.io/Hypervisor-101-in-Rust/) - 优秀的Hypervisor入门教程
- [Intel SDM](https://www.intel.com/content/www/us/en/developer/articles/technical/intel-sdm.html) - Intel处理器手册
- [KVM Forum](https://kvmforum.de/) - KVM开发者会议
- Linux 6.12.93 内核源码 (`/root/code/linux-6.12.93`)

## 验证清单

每阶段完成后确认能回答：
- [ ] 数据从用户空间ioctl到硬件执行的完整路径
- [ ] 关键数据结构的内存布局和作用
- [ ] 硬件特性在VMCS中的配置方式
- [ ] 错误/异常的处理流程
- [ ] 性能关键路径和优化点
- [ ] 能否编写/修改示例代码来验证自己的理解
