# PVM vs VMX：逐维度对照

> **承接**：从 [`README.md`](README.md) 的核心问题来——"KVM 里哪些是硬件给的，哪些是框架给的？"
> **本文回答**：12 个维度上，PVM 用什么替代了 VMX 的什么，各自的证据在哪。
> **引出**：每个替代的实现细节与代价 → [`annotations.md`](annotations.md)。
>
> **版本基线**：PVM = `virt-pvm/linux` 分支 `pvm-612` @ `32a6eea`，Linux **6.12.33**；
> 课程主线 = Linux **6.12.93**。下文 `pvm/…`、`vmx/…` 行号取 PVM 树，
> 标注「6.12.93」的取课程树。**规范**指 PVM 自带的
> `Documentation/virt/kvm/x86/pvm-spec.rst`（818 行，在 PVM 树内）。

---

## 0. 先读这一段：三个"相同"比十二个"不同"更重要

对照表容易让人只盯差异。但本章最重要的结论是**哪些没变**：

1. **`/dev/kvm` ioctl ABI 没变**——Firecracker/Kata/Cloud Hypervisor 用官方二进制直接跑
   （证据：`pvm-context/scripts/firecracker-pvm-test.sh` 从 `/usr/local/bin/firecracker`
   或 `/opt/kata/bin/firecracker` 取二进制，不打补丁）。
2. **`/dev/kvm` 之下的框架语义没变**——memslot、irqchip、ioeventfd/irqfd、virtqueue
   协议照用；PVM 只额外挂了一个字段 `kvm->arch.host_mmu_root_pgd`（`pvm.c:2902`）。
   **但别说成"通用层一行不改"**：`kvm.ko` 本身要重编
   （`pvm-context/scripts/pvm-build:61` 的 `PVM_REQUIRED_MODULES="kvm.ko kvm-pvm.ko"`），
   且 PVM 确实改了通用 KVM 代码（`annotations.md` A1/Q1.5）。
   另：本章 sparse 检出**不含 `virt/`、`drivers/`**，
   所以 vhost/irqfd 侧"无改动"**无法从该检出取证**——不能把"没看到"当"没有"。
3. **tracepoint 没变**——`kvm:kvm_entry` / `kvm:kvm_exit` 是同两个事件
   （`pvm.c:2732`、`:2785`），只是多了一个 `isa` 取值。

**没变的部分才是 KVM 的设计资产。** 差异部分说明的是"硬件曾经替你做了什么"。

---

## 1. 维度对照总表

| # | 维度 | VMX（前 11 章） | PVM | 证据 |
|---|---|---|---|---|
| 1 | 硬件前提 | VMX + EPT + VPID… | **不要 VT-x/AMD-V**；要 FSGSBASE/RDTSCP/CX16 | `pvm.c:3260-3297` |
| 2 | 启用虚拟化 | VMXON + VMCS 分配 | 只做 ASID 初始化，**无 VMXON** | `pvm.c:2917-2921` |
| 3 | guest 特权级 | VMX non-root，CPL=0 | **硬件 CPL=3** | spec:10-11；`mmu/spte.c:209` |
| 4 | 状态载体 | VMCS（硬件格式） | `tss_extra` + `vcpu_pvm` + PVCS（软件结构） | `asm/switcher.h:73-108`、`pvm.h:91` |
| 5 | 进入/退出 | VMLAUNCH/VMRESUME + VM-Exit | `switcher_enter_guest()` + 异常/ SYSCALL | `pvm.c:2625` |
| 6 | 地址翻译 | EPT 二维，硬件走表 | **影子页表**，`tdp_enabled=false` | `pvm.c:3070` |
| 7 | 内核/用户隔离 | 硬件 U/S + SMEP/SMAP | **两套影子 root**，全部标 U 位 | spec:539-546；`pvm.c:2745-2748` |
| 8 | TLB 标签 | VPID | **PCID**：`(asid<<3)\|guest_pcid`，bit11 区分 u/s | `pvm.c:597-608` |
| 9 | guest 改 CR3 | MOV CR3 → VM-Exit | **hypercall `PVM_HC_LOAD_PGTBL`** | `pvm.c:1812-1835` |
| 10 | 事件投递 | VMCS entry-injection + guest IDT | **PVCS 结构**，无 IDT/TSS/RSP 切换 | spec:652-704；`pvm.c:1479` |
| 11 | 中断投递 | Posted 路径硬件自动，0 exit | `set_irr`+`KVM_REQ_EVENT`+kick，**每次 exit** | `pvm.c:1379-1387` |
| 12 | 时钟 | TSC offset/scaling + kvmclock | offset **恒 0**，只能 kvmclock | `pvm.c:855-865`；spec:294-300 |

下面挑**最能检验理解**的六个维度展开。其余在 `annotations.md` 对应链里。

---

## 2. 维度 2：没有 VMXON，"启用虚拟化"是什么？

VMX 的 `enable_virtualization_cpu` 要做 VMXON、检查 IA32_FEATURE_CONTROL、分配 VMCS 区域。
PVM 的同名 op 全文如下：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:2917（PVM 树 6.12.33） */
static int pvm_enable_virtualization_cpu(void)
{
	pvm_asid_data_init();
	return 0;
}
```

**没有任何硬件启用动作**。它只是把 per-CPU 的 ASID 分配器初始化并全刷 TLB
（`:2906-2915`）。对应的 `pvm_disable_virtualization_cpu()` 注释直接写 `/* Nothing to do */`，
`pvm_check_processor_compat()` 也是 `/* Nothing to do */ return 0;`（`:2923-2932`）。

**引申**：那"硬件能不能跑 PVM"的判断去哪了？→ 挪到了**模块加载**时的
`hardware_cap_check()`（`:3260`）与 `host_mmu_init()`（`host_mmu.c:104`）。
这是设计上的位移：VMX 的能力检查是**每 CPU** 的（因为 VMXON 是每 CPU 的），
PVM 的检查是**每主机一次**的。详见 [`host-environment.md`](host-environment.md)。

---

## 3. 维度 6+7：影子页表回归，而且比教科书版更复杂

phase2 的设计空间里写着"影子页表（软件）：KVM 维护合并 GVA→HPA 的影子表"。
PVM 就是这条路线的真实实现，但它比教科书版多两件事。

### 3.1 关掉 TDP

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:3070（hardware_setup 内） */
	kvm_configure_mmu(false, 0, 0, 0);
```

第一个形参是 `enable_tdp`（6.12.93 `mmu/mmu.c:6297`；PVM 树 `:6371`，签名一致）：

```c
/* 来源: arch/x86/kvm/mmu/mmu.c:6297（Linux 6.12.93） */
void kvm_configure_mmu(bool enable_tdp, int tdp_forced_root_level,
		       int tdp_max_root_level, int tdp_huge_page_level)
{
	tdp_enabled = enable_tdp;
	...
	tdp_mmu_enabled = tdp_mmu_allowed && tdp_enabled;
```

→ `tdp_enabled = false` ⇒ `tdp_mmu_enabled = false`。
**phase2 讲的整个 TDP MMU / EPT violation 路径在 PVM 下不执行**，
走的是 `paging_tmpl.h` 的影子走表器。

### 3.2 两套 root，而不是一套

教科书影子页表是"一个 guest CR3 → 一个影子 root"。PVM 是**一个 guest CR3 → 两个影子 root**：
supervisor 一套、user 一套。切换发生在模式变化时：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:2745（pvm_vcpu_run 内） */
	if (is_smod_before_run != is_smod(pvm)) {
		vcpu->arch.mmu->root_role.access ^= ACC_USER_MASK;
		swap(pvm->vcpu.arch.mmu->root, pvm->vcpu.arch.mmu->prev_roots[0]);
	}
```

**为什么必须两套**：guest 在硬件 CPL=3，硬件只认 U/S 位。若只有一套表，
guest 用户态与 guest 内核态看到的映射完全相同 → guest 用户进程能读 guest 内核内存。
所以隔离必须由 hypervisor 用"两套表"重建。规范原文（spec:539-542）：

> The hypervisor manages two underlying shadow page tables for each guest
> pagetable to maintain proper kernel/user isolation based on the U/S bit
> in the guest paging struct with no kernel page-table-entry shadowed into
> the underlying user pagetables.

**连带后果**（spec:548-557、`pvm.c:3006-3013`）：

- 硬件 U/S 位被"用光"了 ⇒ **SMAP 无法支持**（`kvm_cpu_cap_clear(X86_FEATURE_SMAP)`）。
- **SMEP 改为用 NX 模拟**：宿主有 NX 时才置 `X86_FEATURE_SMEP`，
  在 user 影子表上把内核页标 NX 得到等效保护（`mmu/mmu.c:2464-2465` 注释
  "for PVM, if the host has NX, force guest SMEP"）。
- guest 想要 SMAP 语义，规范建议改用 **PKS**（spec:612-631）。

> **深度自测落点**：这正是 README §阶段检验清单"反事实"那条的答案。

### 3.3 `load_mmu_pgd` 几乎是空函数

VMX 的这个 op 要写 EPTP 到 VMCS。PVM 的版本：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:762 */
static void pvm_load_mmu_pgd(struct kvm_vcpu *vcpu, hpa_t root_hpa,
			     int root_level)
{
	/*
	 * A dummy root means the guest root gfn is not visible in any
	 * memslot.  It carries no host halves, so the switcher cannot run
	 * on it at all: entering would fault inside the switcher.
	 * ...
	 */
	if (kvm_mmu_is_dummy_root(root_hpa)) {
		kvm_make_request(KVM_REQ_TRIPLE_FAULT, vcpu);
		kvm_mmu_free_roots(vcpu->kvm, vcpu->arch.mmu,
				   KVM_MMU_ROOT_CURRENT);
	}
}
```

**真正的 CR3 装载不在这里**，在 `pvm_set_host_cr3_for_guest()` 写进
`cpu_tss_rw.tss_ex.enter_cr3`（`:724`），由 switcher 汇编装载。

**为什么不能删掉这个 op**：它保留的 dummy-root 检查防的是一个具体故障——
影子 root 里没有宿主半区映射，switcher 一进去就会在**宿主代码里**缺页。
注释还点明第二个坑：请求是一次性的，`kvm_mmu_reload()` 见到有效 hpa 就短路，
所以必须同时 `kvm_mmu_free_roots()`，否则下一次 `KVM_RUN` 会重新进到零页上。
→ 这是 README"不可简化测试"的答案。

---

## 4. 维度 8：PCID 当 VPID 用

VMX 用 VPID 标记 TLB 条目，避免 VM-Entry/Exit 刷 TLB。PVM 没有 VPID，改用 **PCID**：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:597 */
static inline u32 guest_pcid_to_host_pcid(struct vcpu_pvm *pvm, u32 guest_pcid, bool is_smod)
{
	u32 pcid;

	if (guest_pcid & ~PVM_GUEST_PCID_MASK)
		guest_pcid = 0;
	pcid = (pvm->asid << PVM_ASID_SHIFT) | (guest_pcid & PVM_GUEST_PCID_MASK);
	if (!is_smod)
		pcid |= PVM_GUEST_PTI_PCID_MASK;

	return pcid;
}
```

位布局（`pvm.h:79-87`）：

| 字段 | 位 | 含义 |
|---|---|---|
| guest PCID index | 2:0 | `PVM_ASID_SHIFT=3` ⇒ 每 vCPU **8** 个 guest PCID |
| vCPU ASID | 10:3 | `PVM_ASID_MAX = (2^11-1)/8 = 255` |
| PTI/user 标记 | 11 | `PVM_GUEST_PTI_PCID_BIT=11`，**user 模式置 1** |

三个值得注意的设计：

1. **ASID 回收用 generation 算法**（`:571-588`）：ASID 用尽 → `++asid_generation` +
   `__flush_tlb_all()`。**这与 SVM 同构，而不是 VMX 的位图分配**（均已核对 6.12.93）：

   | 后端 | 分配方式 | 证据（Linux 6.12.93） |
   |---|---|---|
   | VMX | **位图** | `DECLARE_BITMAP(vmx_vpid_bitmap, VMX_NR_VPIDS)` `vmx/vmx.c:501`；`allocate_vpid()` `:3957` 用 `find_first_zero_bit()` `:3964` |
   | SVM | **generation** | `svm/svm.c:2050-2057`：`if (sd->next_asid > sd->max_asid) { ++sd->asid_generation; sd->next_asid = sd->min_asid; … }` |
   | PVM | **generation** | `pvm/pvm.c:578-587`（PVM 树 6.12.33），结构与 SVM 逐行对应 |

   → **PVM 在 TLB 标签管理上抄的是 SVM 的思路，不是 VMX 的**。
   这是个有意思的细节：虽然 PVM 用的是 Intel 定义的 PCID，算法却更像 AMD 的 ASID。
2. **guest PCID 可以无条件开启**：`kvm_cpu_cap_set(X86_FEATURE_PCID)`（`:3031`），
   注释明说"Even host pcid is not enabled, guest pcid can be enabled"。
   guest CR4.PCIDE 是**虚拟的**，不直通硬件。规范也要求 PCID 必须可开（spec:490-491）。
3. **超出 8 个的 guest PCID 塌缩到 0**（`:601-602`），且 PCID 0 被假定"总是强制刷新"
   （`:713-721` 清 `CR3_NOFLUSH`）。这是正确性兜底：宁可多刷，不能用错标签。

**与 phase5 迁移结论的对照**：AGENTS.md #18 说 vCPU 迁移**不写 IRTE**，
因为投递信息在设备侧 IRTE / PI Descriptor 里。PVM 相反——
`pvm_vcpu_load()` 里 `if (vcpu->cpu != cpu) pvm_flush_hwtlb(vcpu);`（`:798-799`），
迁移**必须**失效，因为 TLB 标签是**本 CPU 局部**的。
**两个结论相反，但底层道理一致：信息存在哪，决定了迁移时要动什么。**

---

## 5. 维度 10+11：事件与中断——最反直觉的一段

### 5.1 没有 IDT，事件写进一个内存结构

VMX 注入中断靠 VMCS 的 VM-entry interruption-information 字段，硬件在 VM-Entry 时
经 guest IDT 投递。PVM 没有这套：guest 的 IDT/GDT/TR **被忽略**（spec:144-162），
事件上下文写进 **PVCS**（`struct pvm_vcpu_struct`，spec:192-207），
入口地址来自 `MSR_PVM_EVENT_ENTRY`（user 事件）或 `+512`（supervisor 事件）。

而且**不切栈**（spec:655-656）：

> The hypervisor handles events with saved context in ``PVCS``, and no
> change to the stacks nor the stack pointer ``RSP``.

### 5.2 注入是"立即且不可撤销"的

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:1715 */
static void pvm_cancel_injection(struct kvm_vcpu *vcpu)
{
	/*
	 * Nothing to do. Since exceptions/interrupts are delivered immediately
	 * during event injection, so they cannot be cancelled and reinjected.
	 */
}
```

VMX 的注入是** staged** 的：写进 VMCS，等到 VM-Entry 才生效，中途可以取消/重注入。
PVM 的 `inject_irq`/`inject_nmi`/`inject_exception` 直接调 `do_pvm_event()` 就地完成
（`:1681-1713`，三个函数上方都有 "Always inject ... directly and consume the event" 注释）。
→ **`cancel_injection` 这个 op 在 PVM 里必须是 no-op，不是"忘了实现"。**

### 5.3 中断窗口：软件标志 vs 硬件控制位

| | VMX | PVM |
|---|---|---|
| 开中断窗口 | 置 CPU-based control 的 interrupt-window exiting | `switch_flags \|= SWITCH_FLAGS_IRQ_WIN` + PVCS 置 `IP` 位（`pvm.c:1643-1647`） |
| guest 开中断 | STI/写 RFLAGS.IF | 直接改 `PVCS::event_flags.IF`（**内存写，不 exit**） |
| 通知 hypervisor | 硬件产生 interrupt-window VM-Exit | guest 主动发 `PVM_HC_IRQ_WIN` hypercall（`pvm.c:1771-1779`） |

`pvm_vcpu_run()` 里的注释把这点说得很清楚（`:2757-2763`）：

> In supervisor mode, the Interrupt Flag is reflected in 'pvcs->event_flags'
> and can be changed directly without triggering a VM exit.

**注意统计口径是复用的**：`handle_hc_irq_window()` 递增的是
`vcpu->stat.irq_window_exits`（`:1777`）——与 VMX 的中断窗口退出**同一个计数器**。
所以 `kvm_stat` 的该字段在 PVM 下仍有意义，但**成因不同**（hypercall 而非硬件退出）。

### 5.4 每个中断都要 exit

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:1379 */
static void pvm_deliver_interrupt(struct kvm_lapic *apic, int delivery_mode,
				  int trig_mode, int vector)
{
	struct kvm_vcpu *vcpu = apic->vcpu;

	kvm_lapic_set_irr(vector, apic);
	kvm_make_request(KVM_REQ_EVENT, vcpu);
	kvm_vcpu_kick(vcpu);
}
```

对比 phase5：Posted 模式下硬件自动完成「清 ON → PIR→VIRR → 更新 RVI」，**0 次 VM-Exit**
（AGENTS.md #6，SDM 30.6）。PVM 这里没有任何硬件旁路：`enable_apicv = 0`（`:3072`），
`pvm_refresh_apicv_exec_ctrl()` 是空函数（`:1389-1391`），
`pvm_x86_ops` 里 **11 个 APICv op + 2 个 VT-d PI op（共 13 项）全部不存在**
（`sync_pir_to_irr`/`hwapic_irr_update`/… 属 APICv 簇，`pi_update_irte`/`pi_start_assignment`
属 PI 簇；完整差集与"函数 op vs 数据字段"的拆分见 `annotations.md` A1/Q1.2）。
**唯一例外**是 `refresh_apicv_exec_ctrl`——它**存在**但函数体为空，
因为 `enable_apicv = 0` 已保证没人依赖它。

> **这是本章最干净的"硬件给的 vs 框架给的"分离实验**：同一个 irqfd、同一个 virtio 设备，
> VMX 下 0 exit，PVM 下每次 kick。机理差异**不在** virtio/vhost 层（phase6 完全复用）。

---

## 6. 维度 12：TSC 直接放弃

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:855 */
static void pvm_write_tsc_offset(struct kvm_vcpu *vcpu)
{
	// TODO: add proper ABI and make guest use host TSC
	vcpu->arch.tsc_offset = 0;
	vcpu->arch.l1_tsc_offset = 0;
}

static void pvm_write_tsc_multiplier(struct kvm_vcpu *vcpu)
{
	// TODO: add proper ABI and make guest use host TSC
}
```

`get_l2_tsc_offset`/`get_l2_tsc_multiplier` 都 `return 0`（`:845-853`）。
规范对应说明（spec:294-300）：

> TSC is mapped to the underlying TSC and it is not stable and its scale
> can be changed due to host schdedule, migration. Use KVM clock for guest clocks.

→ **phase8 的 TSC offset/scaling 机制在 PVM 下不存在**，guest 必须走 kvmclock。
`kvm_wait_lapic_expire(vcpu)` 仍在 `pvm_vcpu_run()` 里被调用（`:2736`），
说明 LAPIC timer 的软件提前唤醒逻辑复用。

---

## 7. 两个容易漏掉的小对照

### 7.1 hypercall 指令不是 vmcall

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:811 */
static void pvm_patch_hypercall(struct kvm_vcpu *vcpu, unsigned char *hypercall)
{
	/* KVM_X86_QUIRK_FIX_HYPERCALL_INSN should not be enabled for pvm guest */

	/* ud2; int3; */
	hypercall[0] = 0x0F;
	hypercall[1] = 0x0B;
	hypercall[2] = 0xCC;
}
```

KVM 通用层有个 quirk 会把 guest 的 hypercall 指令修补成 `vmcall`/`vmmcall`。
PVM 用 **SYSCALL** 做 hypercall（spec:723-731），所以这个 quirk **必须关**，
补丁字节改成 `ud2; int3`（触发 #UD/#BP 而非误执行）。
→ phase1 讲 CPUID/MSR/指令虚拟化时，这是"同一个 quirk 在不同后端语义相反"的实例。

### 7.2 合成指令：用地址而不是操作码识别

PVM 有两个"合成指令"（spec:411-431）：

| 合成指令 | 字节 | 识别方式 |
|---|---|---|
| `PVM_SYNTHETIC_CPUID` | `invlpg 0xffffffffff4d5650; cpuid` | `#PF`/`#GP` 后检查地址魔数 |
| `EVENT_RETURN_USER` | 位于 `MSR_PVM_RETU_RIP` 的裸 `SYSCALL` | **比较 RIP** |

ERETU 的判据就是地址相等（`pvm.c:2082`、`:2388`）：

```c
	if (rip == pvm->msr_retu_rip_plus2)
		return handle_synthetic_instruction_return_user(vcpu);
```

魔数与字节序列来自 `arch/x86/include/uapi/asm/pvm_para.h:20-22`：
`PVM_SYNTHETIC_CPUID = 0x0f,0x01,0x3c,0x25,0x50,0x56,0x4d,0xff,0x0f,0xa2`，
`PVM_SYNTHETIC_CPUID_ADDRESS = 0xffffffffff4d5650`。

**为什么需要它**：`cpuid_intercept` 默认 **0**（`pvm.c:35`），guest 的裸 CPUID
**不会**被拦截，会读到宿主真实 CPUID。guest 内核想拿到"虚拟化的 CPUID"，
就必须用一条**保证会 trap** 的序列——`invlpg` 一个非法地址必然出错，从而进入 hypervisor。
→ 这解释了 README 陷阱 #3：默认不拦截 CPUID 不是缺陷，是这条设计的前提。

---

## 8. 下一步

- 每条替代的完整问题链与源码答案 → [`annotations.md`](annotations.md)
- 维度 1 的六道准入门与推导 → [`host-environment.md`](host-environment.md)
- "VMM 为什么不用改"的工程证据 → [`vmm-integration.md`](vmm-integration.md)
- 回 phase2 重做影子页表自测题 → [`../phase2-mem-virt/README.md`](../phase2-mem-virt/README.md)