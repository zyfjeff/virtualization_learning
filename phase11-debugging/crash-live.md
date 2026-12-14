# crash live｜KVM 结构状态取证

> 核心问题：ftrace/perf 告诉你"发生了什么"，但**此刻内核里的 KVM 长什么样**？
> 本文是 crash live 的方法论 + 生产纪律；动手取证在 [`practice/ex4-crash-live/`](practice/ex4-crash-live/README.md)。
>
> **版本基线（双轨，引用时注明）**：
> - 机制与源码引用：**Linux 6.12.93**（`/root/code/linux-6.12.93/`）
> - 宿主实测：**6.8.0-51-generic**（Ubuntu，2026-12-01，crash 8.0.4）——
>   实测值一律标注该版本；Ubuntu 回迁了 6.9+ 的 KVM 特性，见 §6。
> - VM 主轨（6.12.93 精确匹配）：见 §7 与 practice README。

---

## 1. 定位：事件流 vs 结构状态

phase11 已有工具都是**事件流**观测；crash 补上**结构状态**这一维：

| 工具 | 回答的问题 | 时间视角 |
|---|---|---|
| ftrace / tracepoints | 发生了什么事件、什么顺序 | 流（过去） |
| perf kvm stat | VM-Exit 分布统计 | 聚合（过去） |
| bpftrace | 自定义延迟/计数测量 | 流（过去） |
| debugfs | KVM 导出的统计计数 | 快照（现在，仅导出项） |
| **crash live** | **任意内核结构的当前值与指针关系** | **快照（现在，全量）** |

什么时候用 crash：

- 怀疑**状态不一致**（vCPU 卡死、中断丢失、EPT 根错误）——事件流只能看到
  症状，结构取证能直接指认"哪个字段是什么值"。
- **结构级根因**：把 phase0–8 读过的结构体（`kvm`/`kvm_vcpu`/`loaded_vmcs`/
  `pi_desc`/`kvm_mmu_page`）在活内核里逐个当场指认，验证源码理解。
- **生产环境**没有 debugfs/tracefs 权限或不允许开 trace 时，crash 只读
  `/proc/kcore` 是扰动最小的取证方式（§5）。
- 事后分析（vmcore）与 live 用**同一套命令**——学会 live 即学会 post-mortem。

学习循环定位：第 5 步"动手验证"的结构取证工具，横切 phase0–8。

---

## 2. 环境与符号：生产第一课（版本三匹配）

**crash 的一切输出都依赖调试符号（DWARF）。符号与运行内核不匹配 = 静默的
偏移错误 = 自信但错误的结论。** 三匹配：vmlinux ↔ 运行内核、模块 .ko
debuginfo ↔ 已加载模块、（多机时）每台机器各自匹配。

### 2.1 内存源与 KASLR

crash live 的内存源按 `/dev/crash` → `/dev/mem` → `/proc/kcore` 选择。
`CONFIG_STRICT_DEVMEM=y`（Ubuntu 默认）时 `/dev/mem` 读不了内核 RAM，
**统一显式走 `/proc/kcore`**（`CONFIG_PROC_KCORE=y`）。KASLR
（`CONFIG_RANDOMIZE_BASE=y`）由 crash 自动解析，无需 `nokaslr`。

### 2.2 vmlinux 从哪来

| 发行版 | 包 | 路径 |
|---|---|---|
| Ubuntu | `linux-image-unsigned-<ver>-dbgsym`（ddebs 源） | `/usr/lib/debug/boot/vmlinux-<ver>` |
| RHEL/CentOS | `kernel-debuginfo`（debuginfo 源） | `/usr/lib/debug/lib/modules/<ver>/vmlinux` |
| 自研内核 | 构建时 `CONFIG_DEBUG_INFO=y` | 源码树 `vmlinux` |

### 2.3 模块符号：Ubuntu 的两个坑（实测）

KVM 在 Ubuntu 是**模块**（`kvm.ko`/`kvm-intel.ko`），结构体定义不在 vmlinux 里：

1. **模块被 strip**：`/lib/modules/<ver>/.../kvm.ko.zst` 没有 `.debug_info`。
   debuginfo 在 **dbgsym 包**里：`/usr/lib/debug/lib/modules/<ver>/kernel/arch/x86/kvm/`。
2. **crash 不认 `.ko.zst`**：必须先解压再加载：

```bash
zstd -dq /usr/lib/debug/lib/modules/$(uname -r)/kernel/arch/x86/kvm/kvm.ko.zst -o /tmp/kvm.ko
zstd -dq /usr/lib/debug/lib/modules/$(uname -r)/kernel/arch/x86/kvm/kvm-intel.ko.zst -o /tmp/kvm-intel.ko
# crash 会话内：
mod -s kvm /tmp/kvm.ko
mod -s kvm_intel /tmp/kvm-intel.ko
```

验证符号真的可用：`whatis struct kvm` 能打印成员才算加载成功；
`readelf -S kvm.ko | grep debug_info` 可预先判断是否被 strip。

### 2.4 封装脚本

```bash
sudo scripts/crash/crash-live.sh          # 自动找 vmlinux + 解压模块符号 + 进入交互会话
sudo scripts/crash/kvm-chain.sh [pid]     # 非交互：黄金链取证，输出 KEY=VALUE 快照
```

`crash-live.sh` 把符号解压缓存到 `scripts/images/crash-symbols/<ver>/`（gitignore）。

---

## 3. 黄金链：QEMU fd → struct kvm → vcpu → vcpu_vmx

KVM 的三层 fd 模型（phase0）在内核侧的落点是 **`file->private_data`**：

**源码引用**: `virt/kvm/kvm_main.c:5511` → `anon_inode_getfile("kvm-vm", &kvm_vm_fops, kvm, O_RDWR)`
**源码引用**: `virt/kvm/kvm_main.c:4175-4181` → `create_vcpu_fd()`：`anon_inode_getfd(name, &kvm_vcpu_fops, vcpu, ...)`

| 步 | crash 命令 | 得到 | 实测（6.8.0-51，2026-12-01） |
|---|---|---|---|
| 1 | `files <qemu-pid>` | fd 表：`kvm-vm` / `kvm-vcpu:N` / `kvm-vcpu-stats:N` / `[vfio-device]` | fd8=kvm-vm，fd9/11=kvm-vcpu:0/1 |
| 2 | `struct file.private_data <kvm-vm的FILE>` | `struct kvm *` | `0xffff9c3c4fac1000` |
| 3 | `p ((struct kvm *)0x...)->userspace_pid` | 应等于 QEMU pid | `771290` ✓ |
| 4 | vcpu fd 的 `private_data` | `struct kvm_vcpu *` | `vcpu_id=0, cpu=14`（后迁移到 19/21，§5.3） |
| 5 | container_of 得 `vcpu_vmx` | VMX 专属状态 | 见下 |
| 6 | `p $vmx0->loaded_vmcs` / `->pi_desc` | VMCS 绑定 / PI 描述符 | §4 |

第 5 步的 container_of（`vcpu_vmx` 内嵌 `kvm_vcpu`，`arch/x86/kvm/vmx/vmx.h:251`）：

```text
gdb set $vmx0 = (struct vcpu_vmx *)((char *)$vcpu0 - (unsigned long)&((struct vcpu_vmx *)0)->vcpu)
```

vCPU 还存在 `kvm->vcpu_array`（xarray，`include/linux/kvm_host.h:785`；存入
`kvm_main.c:4290-4301`）。**两条路径互证**：fd 链得到的 kvm 指针 ==
`vcpu->kvm`；xarray slot0 == fd 链得到的 vcpu0。`kvm-chain.sh` 自动做这些
交叉验证（CROSS_* 键）。

> 注意：crash 的 `p` 命令会吞掉表达式里**顶层的独立 `-` 号**（实测
> `p (unsigned long)$sp0->spt - page_offset_base` 失败，减号被剥掉）。
> 规避：把减法包进括号，或分开读符号再在 shell 里算（kvm-chain.sh 的做法）。

---

## 4. 结构取证四要点（每个都是反直觉陷阱）

### 4.1 VMCS 本体不透明，软件缓存可读

**源码引用**: `arch/x86/kvm/vmx/vmcs.h:15-24` → `struct vmcs { struct vmcs_hdr hdr; u32 abort; char data[]; }`
**源码引用**: `arch/x86/kvm/vmx/vmx_ops.h:287-290` → `vmcs_clear()` 用 `__pa(vmcs)`

`loaded_vmcs->vmcs`（`vmcs.h:61`）直接指向 4KB VMCS 区域，但**只有 hdr
（revision_id:31 + shadow_vmcs:1）和 abort 是架构可见的**；`data[]` 是实现
私有的，字段只能 `vmread`。KVM 自己也不敢解释 `data[]`。

**反事实**：如果 VMCS 内存布局是架构的，硬件就不需要 vmread/vmwrite 指令了
（SDM Vol.3C §25.2：VMCS 布局 implementation-specific）。

可读的替代：`loaded_vmcs->controls_shadow`（`vmcs.h:47`，pin/exec/secondary
控制字段的 **write-through 软件缓存**）与 `host_state`（`vmcs.h:34`）。
实测：`pin=0xFF`（bit7 process-posted-interrupts=1）、`revision_id=4`、
`data[0..1]=0`（不是任何架构字段）。

### 4.2 xarray 指针带 tag

**源码引用**: `include/linux/xarray.h:1250-1264` → `xa_mk_node()`（`node | 2`）/ `xa_to_node()`（`-2`）/ `xa_is_node()`（内部条目且 >4096）
**源码引用**: `lib/xarray.c:616-617` → `head = xa_mk_node(node); rcu_assign_pointer(xa->xa_head, head)`

`xa_head` 低位编码：`00`=普通指针（直接条目），`01`=value entry，
`10`=内部条目（>4096 时是节点指针，减 2 还原）。实测
`xa_head=0xffff8ce5245f024a` → 节点 `0xffff8ce5245f0248`，`shift=0, count=2`，
`slots[0/1]` 与 fd 链的两个 vcpu 地址一致 ✓。**直接解引用 tagged 指针会读到
错位字段**（本次实测 shift 读成垃圾值 2）。

### 4.3 list_head 内嵌成员 + 物理地址换算

`tdp_mmu_roots`（`arch/x86/include/asm/kvm_host.h:1474`）串的是
`kvm_mmu_page.link`——**首成员**（`arch/x86/kvm/mmu/mmu_internal.h:52`），
所以链表节点地址 == 对象基址（用 `kmem <addr>` 可验证落在
`kvm_mmu_page_header` slab）。通用情况用 container_of 或 crash 的
`list -H -l <struct>.<member> -s <struct>.<fields> <head>`。

EPT 根互证（ex4.4）：`vcpu->arch.root_mmu.root.hpa`
（`kvm_mmu_root_info`，`asm/kvm_host.h:425,460`）应等于
`sp->spt - page_offset_base`（直接映射换算）。实测两者都是 `0x13100c000` ✓。
role 位布局（`asm/kvm_host.h:337`）：level bits0:3=4、direct bit7=1。

### 4.4 PI Descriptor：nv 会随 blocking 切换

**源码引用**: `arch/x86/include/asm/posted_intr.h:12` → `struct pi_desc`
**源码引用**: `arch/x86/kvm/vmx/posted_intr.c:166` → blocking 时 `new.nv = POSTED_INTR_WAKEUP_VECTOR`；`:116` → load 时恢复 `POSTED_INTR_VECTOR`
**规范引用**: intel-vtd.pdf Section 9.11（PI Descriptor）；SDM Vol.3C §30.6

- `nv=0xf2`（242）= 正常通知向量；`nv=0xf1`（241）= **vCPU 正在 blocking**
  （HLT 等待），不是错误（AGENTS.md 陷阱 #19 的向量值）。
- `ndst` = vCPU 所在 pCPU 的**物理 APIC ID**，但编码随 APIC 模式变：
  **x2APIC 存原值，xAPIC 存 `apicid << 8`**（`posted_intr.c:97-99`：
  `dest = cpu_physical_id(cpu); if (!x2apic_mode) dest = (dest << 8) & 0xFF00;`）。
  实测宿主 `cpu=21 → ndst=54`（x2APIC）✓；VM 主轨 `cpu=1 → ndst=256=1<<8`
  （xAPIC）✓——看到 ndst 比 apicid 大 256 倍不是错误，是 xAPIC 编码。
- vCPU 迁移**只更新 NDST，不写 IRTE**（陷阱 #18）。实测三次运行
  `cpu/ndst` 从 14/36 → 19/50 → 21/54——活生生的迁移样本。
- blocking 判据：`vcpu->wait.task != 0`（`kvm_vcpu_is_blocking()`，
  `include/linux/kvm_host.h:1682-1685`，`wait` 成员 :350）。

---

## 5. 生产纪律（只读取证守则）

1. **永不写**：不用 `wr`，不用 gdb 表达式写内核内存。crash live 的价值在
   只读取证；写活内核 = 生产事故。
2. **`rd -p` 禁止落设备 BAR 物理地址**：kcore 读 RAM 安全，但物理地址空间
   包含 MMIO——读设备寄存器可能扰动设备状态（AGENTS.md 陷阱 #15 对 crash
   同样成立）。只读 System RAM 范围。
3. **live ≠ 快照**：两次读之间状态会变（本次实测 vCPU 在几次会话间迁移了
   三次）。同一实验的所有判据用**同一快照**（kvm-chain.sh 一次取证）；
   跨字段不一致先怀疑漂移，判 INCONCLUSIVE 而非 FAIL；要原子快照先暂停 VM
   （`virsh suspend` / QEMU `stop`）。
4. **符号即真相**：结构成员对着 DWARF 核（`whatis` / `struct -o`），不凭
   记忆、不凭版本号（§6）。
5. **开销认知**：kcore 读是 crash 进程的缺页拷贝，不持内核锁，对被观测 VM
   扰动极小；但大结构 dump 慢、`mod -s` 加载要几十秒。观测者成本的测量纪律
   见 `phase10-performance/measurement.md`。
6. **不惊动被观测对象**：不为加载符号卸载模块、不改模块参数、不 unbind
   设备（陷阱 #15）。

---

## 6. 版本漂移实测案例（2026-12-01，宿主 6.8.0-51-generic）

本次落地时凭记忆猜成员名，**两次都错**，被源码 + DWARF 双重纠正：

| 凭记忆猜 | 实际（6.12.93 源码 + 宿主 DWARF 一致） | 出处 |
|---|---|---|
| `kvm->vcpus` | `kvm->vcpu_array`（xarray） | `kvm_host.h:785` |
| `root_mmu.root_hpa` | `root_mmu.root.hpa`（`kvm_mmu_root_info`） | `asm/kvm_host.h:425,460` |

另一处**两轨之间**的真实漂移：`pi_desc` 的 ON/SN 在宿主 6.8.0-51 是独立
`u8 on/sn` 成员，在 6.12.93 是 `u16 notifications` 的 bit0/bit1（没有 on/sn
成员，`posted_intr.h:12`）——`kvm-chain.sh` 统一读 `control` 位解码兼容两版。

且 Ubuntu 6.8.0-51 **回迁了上游 6.9+ 的 KVM 特性**（xarray vcpu_array、
kvm_mmu_root_info、mirror memslots `__memslots[2][2]`）——发行版版本号
≠ 上游结构布局。生产结论：**三匹配 + whatis 核对**，缺一不可。

---

## 7. 双轨环境

| | 转移轨（宿主，今天可用） | 主轨（实验 VM，6.12.93 精确匹配） |
|---|---|---|
| 内核 | 发行版内核（实测 6.8.0-51） | 自研 6.12.93 + `CONFIG_DEBUG_INFO=y` |
| KVM 符号 | dbgsym 模块 + zstd 解压 + `mod -s` | **KVM 内建 =y**，vmlinux 含全部结构 |
| 被观测 VM | 宿主上任意真实 VM | VM 内嵌套 L2（phase9 minivmm 引导） |
| 用途 | 生产诊断技能 | 与课程源码逐行互证 |

主轨搭建步骤见 [`practice/ex4-crash-live/README.md`](practice/ex4-crash-live/README.md)
（已验证）。宿主 `kvm_intel nested=Y` + `boot-vm.sh -cpu host` 是嵌套前提
（AGENTS.md 陷阱 #7）。

### 7.1 主轨实测坑（2026-12-01，每个都挂过）

1. **banner 校验**：crash 用 `strings` 取 vmlinux 里**第一个** "Linux version"
   与 `/proc/version` 比对。内核两遍链接可能留下不一致的 banner
   （`linux_proc_banner` 区域的第一遍产物无 build 号）→ 误报不匹配拒启。
   `build-kernel.sh --debug` 固定 `KBUILD_BUILD_VERSION/TIMESTAMP` 解决。
2. **crash 硬编码 `/usr/bin/strings`**（不是 PATH 查找）：最小 rootfs 没有
   binutils → 必须把 strings 放到该路径（捆绑包 + 符号链接）。
3. **crash 8.0.4 在 6.12 上自动 KASLR 检测失败**：`seek error: kernel virtual
   address ... page_offset_base`（用链接地址而非运行时地址）。修复：显式
   `--kaslr <偏移>`；`kvm-chain.sh` 自动从 `/proc/kallsyms`（需
   `kptr_restrict=0`）与 System.map 计算偏移。crash 9.0.3 无此问题。
4. **crash  stdin 不能是串口 tty**：gdb/readline 会发终端查询转义序列，
   响应（`^[[24;5R`）混入输入流 → crash 永久等待（guest 全 CPU HLT 的假死）。
   脚本里一律 `< /dev/null`。
5. **脚本不要在 9p 上直接执行**：宿主侧覆盖正在执行的脚本文件会挂死 guest；
   先拷到 VM 本地磁盘再跑。
6. **guest 无网络**：实验内核 `# CONFIG_NETDEVICES is not set`（历来如此，
   这也是 CLAUDE.md "SSH 经常失败" 的真因）——部署全走 9p + 串口。

### 7.2 嵌套取证的两个语义变化

- **L1 的 VMCS 区域不反映硬件状态**：L1 的 vmwrite 被 L0 截获、模拟到 L0 的
  vmcs02；L1 的 VMCS 内存只有软件写入的 revision（`vmx.c:2918`）。ex4.2 的
  data[] 不透明结论在嵌套下更强。
- **NDST 的 xAPIC 编码**：见 §4.4（`apicid << 8`）。

---

## 8. 问题链与深度自测

问题链（入口 → 引申 → 落点）：

1. 用户态 QEMU 的 fd 为什么能挖到内核 `struct kvm`？→ `private_data`
   （§3）→ 引申：vcpu fd 与 vm fd 的 private_data 类型不同，怎么区分？
   → anon_inode 名字（`kvm-vcpu:N`）→ ex4.1。
2. 拿到 vcpu 后，VMCS 字段为什么不能直接读内存？→ `data[]` 不透明
   （§4.1）→ 引申：KVM 自己怎么读？→ vmread + controls_shadow 缓存 → ex4.2。
3. PI 描述符的 nv 为什么有时是 0xf1？→ blocking 切换（§4.4）→ 引申：
   迁移时 IRTE 要不要改？→ 陷阱 #18 → ex4.3。
4. EPT 根有两条路径（root_mmu / TDP 链表），为什么必须互证？→ 单一路径
   可能读到过期根（§4.3）→ ex4.4。
5. 指针低位为什么不能直接解引用？→ xarray tag（§4.2）→ 引申：符号不匹配
   时偏移错误为什么是静默的？→ §6 → ex4.5。

深度自测（答不出 = 没学会，COURSE_FRAMEWORK §3.4）：

- [ ] **反事实**：如果 VMCS 内存布局是架构定义的，Intel 还需要 vmread/vmwrite
      吗？crash 读 VMCS 区域能读到 guest RIP 吗？为什么？
- [ ] **不可简化**：为什么 `loaded_vmcs->controls_shadow` 这个"冗余"缓存不能
      省？（提示：vmread 的代价 + crash 这类内存取证的可行性）
- [ ] **推导**：从"KVM 三层 fd 模型 + anon_inode 机制"推出"crash 找 struct kvm
      的最短路径"，并说明为什么 `userspace_pid` 交叉验证能抓住符号不匹配。

---

## 下一步

- **全 12 phase 实验设计矩阵**：[`crash-live-experiments.md`](crash-live-experiments.md)
  （每个 phase 一个结构取证实验，复用 `scripts/crash/crash-probe.sh` + 黄金链快照）
- 动手：[`practice/ex4-crash-live/`](practice/ex4-crash-live/README.md)（ex4.1–4.6）
- 事件流侧：`annotations.md`（trace events 目录）、`vcpu-exit-diagnosis.md`
- 测量纪律：`../phase10-performance/measurement.md`
- 结构所属章节：phase0（fd 模型）/ phase1（VMCS）/ phase2（EPT/TDP）/ phase5（PI）
