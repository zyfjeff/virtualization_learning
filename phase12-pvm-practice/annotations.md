# PVM 源码精读：七条问题链

> **承接**：从 [`pvm-vs-vmx.md`](pvm-vs-vmx.md) 的维度对照来——"这些替代具体怎么实现的？"
> **本文回答**：七条问题链，每条按 `COURSE_FRAMEWORK.md` §3.2 的语法展开
> （入口问题 → 源码答案 → 引申问题 → … → 链尾指向下一站）。
> **引出**：A2 的地址窗口约束 → [`host-environment.md`](host-environment.md)；
> A7 的观测口径 → [`../phase11-debugging/annotations.md`](../phase11-debugging/annotations.md)。
>
> **版本基线**：`virt-pvm/linux` 分支 `pvm-612` @ `32a6eea92b84e9a00edf3c2d6cc95c950804a93a`，
> Linux **6.12.33**。本地检出 `/root/code/pvm-src-check/pvm-612/`。
> 标「6.12.93」的行号取课程主线树 `/root/code/linux-6.12.93/`。
> 「spec」= `Documentation/virt/kvm/x86/pvm-spec.rst`（PVM 树内，818 行）。
>
> 每条链至少含一个**反事实**问题（§3.2 规则 3）。答案都带 `file:line`。

---

## A1｜vendor 抽象的边界到底在哪？

### Q1.1 入口：`kvm_x86_ops` 被称为"vendor 抽象"，能不能量化它的边界？

能。同一棵树里数两个结构体的成员：

**先分清两种"数法"**：`struct kvm_x86_ops` 里**函数指针与数据字段混装**
（`name`、`vm_size`、`nested_ops`、`cpu_dirty_log_size`、`required_apicv_inhibits`、
`x2apic_icr_is_split` 都是数据，不是 op）。只数初始化项会把它们算成 op。

| 结构体（同一棵 PVM 树内） | 定义位置 | 初始化项 | **函数指针 op** | 数据字段 |
|---|---|---|---|---|
| `vt_x86_ops`（VMX/TDX） | `arch/x86/kvm/vmx/main.c:19` | 109 | **103** | 6 |
| `pvm_x86_ops` | `arch/x86/kvm/pvm/pvm.c:3135` | 85 | **82** | 3 |

声明侧：PVM 树 `struct kvm_x86_ops` 共 **126** 函数指针 + 7 数据字段；
课程主线 6.12.93 为 **123** + 8。

**版本核对（结论与直觉相反）**：6.12.93 的 `vt_x86_ops` 初始化项**也是 109**，
但**成员集不同**——

| 差异 | 成员 | 性质 |
|---|---|---|
| 仅 PVM 树有 | `set_dr6` | 函数 op（6.12.93 的 `kvm_x86_ops` **无此成员**） |
| 仅 6.12.93 有 | `HOST_OWNED_DEBUGCTL` | **数据字段**（`const u64`，`kvm_host.h:1667`） |

⇒ **计数相同纯属巧合，两树接口并不一致。**
所以 103/82（或 109/85）的对照**只在同一棵 PVM 树内成立**；
跨树必须按**成员名比集合**，不能比计数、更不能照抄行号。

> **这本身就是一个教学点**：`practice/ex2` 早期版本用只含小写的正则提取成员，
> 漏掉大写的 `HOST_OWNED_DEBUGCTL` 却仍被 `wc -l` 计了一行，于是"两树都 109"
> 变成了一个**假 PASS**。独立复核才抓出来。→ `corrections.md` §12.10。

> 复算命令见 `practice/ex2-ops-coverage.sh`（自动集合运算 + PASS/FAIL）。

### Q1.2 引申：少掉的 26 项是随机缺失，还是成簇缺失？

**成簇，而且每一簇正好对应本课程的一个 phase**。
差集共 **26 项 = 23 个函数 op + 3 个数据字段**（下表标 ⊙ 者为数据字段）：

| 簇 | 缺失的 op | 对应章节 |
|---|---|---|
| APICv / 虚拟 APIC（11 项 = 9 op + 2⊙） | `apicv_pre_state_restore`、`dy_apicv_has_pending_interrupt`、`hwapic_irr_update`、`hwapic_isr_update`、`load_eoi_exitmap`、`required_apicv_inhibits`⊙、`set_apic_access_page_addr`、`set_virtual_apic_mode`、`sync_pir_to_irr`、`update_cr8_intercept`、`x2apic_icr_is_split`⊙ | **phase5** |
| VT-d Posted IRTE（2） | `pi_start_assignment`、`pi_update_irte` | **phase5 / phase7** |
| EPT / 硬件页表辅助（3） | `get_mt_mask`、`set_identity_map_addr`、`set_tss_addr` | **phase2** |
| PML 硬件脏页（2 项 = 1 op + 1⊙） | `cpu_dirty_log_size`⊙、`update_cpu_dirty_logging` | **phase2 / phase10** |
| VMX preemption timer（3） | `set_hv_timer`、`cancel_hv_timer`、`migrate_timers` | **phase8** |
| 其它硬件相关（5） | `emergency_disable_virtualization_cpu`、`get_untagged_addr`(LAM)、`update_emulated_instruction`、`vcpu_precreate`、`vm_destroy` | phase1 等 |

**这就是答案**：`kvm_x86_ops` 的边界 ≈ **硬件特性的边界**。
框架层（memslot / irqchip / 事件注入 / 寄存器读写）PVM 全部实现；
硬件加速相关的 op 则**成片消失**：`hwapic_*`、`sync_pir_to_irr`、`pi_*`、
`update_cpu_dirty_logging`、`*_hv_timer` 一个都没有。

> **别把这条规律说成"名字里带 apicv 的都没有"**——`refresh_apicv_exec_ctrl`
> **在** `pvm_x86_ops` 里（`pvm.c:3207`），只是函数体为空（`:1389-1391`）。
> 规律是"**依赖硬件状态的** op 缺失"，不是按名字前缀一刀切。见 Q1.3。

### Q1.3 反事实：如果 PVM 也把这 23 个缺失函数 op 实现成空函数，会怎样？

会更糟，而不是更好。以 `sync_pir_to_irr` 为例：通用层调用它是为了**在读 IRR 前把
硬件 PIR 同步过来**。若实现成"返回当前 IRR"，通用层会以为同步已完成，
而实际上没有任何硬件 PIR 存在——语义上等于撒谎。
**不实现（留 NULL）才是诚实的表达**——但要说清机制，别想当然：

`kvm_x86_call(func)` 本身**没有任何存在性判断**，它就是
`static_call(kvm_x86_##func)`（6.12.93 `arch/x86/include/asm/kvm_host.h:1897`）。
未实现的可选 op 靠 **`DEFINE_STATIC_CALL_NULL` 桩**兜底
（`arch/x86/kvm/x86.c:144-148` 的 `KVM_X86_OP` 宏；
`KVM_X86_OP_OPTIONAL_RET0(disallowed_va)` / `KVM_X86_OP_OPTIONAL(vcpu_gpc_refresh)`
见 PVM 树 `arch/x86/include/asm/kvm-x86-ops.h:97-98`）。
**显式**的存在性检查是另写的，且只在**部分**调用点有：
`if (kvm_x86_ops.sync_pir_to_irr)`（6.12.93 `arch/x86/kvm/lapic.c:959`）、
`if (old && kvm_x86_ops.vcpu_gpc_refresh)`（PVM 树 `arch/x86/kvm/x86.c:13238`）。

⇒ 所以"缺失即安全"的前提是该 op 被声明为 optional、且调用点有桩或有判断，
**不是 `kvm_x86_call` 自动帮你判断**。

对照 PVM 里**确实**留了空函数的那些 op，语义正好相反：
`pvm_refresh_apicv_exec_ctrl()`（`:1389-1391`）空实现是安全的，
因为它的契约是"刷新硬件 APICv 控制位"，而 `enable_apicv = 0` 已经保证没人依赖它。

> **可证伪点**：`practice/ex2` 会检查"缺失集"与"空实现集"是两个不同的集合。

### Q1.4 再引申：PVM 有没有**反过来往通用接口里加** op？

有，**2 个**：`disallowed_va`、`vcpu_gpc_refresh`。

**核对**：这两个名字在课程主线 6.12.93 的 `arch/x86/include/asm/kvm_host.h` 里
**都不存在**（grep 零命中）→ 确认是 PVM 新增，不是 6.12.33→6.12.93 的版本差异。

- `disallowed_va` → `pvm_disallowed_va()`（`pvm.c:172`）：线性地址是否落在 guest 允许窗口外。
  只有"地址空间切分"这种隔离方式才需要它，EPT 不需要。
- `vcpu_gpc_refresh` → `pvm_vcpu_gpc_refresh()`（`pvm.c:1437`）：刷新 PVCS 的
  gfn→pfn 缓存（见 A6）。

**结论**：抽象不是完美闭合的。PVM 让通用接口长出了 2 个只有它需要的钩子。

### Q1.5 链尾：抽象泄漏只有这 2 个 op 吗？

不止。PVM 还在**通用代码内部**留了钩子。

**先说清统计范围**（容易夸大）：在 **`arch/x86/kvm/` + `virt/kvm/` + `include/linux/kvm_host.h`**
范围内、`pvm/` 目录之外，字面 grep `pvm|PVM` 命中 **9 个文件**：

| 文件 | 命中数 | 性质 |
|---|---|---|
| `arch/x86/kvm/mmu/mmu.c` | 10 | 装宿主半区映射、强制 SMEP、`validate_pvm_indirect_access()`、影子层级=宿主层级 |
| `arch/x86/kvm/x86.c` | 7 | 4 个 PVM MSR 进 emulated-MSR 列表；`EMULTYPE_PVM_GP` |
| `arch/x86/kvm/trace.h` | 3 | `KVM_ISA_PVM` + reason 符号表分支（→ A7） |
| `arch/x86/kvm/Kconfig` / `Makefile` | 3 / 2 | 第三个 vendor 模块 |
| `arch/x86/kvm/mmu/spte.c` | 1 | 注释："PVM guest is always running in hardware CPL3"（`:209`） |
| `arch/x86/kvm/mmu/paging_tmpl.h` | 1 | `:677` 调 `validate_pvm_indirect_access()` |
| `arch/x86/kvm/vmx/vmx.c` / `svm/svm.c` | 3 / 3 | 拒绝 PVM 专属 MSR 区间（`vmx.c:7068`、`svm.c:4417`） |

**范围之外还有更多——但计数必须用"查提交"而不是"查工作树"**：

```bash
# 稳定方法：git grep 查的是 commit 的 blob，与 sparse-checkout 检出多少无关
git grep -l -w PVM HEAD | wc -l          # → 30 个文件（全树）
```

30 个里有 7 个是**无关的 "PVM" 缩写噪声**（orangefs 文档、`drm_edid.c`、
ath/wcn36xx 无线驱动、loongarch、s390 文档），剔除后 **23 个真正与 PVM 相关**。

> **⚠️ 这里有个真实踩过的坑**：本章初稿写"整个 `arch/x86/` 下 25 个文件"，
> 用的是**工作树** `grep -rl`。后来扩大 sparse-checkout（补入 `arch/x86/kernel`、
> `boot/compressed`）后，同一条命令变成 **36**——**计数随检出范围漂移**。
> 所以文件数一律用 `git grep … HEAD`，并注明匹配模式（`-w PVM` 只匹配大写整词，
> 不含 `pvm_detected` 这类小写标识符）。→ `corrections.md` §12.21。

上表之外、值得单独点名的**guest 侧与文档侧**改动：

| 文件 | 内容 |
|---|---|
| `arch/x86/boot/compressed/kaslr.c:844-847` | `CONFIG_PVM_GUEST && pvm_detected` 时 **跳过 guest 内核重定位**（"Skip relocation for PVM guest."） |
| `arch/x86/boot/compressed/pgtable_64.c` | 解压期需检测 PVM hypervisor |
| `arch/x86/kernel/process_64.c` | guest 侧进程/线程路径适配 |
| `arch/x86/Kconfig` | `config PVM_GUEST` |
| `Documentation/arch/x86/x86_64/mm.rst:160-161` | **在树权威说明**：KASAN shadow 区被 PVM hypervisor 占用（见 `host-environment.md` §3.1） |
| `entry/entry_64*.S`、`entry/calling.h`、`asm/switcher.h`、`asm/kvm-x86-ops.h`、`uapi/asm/pvm_para.h` | switcher 与 ABI |

所以说"9 个文件"时**必须带上范围限定**，否则严重低估改动面。

**而且字面 grep 会漏钩子**：新增的 2 个 op 在通用侧的调用点不含字符串 "pvm"——
`static_call(kvm_x86_disallowed_va)`（PVM 树 `mmu/paging_tmpl.h:340`，
上表只统计到 `:677` 那一处）、
`kvm_x86_call(vcpu_gpc_refresh)`（`x86.c:10879`）与
`if (old && kvm_x86_ops.vcpu_gpc_refresh)`（`x86.c:13238`）。

**诚实的结论**：PVM **不是**纯粹的 drop-in vendor 模块。
它复用 shadow MMU，而 shadow MMU 此前没有"影子表里还要装宿主半区"的需求，
所以必须改通用 MMU。**写文档时不要说成"PVM 完全不改通用代码"。**

→ 下一链：既然不需要 VMXON，"启用虚拟化"这一步在做什么？（A2）

---

## A2｜没有 VMXON，怎么"启用虚拟化"？

### Q2.1 入口：`enable_virtualization_cpu` 这个 op 在 PVM 里做什么？

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:2917 */
static int pvm_enable_virtualization_cpu(void)
{
	pvm_asid_data_init();
	return 0;
}
```

只初始化 per-CPU ASID 分配器（`:2906-2915`），末尾 `__pvm_hwtlb_flush_all()`。
`disable_virtualization_cpu` 与 `check_processor_compat` 都是 `/* Nothing to do */`
（`:2923-2932`）。**没有 VMXON，没有 VMCS 分配，没有 IA32_FEATURE_CONTROL 检查。**

### Q2.2 引申：那能力检查挪到哪去了？

挪到**模块加载**路径，两道关卡：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:3303（pvm_init 内，逐字摘录） */
	r = hardware_cap_check();
	if (r)
		return r;

	r = host_mmu_init();
	if (r)
		return r;

	is_intel = boot_cpu_data.x86_vendor == X86_VENDOR_INTEL;
	enable_pmu = false;

	r = kvm_x86_vendor_init(&pvm_init_ops);
```

两道关卡分别是 `hardware_cap_check()`（`:3260`，CPU 特性门）与
`host_mmu_init()`（`host_mmu.c:104`，地址空间门）。

`hardware_cap_check()`（`:3260-3297`）的六道门：

| 门 | 判断 | 失败返回 |
|---|---|---|
| KPTI **必须关** | `boot_cpu_has(X86_FEATURE_PTI)` → 拒绝 | `-EOPNOTSUPP`（`:3271-3274`） |
| FRED **必须关** | `boot_cpu_has(X86_FEATURE_FRED)` → 拒绝 | `-EOPNOTSUPP`（`:3275-3278`） |
| FSGSBASE 必须有 | `!boot_cpu_has(X86_FEATURE_FSGSBASE)` | `-EOPNOTSUPP`（`:3279-3282`） |
| RDTSCP 必须有 | guest vDSO 的 getcpu 需要 | `-EOPNOTSUPP`（`:3283-3286`） |
| CMPXCHG16B 必须有 | guest 需要 | `-EOPNOTSUPP`（`:3287-3290`） |
| CPUID faulting **条件性** | 仅当 `enable_cpuid_intercept` 为真才要求 | `-EOPNOTSUPP`（`:3291-3294`） |

**关键细节（容易记错）**：`enable_cpuid_intercept` 默认 **0**：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:35 */
static bool __read_mostly enable_cpuid_intercept = 0;
module_param_named(cpuid_intercept, enable_cpuid_intercept, bool, 0444);
```

权限 `0444` ⇒ **只能加载时设定，运行时不可改**（参数口径见
[`../phase10-performance/parameters.md`](../phase10-performance/parameters.md)）。
所以默认情况下 CPUID faulting **不是**硬性要求。

### Q2.3 反事实：如果把 KPTI 那道门去掉，强行加载会怎样？

源码给了直接答案。`hardware_cap_check()` 的注释指向 switcher 的 CR3 切换宏：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:3267 */
	/*
	 * switcher can't be used when KPTI. See the comments above
	 * SWITCHER_SAVE_AND_SWITCH_TO_HOST_CR3
	 */
```

而 `host_mmu_init()` 里对 PTI 是**有处理**的（`host_mmu.c:111-114`：
有 PTI 时取 `kernel_to_user_pgdp()` 而非 `active_mm->pgd`）。
→ **注意这个不一致**：`host_mmu.c` 准备了 PTI 分支，但 `pvm_init` 在更早就拒绝了 PTI。
准确说法是"**当前版本不支持宿主 KPTI**"，而不是"PVM 原理上与 KPTI 互斥"。
（登记在 `corrections.md` 待核实项。）

### Q2.4 再引申：`hardware_setup()` 里还偷偷关了什么？

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:3059 */
static __init int hardware_setup(void)
{
	struct desc_ptr dt;

	store_idt(&dt);
	host_idt_base = dt.address;

	pvm_setup_user_return_msrs();
	pvm_set_cpu_caps();

	kvm_configure_mmu(false, 0, 0, 0);

	enable_apicv = 0;

	return 0;
}
```

三件事，每件都关掉本课程一整章的机制：

1. `store_idt()` 记下**宿主 IDT 基址** → A7 的 `handle_exit_irqoff` 要用它。
2. `kvm_configure_mmu(false, …)` → `tdp_enabled=false` ⇒ **phase2 的 TDP MMU 全线不执行**。
3. `enable_apicv = 0` → **phase5 的 APICv/PI 全线不执行**。

加上 `pvm_init` 里的 `enable_pmu = false`（`:3312`）与 `dummy_pmu_ops`（`:3121`），
**PMU 虚拟化也没有**。`enable_apicv` 的通用层默认值是 `true`
（6.12.93 `arch/x86/kvm/x86.c:229`；PVM 树同变量在 `:230`——又一处跨树行号漂移），
被 PVM 在 vendor 初始化时**强制改写**。

> **观测口径提醒（三个参数的归属各不相同，别一概而论）**：
>
> | 变量 | 模块参数注册处（6.12.93） | sysfs 路径 | PVM 下 |
> |---|---|---|---|
> | `enable_pmu` | `arch/x86/kvm/x86.c:191`，`0444` | `/sys/module/kvm/parameters/enable_pmu` | 参数**存在**，但变量被 `pvm.c:3312` 覆盖为 false |
> | `tdp_mmu` | `arch/x86/kvm/mmu/mmu.c:112`（`module_param_named(tdp_mmu, tdp_mmu_enabled,…)`），`0444` | `/sys/module/kvm/parameters/tdp_mmu` | 参数**存在**，但 `kvm_configure_mmu(false,…)` 覆盖 |
> | `enable_apicv` | **`arch/x86/kvm/vmx/vmx.c:114`**（属 **kvm_intel**），`0444` | `/sys/module/**kvm_intel**/parameters/enable_apicv` | 不加载 kvm_intel ⇒ 该文件**不存在** |
>
> 三者都是 `0444`（只能加载时设、运行时不可改）。
> 所以准确说法是"**参数存在但被 vendor 覆盖**"（前两个）与"**参数根本不注册**"（第三个），
> **不是**笼统的"不是模块参数能调的"。参数口径唯一来源仍是
> [`../phase10-performance/parameters.md`](../phase10-performance/parameters.md)。

### Q2.5 链尾：为什么地址空间门（`host_mmu_init`）比 CPU 特性门更微妙？

因为它要求宿主**放弃 KASLR**，而理由要从"guest 窗口放在哪"推导。
→ 完整推导见 [`host-environment.md`](host-environment.md)。
→ 下一链先看没有 VMCS 时寄存器存哪（A3）。

---

## A3｜没有 VMCS，guest 寄存器存在哪？

### Q3.1 入口：VMX 用 VMCS 存 guest 状态，PVM 用什么？

三处，都是**普通内存**：

| 内容 | 载体 | 位置 |
|---|---|---|
| 通用寄存器 / RIP / RFLAGS / 硬件 CS·SS | `vcpu->arch.regs[]` + `vcpu_pvm` | `pvm.h:91-158` |
| 进出 guest 的**交换区** | **宿主 sp0 栈上的 `struct pt_regs`** | `pvm.c:2606`、`:2575` |
| 直切控制（CR3 / 标志 / PVCS 指针） | `struct tss_extra`（per-CPU） | `asm/switcher.h:73-108` |

### Q3.2 引申：为什么借用 `tss_struct` 的空间？

头文件注释解释得很清楚：

```c
/* 来源: arch/x86/include/asm/switcher.h:63 */
/*
 * Extra per CPU control structure lives in the struct tss_struct.
 *
 * The page-size-aligned struct tss_struct has enough room to accommodate
 * this extra data without increasing its size.
 *
 * The extra data is also in the first page of struct tss_struct whose
 * read-write mapping (percpu cpu_tss_rw) is in the KPTI's user pagetable,
 * so that it can even be accessible via cpu_tss_rw in the entry code.
 */
```

两个理由：**页对齐结构里有空闲空间**（不增大尺寸）、
**这块内存已经在 entry code 能访问的映射里**。
→ 这是"复用既有 entry 基础设施"而不是"另造一套"的设计取向。

### Q3.3 再引申：guest 寄存器怎么交给硬件？

不是写 VMCS 字段，而是**摆成 x86 中断/系统调用入口的标准栈帧**：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:2606（pvm_vcpu_run_noinstr 内） */
	struct pt_regs *sp0_regs = (struct pt_regs *)this_cpu_read(cpu_tss_rw.x86_tss.sp0) - 1;
	...
	// Load guest registers into the host sp0 stack for switcher.
	load_regs(vcpu, sp0_regs);
```

`load_regs()`（`:2575-2600`）把 16 个 GPR + RIP + RFLAGS + CS/SS 填进这个 `pt_regs`，
其中 RFLAGS 做了掩码与强制置位：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:2581 */
	guest->flags = (pvm->rflags & SWITCH_ENTER_EFLAGS_ALLOWED) | SWITCH_ENTER_EFLAGS_FIXED;
```

`SWITCH_ENTER_EFLAGS_FIXED = (X86_EFLAGS_FIXED | X86_EFLAGS_IF)`（`switcher.h:55`）
→ **底层 IF 恒为 1**，与 spec:28-30 的"Underlying RFLAGS … IF=1"一致。
guest 的 IF 是**虚拟的**，存在 PVCS 里（→ A6）。

### Q3.4 反事实：如果不复用 `pt_regs`，自己定义一个交换结构会怎样？

那 switcher 汇编就得自己写一套保存/恢复序列，而**宿主的中断入口本来就要用 `pt_regs`**。
guest 在 CPL=3 跑，宿主收到的每个异常/中断都会按 x86 原生规则往栈上压出 `pt_regs`。
复用同一布局，意味着 **guest 退出的那条路径与宿主普通中断入口共用同一套代码**
（`arch/x86/entry/entry_64_switcher.S`、`entry_64_pvm.S`）。
自定义结构等于把这套代码复制一遍并维护两份。

### Q3.5 链尾：退出原因也从 `pt_regs` 里带出来？

是。`orig_ax` 这个字段（正常 syscall 入口用来存 syscall 号）被复用来携带退出信息：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:2632 */
	pvm->exit_vector = (ret_regs->orig_ax >> 32);
	pvm->exit_error_code = (u32)ret_regs->orig_ax;
```

进入时 `guest->orig_ax = -1`（`:2584`）。→ A7 会讲这个 `exit_vector` 怎么变成 trace 里的 reason。
→ 下一链：guest 用户态↔内核态切换也要 exit 吗？（A4）

---

## A4｜guest 的模式切换也要 VM-Exit 吗？

### Q4.1 入口：guest 从用户态进内核态，PVM 要退出到 hypervisor 吗？

**不一定。** PVM 有"**直切**"（direct switching）：在 switcher 里就地完成，不回 hypervisor。
控制结构是 per-CPU 的 `tss_extra`：

```c
/* 来源: arch/x86/include/asm/switcher.h:89 */
	unsigned long switch_flags ____cacheline_aligned;
	/*
	 * Guest supervisor mode hardware CR3 for direct switching of guest
	 * user mode syscall.
	 */
	unsigned long smod_cr3;
	/*
	 * Guest user mode hardware CR3 for direct switching of guest ERETU
	 * synthetic instruction.
	 */
	unsigned long umod_cr3;
```

### Q4.2 引申：两个 CR3 从哪来？

`pvm_set_host_cr3_for_guest()`（`pvm.c:698-739`）一次准备三个 CR3：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:724 */
	this_cpu_write(cpu_tss_rw.tss_ex.enter_cr3, hw_cr3);

	if (is_smod(pvm)) {
		this_cpu_write(cpu_tss_rw.tss_ex.smod_cr3, hw_cr3);
		this_cpu_write(cpu_tss_rw.tss_ex.umod_cr3, switch_hw_cr3);
	} else {
		this_cpu_write(cpu_tss_rw.tss_ex.umod_cr3, hw_cr3);
		this_cpu_write(cpu_tss_rw.tss_ex.smod_cr3, switch_hw_cr3);
	}

	if (switch_hw_cr3 != INVALID_PAGE)
		pvm->switch_flags &= ~SWITCH_FLAGS_NO_DS_CR3;
	else
		pvm->switch_flags |= SWITCH_FLAGS_NO_DS_CR3;
```

"另一个模式"的 root 由 `get_switch_hw_cr3()`（`:680-696`）在 `prev_roots[]` 里找：
把 `root_role.access ^= ACC_USER_MASK` 得到对侧角色，用 `is_root_usable()` 匹配。
**找不到就返回 `INVALID_PAGE`，并置 `SWITCH_FLAGS_NO_DS_CR3` 禁用直切。**
→ 这正好印证 A1/Q1.5 的"两套影子 root"：直切的前提是**两套都已建好**。

### Q4.3 再引申：还有哪些情况必须禁用直切？

`switch_flags` 的位分配（`switcher.h:24-43` + `pvm.h:19-23`）：

| 位 | 含义 | 谁设置 |
|---|---|---|
| 0 / 1 | `SMOD` / `UMOD`：当前模式（两个"奇偶位"便于快速判断） | `pvm_switch_flags_toggle_mod()`（`pvm.c:53`） |
| 2 | `NO_DS_CR3`：对侧 CR3 没准备好 | `pvm.c:736-738` |
| 8 | `IRQ_WIN`：有中断窗口请求，不能直切到开中断的上下文 | `enable_irq_window()`（`pvm.c:1645`） |
| 9 | `SINGLE_STEP`：`KVM_GUESTDBG_SINGLESTEP` | `update_exception_bitmap()`（`pvm.c:1401-1404`） |
| 10 | `PVCS_INVALID`：PVCS 的 GPC 无效 | `pvm.h:21-23` |

判定规则很巧（`switcher.h:42-43`）：

```c
#define SWITCH_FLAGS_NO_DS_TO_SMOD		(~SWITCH_FLAGS_UMOD)
#define SWITCH_FLAGS_NO_DS_TO_UMOD		(~SWITCH_FLAGS_SMOD)
```

即"**除对侧模式位以外的任何位被置上，就不许直切**"——一次按位与即可判定，
不用逐个检查。这是为什么模式用**两个**位而不是一个布尔：
让"目标模式位"成为唯一允许保留的位。

### Q4.4 反事实：如果没有直切，每次 guest syscall 都退出到 hypervisor 会怎样？

那就变成"guest 每次系统调用 = 2 次 VM-Exit + 2 次 VM-Entry"。
对系统调用密集的容器负载，这个开销会吃掉 PVM 相对 TCG 的全部优势。
→ **直切是 PVM 的性能生死线，不是可选优化。**
（**注意**：这是机制推断，属 C 级；没有实测数字，见 README §性能与测量。）

### Q4.5 链尾：这和 Posted Interrupts 的"零 VM-Exit"是一回事吗？

**不是，机理相反**：

| | Posted Interrupts（phase5） | PVM 直切 |
|---|---|---|
| 谁绕过了谁 | **硬件**绕过软件（KVM 代码不执行） | **软件**自己短路（switcher 汇编里看得见） |
| 在源码里可见吗 | **看不见**（AGENTS.md 核心原则 / #6） | 看得见（`pvm.c:698-739` + `entry_64_switcher.S`） |
| 触发者 | 设备 MSI → IOMMU IRTE → PI Descriptor | guest 的 SYSCALL / ERETU 合成指令 |

→ 下一链：影子页表回来了，`load_mmu_pgd` 还干什么？（A5）

---

## A5｜影子页表回来了，MMU 那套 op 怎么用？

### Q5.1 入口：VMX 的 `load_mmu_pgd` 写 EPTP，PVM 写什么？

**几乎什么都不写**——见 [`pvm-vs-vmx.md`](pvm-vs-vmx.md) §3.3 的完整代码与
"为什么不能删掉它"（dummy root 会让 switcher 在宿主代码里缺页）。
真正的 CR3 装载在 `tss_ex.enter_cr3`（A4）。

### Q5.2 引申：guest 改 CR3（切进程）走什么路径？

**hypercall**，不是 MOV CR3 退出：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:1812 */
static int handle_hc_load_pagetables(struct kvm_vcpu *vcpu, unsigned long flags,
				     unsigned long pgd)
{
	unsigned long cr4 = vcpu->arch.cr4;

	if (!(flags & PVM_LOAD_PGTBL_FLAGS_LA57))
		cr4 &= ~X86_CR4_LA57;
	else if (guest_cpuid_has(vcpu, X86_FEATURE_LA57))
		cr4 |= X86_CR4_LA57;

	if (cr4 != vcpu->arch.cr4) {
		vcpu->arch.cr4 = cr4;
		kvm_mmu_reset_context(vcpu);
		kvm_make_request(KVM_REQ_TLB_FLUSH_GUEST, vcpu);
	}

	kvm_mmu_new_pgd(vcpu, pgd);
	vcpu->arch.cr3 = pgd;

	if (flags & PVM_LOAD_PGTBL_FLAGS_TLB)
		pvm_flush_tlb_guest_current(vcpu);

	return 1;
}
```

注意它**顺带切换 4/5 级分页**（`flags` bit1）。`pvm_set_cpu_caps()` 的注释解释了为什么：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:3016 */
	/*
	 * Unlike VMX/SVM which can switches paging mode atomically, PVM
	 * implements guest LA57 through host LA57 shadow paging.
	 * ...
	 */
	if (!pgtable_l5_enabled() || pml5_index_start == 0x1ff)
		kvm_cpu_cap_clear(X86_FEATURE_LA57);
```

→ **guest 的 5 级分页依赖宿主的 5 级分页**。VMX 下 guest 分页模式与宿主无关（EPT 独立），
PVM 下两者绑定。这是"影子页表"路线的又一个连带约束。

### Q5.3 再引申：TLB 失效怎么做？没有 INVEPT/INVVPID 了

三个 op 全部落到 **INVPCID**（`pvm.c:610-678`）：

| op | PVM 实现 | 手段 |
|---|---|---|
| `flush_tlb_all` / `flush_tlb_guest` | `pvm_flush_hwtlb()` | 只把 `asid_generation` 置 `PVM_ASID_GEN_RESERVED`（**惰性**） |
| `flush_tlb_current` | `pvm_flush_hwtlb_current()` | `invpcid_flush_single_context()`，**u/s 两个 PCID 都刷**（`:638-639`） |
| `flush_tlb_gva` | `pvm_flush_hwtlb_gva()` | `invpcid_flush_one()`，遍历 `prev_roots[]`（`:665-675`） |

两个值得注意的保守设计：

1. **没有 INVPCID 就退化为全刷**（`:626-629`、`:653-656`）。
2. **ASID 不"干净"就什么都不做**（`:632-635`、`:659-662`）——因为该 vCPU 的
   ASID 已失效，下次进入会重新分配并全刷，此时精确失效是多余且不安全的。

`flush_tlb_current` 要刷**两个** PCID（`pcid` 与 `pcid ^ PVM_GUEST_PTI_PCID_MASK`），
因为同一个 guest CR3 对应 u/s 两套影子表（A1/Q1.5、`pvm-vs-vmx.md` §3.2）。

### Q5.4 反事实：如果 `flush_tlb_current` 只刷当前模式那一个 PCID 会怎样？

另一个模式的影子表对应的 TLB 条目会**留着旧翻译**。guest 下次直切到该模式时
就会用到过期映射——典型表现是 guest 进程切换后读到上一个进程的内存，
或内核改了页表却看不到效果。**这类 bug 不会立刻崩，会静默错**，
所以"两个都刷"是不可简化的。

### Q5.5 链尾：guest 的页表改动怎么被 hypervisor 感知？

走通用 shadow MMU 的写保护 / 同步机制（`KVM_REQ_MMU_SYNC`，见 `pvm.c:1794`），
以及 `paging_tmpl.h:677` 上新增的 `validate_pvm_indirect_access()` 钩子。
→ 这部分与 phase2 的影子页表原理同源，PVM 特有部分见 `mmu/mmu.c:2499-2520`。
→ 下一链：没有 IDT，中断怎么进 guest？（A6）

---

## A6｜没有 IDT/TSS，事件怎么送进 guest？

### Q6.1 入口：guest 的 IDT 被忽略了，异常/中断送到哪？

送进一个**guest 内存里的结构** PVCS（`struct pvm_vcpu_struct`，spec:192-207），
入口地址来自 MSR：

| MSR | 值 | 用途 |
|---|---|---|
| `MSR_PVM_VCPU_STRUCT` | `0x4b564df1` | PVCS 的 guest 物理地址 |
| `MSR_PVM_EVENT_ENTRY` | `0x4b564df4` | user 事件入口；**+512** = supervisor 事件入口 |
| `MSR_PVM_RETU_RIP` | `0x4b564df5` | ERETU 合成指令所在地址 |
| `MSR_PVM_LINEAR_ADDRESS_RANGE` | `0x4b564df0` | guest 允许的地址窗口（→ `host-environment.md`） |

（数值来源：`arch/x86/include/uapi/asm/pvm_para.h:32-37`；
PVM MSR 区间 `0x4b564df0`–`0x4b564dff`，刻意避开 KVM 的 `0x4b564d00` 段。）

spec:655-656 明确：**不切栈**，`RSP` 不变。

### Q6.2 引申：hypervisor 怎么访问这个 guest 结构？

用 **GPC**（`gfn_to_pfn_cache`）——与 kvmclock 同一套通用机制（phase0/phase8）：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:1407 */
static struct pvm_vcpu_struct *pvm_get_vcpu_struct(struct vcpu_pvm *pvm)
{
	struct gfn_to_pfn_cache *gpc = &pvm->pvcs_gpc;

	read_lock_irq(&gpc->lock);
	while (!kvm_gpc_check(gpc, PAGE_SIZE)) {
		read_unlock_irq(&gpc->lock);

		if (kvm_gpc_refresh(gpc, PAGE_SIZE))
			return NULL;

		read_lock_irq(&gpc->lock);
	}

	return (struct pvm_vcpu_struct *)(gpc->khva);
}
```

**并发纪律**（源码注释直接点明两个坑）：

- `pvm_put_vcpu_struct()` 上方（`:1424-1427`）：必须持 `kvm->srcu`，
  因为 memslot 更新会在**不持 `gpc->lock`** 的情况下释放 slot 对象。
- `pvm_event_flags_update()` 内（`:1462-1465`）：`KVM_SET_REGS` 路径**不带 srcu**，
  所以这里要自己 `srcu_read_lock()`。

→ 这是 phase0 SRCU/锁章节的一个真实用例：**guest 结构缓存的生命周期由 memslot 决定**。

### Q6.3 再引申：guest 开关中断为什么不 exit？

因为 IF 是 PVCS 里的一个**内存位**：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:2765（pvm_vcpu_run 内） */
		pvm->rflags &= ~X86_EFLAGS_IF;
		static_assert(PVM_EVENT_FLAGS_IF == X86_EFLAGS_IF);
		if (likely(pvm->msr_vcpu_struct))
			pvm->rflags |= X86_EFLAGS_IF & pvcs->event_flags;
```

`PVM_EVENT_FLAGS_IF_BIT = 9`（`uapi/asm/pvm_para.h:68`），与 `X86_EFLAGS_IF` 同位——
`static_assert` 把这个巧合钉成了契约。
guest 改 IF = 改内存，**零 exit**；hypervisor 在每次 run 前后读回。

**代价**：hypervisor 注入失败时不能像 VMX 那样"开窗口等硬件通知"，
只能置 `IP` 位（`PVM_EVENT_FLAGS_IP_BIT = 8`）让 guest **主动**发
`PVM_HC_IRQ_WIN` hypercall（spec:223-230、`pvm.c:1643-1647`、`:1771-1779`）。

### Q6.4 反事实：为什么 `cancel_injection` 必须是 no-op？

见 [`pvm-vs-vmx.md`](pvm-vs-vmx.md) §5.2 的源码与注释：PVM 的注入是**就地完成**的，
事件已经写进 PVCS 并改了 RIP，**没有"待生效"的中间态可撤销**。
若强行实现一个"撤销"，就得回滚 PVCS 的多个字段并恢复 RIP/RFLAGS——
而 guest 可能已经跑过若干条指令，回滚不安全。
→ **VMX 的可撤销性来自"注入被硬件推迟到 VM-Entry"这个特性；PVM 没有它。**

### Q6.5 链尾：PVCS 是 guest 内存，脏页跟踪怎么办？

没有 PML（A1 缺失集），所以**软件标记**：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:2781 */
	if (pvm->msr_vcpu_struct)
		mark_page_dirty_in_slot(vcpu->kvm, pvm->pvcs_gpc.memslot,
					pvm->pvcs_gpc.gpa >> PAGE_SHIFT);
```

上方注释还记录了一个真实修过的坑：PVCS 注销后 `pvcs_gpc.memslot` 不再重绑，
而 memslot 更新可能已释放它 → 所以必须用 `msr_vcpu_struct` 做门。
→ 与 phase2 的 PML 硬件脏页跟踪形成对照。
→ 下一链：这些退出在 trace 里长什么样？（A7）

---

## A7｜同一个 `kvm:kvm_exit`，怎么区分三个后端？

### Q7.1 入口：PVM 复用 `kvm:kvm_exit` 吗？

复用，而且**就在 `pvm_vcpu_run()` 里**：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:2732 与 :2785 */
	trace_kvm_entry(vcpu, force_immediate_exit);
	...
	trace_kvm_exit(vcpu, KVM_ISA_PVM);
```

`KVM_ISA_PVM` 是新增的第三个取值：

```c
/* 来源: arch/x86/kvm/trace.h:288 */
#define KVM_ISA_VMX   1
#define KVM_ISA_SVM   2
#define KVM_ISA_PVM   3
```

### Q7.2 引申：`exit_reason` 字段的语义变了吗？

变了。同一个宏按 `isa` 选符号表：

```c
/* 来源: arch/x86/kvm/trace.h:292 */
#define kvm_print_exit_reason(exit_reason, isa)				\
	(isa == KVM_ISA_VMX) ?						\
	__print_symbolic(exit_reason & 0xffff, VMX_EXIT_REASONS) :	\
	((isa == KVM_ISA_SVM) ?						\
	__print_symbolic(exit_reason, SVM_EXIT_REASONS) :		\
	__print_symbolic(exit_reason, PVM_EXIT_REASONS)),		\
	...
```

**注意 VMX 分支有 `& 0xffff` 掩码，PVM 分支没有**——因为 PVM 的合成原因**就在高位**。

`PVM_EXIT_REASONS`（`pvm.h:35-59`）= 18 个异常向量名 + 6 个合成原因。
合成原因的数值（`pvm.h:28-33`，`PVM_EXIT_REASONS_SHIFT = 16`）：

| reason | 表达式 | 数值 | trace 符号 |
|---|---|---|---|
| SYSCALL | `1UL << 16` | 65536 | `SYSCALL` |
| HYPERCALL | `2UL << 16` | 131072 | `HYPERCALL` |
| ERETU | `3UL << 16` | 196608 | `ERETU` |
| INTERRUPT | `4UL << 16` | 262144 | `INTERRUPT` |
| INT80 | `5UL << 16` | 327680 | `INT80` |
| FAILED_VMENTRY | `SWITCH_EXIT_REASONS_FAILED_VMETNRY` | **1025** | `FAILED_VMENTRY` |

**两个坑**：

1. `FAILED_VMENTRY` **不走** `<<16` 规则，它是 `switcher.h:9` 的 **1025**
   （`PVM_FAILED_VMENTRY_VECTOR = SWITCH_EXIT_REASONS_FAILED_VMETNRY`，`pvm.h:26`）。
   而 `PVM_SYSCALL_VECTOR = SWITCH_EXIT_REASONS_SYSCALL = 1024`（`switcher.h:8`）
   是**内部** exit_vector，与上报的 `PVM_EXIT_REASONS_SYSCALL`（65536）**不是一回事**。
2. 拼写：宏名里是 `VMETNRY`（源码里的 typo），grep 时别写成 `VMENTRY`。

### Q7.3 再引申：内部 vector 怎么映射成上报 reason？

`pvm_get_exit_info()`（`pvm.c:2397-2423`）做转换，`pvm_handle_exit()`（`:2353`）按区间分派：

| 内部 `exit_vector` | 分派 | 上报 reason |
|---|---|---|
| `1024`（SYSCALL） | `handle_exit_syscall()` | 按模式与 RIP 三分：ERETU / HYPERCALL / SYSCALL |
| `0 .. FIRST_EXTERNAL_VECTOR-1` | `handle_exit_exception()` | 原向量号（如 `14` = #PF） |
| `0x80`（IA32_SYSCALL_VECTOR） | `do_pvm_event()` | `INT80` |
| `FIRST_EXTERNAL_VECTOR .. NR_VECTORS-1` | `handle_exit_external_interrupt()` | `INTERRUPT` |
| `1025` | `handle_exit_failed_vmentry()` | `FAILED_VMENTRY` |

ERETU 与 HYPERCALL 的区分**靠 RIP 相等**（`:2388`）——见
[`pvm-vs-vmx.md`](pvm-vs-vmx.md) §7.2 的合成指令。

### Q7.4 反事实：如果按 `reason=[0-9]` 去 grep PVM 的 trace 文本会怎样？

**永远抓不到——但理由要写对。** `TP_printk` 的格式是 `"reason %s"`
（**空格，不是等号**，`trace.h:330`），所以 `reason=[0-9]` 这种 grep
在**任何**后端都零命中，与是否符号名无关。AGENTS.md 性能硬约束 #3 因此成立。

**但"文本一定是符号名"不成立**：`PVM_EXIT_REASONS` 只列了 18 个向量，
**不含 `NP_VECTOR`(11)** 等；`__print_symbolic` 无匹配时走
`trace_seq_printf(p, "0x%lx", val)`（6.12.93 `kernel/trace/trace_output.c:119`，
函数 `trace_print_symbols_seq()` @ `:102-122`）⇒ #NP 退出渲染成 `0xb`。
→ `practice/ex3` P5c/P5d 对这两点分别取证。
要数字必须在 BPF 里读 `args->exit_reason`，并同时读 `args->isa` 才能正确翻译。

> 字段与译名链路的唯一来源仍是
> [`../phase11-debugging/annotations.md`](../phase11-debugging/annotations.md) **§1**
> （"入口与退出事件"，其中"trace 文本里的 reason 是数字还是符号名"一问）；
> 该文件**没有 §1.1 这样的子编号**，别照旧写法引用。
> 本节只补 `isa=3` 这一分支（**仅 PVM 树有**，6.12.93 只有 VMX=1/SVM=2）。
> 6.12.93 **没有** `exit_reason_full` 字段，PVM 树也没有。

### Q7.5 链尾：外部中断退出后怎么处理？和 PI 的旁路情况像吗？

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:2425 */
static void pvm_handle_exit_irqoff(struct kvm_vcpu *vcpu)
{
	struct vcpu_pvm *pvm = to_pvm(vcpu);
	u32 vector = pvm->exit_vector;
	gate_desc *desc = (gate_desc *)host_idt_base + vector;

	if (vector >= FIRST_EXTERNAL_VECTOR && vector < NR_VECTORS &&
	    vector != IA32_SYSCALL_VECTOR)
		kvm_do_interrupt_irqoff(vcpu, vector, gate_offset(desc));
	else if (vector == MC_VECTOR)
		kvm_machine_check();
}
```

用 A2 里 `store_idt()` 记下的**宿主 IDT** 取门偏移，直接调宿主 ISR。
形态上类似 phase5 讲的 `handle_external_interrupt_irqoff`，但**语义完全不同**：
VMX 下那条路径只处理 PI 的**旁路情况**（正常 PI 路径根本不 exit，AGENTS.md #6）；
PVM 下**每一个**外部中断都走这里，因为没有 PI。

→ 观测实验：`practice/ex3-trace-isa.sh`。
→ 工程交付：[`vmm-integration.md`](vmm-integration.md)。