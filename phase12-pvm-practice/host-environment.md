# PVM 的宿主准入条件：从地址窗口推导出来的一组约束

> **承接**：从 [`annotations.md`](annotations.md) A2 的链尾来——"为什么地址空间门比 CPU 特性门更微妙？"
> **本文回答**：PVM 对宿主的 6+2 项要求分别是什么、在哪判断、**为什么必须这样**。
> **引出**：这些约束怎么变成可交付的工程（`nokaslr` 写进谁的配置）→ [`vmm-integration.md`](vmm-integration.md)。
>
> **版本基线**：PVM = `pvm-612` @ `32a6eea`（Linux 6.12.33）；课程主线 = Linux 6.12.93。
> 「spec」= PVM 树内 `Documentation/virt/kvm/x86/pvm-spec.rst`。

---

## 1. 先给结论表（可当排障清单用）

| # | 要求 | 判断位置 | 不满足的后果 |
|---|---|---|---|
| 1 | **KASLR memory 必须关**（cmdline `nokaslr`） | `host_mmu.c:57-60` ← `:43-49` | `host_mmu_init()` 返回 `-ENOMEM`，模块加载失败 |
| 2 | **CONFIG_KASAN 必须关** | `host_mmu.c:53-56` | 同上 |
| 3 | **KPTI 必须关**（cmdline `nopti`） | `pvm.c:3271-3274` | `-EOPNOTSUPP` |
| 4 | **FRED 必须关** | `pvm.c:3275-3278` | `-EOPNOTSUPP` |
| 5 | FSGSBASE 必须有 | `pvm.c:3279-3282` | `-EOPNOTSUPP` |
| 6 | RDTSCP 必须有 | `pvm.c:3283-3286` | `-EOPNOTSUPP` |
| 7 | CMPXCHG16B 必须有 | `pvm.c:3287-3290` | `-EOPNOTSUPP` |
| 8 | CPUID faulting —— **条件性** | `pvm.c:3291-3294` | 仅当模块参数 `cpuid_intercept=1` 时才要求 |

第 8 项默认不生效：`enable_cpuid_intercept = 0`（`pvm.c:35`，权限 `0444`，加载时才能设）。

> **本机实测结论**（只读，见 `practice/ex1-host-admission.sh`）：
> 第 5/6/7 项满足；**第 3 项不满足**（`/proc/cpuinfo` 有 `pti`）、
> **第 1 项不满足**（`/proc/cmdline` 无 `nokaslr`）。
> ⇒ **本机当前无法加载 PVM**，且这不是配置疏忽，是设计约束。

**对称的一点：guest 侧的 KASLR 也被关掉。** 宿主侧要求 `nokaslr`（本节第 1 项），
guest 侧则由解压器**主动跳过内核重定位**：

```c
/* 来源: arch/x86/boot/compressed/kaslr.c:844（PVM 树 6.12.33） */
	if (IS_ENABLED(CONFIG_PVM_GUEST) && pvm_detected) {
		warn("Skip relocation for PVM guest.");
		return;
	}
```

上方注释说明理由：重定位需要**先探测允许的地址范围**，而那要等进入内核后才做得到，
所以这一步只能跳过。→ 与 §2 的推导同源：**地址窗口先于随机化成立**。

---

## 2. 推导：为什么必须给 guest 划一段"宿主不用"的地址窗口

**合上代码，从约束推一遍**（这是 README 深度自测的"推导测试"）：

1. guest 内核跑在**硬件 CPL=3**（spec:10-11）。它和宿主用的是**同一套 x86 分页机制**，
   没有 EPT 那一层额外的翻译。
2. 宿主内核的高半区映射（direct map / vmalloc / vmemmap / cpu_entry_area）就在页表里。
   如果 guest 能生成落在这些区域的线性地址，它就能访问宿主内存。
3. 没有第二个特权轴可以挡住它 ⇒ **只能从"允许哪些线性地址"下手**。
4. 于是：从上半区切出一段**宿主自己不用**的窗口，只允许 guest 用这段 + 整个下半区。
5. 窗口边界要有**编译期护栏**：`host_mmu.c:67-71` 用 `BUILD_BUG_ON` 校验窗口
   不越过 KASAN shadow 起点、也不碰 `CPU_ENTRY_AREA_BASE`
   ⇒ **窗口的默认边界必须是编译期常量**。
   （**注意**：运行期的地址判定**不在汇编里**，而是 C 函数
   `pvm_guest_allowed_va()`（`pvm.c:158-170`），比较的是**per-vCPU 变量**
   `pvm->l4_range_start/end`、`l5_range_*`（由 `pvm.c:876-879` 设定）；
   经 `disallowed_va` op（`pvm.c:3238`）与 `mmu/paging_tmpl.h:340` 生效。
   switcher 汇编里**没有**地址窗口检查——别把这条说成"汇编硬编码判定"。）
6. 而 KASLR memory 会**随机化宿主各段的基址** ⇒ 固定窗口的安全性无法保证。
   **所以必须关 KASLR。**

规范把这条写成 guest 可见的 ABI（spec:360-399，`MSR_PVM_LINEAR_ADDRESS_RANGE`）：

> Pagetable walking is confined to these legitimate address ranges.
> - the top 2G is not in the range, so the guest supervisor software should be a PIE kernel.

→ **连带结论**：guest 内核必须是 **PIE**（位置无关），因为它不能用最高 2G。
这是"地址窗口"这个设计一路传导到 guest 编译方式的结果。

---

## 3. 窗口选在哪：借用 KASAN 的 shadow 洞

`host_mmu.c:26-32` 定义了**六个**宏（2 个 KASAN shadow 起点 + 4 个窗口边界）：

```c
/* 来源: arch/x86/kvm/pvm/host_mmu.c:26（PVM 树 6.12.33） */
#define PVM_KASAN_L4_SHADOW_START	_AC(0xffffec0000000000, UL)
#define PVM_KASAN_L5_SHADOW_START	_AC(0xffdf000000000000, UL)

#define PVM_GUEST_L4_MAPPING_END	_AC(0xfffffc0000000000, UL)
#define PVM_GUEST_L4_MAPPING_START	(PVM_GUEST_L4_MAPPING_END - DEFAULT_RANGE_L4_SIZE)
#define PVM_GUEST_L5_MAPPING_END	_AC(0xffff000000000000, UL)
#define PVM_GUEST_L5_MAPPING_START	(PVM_GUEST_L5_MAPPING_END - DEFAULT_RANGE_L5_SIZE)
```

`DEFAULT_RANGE_*_SIZE` 来自 `pvm.h:61-67`：`32 * (1UL << 39)` 与 `32 * (1UL << 48)`。
算出的窗口与 **PVM 自己声明的** KASAN shadow 起点一致（`practice/ex1` 会复算）：

| 层级 | 窗口 | 大小 | 与 `PVM_KASAN_*_SHADOW_START` |
|---|---|---|---|
| 4 级（LA48） | `0xffffec0000000000` .. `0xfffffc0000000000` | `0x100000000000` = **16 TiB** | 相等 |
| 5 级（LA57） | `0xffdf000000000000` .. `0xffff000000000000` | `0x20000000000000` = **8192 TiB** | 相等 |

**4 级下结论可以更强：窗口就是整个 KASAN shadow 区，两个端点都吻合。**
按上游宏实算（依据见下方 §3.1）：

| 层级 | 上游 `KASAN_SHADOW_START` | 上游 `KASAN_SHADOW_END` | PVM 窗口 | 关系 |
|---|---|---|---|---|
| 4 级 | `0xffffec0000000000` | `0xfffffc0000000000` | 同左 | **完全重合** |
| 5 级 | `0xffdffc0000000000` | `0xfffffc0000000000` | `0xffdf000000000000`..`0xffff000000000000` | 不重合 |

> **上面第一张表是自洽性检查**：`PVM_KASAN_*_SHADOW_START` 是 PVM 自己写的常量
> （`host_mmu.c:26-27`），"窗口 == 该常量"只验证 PVM 内部一致。
> **第二张表才是与上游宏的独立对照**，实算依据：
> `KASAN_SHADOW_START = KASAN_SHADOW_OFFSET + ((-1UL << __VIRTUAL_MASK_SHIFT) >> 3)`、
> `KASAN_SHADOW_END = START + (1ULL << (__VIRTUAL_MASK_SHIFT - 3))`
> （6.12.93 `arch/x86/include/asm/kasan.h:15-24`，`KASAN_SHADOW_SCALE_SHIFT=3` @ `:7`；
> `__VIRTUAL_MASK_SHIFT = pgtable_l5_enabled() ? 56 : 47` @ `page_64_types.h:57`；
> `CONFIG_KASAN_SHADOW_OFFSET` 默认 `0xdffffc0000000000` @ `arch/x86/Kconfig:395`）。
>
> 注意 `(-1UL << 47)` 就是 `0xffff800000000000`（内核地址空间起点），
> 所以 `KASAN_SHADOW_START` **等于** `shadow(内核地址空间起点)`——
> 这两种说法是同一个数，不是两个不同的量。
>
> 5 级下 PVM 为何取 `0xffdf000000000000`（而非上游 START），本章**未核实**
> （登记 `corrections.md` W9）。**不要**笼统写成"等于 KASAN shadow 起点"。

对应的 PGD/PML5 索引（`host_mmu.c:73-82`，`__PT_INDEX(addr, 4/5, 9)`）：

| 变量 | 值 |
|---|---|
| `pml4_index_start` | 472（`0x1d8`） |
| `pml4_index_end` | 504（`0x1f8`） |
| `pml5_index_start` | 479（`0x1df`） |
| `pml5_index_end` | 511（`0x1ff`） |
| 未开 LA57 时 | `pml5_index_start = pml5_index_end = 0x1ff`（`:80-81`） |

### 3.1 为什么借 KASAN 的洞？在树文档已权威说明

**最强证据不是注释，而是 PVM 分支改过的架构文档**
（`Documentation/arch/x86/x86_64/mm.rst:160-161`，PVM 树 6.12.33）：

> Note that if the PVM hypervisor is enabled, the KASAN shadow area is used by
> the PVM hypervisor, so be very careful when changing anything here.

同一段落上方 `:156-158` 还独立佐证了 KASAN↔KASLR 的关系：

> Be very careful vs. KASLR when changing anything here. The KASLR address
> range must not overlap with anything except the KASAN shadow area, which is
> correct as KASAN disables KASLR.

→ **"KASAN shadow 区被 PVM 占用"是写进架构文档的约定**，不是实现细节；
这也解释了为什么 4 级下窗口与整个 shadow 区完全重合（§3 第二张表）。

PVM 自己的代码注释与之一致：

```c
/* 来源: arch/x86/kvm/pvm/host_mmu.c:62 */
	/*
	 * Use the fixed x86 KASAN shadow hole as the PVM guest address window.
	 * KASAN disables KASLR because its shadow mappings rely on PGD
	 * alignment, and the same property makes the range suitable for PVM.
	 */
```

**这条注释可以在课程主线里独立验证**——不是 PVM 作者的说法而已：

```c
/* 来源: arch/x86/include/asm/setup.h:86（Linux 6.12.93） */
/*
 * Apply no randomization if KASLR was disabled at boot or if KASAN
 * is enabled. KASAN shadow mappings rely on regions being PGD aligned.
 */
static inline bool kaslr_memory_enabled(void)
{
	return kaslr_enabled() && !IS_ENABLED(CONFIG_KASAN);
}
```

→ **"KASAN 会关掉 KASLR memory"是上游事实**（6.12.93 `setup.h:90-93`）。
PVM 需要的正是同一个性质：**布局固定、PGD 对齐**。

**但注意这里的张力**：PVM **自己不支持 KASAN**（`host_mmu.c:53-56` 直接拒绝）。
所以它不能靠"打开 KASAN 来顺便关掉 KASLR"，只能**借地址范围、并自己要求 `nokaslr`**。
这是一个很容易读错的地方：借的是**地址洞**，不是 KASAN 功能。

### 3.2 编译期护栏

```c
/* 来源: arch/x86/kvm/pvm/host_mmu.c:67 */
	BUILD_BUG_ON(PVM_GUEST_L4_MAPPING_START < PVM_KASAN_L4_SHADOW_START);
	BUILD_BUG_ON(PVM_GUEST_L5_MAPPING_START < PVM_KASAN_L5_SHADOW_START);
	BUILD_BUG_ON(PVM_GUEST_L4_MAPPING_START < PVM_KASAN_L5_SHADOW_START);
	BUILD_BUG_ON(PVM_GUEST_L4_MAPPING_END > CPU_ENTRY_AREA_BASE);
	BUILD_BUG_ON(PVM_GUEST_L5_MAPPING_END > CPU_ENTRY_AREA_BASE);
```

上界卡在 `CPU_ENTRY_AREA_BASE`（x86_64 定义在 6.12.93
`arch/x86/include/asm/pgtable_64_types.h:210`，`= CPU_ENTRY_AREA_PGD << P4D_SHIFT`）——
**guest 窗口绝不能碰到 cpu_entry_area**，那里存着 TSS/GDT/entry 栈，
正是 A3/A4 里 switcher 依赖的东西。

> **反事实**：若去掉最后两条 `BUILD_BUG_ON`，窗口可能覆盖 cpu_entry_area，
> guest 就能改写宿主的 per-CPU entry 状态 —— 直接是宿主提权漏洞。
> 这两行不是"防御性冗余"，是隔离边界本身。

---

## 4. KASLR 检测：为什么绕道 `VMEMMAP_START`

```c
/* 来源: arch/x86/kvm/pvm/host_mmu.c:39 */
/*
 * kaslr_memory_enabled() is not exported, so check VMEMMAP_START
 * instead.
 */
static bool __init host_kaslr_enabled(void)
{
	if (pgtable_l5_enabled())
		return VMEMMAP_START != __VMEMMAP_BASE_L5;

	return VMEMMAP_START != __VMEMMAP_BASE_L4;
}
```

**在课程主线核对这两个基址**（6.12.93 `arch/x86/include/asm/pgtable_64_types.h`）：

| 常量 | 值 | 行 |
|---|---|---|
| `__VMEMMAP_BASE_L4` | `0xffffea0000000000UL` | `:133` |
| `__VMEMMAP_BASE_L5` | `0xffd4000000000000UL` | `:134` |
| `VMEMMAP_START` | `vmemmap_base`（变量，随机化后） | `:139` |
| `VMEMMAP_START` | `__VMEMMAP_BASE_L4`（未开 `DYNAMIC_MEMORY_LAYOUT`） | `:143` |

→ 逻辑成立：**开了 KASLR memory，`VMEMMAP_START` 就不等于编译期基址**。
`CONFIG_RANDOMIZE_MEMORY` 会 `select DYNAMIC_MEMORY_LAYOUT`
（6.12.93 `arch/x86/Kconfig:2228-2232`），这正是 `:139` 那条分支的条件。

**一个真实的版本漂移实例**（正好说明本章为什么坚持三行基线表）：
同一个 `kaslr_memory_enabled()`，在 **6.12.93** 位于 `asm/setup.h:90`，
在 **PVM 树 6.12.33** 位于 `asm/setup.h:91`。
函数体一样、行号差 1 —— 跨树照抄行号就会指错位置。
**按函数名定位，再记录该树的行号**，是唯一可靠的做法。

**关于注释里的 "not exported"**：`kaslr_memory_enabled()` 在 6.12.93 里是
`arch/x86/include/asm/setup.h:90` 的 `static inline`，它读 `boot_params.hdr.loadflags`。
PVM 选择不去依赖它而改用 `VMEMMAP_START` 对照。
本章**只陈述 PVM 的做法与注释原文**，不去断言符号导出细节（登记在 `corrections.md` 待核实）。

---

## 5. `host_mmu`：把宿主页表"去用户位"复制一份

窗口划好之后，还要保证 guest 在窗口**之外**看不到宿主映射。做法是克隆一份宿主 PGD：

```c
/* 来源: arch/x86/kvm/pvm/host_mmu.c:87 */
static __init void clone_host_mmu(u64 *spt, u64 *host, int index_start, int index_end)
{
	int i;

	for (i = PTRS_PER_PGD/2; i < PTRS_PER_PGD; i++) {
		/* clone only the range that doesn't belong to guest */
		if (i >= index_start && i < index_end)
			continue;

		/* remove userbit from host mmu, which also disable VSYSCALL page */
		spt[i] = host[i] & ~(_PAGE_USER | SPTE_MMU_PRESENT_MASK);
	}
}
```

三个要点：

1. **只遍历上半区**（`i` 从 `PTRS_PER_PGD/2` = 256 到 511）。下半区归 guest。
2. **跳过 guest 窗口**（`index_start .. index_end`）——那段留给 guest 的影子表。
3. **清 `_PAGE_USER`**：guest 在 CPL=3，清掉 U 位后这些宿主映射对 guest 不可访问。
   注释点出副作用：**顺带禁掉了 VSYSCALL 页**。

这份克隆就是 `host_mmu_root_pgd`（`:101`），由 `pvm_vm_init()` 挂到每个 VM：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:2900 */
static int pvm_vm_init(struct kvm *kvm)
{
	kvm->arch.host_mmu_root_pgd = host_mmu_root_pgd;
	return 0;
}
```

再由通用 MMU 在建立影子 root 时拷进去（PVM 树 `mmu/mmu.c:2252-2256`
"install host mmu entries when PVM"）。
→ **这就是 A1/Q1.5 说的"抽象泄漏"的具体形态**：通用 shadow MMU 必须知道
"影子表里还要装宿主半区"，而这是 PVM 独有的需求。

**LA57 的额外一层**（`host_mmu.c:122-134`）：5 级分页时另分配一个 top p4d，
把宿主 PGD 第 511 项指向它，并同样清 U 位。
→ 对应 `mmu/mmu.c:1730` 的 `pvm_mmu_p4d_at_la57_pgd511()` 特判。

---

## 6. 与 `pvm-context` 的交叉验证（工程落地）

推导出的第 1 项约束，在打包工程里能直接找到对应配置：

```bash
# 来源: /root/code/pvm-context/docs/test-env.md:40
# PVM host OOT modules require a stable kernel text layout.
PVM_HOST_CMDLINE=nokaslr
```

**注意措辞差异**：工程文档说的是 "stable kernel **text** layout"（文本布局），
而源码 `host_mmu.c` 卡的是 **memory** randomization（`VMEMMAP_START`，即各数据段基址）。
`nokaslr` 同时关掉两者，所以配置是对的，但**理由的表述不够准确**。
→ 已登记 `corrections.md`（概念性：容易让人以为只与 KASLR text 有关）。

**工程配置里没有 `nopti`**：`docs/test-env.md` 只给了 `nokaslr`。
而源码第 3 项要求 KPTI 关闭。合理解释是**目标发行版的内核默认已关 PTI**
（例如较新 CPU 不受 Meltdown 影响，或发行版配置差异），
但本章**没有实测确认**，登记为待核实。
→ `practice/ex4-packaging-factcheck.sh` 会把这条标成 INCONCLUSIVE 而不是 PASS。

---

## 7. 下一步

- 这些约束怎么进入 6 个发行版的交付流程 → [`vmm-integration.md`](vmm-integration.md)
- 本机准入实测 → [`practice/ex1-host-admission.sh`](practice/ex1-host-admission.sh)
- 回到 A3 看 `cpu_entry_area` 为什么碰不得 → [`annotations.md`](annotations.md) A3