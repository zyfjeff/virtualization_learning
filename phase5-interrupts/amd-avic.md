# AMD AVIC (Advanced Virtual Interrupt Controller) 详解

> 基于 AMD IOMMU 规范 (amd-virtualization.pdf, Rev 3.06) | Linux 6.12.93 内核源码
>
> 注：本地规范只有 IOMMU 卷，无 APM SVM/AVIC 章节；CPU 侧 AVIC 行为
> （doorbell、IPI 加速、EOI trap）以内核代码/注释为证（见 §4.2 注与 §4.3）。
> 
> **对比参考**：Intel VT-d Posted Interrupts 见 [posted-interrupts.md](posted-interrupts.md)

---

## 📚 前置知识

本文件假设你已经理解：
- ✅ 中断虚拟化的基本概念（Phase 5 README §1.1-1.2）
- ✅ IOMMU 中断重映射基础（Phase 3 `interrupts.md`）
- ✅ Intel VT-d IRTE 与 Posted Interrupts（posted-interrupts.md）

---

## 📋 学习目标

完成本文件后，你应该能够：
1. 理解 AMD IOMMU 的 IRTE 格式（Basic / GuestMode=0 / GuestMode=1）
2. 掌握 AMD Guest Virtual APIC Table 的工作原理
3. 对比 AMD AVIC 与 Intel VT-d PI 的异同
4. 理解 GA Log (Guest vAPIC Log) 的作用
5. 跟踪 Linux 内核中 AMD-Vi 的中断虚拟化实现
6. 区分 doorbell 的三种中断源（KVM 软件注入 / guest IPI / IOMMU GA）与 EOI trap 边界（§4.3）

---

## 🏗️ 技术全景

### 1. AMD 与 Intel 中断虚拟化的架构对比

```
┌─────────────────────────────────────────────────────────────────────────┐
│                    AMD vs Intel 中断虚拟化架构                           │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│  Intel VT-d (Posted Interrupts):                                         │
│  ┌─────────────────────────────────────────────────────────────────┐    │
│  │ 设备 MSI → IOMMU → IRTE (IM=1) → PI Descriptor → vCPU PIR     │    │
│  │              ↑                ↑                     ↑            │    │
│  │         IRTE.PDA 指向 PI Descriptor (64B)                      │    │
│  │         IRTE.VV = guest 向量（记入 PIR 的位；与 PI.NV 值不同） │    │
│  │         PI.NV (Notification Vector)=通知向量(0xf2),            │    │
│  │         PI.NDST = 目标 pCPU APIC ID（Posted IRTE 无目标字段）  │    │
│  │                                                                  │    │
│  │  硬件行为:                                                       │    │
│  │    · IOMMU 原子设置 PIR[vector]=1, ON=1                          │    │
│  │    · 发送通知中断 (Notification Vector) 给 pCPU                  │    │
│  │    · guest 态收到通知中断时硬件自动 PIR→VIRR（SDM 30.6）          │    │
│  │    · 零 VM-Exit!                                                 │    │
│  └─────────────────────────────────────────────────────────────────┘    │
│                                                                          │
│  AMD IOMMU (Guest Virtual APIC):                                         │
│  ┌─────────────────────────────────────────────────────────────────┐    │
│  │ 设备 MSI → IOMMU → IRTE (GuestMode=1) → Guest Virtual APIC    │    │
│  │              ↑                  ↑                    Table       │    │
│  │         IRTE.GVAPTR 指向 Guest vAPIC Backing Page              │    │
│  │         IRTE.Vector → 计算 vIRR 位偏移                          │    │
│  │         IRTE.Destination → doorbell 目标 pCPU                   │    │
│  │                                                                  │    │
│  │  硬件行为:                                                       │    │
│  │    · IOMMU 原子设置 vIRR[vector]=1 (在 Guest vAPIC Page)        │    │
│  │    · 如果 IsRun=1: 发送 doorbell 中断给 pCPU                     │    │
│  │    · 如果 IsRun=0: 写入 GA Log, 等待软件调度                     │    │
│  │    · Guest 直接处理 (零 VM-Exit, 但有 doorbell)                  │    │
│  └─────────────────────────────────────────────────────────────────┘    │
│                                                                          │
└─────────────────────────────────────────────────────────────────────────┘
```

### 2. 核心概念对比

| 概念 | Intel VT-d | AMD IOMMU |
|------|------------|-----------|
| **中断重映射表** | IRTE (128-bit) | IRTE (32-bit 或 128-bit) |
| **模式选择位** | `IM` (bit 15): 0=Remapped, 1=Posted | `GuestMode` (bit 7): 0=Remapped, 1=Virtualized |
| **Posted/虚拟化目标** | PI Descriptor (64B, 物理地址) | vAPIC Backing Page (4KB, 物理地址，IRTE 115:76 指向它；"Guest Virtual APIC Table"是 DTE 字段的别名，注意区分) |
| **向量字段** | `VV` (Virtual Vector, bits 23:16) = **guest 向量**（记入 PIR 的位） | `Vector` (bits 71:64, 8-bit) = guest 向量（算 vIRR 偏移） |
| **目标地址字段** | `PDAL/PDAH` (PI Descriptor 地址) | `GuestVirtualAPICTableRootPointer` (vAPIC 地址) |
| **通知/doorbell 目标** | `NDST`（**PI Descriptor** bits 319:288；Posted IRTE 无 destination 字段） | `Destination`（**IRTE** bits 15:8，x2APIC 扩展 31:8/127:120） |
| **运行状态提示** | 无 (通过 SN 位抑制通知) | `IsRun` (bit 6): 0=Guest 未运行, 1=运行中 |
| **日志机制** | 无 | `GALogIntr` (bit 2): 记录未投递的中断 |
| **零 VM-Exit 机制** | PI Descriptor + 通知中断 | vAPIC Backing Page + doorbell 中断 |

---

## 🔧 AMD IRTE 格式详解

### 3.1 基础 IRTE 格式 (32-bit, Guest Virtual APIC 未启用)

**规范引用**: amd-virtualization.pdf, Section 2.2.5.1, Figure 15, Table 20

```
32-bit 表项（Table 20 "Basic Format"）:

  bits   字段
  ─────────────────────────────────────────────
  31:24  Reserved
  23:16  Vector        (8-bit)
  15:8   Destination   (8-bit)
     7   GuestMode     ← 本格式恒为 0
     6   DM            1=逻辑, 0=物理
     5   RqEoi
   4:2   IntType       000b=Fixed, 001b=Arbitrated
     1   SupIOPF
     0   RemapEn

字段说明 (amd-virtualization.pdf, Table 20；内核对照 union irte,
drivers/iommu/amd/amd_iommu_types.h:982-994):
  Vector (23:16)    : 中断向量号 (8-bit)              [fields.vector]
  Destination (15:8): 目标 APIC 物理/逻辑地址          [fields.destination]
  GuestMode (7)     : 本格式下恒为 0（区分 GA 格式的标志位）
                      [fields.rsvd_1 / fields_remap.guest_mode]
  DM (6)            : Destination Mode, 1=逻辑模式, 0=物理模式   [fields.dm]
  RqEoi (5)         : Request EOI, 1=需要 EOI 周期               [fields.rq_eoi]
  IntType (4:2)     : 中断类型, 000b=Fixed, 001b=Arbitrated
  SupIOPF (1)       : 抑制 IO_PAGE_FAULT 事件                    [fields.no_fault]
  RemapEn (0)       : 重映射使能, 1=有效, 0=中断被目标终止        [fields.valid]
```

**勘误（2026-11-25）**：旧版图把 Vector 标在 71:64、DM=bit7、RqEoi=bit6——
71:64 是 **128-bit GA 表内 remap 条目（Table 22）** 的位置；Table 20 Basic 格式中
bit 7 是恒零的 GuestMode，DM=bit 6、RqEoi=bit 5、Vector=bits 23:16（Table 20 与内核
`union irte` 一致）。见 corrections.md。

### 3.2 Guest Virtual APIC 启用时的 IRTE 格式

**规范引用**: amd-virtualization.pdf, Section 2.2.5.2, Table 21

当启用 Guest Virtual APIC 时，IRTE 格式根据 `GuestMode` 位选择：

| MMIO 0030h | MMIO 0018h | IRTE 大小 | 用途 |
|------------|------------|-----------|------|
| GASup=0    | 任意       | 32-bit    | 仅中断重映射 (Table 20/Figure 15) |
| GASup=1    | GAEn=0     | 32-bit    | 仅中断重映射 |
| GASup=1    | GAEn=1, GAMEn=0 | 128-bit | GuestMode=0: 重映射 (Table 22/Figure 17) |
| GASup=1    | GAEn=1, GAMEn=1 | 128-bit | GuestMode=1: 虚拟化 (Table 23/Figure 18) |

### 3.3 IRTE GuestMode=0 (中断重映射, 非虚拟化)

**规范引用**: amd-virtualization.pdf, Section 2.2.5.2, Figure 17, Table 22

```
127                                                              0
┌──────────────────────────────────────────────────────────────────────┐
│                    Reserved (127:72)                                  │
│                         56-bit                                        │
├──────────────────────────────────────────────────────────────────────┤
│ Vector │                   Reserved (63:16)                          │
│ 71:64  │                       48-bit                                │
│ 8-bit  │                                                             │
├────────┴─────────────────────────────────────────────────────────────┤
│ Reserved │GuestMode│ Destination │DM│RqEoi│IntType│SupIOPF│RemapEn│
│  15:9    │    7    │    15:8     │ 7 │  6  │  4:2  │   1   │   0   │
│  7-bit   │   1b    │    8-bit    │1b │ 1b  │  3b   │  1b   │  1b   │
│          │  =0     │             │   │     │       │       │       │
└──────────────────────────────────────────────────────────────────────┘

与基础格式的区别:
  · 使用 128-bit IRTE (而非 32-bit)
  · GuestMode = 0 (bit 7)
  · Vector 和 Destination 含义与基础格式相同
  · 用于 Guest 未启用 vAPIC 时的中断重映射
```

### 3.4 IRTE GuestMode=1 (Guest Virtual APIC 虚拟化) ★

**规范引用**: amd-virtualization.pdf, Section 2.2.5.2, Figure 18, Table 23

```
127                                                              0
┌──────────────────────────────────────────────────────────────────────┐
│                    Reserved (127:116)                                 │
│                         12-bit                                        │
├──────────────────────────────────────────────────────────────────────┤
│         Guest Virtual APIC Table Root Pointer [51:32]                 │
│                        20-bit                                         │
├──────────────────────────────────────────────────────────────────────┤
│ Reserved │  Guest Virtual APIC Table Root Pointer [31:12]            │
│  75:72   │                       20-bit                               │
│  4-bit   │                                                            │
├──────────┴───────────────────────────────────────────────────────────┤
│ Vector │                          GATag[31:0]                         │
│ 71:64  │                           32-bit                             │
│ 8-bit  │                                                              │
├────────┴─────────────────────────────────────────────────────────────┤
│ Reserved │ Destination │GuestMode│IsRun│ Reserved │GALogIntr│SupIOPF│RemapEn│
│  31:16   │    15:8     │    7    │  6  │   5:3    │    2    │   1   │   0   │
│  16-bit  │    8-bit    │   1b    │ 1b  │  3-bit   │   1b    │  1b   │  1b   │
│          │             │  =1     │     │          │         │       │       │
└──────────────────────────────────────────────────────────────────────┘

★ 关键字段说明 (Table 23):

  GuestVirtualAPICTableRootPointer (115:76, 40-bit):
    · 指向 Guest vAPIC Backing Page 的系统物理地址
    · 4KB 对齐 (bits 11:0 隐含为 0)
    · 这是 IRTE 与 Guest vAPIC 之间的硬件连接！

  Vector (71:64, 8-bit):
    · 用于计算 Guest vAPIC backing page 中 vIRR 的地址
    · 位索引 = Vector mod 32
    · 字节偏移 = (Vector / 32) << 4
    · 目标字节 = GVAPTR + 0x200 + 字节偏移

  GATag (63:32, 32-bit):
    · 用于 GA Log 记录，标识目标 vAPIC
    · 软件写入，IOMMU 用于日志记录

  Destination (15:8, 8-bit):
    · doorbell 消息的目标物理 CPU
    · 仅当 IsRun=1 时使用
    · 注：x2APIC 模式下扩展为 32-bit (Figure 20)

  Destination (15:8, 8-bit):
    · doorbell 消息的目标物理 CPU
    · 仅当 IsRun=1 时使用
    · 注：x2APIC 模式下扩展为 32-bit (Figure 20)

  GuestMode (7) = 1:
    · 表示此 IRTE 使用 Guest Virtual APIC 格式

  IsRun (6): 运行状态提示
    · 0 = Guest 未运行，中断信息记录到 vAPIC 内存页和 GA Log
    · 1 = Guest 正在运行，IOMMU 发送 doorbell 信号

  GALogIntr (2): GA Log 记录使能
    · 1 = 当 IsRun=0 时，使用 GATag 写入 GA Log
    · 0 = IsRun=0 时不写入 GA Log

  RemapEn (0): 使能位
    · 1 = GVAPTR, Vector, GATag, Destination, GuestMode, IsRun 有效
    · 0 = IRTE 内容被忽略 (除 SupIOPF)，访问产生 IO_PAGE_FAULT
```

---

## 🎯 Guest Virtual APIC Table 工作原理

### 4.1 vAPIC Backing Page 结构

**规范引用**: amd-virtualization.pdf, Section 2.2.8, Figure 16

Guest Virtual APIC Table 是一个 4KB 的物理页面，包含 Guest vLAPIC 的状态：

```
Guest Virtual APIC Backing Page (4KB):

偏移 0x000 ┌────────────────────────────────────────┐
           │         Reserved (0x000-0x1FF)           │
           │              512 bytes                    │
偏移 0x200 ├────────────────────────────────────────┤
           │  Virtual IRR (vIRR): 8 个 32-bit 寄存器， │
           │  16 字节步距（与 Local APIC MMIO 同风格）  │
           │    0x200: vectors   0- 31  (低32位有效)    │
           │    0x210: vectors  32- 63                 │
           │    0x220: vectors  64- 95                 │
           │    ...                                    │
           │    0x270: vectors 224-255                 │
           │  → 实际占用 0x200-0x273，跨到 0x270+4      │
偏移 0x274 ├────────────────────────────────────────┤
           │  （规范本节未把其余区域定义为 vIRR）       │
偏移 0xFFF └────────────────────────────────────────┘

勘误（2026-11-25）：旧图把 vIRR 画成"32 个 8-bit 字节连续位图（0x200-0x21F）、
0x220 起全为 Reserved"——与下方自己引用的公式矛盾：byte offset=(V/32)<<4 是
**16 字节步距的 32-bit 寄存器组**，vector 64 落在 0x220（旧图中却是 Reserved）。

IOMMU 写入 vIRR 的计算 (amd-virtualization.pdf, Section 2.2.5.2):

  给定 IRTE.Vector = V:
    位索引 = V mod 32
    字节偏移 = (V / 32) << 4
    目标地址 = GVAPTR + 0x200 + 字节偏移
    
  示例: Vector = 0x42 (66)
    位索引 = 66 mod 32 = 2
    字节偏移 = (66 / 32) << 4 = 2 << 4 = 32 = 0x20
    目标地址 = GVAPTR + 0x200 + 0x20 = GVAPTR + 0x220
    操作: 原子设置 [GVAPTR + 0x220] 的 bit 2

硬件行为:
  · IOMMU 原子设置 vIRR 中对应位
  · 不修改其他位 (atomic OR)
  · Guest 直接读取 vIRR (通过共享页面)
```

### 4.2 中断投递流程

**规范引用**: amd-virtualization.pdf, Section 2.2.5.2 (步骤 9)

```
设备 MSI 中断到达 IOMMU:

① IOMMU 接收中断
   使用 DeviceID 查找 DTE (Device Table Entry)
   
② 读取 IRTE
   使用 DTE 中的 Interrupt Table Root Pointer 和 Vector
   选择对应的 IRTE
   
③ 检查 IRTE[RemapEn]
   如果 = 0: 产生 IO_PAGE_FAULT 事件
   如果 = 1: 继续处理
   
④ 检查 IRTE[GuestMode]
   如果 = 0: 使用 Figure 17/Table 22 格式，普通重映射
   如果 = 1: 使用 Figure 18/Table 23 格式，Guest 虚拟化
   
⑤ Guest Virtual APIC 处理 (GuestMode=1):
   
   a) 计算 vIRR 位置:
      位索引 = IRTE[Vector] mod 32
      字节偏移 = (IRTE[Vector] / 32) << 4
      目标地址 = IRTE[GVAPTR] + 0x200 + 字节偏移
      
   b) 原子设置 vIRR 位:
      原子设置目标字节中的对应位
      (vIRR[vector] = 1)
      
   c) 读取 IRTE 并检查 IsRun:
   
      ┌──── 两种情况 ────┐
      │                  │
   IsRun=1              IsRun=0
      │                  │
   Guest 正在运行       Guest 未运行
      │                  │
   发送 doorbell        检查 GALogIntr
   中断给 pCPU          │
      │                  ├─ GALogIntr=1: 写入 GA Log
   pCPU 在 guest 态     │                 使用 GATag
   收到 doorbell        │                 ├─ 唤醒/调度 vCPU
      │                  │                 │
   硬件就地评估         │                 └─ 下次 VMRUN 时处理
   vIRR vs vPPR         ├─ GALogIntr=0: 不记录
   (不 VM-Exit、        │                 中断留在 vIRR
    不 VM-Entry)        │                 等待下次调度
      │                  │
   vIRR > vPPR?         │
      │                  │
   是: 硬件直接注入     │
   Guest 直接处理        │
   ★ 零 VM-Exit! ★      │
      │                  │
   否: 保持 pending     │
   等待 vPPR 降低        │
```

> **doorbell 的 CPU 侧行为（代码事实）**：IsRun=1 时 pCPU **已在 guest 态**，doorbell
> 让硬件**就地**评估 vIRR 并注入，全程不 VM-Exit、也不 VM-Entry；"VMRUN 时评估"只是
> vCPU 未运行（IsRun=0 → 唤醒 → 下次 VMRUN）的兜底路径。本地规范只有 IOMMU 卷
> （Rev 3.06），无 APM SVM 章节，CPU 侧行为以内核注释为证：
>
> **源码引用**: `arch/x86/kvm/svm/svm.c:3811-3817` → `svm_complete_interrupt_delivery()`
> "Signal the doorbell to tell hardware to inject the IRQ.  If the vCPU exits the guest
> before the doorbell chimes, hardware will automatically process AVIC interrupts at
> the next VMRUN."

---

### 4.3 纯软件路径：KVM doorbell 注入与 IPI 加速（无需 IOMMU）

> 纠正一个常见误解："AVIC 只是解了 VFIO 直通设备直接投递中断"。
> AVIC 的本职是 **CPU 侧 vAPIC 加速**（backing page + doorbell），doorbell 机制由
> **三种中断源共用**；IOMMU GA 模式（§4.2）只是其中之一，也是唯一需要 IOMMU 的。
> AVIC 启用只要求 NPT + CPUID AVIC（`avic.c:1235-1247`），与 IOMMU 无关；
> IOMMU 相关维护全部被 `kvm_arch_has_assigned_device()` 门控（`avic.c:794/945/1057`）。

**三种中断源，同一个 doorbell**：

| 中断源 | 谁写 vIRR | 谁发 doorbell | 需要 IOMMU? |
|---|---|---|---|
| 模拟设备（QEMU/vhost → irqfd） | KVM 软件 `kvm_lapic_set_irr()` | KVM 软件 WRMSR `avic_ring_doorbell()` | ❌ |
| guest vCPU 间 IPI | AVIC 硬件 | AVIC 硬件（目标在运行时） | ❌ |
| 直通设备 MSI（VFIO，§4.2） | IOMMU 硬件（GA 模式） | IOMMU 硬件（IsRun=1 时） | ✅ |

**软件注入调用链**（模拟设备 MSI 的 irqfd 快路径；in-kernel IOAPIC / KVM_IRQ_LINE
同样汇聚到 `__apic_accept_irq`）：

```
QEMU/vhost 写 eventfd (irqfd)
  → kvm_arch_set_irq_inatomic()             arch/x86/kvm/irq_comm.c:159
  → kvm_irq_delivery_to_apic_fast()
  → __apic_accept_irq() [APIC_DM_FIXED]     arch/x86/kvm/lapic.c:1352
  → svm_deliver_interrupt()                 arch/x86/kvm/svm/svm.c:3827
      ├─ kvm_lapic_set_irr(): vIRR 写入 backing page
      │    (apic->regs 就是 AVIC backing page, avic.c:347)
      └─ svm_complete_interrupt_delivery()  svm.c:3793
          ├─ 目标在 guest 态 → avic_ring_doorbell()  ★ 目标侧零 VM-Exit
          └─ 目标未运行     → kvm_vcpu_wake_up()     下次 VMRUN 处理
```

**源码引用**: `arch/x86/kvm/svm/svm.c:3827` → `svm_deliver_interrupt()`

```c
/* 来源: arch/x86/kvm/svm/svm.c:3827 */
static void svm_deliver_interrupt(struct kvm_lapic *apic,  int delivery_mode,
				  int trig_mode, int vector)
{
	kvm_lapic_set_irr(vector, apic);

	/*
	 * Pairs with the smp_mb_*() after setting vcpu->guest_mode in
	 * vcpu_enter_guest() to ensure the write to the vIRR is ordered before
	 * the read of guest_mode.  This guarantees that either VMRUN will see
	 * and process the new vIRR entry, or that svm_complete_interrupt_delivery
	 * will signal the doorbell if the CPU has already entered the guest.
	 */
	smp_mb__after_atomic();
	svm_complete_interrupt_delivery(apic->vcpu, delivery_mode, trig_mode, vector);
}
```

**源码引用**: `arch/x86/kvm/svm/svm.c:3793` → `svm_complete_interrupt_delivery()`

```c
/* 来源: arch/x86/kvm/svm/svm.c:3793 */
void svm_complete_interrupt_delivery(struct kvm_vcpu *vcpu, int delivery_mode,
				     int trig_mode, int vector)
{
	/*
	 * apic->apicv_active must be read after vcpu->mode.
	 * Pairs with smp_store_release in vcpu_enter_guest.
	 */
	bool in_guest_mode = (smp_load_acquire(&vcpu->mode) == IN_GUEST_MODE);

	/* Note, this is called iff the local APIC is in-kernel. */
	if (!READ_ONCE(vcpu->arch.apic->apicv_active)) {
		/* Process the interrupt via kvm_check_and_inject_events(). */
		kvm_make_request(KVM_REQ_EVENT, vcpu);
		kvm_vcpu_kick(vcpu);
		return;
	}

	trace_kvm_apicv_accept_irq(vcpu->vcpu_id, delivery_mode, trig_mode, vector);
	if (in_guest_mode) {
		/*
		 * Signal the doorbell to tell hardware to inject the IRQ.  If
		 * the vCPU exits the guest before the doorbell chimes, hardware
		 * will automatically process AVIC interrupts at the next VMRUN.
		 */
		avic_ring_doorbell(vcpu);
	} else {
		/*
		 * Wake the vCPU if it was blocking.  KVM will then detect the
		 * pending IRQ when checking if the vCPU has a wake event.
		 */
		kvm_vcpu_wake_up(vcpu);
	}
}
```

**源码引用**: `arch/x86/kvm/svm/avic.c:373-379` → `avic_ring_doorbell()`（节选）

```c
/* 来源: arch/x86/kvm/svm/avic.c:373-379 */
	int cpu = READ_ONCE(vcpu->cpu);

	if (cpu != get_cpu()) {
		wrmsrl(MSR_AMD64_SVM_AVIC_DOORBELL, kvm_cpu_get_apicid(cpu));
		trace_kvm_avic_doorbell(vcpu->vcpu_id, kvm_cpu_get_apicid(cpu));
	}
	put_cpu();
```

`MSR_AMD64_SVM_AVIC_DOORBELL = 0xc001011b`（`arch/x86/include/asm/msr-index.h:659`），
写入值是**目标 pCPU 的宿主 APIC ID**。doorbell 只是"通知消息"，不携带 guest 向量——
guest 向量已由 `kvm_lapic_set_irr()` 先写进 backing page 的 vIRR（与 IOMMU GA 模式
写的是**同一个页面**，这就是"软件路径与设备路径共用 doorbell"的含义）。

**guest IPI 加速**：guest 写 ICR 发 Fixed/边沿触发 IPI 且目标都在运行时，硬件直接
完成投递，**源侧与目标侧都不 exit**；硬件无法完成时（非 Fixed 投递模式、无效目标、
目标未运行等）才在**源侧**产生 `AVIC_INCOMPLETE_IPI` exit 由 KVM 补完。

**源码引用**: `arch/x86/kvm/svm/avic.c:547-551`（注释："AVIC hardware ... only
virtualizes Fixed, Edge-Triggered INTRs"）、`avic.c:521-524`（注释："hardware has
handled vCPUs that were in guest at the time of the IPI"）、`avic.c:533` →
`avic_incomplete_ipi_interception()`

**边界："免 exit 注入" ≠ "免 exit 的中断生命周期"**

1. **EOI：边沿加速、电平 trap**（勘误 20 修正旧版"全 EOI trap"）：AVIC 硬件按
   触发模式（TMR）区分——**边沿 EOI 由硬件完成（清 ISR/更新 PPR，不 exit）**；
   **电平 EOI 产生 `AVIC_UNACCELERATED_ACCESS` trap**（`APIC_EOI` 在 trap 列表，
   `avic.c:713`），KVM 模拟整个写以清 IOAPIC `remote_irr`、触发 ack notifier。
   所以**纯边沿 MSI 的 EOI 0 exit**（与 Intel 同）；电平 IOAPIC 每中断 1 exit。
   证据：`kvm_host.h:1263-1267` 注释（"AVIC doesn't support [EOI intercept] for
   edge triggered interrupts"）、`i8254.c:299-306` 注释（"AVIC accelerates EOI
   write and does not trap"）；电平 EOI 必须 trap，否则 IOAPIC `remote_irr` 无法清
   （无 IOAPIC 相关 apicv inhibit）。`avic.c:746` 只看 offset 是 KVM 对**硬件已
   产生的 exit** 的分类——硬件在 exit 前已按 TMR 过滤，边沿 EOI 根本不进 trap
   列表。其它 trap 型写：ID/LDR/DFR/SPIV/ESR/LVT*/TMICT/TDCR（`avic.c:707-734`）；
   TPR/CR8 不 exit（`avic.c:111`）。（本地无 APM 条文，代码结构+注释收敛结论。）
2. **只省目标侧**：模拟设备的"源侧"（guest virtio kick → VM-Exit → QEMU/vhost）
   照常 exit；doorbell 省掉的是**目标 vCPU 的注入 exit**。
3. **目标未运行**：HLT/被抢占的 vCPU 走 `kvm_vcpu_wake_up()`，中断在下次 VMRUN
   处理——HLT 本身已经 exit，"免 exit"只对正在 guest 态运行的 vCPU 成立。
4. **非 Fixed 投递模式**（NMI/INIT/SIPI/SMI）走 `kvm_vcpu_kick()`
   （`lapic.c:1363-1394`），仍会 exit。
5. **x2APIC**：无 x2avic 硬件时 KVM 用 hybrid 模式——MSR 访问被拦截模拟，但
   doorbell 注入仍可用（`avic.c:142-148` 注释）；嵌套虚拟化 inhibit AVIC
   （`avic.c:585-589`）。

**Intel 对照**："纯软件注入免 exit"不是 AMD 独有——Intel PI 的软件注入同样写 PIR +
发 `POSTED_INTR_VECTOR` 通知（`vmx.c:4269` → `vmx_deliver_posted_interrupt()`，
`vmx.c:4295`），硬件按 SDM 30.6 处理、不 exit。**apicv 的共性是软件注入也能免
exit；需要 IOMMU 配合的只是设备直通投递（VT-d Posted / AMD GA 模式）。**

**AMD vs Intel 的 EOI 加速：TMR 启发式 vs 逐向量 bitmap（代码结构推断）**

EOI 不只是清本地 ISR 位，还有必须软件处理的副作用链（`apic_set_eoi`，
`lapic.c:1489-1511`）：IOAPIC level-triggered 清 `remote_irr`（`ioapic.c:553-556`，
不清则该 pin 中断卡死）、`kvm_notify_acked_irq` → VFIO INTx resamplefd
（`ioapic.c:548`）、split irqchip 时 exit 到用户态通知 QEMU IOAPIC
（`lapic.c:1474-1478`）、Hyper-V synic（`lapic.c:1505`）。"哪些向量的 EOI 需要
软件介入"的精确判据是 `ioapic_handled_vectors`：level **或** pin 挂 ack notifier
**或** RTC（`ioapic.c:292-295`；split 另扫 level MSI 路由，`irq_comm.c:427-431`）。

- **Intel：逐向量 bitmap，表达精确判据**。VMCS EOI_EXIT_BITMAP0-3
  （`vmx.c:6963-6966`），KVM 填入 `ioapic_handled_vectors`（`x86.c:10754`）。
  硬件先虚拟化 EOI（更新 vISR/vPPR），仅 bitmap 向量产生 trap-like
  `EXIT_REASON_EOI_INDUCED=45`（`vmx.c:5698-5705` → `kvm_apic_set_eoi_accelerated`，
  `lapic.c:1513-1515` 注释）。**边沿但挂 notifier 的向量也 exit**（bitmap 看
  notifier，不只看触发模式）。
- **AMD：TMR 启发式，只看触发模式**。AVIC 加速边沿 EOI、trap 电平 EOI（见边界
  第 1 条）。这等于用"边沿 ⇒ EOI 无软件副作用"做启发式——**对纯 MSI 成立，对
  "边沿 + ack notifier" 失效**（PIT reinject 正是此类：PIT 边沿触发，却靠 EOI
  ack notifier 重注丢失的 tick）。VMCB 无逐向量 bitmap（`svm.h:122-158`），
  无法表达"边沿但需通知"，KVM 只能在 PIT reinject 启用时**整体 inhibit AVIC**
  （`APICV_INHIBIT_REASON_PIT_REINJ`，`i8254.c:307-308`）。**这才是 AMD 接口缺口
  的真实形状：不是"不会加速 EOI"，而是加速判据太粗（TMR），覆盖不了边沿+notifier。**
- **PIT reinject 默认 inhibit AVIC（重要陷阱）**：`kvm_create_pit()` 调
  `kvm_pit_set_reinject(pit, true)`（`i8254.c:701`）→ 设 PIT_REINJ inhibit →
  AVIC 整体停用（`avic_deactivate_vmcb`，注入/IPI/APIC 访问/EOI 全退回 trap）。
  QEMU 默认 `lost-tick-policy=delay`（`hw/i386/kvm/i8254.c:291-292`）**不发**
  KVM_REINJECT_CONTROL → inhibit 保留 → **AVIC 默认静默失效**；只有
  `lost-tick-policy=discard`（`i8254.c:263-267` 发 `pit_reinject=0`）才清 inhibit。
  启用 AVIC 需 `-global kvm-pit.lost-tick-policy=discard`。（与 AGENTS.md 陷阱 #7
  同类的"静默回退"坑。）

> **侧栏：PIT reinject 是什么**
> PIT = i8254 legacy 定时器（IRQ0）。其 hrtimer 按宿主时间到期，guest 可能来不及
> 收（被抢占/关中断）→ "lost ticks"。`delay`（=reinject）策略不丢 tick：用
> `pending`（待补注数）+ `irq_ack`（上一个是否已 EOI）两个原子量做闭环——
> `pit_timer_fn` 累加 pending（`i8254.c:273`）；`pit_do_work` 仅在 irq_ack=1 时
> 注入一个 tick 并把 irq_ack 清 0（`i8254.c:248-252`）；guest EOI 触发 ack
> notifier `kvm_pit_ack_irq` 置 irq_ack=1、消费一个 pending、有剩余再 queue
> （`i8254.c:209-215`）。**整个节流靠 EOI 通知驱动**，而 PIT 是边沿触发、AVIC
> 加速边沿 EOI 不 trap → ack notifier 不触发 → tick 永远补不进 → 定时器停摆，
> 故必须 inhibit AVIC。`kvm_create_pit` 无条件开 reinject，与 guest 是否真用 PIT
> 无关——所以现代 guest（主用 APIC timer）也默认中招。

---

## 🔗 GA Log (Guest vAPIC Log) 机制

### 5.1 GA Log 的作用

**规范引用**: amd-virtualization.pdf, Section 2.7

GA Log 用于记录**无法立即投递**的中断请求：

```
GA Log 使用场景:

  当 IRTE[IsRun]=0 (Guest 未运行) 且 IRTE[GALogIntr]=1 时:
  
  ① 设备发送中断
  ② IOMMU 设置 vIRR[vector]=1 (在 vAPIC backing page)
  ③ 检查 IsRun=0 → Guest 未运行
  ④ 不发送 doorbell (避免无谓的中断)
  ⑤ 写入 GA Log entry:
     ┌─────────────────────────────────┐
     │  GATag (32-bit)  │  DeviceID   │
     │  标识目标 vAPIC   │  源设备 ID  │
     └─────────────────────────────────┘
  ⑥ 软件读取 GA Log, 调度目标 vCPU
  ⑦ vCPU 开始运行后, 直接处理 vIRR 中的中断
     (无需再次 VM-Exit, 因为 vIRR 已经设置)

GA Log 的好处:
  · 避免不必要的 doorbell 中断
  · 帮助 VMM 做调度决策 (知道哪个 vCPU 有 pending 中断)
  · 减少系统开销
```

### 5.2 GA Log 结构

**规范引用**: amd-virtualization.pdf, Section 2.7.1, Figure 72

```
GA Log 环形缓冲区 (系统物理内存):

┌─────────────────────────────────────────────────────────────┐
│                                                             │
│  IOMMU 在 tail 写入新 entry                                │
│  软件在 head 读取并消费 entry                               │
│                                                             │
│  ┌────┬────┬────┬────┬────┬────┬────┬────┬────┐           │
│  │    │    │    │ E3 │ E2 │ E1 │    │    │    │           │
│  └────┴────┴────┴────┴────┴────┴────┴────┴────┘           │
│                 ↑              ↑                            │
│               head           tail                          │
│                                                             │
│  当 head == tail: 缓冲区为空                                │
│  当 tail + 1 == head (模 size): 缓冲区满                    │
│                                                             │
└─────────────────────────────────────────────────────────────┘

GA Log Entry 格式 (64-bit, amd-virtualization.pdf, Table 75):

┌─────────────────────────────────────────────────────────────┐
│  Reserved (63:48)  │  DeviceID (47:32)  │  GATag (31:0)    │
│      16-bit        │       16-bit       │      32-bit      │
└─────────────────────────────────────────────────────────────┘

  DeviceID: 发起中断请求的设备 BDF
  GATag: 来自 IRTE, 标识目标 vAPIC
```

---

## 🌉 AMD vs Intel: 关键差异深入对比

### 6.1 数据结构对比

| 特性 | Intel VT-d PI | AMD Guest Virtual APIC |
|------|---------------|------------------------|
| **Posted/虚拟化目标** | PI Descriptor (64 bytes) | vAPIC Backing Page (4KB) |
| **对齐要求** | 64-byte aligned | 4KB aligned |
| **中断请求位** | PIR[255:0] (256 bits, 独立区域) | vIRR[255:0] (在 vAPIC page 偏移 0x200) |
| **通知位** | ON (Outstanding Notification) | 无 (使用 IsRun + GA Log) |
| **抑制位** | SN (Suppress Notification) | IsRun (0=Guest 未运行) |
| **通知向量** | NV (Notification Vector, 8-bit) | 无 (doorbell 使用固定机制) |
| **目标 CPU** | NDST (32-bit APIC ID) | Destination (8-bit) |
| **向量字段** | VV (Virtual Vector, 8-bit) | Vector (8-bit) |
| **地址字段** | PDAL/PDAH (58-bit, 64B 对齐) | GVAPTR (40-bit, 4KB 对齐) |

### 6.2 中断投递机制对比

```
┌─────────────────────────────────────────────────────────────────────────┐
│                    Intel PI vs AMD AVIC 中断投递                         │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│  Intel VT-d Posted Interrupts:                                           │
│  ┌─────────────────────────────────────────────────────────────────┐    │
│  │ 1. IOMMU 查找 IRTE (IM=1)                                       │    │
│  │ 2. 读取 PDA → PI Descriptor 物理地址                            │    │
│  │ 3. 原子设置: PIR[VV]=1, ON=1                                    │    │
│  │ 4. 发送通知中断 (NV) 给 NDST 指定的 pCPU                        │    │
│  │ 5. 通知中断到达 NDST 指向的 pCPU:                                 │    │
│  │    · 如果 vCPU 正在 Guest 运行: 硬件以不可中断方式直接完成         │    │
│  │      posted-interrupt processing（清ON→PIR→VIRR→RVI），★不VM-Exit │    │
│  │    · 如果 vCPU 未运行: pi_wakeup_handler() 唤醒                  │    │
│  │ 6. 下次进入 Guest 前 vmx_sync_pir_to_irr() 兜底同步, Guest 处理   │    │
│  │                                                                   │    │
│  │  关键点:                                                          │    │
│  │    · 总是发送通知中断 (即使 vCPU 未运行)                          │    │
│  │    · 使用 SN 位抑制通知 (vCPU 调出时设置)                         │    │
│  │    · PIR 是独立区域, 与 Guest vLAPIC 分离                         │    │
│  └─────────────────────────────────────────────────────────────────┘    │
│                                                                          │
│  AMD Guest Virtual APIC:                                                 │
│  ┌─────────────────────────────────────────────────────────────────┐    │
│  │ 1. IOMMU 查找 IRTE (GuestMode=1)                                │    │
│  │ 2. 读取 GVAPTR → vAPIC Backing Page 物理地址                    │    │
│  │ 3. 计算 vIRR 位置, 原子设置 vIRR[Vector]=1                      │    │
│  │ 4. 检查 IsRun:                                                   │    │
│  │    · 如果 IsRun=1: 发送 doorbell 给 Destination pCPU             │    │
│  │    · 如果 IsRun=0: 检查 GALogIntr, 可能写入 GA Log               │    │
│  │ 5. pCPU 在 guest 态收到 doorbell (仅当 IsRun=1):                 │    │
│  │    · 硬件就地评估 vIRR vs vPPR (不 VM-Exit/不 VM-Entry)          │    │
│  │    · 如果 vIRR > vPPR: 自动注入, Guest 处理                      │    │
│  │ 6. 如果 IsRun=0:                                                 │    │
│  │    · 中断留在 vIRR, 等待 vCPU 调度                               │    │
│  │    · GA Log 记录事件, 帮助 VMM 调度                              │    │
│  │                                                                   │    │
│  │  关键点:                                                          │    │
│  │    · 仅当 IsRun=1 时发送 doorbell                                 │    │
│  │    · vIRR 直接在 vAPIC page 中, 与 Guest vLAPIC 共享              │    │
│  │    · 使用 GA Log 记录未投递的中断                                 │    │
│  └─────────────────────────────────────────────────────────────────┘    │
│                                                                          │
└─────────────────────────────────────────────────────────────────────────┘
```

### 6.3 运行状态管理对比

| 场景 | Intel VT-d | AMD IOMMU |
|------|------------|-----------|
| **vCPU 正在运行** | PIR[vec]=1, ON=1, 发送通知中断 | vIRR[vec]=1, IsRun=1, 发送 doorbell |
| **vCPU 未运行** | PIR[vec]=1, ON=1, SN=1 → 不发送通知 | vIRR[vec]=1, IsRun=0, 写入 GA Log |
| **vCPU 调出** | 设置 SN=1 抑制通知 | 设置 IsRun=0 |
| **vCPU 载入** | 清除 SN=0, 更新 NDST | 设置 IsRun=1, 更新 Destination |
| **vCPU 迁移** | 只更新 PI.NDST（Posted IRTE 无 destination，不改 IRTE） | 更新 IRTE.Destination + IsRun |

### 6.4 零 VM-Exit 实现对比

```
┌─────────────────────────────────────────────────────────────────────────┐
│                    零 VM-Exit 机制对比                                   │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│  Intel VT-d:                                                             │
│  ┌─────────────────────────────────────────────────────────────────┐    │
│  │ 硬件自动完成:                                                    │    │
│  │   1. 清 ON (Outstanding Notification)                           │    │
│  │   2. PIR → VIRR (原子转移)                                      │    │
│  │   3. 更新 RVI (Requested Virtual Interrupt)                     │    │
│  │   4. 评估中断 (RVI vs PPR)                                      │    │
│  │   5. 如果 RVI > PPR: 注入中断                                   │    │
│  │                                                                   │    │
│  │ 触发时机: guest 态收到外部中断、向量 = posted-interrupt          │    │
│  │          notification vector 时——★ 不产生 VM-Exit（SDM 30.6     │    │
│  │          "without transferring control to the VMM"）             │    │
│  │ 规范引用: Intel SDM Section 30.6                                  │    │
│  └─────────────────────────────────────────────────────────────────┘    │
│                                                                          │
│  AMD AVIC (doorbell):                                                    │
│  ┌─────────────────────────────────────────────────────────────────┐    │
│  │ 硬件自动完成:                                                    │
│  │   1. vIRR 已设置 (IOMMU 原子操作 / KVM 软件写入)                │
│  │   2. doorbell 到达且 pCPU 在 guest 态: 就地评估 vIRR vs vPPR    │
│  │   3. 如果 vIRR > vPPR: 注入中断 (不 VM-Exit / 不 VM-Entry)      │
│  │                                                                   │
│  │ 兜底: vCPU 未运行 → 唤醒 → 下次 VMRUN 时评估                    │
│  │ 代码证据: svm.c:3811-3817 注释 (本地规范无 APM SVM 卷)           │
│  └─────────────────────────────────────────────────────────────────┘    │
│                                                                          │
│  关键差异:                                                                │
│    · Intel 正常路径零 VM-Exit: guest 态收到通知向量中断时硬件直接做      │
│      posted-interrupt processing，KVM 代码不执行（勿误解为 VM-Exit 处理）│
│    · AMD 的 vIRR 直接在 vAPIC page, 收到 doorbell/下次调度进 Guest 时    │
│      由硬件评估 vIRR vs vPPR 自动注入                                    │
│    · 两者最终都实现零 VM-Exit 的中断注入                                 │
│                                                                          │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## 🔧 Linux 内核实现

### 7.1 AMD-Vi IRTE 结构

**源码引用**: `drivers/iommu/amd/amd_iommu_types.h`

```c
/* 来源: drivers/iommu/amd/amd_iommu_types.h */

/* IRTE 基础格式 (32-bit 简化版) */
struct irte_basic {
    union {
        struct {
            __u64 valid     : 1,    /* RemapEn */
                  supp      : 1,    /* SupIOPF */
                  int_type  : 3,    /* IntType */
                  rq_eoi    : 1,    /* RqEoi */
                  dm        : 1,    /* Destination Mode */
                  destination: 8,   /* Destination */
                  vector    : 8,    /* Vector */
                  reserved  : 41;
        };
    };
};

/* IRTE Guest 虚拟化格式 (128-bit) */
union irte_ga {
    struct {
        __u64 val_lo;               /* 低 64 位 */
        __u64 val_hi;               /* 高 64 位 */
    };
    struct {
        /* 低 64 位 */
        __u64 valid     : 1,        /* RemapEn */
              supp      : 1,        /* SupIOPF */
              ga_log_intr: 1,       /* GALogIntr */
              reserved1 : 1,
              guest_mode: 1,        /* GuestMode */
              destination: 9,       /* Destination[8:0] */
              reserved2 : 7,
              ga_tag    : 32,       /* GATag */
              vector    : 9,        /* Vector[8:0] */
              reserved3 : 23;
              
        /* 高 64 位 */
        __u64 gvptr_lo  : 20,       /* GVAPTR[31:12] */
              reserved4 : 4,
              gvptr_hi  : 20,       /* GVAPTR[51:32] */
              reserved5 : 20;
    };
};
```

### 7.2 AMD-Vi 中断虚拟化初始化

**源码引用**: `drivers/iommu/amd/iommu.c`

```c
/* 来源: drivers/iommu/amd/iommu.c (简化) */

/* 启用 Guest Virtual APIC */
void amd_iommu_enable_guest_vapic(void)
{
    /* 设置 MMIO Offset 0018h[GAEn] = 1 */
    /* 设置 MMIO Offset 0018h[GAMEn] = 1 (如果支持) */
    
    /* 初始化 GA Log */
    /* 分配 GA Log 缓冲区 */
    /* 设置 MMIO Offset 00E0h (GALogBaseAddr) */
    /* 设置 MMIO Offset 2020h[GALogRun] = 1 */
}

/* 设置 IRTE 用于 Guest Virtual APIC */
int amd_iommu_setup_guest_irte(struct irq_remap_ops *ops,
                                struct irq_data *irq_data,
                                struct vcpu_data *vcpu_data)
{
    struct irte_ga *irte;
    
    /* 分配 IRTE */
    irte = get_irte(irq_data);
    
    /* 设置 GuestMode=1 */
    irte->guest_mode = 1;
    
    /* 设置 GVAPTR (Guest vAPIC Backing Page 物理地址) */
    irte->gvptr_lo = (vcpu_data->vapic_addr >> 12) & 0xFFFFF;
    irte->gvptr_hi = (vcpu_data->vapic_addr >> 32) & 0xFFFFF;
    
    /* 设置 Vector */
    irte->vector = vcpu_data->vector;
    
    /* 设置 Destination (目标 pCPU) */
    irte->destination = cpu_to_apicid(vcpu_data->cpu);
    
    /* 设置 IsRun (运行状态) */
    irte->is_run = vcpu_data->is_running ? 1 : 0;
    
    /* 设置 GALogIntr */
    irte->ga_log_intr = 1;  /* 启用 GA Log 记录 */
    
    /* 设置 RemapEn */
    irte->valid = 1;
    
    /* 刷新 IRTE 缓存 */
    amd_iommu_flush_interrupt_table();
    
    return 0;
}
```

### 7.3 KVM AMD-Vi 集成

**源码引用**: `arch/x86/kvm/svm/svm.c` (AMD SVM)

```c
/* 来源: arch/x86/kvm/svm/svm.c:5196-5197, 5278-5279（ops 节选，非连续行） */
	.vcpu_load = svm_vcpu_load,
	.vcpu_put = svm_vcpu_put,
	/* ... */
	.deliver_interrupt = svm_deliver_interrupt,
	.pi_update_irte = avic_pi_update_irte,
```

```c
/* 来源: arch/x86/kvm/svm/svm.c:1629-1636（节选） */
	if (kvm_vcpu_apicv_active(vcpu))
		avic_vcpu_load(vcpu, cpu);
}

static void svm_vcpu_put(struct kvm_vcpu *vcpu)
{
	if (kvm_vcpu_apicv_active(vcpu))
		avic_vcpu_put(vcpu);
```

- **软件注入路径**（无需 IOMMU）：见 §4.3，`svm_deliver_interrupt()` →
  `svm_complete_interrupt_delivery()` → `avic_ring_doorbell()`。
- **IOMMU GA 模式切换**（仅直通设备）：`avic_pi_update_irte()`（`avic.c:937`），
  被 `kvm_arch_has_assigned_device()` + `irq_remapping_cap(IRQ_POSTING_CAP)`
  门控（`avic.c:945-947`），经 `irq_set_vcpu_affinity()` 进入 AMD IOMMU 驱动。
- **vCPU 载入/卸载维护 IsRunning**：`avic_vcpu_load/put()`（`avic.c:1075/1119`）
  更新 Physical APIC ID table 的 `IS_RUNNING` 位，并经
  `avic_update_iommu_vcpu_affinity()`（`avic.c:1049`）同步 IRTE 的
  Destination/IsRun——后者同样只在有直通设备时才做事。

---

## 📊 性能对比

### 8.1 理论性能对比

| 指标 | Intel VT-d PI | AMD Guest Virtual APIC |
|------|---------------|------------------------|
| **中断延迟** | < 1μs (零 VM-Exit) | < 1μs (零 VM-Exit) |
| **IOMMU 处理** | 设置 PIR + 发送通知中断 | 设置 vIRR + 可能发送 doorbell |
| **Guest 未运行时** | 仍发送通知中断 (由 KVM 处理) | 不发送 doorbell, 写入 GA Log |
| **内存开销** | 64B per vCPU (PI Descriptor) | 4KB per vCPU (vAPIC Backing Page) |
| **缓存友好性** | 较好 (64B 小结构) | 一般 (4KB 大页面) |

### 8.2 实际性能考虑

```
┌─────────────────────────────────────────────────────────────────────────┐
│                    性能优化技术对比                                       │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│  Intel VT-d:                                                             │
│    · 通知向量合并: 多个中断可以合并为一次通知                             │
│    · SN 位抑制: vCPU 调出时避免无效通知                                   │
│    · PI Descriptor 小, 缓存友好                                          │
│                                                                          │
│  AMD IOMMU:                                                              │
│    · IsRun 检查: 避免向未运行的 Guest 发送 doorbell                       │
│    · GA Log: 记录未投递的中断, 帮助调度决策                               │
│    · vAPIC Backing Page 与 vLAPIC 共享, 减少拷贝                         │
│                                                                          │
│  共同点:                                                                  │
│    · 都实现零 VM-Exit 的中断注入 (含纯软件 irqfd 注入, 见 §4.3)           │
│    · 设备直通投递需 IOMMU+CPU 协同; 纯软件注入只需 CPU apicv/AVIC         │
│    · 性能差异主要在于实现细节, 而非架构本质                               │
│                                                                          │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## 🔬 实践建议

### 9.1 检查 AMD AVIC 支持

```bash
# 检查 CPU 是否支持 AVIC
grep -E "avic|avic_" /proc/cpuinfo

# 检查 IOMMU 是否启用
dmesg | grep -i "AMD-Vi\|IOMMU"

# 检查 Guest Virtual APIC 支持
cat /sys/module/amd_iommu/parameters/guest_vapic
# 输出: Y (启用) 或 N (禁用)
```

### 9.2 启用 AMD Guest Virtual APIC

```bash
# 内核参数 (如果需要)
echo "amd_iommu=on" >> /etc/default/grub
echo "iommu=pt" >> /etc/default/grub
update-grub && reboot

# 加载模块时启用
modprobe amd_iommu guest_vapic=1
```

### 9.3 调试 GA Log

```bash
# 查看 GA Log 事件
dmesg | grep -i "GA Log\|GALog"

# 查看 IOMMU 事件日志
cat /sys/kernel/debug/iommu/amd/events
```

---

## ✅ 验证清单

完成后确认能回答：
- [ ] AMD IRTE 的 `GuestMode` 位作用是什么？
- [ ] Guest Virtual APIC Table Root Pointer 指向什么？
- [ ] `IsRun` 位如何影响中断投递？
- [ ] GA Log 的作用是什么？何时使用？
- [ ] AMD AVIC 与 Intel VT-d PI 的主要区别是什么？
- [ ] 两者如何实现零 VM-Exit 中断注入？

---

## 📚 参考资料

**规范引用**:
- amd-virtualization.pdf, Section 2.2.5 (Interrupt Remapping Tables)
- amd-virtualization.pdf, Section 2.2.8 (Guest Virtual APIC Table)
- amd-virtualization.pdf, Section 2.7 (Guest Virtual APIC Logging)
- AMD64 APM Volume 2, Chapter 15 (AVIC) — **本地未收录**（amd-virtualization.pdf 实为
  IOMMU Spec Rev 3.06）；CPU 侧行为以内核代码/注释为证，见 §4.2 注与 §4.3

**源码引用**:
- `drivers/iommu/amd/amd_iommu_types.h` — IRTE 结构定义
- `drivers/iommu/amd/iommu.c` — AMD-Vi 初始化与 IRTE 管理
- `arch/x86/kvm/svm/svm.c` — KVM AMD SVM 与 AVIC 集成
- `arch/x86/kvm/svm/avic.c` — doorbell / IPI 加速 / EOI trap 列表 / GA log notifier / irqbypass

**相关文档**:
- [posted-interrupts.md](posted-interrupts.md) — Intel VT-d Posted Interrupts
- [vcpu-migration-affinity.md](vcpu-migration-affinity.md) — vCPU 迁移与中断亲和性变更场景下的 AVIC 处理逻辑
- [msi-affinity-migration.md](msi-affinity-migration.md) — MSI 亲和性迁移
