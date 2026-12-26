# Phase 12 勘误与待核实登记

> 记录范围按 `AGENTS.md` 瘦身策略（2026-11-25 起）只记三类：
> ① **概念性错误**（错误直觉会重犯的陷阱，带证据与引用）；
> ② **独家复盘/分析**；③ **待修复/待审计登记**。
> 机械性修复（行号、typo、格式）只写 git commit message，不记这里。
>
> **版本基线**：PVM = `virt-pvm/linux` 分支 `pvm-612` @ `32a6eea`（Linux **6.12.33**）；
> 课程主线 = Linux **6.12.93**；`pvm-context` @ `276edd0`。
> 本章是新增章节，下列条目是**建立时核查发现的陷阱与留白**，不是对旧文档的更正。

---

## 一、概念性错误（会重犯的直觉陷阱）

### 12.1 `pvm-context` 不是 PVM 内核源码

**错误直觉**：拿到一个叫 "pvm-context" 的仓库，就以为能在里面 grep 到 PVM 的实现。

**证据**：该仓 77 个受版本控制文件，全是脚本/配置/CI/文档；
实测 `.patch` 文件 **0** 个，`tools/pvm-oot/` 目录**不存在**。
README 首段自述："This repository provides the packaging and validation workflows
for PVM out-of-tree (OOT) host modules."

**为什么会踩**：manifest 里写 `profile=tools/pvm-oot/profiles/.../profile.json`，
看起来像本仓相对路径，实际指 **base 仓**（`virt-pvm/linux` 的 OOT 分支）。
在本仓找不到后容易误判"资料缺失"，进而凭记忆补实现细节。

**正确做法**：实现核查取 `virt-pvm/linux` 分支 `pvm-612`；
适配补丁取 `pvm-6.6-host-oot` / `pvm-6.12-host-oot`；guest config 取 `virt-pvm/misc`。
→ `vmm-integration.md` §1；`practice/ex4` P1 自动判定。

### 12.2 "PVM 不需要硬件虚拟化" ≠ "不需要任何硬件特性"

**错误直觉**：把 PVM 当成"纯软件方案，什么机器都能跑"。

**证据**（`pvm.c:3260-3297` + `host_mmu.c:53-60`）：
**要求** FSGSBASE（`:3279`）、RDTSCP（`:3283`）、CMPXCHG16B（`:3287`）；
**禁止** KPTI（`:3271`）、FRED（`:3275`）、KASLR memory（`host_mmu.c:57`）、KASAN（`:53`）。
任一不满足 → 模块加载失败（`-EOPNOTSUPP` / `-ENOMEM`）。

**本机实测**：`pti` 开启 + cmdline 无 `nokaslr` ⇒ **当前不可加载**。
→ `host-environment.md` §1；`practice/ex1`（PASS=9 FAIL=2，2 个 FAIL 即预测的两道门）。

### 12.3 `cpuid_intercept` 默认是 0，CPUID faulting 不是硬性要求

**错误直觉**：看到 `hardware_cap_check()` 里有 CPUID faulting 检查，就写成"PVM 要求 CPUID faulting"。

**证据**：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:35（PVM 树 6.12.33） */
static bool __read_mostly enable_cpuid_intercept = 0;
module_param_named(cpuid_intercept, enable_cpuid_intercept, bool, 0444);
```

检查是**条件性**的：`if (!boot_cpu_has(X86_FEATURE_CPUID_FAULT) && enable_cpuid_intercept)`（`:3291`）。
权限 `0444` ⇒ 加载时才能设，运行时不可改。

**连带结论**：默认 guest 裸 CPUID **不被拦截**，会读到宿主真实 CPUID
（spec:436-442 明确"would get the host's CPUID information normally"）。
这**不是缺陷**，而是 `PVM_SYNTHETIC_CPUID` 合成指令存在的前提。
→ `pvm-vs-vmx.md` §7.2。

### 12.4 PVM 的"零 exit"与 Posted Interrupts 的"零 exit"机理相反

**错误直觉**：都叫"不产生 VM-Exit"，就当成同一类优化。

| | Posted Interrupts（phase5） | PVM 直切 |
|---|---|---|
| 谁绕过谁 | **硬件**绕过软件，KVM 代码根本不执行 | **软件**自己短路，switcher 汇编里看得见 |
| 源码可见性 | 看不见（AGENTS.md 核心原则 / 陷阱 #6） | 看得见（`pvm.c:698-739`） |
| 触发者 | 设备 MSI → IRTE → PI Descriptor | guest SYSCALL / ERETU 合成指令 |

**而且 PVM 没有 PI**：`enable_apicv = 0`（`pvm.c:3072`），
`pvm_deliver_interrupt()` 只有 `set_irr` + `KVM_REQ_EVENT` + `kvm_vcpu_kick`（`:1379-1387`），
**每个中断都要 exit**。`pvm_x86_ops` 里 11 个 APICv op + 2 个 PI op 全部不存在。
→ `pvm-vs-vmx.md` §5.4；`annotations.md` A4/Q4.5。

### 12.5 同名 op 的语义可以完全不同：`update_exception_bitmap`

**错误直觉**：op 名字里有 `exception_bitmap`，就一定在改异常拦截位图（VMX 的 VMCS 字段）。

**证据**：

```c
/* 来源: arch/x86/kvm/pvm/pvm.c:1398 */
static void update_exception_bitmap(struct kvm_vcpu *vcpu)
{
	/* disable direct switch when single step debugging */
	if (vcpu->guest_debug & KVM_GUESTDBG_SINGLESTEP)
		to_pvm(vcpu)->switch_flags |= SWITCH_FLAGS_SINGLE_STEP;
	else
		to_pvm(vcpu)->switch_flags &= ~SWITCH_FLAGS_SINGLE_STEP;
}
```

**根本不碰位图**，改的是单步调试时的直切禁用标志。
同类：`pvm_load_mmu_pgd()` 不写任何页表基址寄存器（`:762`）；
`pvm_refresh_apicv_exec_ctrl()` 是空函数（`:1389`）。
→ **照 op 名字推断行为，是读 vendor 代码最容易犯的错。**

### 12.6 `FAILED_VMENTRY` 不走 `<<16` 规则；宏名拼写是 `VMETNRY`

**错误直觉**：`PVM_EXIT_REASONS_*` 都是 `n << 16`，于是把 FAILED_VMENTRY 也算成 `6<<16=393216`。

**证据**：`pvm.h:26` 定义
`#define PVM_FAILED_VMENTRY_VECTOR SWITCH_EXIT_REASONS_FAILED_VMETNRY`，
而 `switcher.h:9` 里该常量 = **1025**。其余五个合成原因才是 `n<<16`
（SYSCALL 65536 / HYPERCALL 131072 / ERETU 196608 / INTERRUPT 262144 / INT80 327680）。

**第二个坑**：内部 `PVM_SYSCALL_VECTOR = SWITCH_EXIT_REASONS_SYSCALL = 1024`（`switcher.h:8`）
与**上报的** `PVM_EXIT_REASONS_SYSCALL = 65536` 是**两个不同的数**，别混。

**第三个坑**：宏名里是 `VMETNRY`（源码 typo），grep `VMENTRY` 会漏。
→ `annotations.md` A7/Q7.2；`practice/ex3` P3/P4 自动判定。

### 12.7 "PVM 完全不改通用 KVM 代码"是错的

**错误直觉**：既然它是 vendor 模块，就该是纯 drop-in。

**证据**：在 **`arch/x86/kvm/` + `virt/kvm/` + `include/linux/kvm_host.h`** 范围内、
`pvm/` 目录之外，字面 grep 命中 **9 个文件**共 33 处（**范围限定不可省**——
整个 `arch/x86/` 下是 **25 个文件**，含 `entry/`、`asm/`、`arch/x86/Kconfig` 等）：
`mmu/mmu.c`(10)、`x86.c`(7)、`trace.h`(3)、`Kconfig`(3)、`svm/svm.c`(3)、`vmx/vmx.c`(3)、
`Makefile`(2)、`mmu/spte.c`(1)、`mmu/paging_tmpl.h`(1)。
其中实质钩子包括：装宿主半区映射（`mmu.c:2252-2256`）、
强制 guest SMEP（`:2464-2465`）、`validate_pvm_indirect_access()`（`:2499`，
由 `paging_tmpl.h:677` 调用）、影子层级=宿主层级（`:5628`）。
另外 `pvm_x86_ops` 反过来往通用接口**新增 2 个 op**：`disallowed_va`、`vcpu_gpc_refresh`
（已核对：二者在 6.12.93 `kvm_host.h` 中不存在）。

**根因**：PVM 复用 shadow MMU，而 shadow MMU 此前没有"影子表里还要装宿主半区"的需求。
→ `annotations.md` A1/Q1.4–Q1.5；`practice/ex2` P3/P4。

### 12.8 `nokaslr` 的理由是 **memory** randomization，不是 text layout

**错误直觉**：照抄工程文档的 "stable kernel **text** layout"，以为只与内核代码地址有关。

**证据**：`host_mmu.c:43-49` 的 `host_kaslr_enabled()` 比较的是
`VMEMMAP_START != __VMEMMAP_BASE_L4/L5` —— 这是**数据段基址**（vmemmap），
不是 `_text`。真正的原因是 guest 地址窗口必须是编译期固定常量
（常量定义在 `host_mmu.c:26-32`，`BUILD_BUG_ON` 护栏在 **`:67-71`**），
而 KASLR memory 会随机化相邻区域基址。

`nokaslr` 同时关掉 text 与 memory 随机化，所以**配置是对的、理由表述不准确**。
→ `host-environment.md` §2 推导、§6 措辞差异。

### 12.9 不能说"PVM 原理上与 KPTI 互斥"

**错误直觉**：看到 `pvm_init` 拒绝 PTI，就断言架构上不兼容。

**证据**：`host_mmu.c:111-114` **有 PTI 分支**（有 PTI 时取
`kernel_to_user_pgdp(current->active_mm->pgd)` 而非 `active_mm->pgd`）；
`switcher.h:63-72` 的注释也说明 `tss_extra` 选在 KPTI user 页表可见的位置。
但 `pvm.c:3271-3274` 的措辞是 **"Support for host KPTI is not included yet."**

**准确说法**：**当前版本尚未支持**宿主 KPTI，不是原理互斥。
→ `annotations.md` A2/Q2.3。

### 12.10 "数 op" 必须先分清函数指针与数据字段（含一次假 PASS 复盘）

**错误直觉**：`kvm_x86_ops` 的成员都是 op，数初始化项就是数 op。

**事实**：该结构体**函数指针与数据字段混装**。数据字段有
`name`（`const char *`）、`vm_size`（`unsigned int`）、`nested_ops`（指针）、
`cpu_dirty_log_size`（`int`）、`required_apicv_inhibits`（`const unsigned long`）、
`x2apic_icr_is_split`（`const bool`），6.12.93 还多一个
`HOST_OWNED_DEBUGCTL`（`const u64`，**6.12.93** `arch/x86/include/asm/kvm_host.h:1667`；
PVM 树无此成员，同行号是别的成员——又一处跨树行号不可照抄的实例）。

**正确数字**（同一棵 PVM 树内，已实算）：

| | 初始化项 | 函数指针 op | 数据字段 |
|---|---|---|---|
| `vt_x86_ops` | 109 | **103** | 6 |
| `pvm_x86_ops` | 85 | **82** | 3 |
| 差集 | 26 | **23** | 3 |

声明侧：PVM 树 126 函数指针 + 7 数据字段；6.12.93 为 123 + 8。

**独家复盘：一次"计数对、集合错"的假 PASS。**
`ex2` 早期用 `grep -o "^[[:space:]]*\.[a-z_0-9]*"` 提取成员，踩了**四个**坑：

| # | 写法 | 后果 |
|---|---|---|
| ① | `tr -d ' .'` | 不删 TAB ⇒ 名字带 `\t`，精确匹配全失配 |
| ② | `tr -d '[:space:].'` | 连换行一起删 ⇒ 所有名字挤成一行 |
| ③ | 正则只含小写 | **漏掉大写成员** `HOST_OWNED_DEBUGCTL`，`grep -o` 输出空串但 `wc -l` 仍计一行 ⇒ **计数虚高、集合错** |
| ④ | 用 `(*name)` 找函数指针 | 漏掉 typedef 形式 `cpu_emergency_virt_cb *emergency_disable_virtualization_cpu` |

坑 ③ 最危险：它让"两树 `vt_x86_ops` 都是 109"变成**假 PASS**，
进而支撑了一个**错误结论**"两树接口一致、可直接对照"。
实际两树成员集不同（PVM 树多 `set_dr6`，6.12.93 多 `HOST_OWNED_DEBUGCTL`），
计数相同纯属巧合。**由独立复核 agent 抓出**。

**修法**：改用 python 按**声明类型**分类（`(*name)` 或 `*_cb` typedef 为函数指针，
其余为数据），并与声明集求交；跨树**比集合而非计数**。
`ex2` 现有 28 项判据，含 P1c/P1d（函数 op 数）、P2a'（差集拆分）、
P4c/P4d（跨树集合差异）、P4e（数据字段已被排除）。

**教训**：自动对照脚本里**计数判据与成员判据必须同时存在**，
且"看起来对"的计数最容易掩盖集合错误。

### 12.11 `EXIT_REASON_MSR_WRITE` 是 32，不是 31

**证据**：`arch/x86/include/uapi/asm/vmx.h:60-61`（两棵树一致）：
`EXIT_REASON_MSR_READ = 31`、`EXIT_REASON_MSR_WRITE = 32`。
本章 VMM 对比表初稿误写"31=MSR_WRITE"，且与课程单一来源
`phase11-debugging/annotations.md` §1.1（32 = MSR_WRITE）冲突。已修正。
→ **写 VMCS 退出编号一律查 `vmx.h`，别凭记忆**；相邻编号极易记反。

### 12.12 `enable_apicv` 属 kvm_intel，不属 kvm.ko

**证据**（6.12.93）：`module_param(enable_apicv, bool, 0444)` 在
`arch/x86/kvm/vmx/vmx.c:114` ⇒ sysfs 路径是
`/sys/module/kvm_intel/parameters/enable_apicv`（已在本机确认）。
而 `enable_pmu`（`x86.c:191`）与 `tdp_mmu`（`mmu/mmu.c:112`，
`module_param_named(tdp_mmu, tdp_mmu_enabled, …)`）**才是 kvm.ko 的参数**
（本机 `/sys/module/kvm/parameters/` 下两者都在）。

**所以准确说法分两类**：前两者"参数存在但被 PVM 覆盖变量"；
`enable_apicv` 在 PVM 下"参数根本不注册、sysfs 文件不存在"。
初稿笼统写成"这三个都不是模块参数能调的"是错的。
→ `annotations.md` A2/Q2.4 已给出三行归属表；参数口径唯一来源仍是
`phase10-performance/parameters.md`。

### 12.13 分页的 U/S 与 CPL：ring 压缩失败的方向与直觉相反

**错误直觉**（初稿写的）："分页不认 ring1/ring3 的区别，所以 ring1 隔离不成立"。

**事实**：分页把 **CPL 0/1/2 都算 supervisor**、CPL 3 算 user。
所以 guest 内核若跑 ring1，它**仍是分页 supervisor**，
能触及**宿主的** supervisor 映射 ⇒ 隔离失败的方向是"guest 能读宿主"，
**不是**"ring1 与 ring3 分不开"。

PVM 因此把 CPL=3 写成硬约束（spec:10-11），guest supervisor 的底层 CS 就是
`__USER_CS`（spec:163-164；`pvm.c:2770` 校验不符即 triple fault）。
代价是 U/S 位被宿主/guest 隔离用光，guest 内部隔离只能靠两套影子表。

**取证限制**：本地 `spec/intel-vmx.pdf` 含 U/S→supervisor/user **地址分类**的表述，
但**不含** CPL→访问权限的规则（那在 SDM Vol.3A §4.6）。已登记 W10。

### 12.14 地址窗口的运行期判定在 C，不在 switcher 汇编

**错误直觉**（初稿写的）："switcher 要在汇编里快速判定地址能不能用，所以窗口必须是常量"。

**事实**：`entry_64_switcher.S` / `entry_64_pvm.S` 里**没有**地址窗口检查
（实测 grep 只命中一处无关的 `SWITCH_ENTER_EFLAGS_ALLOWED` 掩码）。
运行期判定是 C 函数 `pvm_guest_allowed_va()`（`pvm.c:158-170`），
比较**per-vCPU 变量** `l4_range_start/end`、`l5_range_*`（`pvm.c:876-879` 设定），
经 `disallowed_va` op（`pvm.c:3238`）与 `mmu/paging_tmpl.h:340` 生效。

**"窗口必须是编译期常量"的正确依据**是 `host_mmu.c:67-71` 的 `BUILD_BUG_ON` 护栏，
不是汇编。→ 编造一个"听起来合理"的实现位置，是比记错数字更难发现的错误。

### 12.15 PVM **属于**半虚拟化，不是"半虚拟化之外的第三条路"

**错误直觉**（本章 phase1 指针初稿）：把 PVM 说成 TCG 与半虚拟化"之外"的新路线。

**事实**：按 phase1 自己的定义（"半虚拟化：改 Guest 用 hypercall"），PVM **完全符合**：
它要求改造 guest 内核（PVCS 事件处理、重定位到允许地址窗口），
并提供 `PVM_HC_LOAD_PGTBL`/`PVM_HC_IRQ_WIN` 等 hypercall；
PVM 规范自己就用 "paravirt" 描述它（spec:528）。
PVM 的特别之处是**连硬件辅助那一支都不要**，而不是跳出了半虚拟化范畴。
另：phase1 的设计空间列的是**四条**路线，不是两条。

### 12.16 "trace 文本一定是符号名"不成立——未列出的 reason 走十六进制回退

**事实**：`__print_symbolic` → `trace_print_symbols_seq()` 在**没有匹配项**时
执行 `trace_seq_printf(p, "0x%lx", val)`（6.12.93 `kernel/trace/trace_output.c:119`，
函数体 `:102-122`）。而 `PVM_EXIT_REASONS`（`pvm.h:35-59`）**只列了 18 个向量**，
**不含 `NP_VECTOR`(11)** 等 ⇒ #NP 退出在文本里渲染成 `0xb`。

**但 AGENTS.md 性能硬约束 #3 仍然成立**，理由要写对：
`TP_printk` 的格式是 `"reason %s"`（**空格，不是等号**，`trace.h:330`），
所以 `reason=[0-9]` 这种 grep 在**任何**后端都零命中——与是否符号名无关。
→ `annotations.md` A7/Q7.4 与 `practice/ex3` P5c/P5d 已按此收窄。

### 12.17 "PVM 一行不改地复用通用层"是夸大

**三条反证**：
① 通用 `kvm.ko` **本身要重新编译**——`pvm-context/scripts/pvm-build:61`
   `PVM_REQUIRED_MODULES:="kvm.ko kvm-pvm.ko"`；
② PVM 确实改了通用 KVM 代码（§12.7）；
③ 本章 sparse 检出**不含 `virt/` 与 `drivers/`**，所以"memslot/irqfd/vhost 一行不改"
   **无法从该检出取证**——不能把"没看到改动"说成"没有改动"。

**准确说法**：不变的是 **`/dev/kvm` ABI、virtqueue 协议、ioeventfd/irqfd 语义**；
"设备层完全不受影响"也是错的——中断投递就在设备路径上，PVM 每次注入都要 exit，
**开销变了，接口没变**。

### 12.18 Firecracker 测试判据可放行**非 PVM** 后端

**证据**：`pvm-context/scripts/firecracker-pvm-test.sh:64`
`for candidate in kvm_pvm kvm_amd; do` —— 把 `kvm_amd` 也当作"PVM 模块"候选。
⇒ 该测试**可能在 AMD SVM 后端下通过**，因此它不足以单独证明"跑的是 PVM"。
（模块路径判据 `updates/pvm-oot/` 仍在，但候选列表本身放宽了后端。）

**另一处措辞**：`--version` 只能证明**版本号**，不能证明"未打补丁"；
真正的完整性证据是 `configs/ubuntu-24.04-basic.env:59` 的
`FIRECRACKER_ARCHIVE_SHA256` pin。→ `practice/ex4` P6b/P6b'/P6d 已按此改写。

### 12.19 Posted 不可用的**门**是 `enable_apicv`，不是"没实现那两个 op"

**证据**：`kvm_arch_has_irq_bypass()` 返回
`enable_apicv && irq_remapping_cap(IRQ_POSTING_CAP)`
（6.12.93 `arch/x86/kvm/x86.c:13660-13663`）。PVM 置 `enable_apicv = 0`
⇒ bypass 路径根本不进入，`pi_update_irte`/`pi_start_assignment` **压根不被调用**。
而且这两个 op 是 `KVM_X86_OP_OPTIONAL`，**NULL 静态调用返回 0（"成功"）**，
所以"没实现"本身甚至不会报错——**只看 ops 差集不足以判断行为，要看门控**。
→ phase7 指针已按此改写因果链。

### 12.20 第二轮复核：自动判据的"不可证伪"与"断言错配"

**独家复盘**：第一轮修完 `tr` 的坑之后，独立复核又在**同一批脚本**里找出 5 类
"看起来在验证、其实不会失败"的写法。全部已修，并做了**变异测试**证明可证伪：

| 脚本 | 缺陷 | 为什么危险 | 修法 |
|---|---|---|---|
| ex1 | 窗口常量**硬编码在脚本自己的 python 里**，从不解析 `host_mmu.c` | 源码改了仍 PASS，却宣称"源码复算" | 改为从 `host_mmu.c`/`pvm.h` **解析** `*_MAPPING_END`/`*_SHADOW_START`/`PT_L*_SHIFT`/`DEFAULT_RANGE_*` |
| ex1 | KASLR 门只看 cmdline 无 `nokaslr` | `CONFIG_RANDOMIZE_MEMORY=n` 的内核会被误判 FAIL | 加查 `/boot/config-$(uname -r)` 的 `CONFIG_RANDOMIZE_MEMORY` |
| ex2 | `P4c` **两个分支都 `ok()`** | 无论集合相同或不同都 PASS ⇒ 不可证伪 | 相同则 **FAIL**（预测是"不同"） |
| ex2 | `P6b` 函数体 `sed` 没匹配到时 `BODY` 为空 → 判为"空实现" | **函数不存在**被当成"空实现"的证据 | 先要求定位成功，否则 FAIL |
| ex2 | `rd()` 写成 `grep -c … \|\| echo 0` | 空文件时 `grep -c` **既打印 0 又返回 1** ⇒ 得到 `"0\n0"`，算术比较报错 | 取命令输出 `n=$(grep -c …); echo "${n:-0}"` |
| ex3 | 用**运行内核 6.8** 的 tracefs 论证 **6.12.93** 的结论；`BASE_SRC` 声明后从未使用 | 正是 AGENTS.md #20"版本号 ≠ 结构布局" | 拆成"6.12.93 **源码**证据"与"**运行内核**观测"两组，分别标注 |
| ex4 | 断言与实测错配：grep 到路径字符串就宣称"用 modinfo 校验"；grep 到 `--version` 就宣称"未打补丁" | 判据证明不了所宣称的命题 | 同时要求 `modinfo -n` **与**路径比较；完整性改查 SHA256 pin |

**变异测试证据**（改源码副本，确认判据会 FAIL）：
① 把 `PVM_KASAN_L4_SHADOW_START` 改成 `0xffffed0000000000` → ex1 该项 **FAIL**（11/2 → 10/3）；
② 给 `pvm_refresh_apicv_exec_ctrl` 加 `noinline` 使 `sed` 失配 → ex2 P6b **FAIL**（28/0 → 27/1）。

**教训（比第一轮更进一步）**：光有"计数 + 成员"双判据还不够。每条判据都要问三句：
**① 它有没有可能 FAIL？② 它证明的命题和打印的断言是同一个吗？
③ 证据来自哪个版本/哪棵树？** 三问答不上来，就是假 PASS 的温床。

### 12.21 文件计数不能用工作树 `grep`——sparse checkout 会让它漂移

**独家复盘**：本章 A1/Q1.5 初稿写"整个 `arch/x86/` 下 25 个文件"，
用的是工作树 `grep -rl "pvm\|PVM" arch/x86/ --include=*.c …`。
后来为读 `mm.rst` 而扩大 sparse-checkout（补入 `arch/x86/kernel`、`boot/compressed`、
`Documentation/arch`），**同一条命令变成 36**。

**根因**：blobless + sparse 克隆的工作树**只含部分文件**，
工作树 grep 的分母随检出范围变化 ⇒ 计数不是项目的属性，而是**你检出了多少**的属性。

**正确方法**：`git grep -l -w PVM HEAD` —— 查的是 **commit 的 blob**，与检出无关。
本项目实测：全树 **30** 个文件，剔除 7 个无关 "PVM" 缩写噪声
（orangefs、`drm_edid.c`、ath/wcn36xx、loongarch、s390）后 **23** 个真正相关。

**并且要注明匹配模式**：`-w PVM` 只匹配大写整词，**不含** `pvm_detected`、
`pvm_para.h` 这类小写标识符；换成 `pvm\|PVM` 会得到更大的集合。
A1/Q1.5 表里的"9 个文件"是 `arch/x86/kvm/ + virt/kvm/` 范围、`pvm\|PVM` 模式——
这些目录已完整检出，故该计数稳定。

**教训**：报"命中 N 个文件"时必须同时给出**范围 + 匹配模式 + 查提交还是查工作树**，
否则数字不可复现。这与 §12.10 的"计数 vs 集合"是同一类错误的不同面。

---

## 二、待核实 / 待审计登记

| # | 事项 | 现状 | 下一步 |
|---|---|---|---|
| **W1** | 工程配置未写 `nopti` | 源码明确要求关 KPTI（`pvm.c:3271`），但 `pvm-context` 的 `docs/`/`configs/`/`scripts/` 全无 `nopti`。可能目标发行版默认已关 PTI | 在任一 target 发行版镜像内读 `/proc/cpuinfo` 确认；`practice/ex4` P5 已标 INCONCLUSIVE |
| **W2** | spec 与代码的索引上界不一致 | spec:376-377 写 `PML5_INDEX_END < 511`；而 `host_mmu.c:78` 算出 `pml5_index_end = 511`，`pvm.c:923` 的校验允许 `pml5_i_e == pml5_index_end`。**可能 end 是开区间上界**，但未确认 | 读 `pvm_set_msr_linear_address_range()` 的区间用法 + guest 侧消费代码后定论；**本章暂不引用严格 `<511` 作为实现行为** |
| **W3** | "`kaslr_memory_enabled()` is not exported" 的措辞 | 该函数在 6.12.93 是 `asm/setup.h:90` 的 `static inline`，它调 `kaslr_enabled()`（`:80`），由后者读 `boot_params.hdr.loadflags`（`:83`）。PVM 注释说"未导出" | 核实模块链接期的实际限制（`boot_params` 导出状态）。本章只陈述 PVM 的做法与注释原文，不断言导出细节 |
| **W4** | **PVM 全部运行类数据缺失** | 无 `kvm_exit` 事件流、无缺页/同步开销、无中断注入代价、无直切命中率 | 按 `phase10/measurement.md` 实测后汇入 `phase10/index.md` 分级；当前一律「待实测」，机制推断只能算 C 级 |
| **W5** | Kata / CubeSandbox 验证**结果**不可见 | `pvm-context` 只有脚本；README 说结果放被 gitignore 的 per-run artifacts | 需要一次真实 CI 运行记录才能引用"验证通过" |
| **W6** | guest 侧实现尚未精读 | 本章聚焦宿主侧（`arch/x86/kvm/pvm/`）。guest 侧 `arch/x86/kernel/pvm.c`、`arch/x86/entry/entry_64_pvm.S`、`entry_64_switcher.S` 只做了存在性与引用核对 | 后续补一条 guest 侧问题链（PVCS 消费、ERETU 发起、合成 CPUID 使用） |
| **W7** | "PVM 可在课程 VM 内跑"未验证 | 机制上成立（不需要 VMX，且 `pvm.c:3045-3056` 有为 L1 场景做的 PKU/xcr0 优化注释），但**未实搭** | 需在 VM 内编译 6.12.33 PVM 内核 + `nokaslr nopti` 启动。注意与课程 6.12.93 基线不同 |
| **W8** | 本地 Firecracker 检出与本章 pin 不同版本 | `/root/code/firecracker` 实为 `v1.16.0-dev-814-ge786ba84f`；`pvm-context` pin 的是 **v1.17.0** 官方 release | 若要核查 Firecracker 侧行为，注意版本差；**不要**把本地检出的行为当作 v1.17.0 的行为 |
| **W9** | 5 级分页下 PVM 窗口 ≠ 上游 KASAN shadow 区 | **4 级已完全查清**：PVM 窗口 == `[KASAN_SHADOW_START, KASAN_SHADOW_END]` = `[0xffffec0000000000, 0xfffffc0000000000]`，两端点吻合，且有在树文档背书（`mm.rst:160-161`）。**5 级仍待核实**：上游 START=`0xffdffc0000000000`、END=`0xfffffc0000000000`，而 PVM 取 `0xffdf000000000000`..`0xffff000000000000`，不重合。依据 `kasan.h:7,15-24` + `page_64_types.h:57` + `Kconfig:395` | 查 PVM 5 级窗口的选取理由（是否另有对齐/预留考虑）。**已避免笼统写"等于 KASAN shadow 起点"** |
| **W10** | CPL→分页 supervisor/user 的规范原文缺本地出处 | 该规则在 SDM **Vol.3A §4.6**；本地 `spec/intel-vmx.pdf` 只有 U/S→地址分类的表述，无 CPL→访问权限规则 | 补 Vol.3A 后给 §12.13 与 README 设计空间表补规范章节号。当前该处已显式标注待核实 |
| **W11** | `pvm-context` README 与 release 实现的措辞差异 | README 说 release "read fixed source pins"，实际 `release.yml:38` / `pvm-release.py:141-146` 是**解析并冻结分支 tip** | 已在 `vmm-integration.md` §5 说清两者机制差异；若要引用"固定 pin"须注明是"冻结后不再变" |

### 关于 W8 的附带线索（供后续维护，不在本章范围内）

`COURSE_FRAMEWORK.md` §7 遗留待办里有一条"需 Firecracker 源码的待核实项"，
`phase9-capstone/corrections.md` 勘误 L2 也记了"Firecracker 无本地源码标待核实"。
**实际上本地已有检出** `/root/code/firecracker`（版本见 W8），
且 `src/vmm/src/devices/acpi/vmclock.rs` **存在**——
这正是 `phase8-timer-virt/vmclock.md` §8.3 引用的文件。
→ 后续可据此推进 phase8/phase9 的 Firecracker 待核实项，但**须先对齐版本**。
本章不代改其它 phase 的技术结论。

---

## 三、读者-facing 指针

本章 top 5 陷阱已蒸馏进 [`README.md`](README.md) §⚠️ 陷阱与勘误。
相关全局陷阱：AGENTS.md #6（PI 零 exit）、#7（静默回退 TCG / "能跑≠跑对对象"）、
#15（有在途状态时不要卸载/解绑）、#18（迁移不写 IRTE，与 PVM 迁移失效 ASID 对照）、
#20（版本号 ≠ 结构布局）、性能硬约束 #3（trace 文本打符号名）。