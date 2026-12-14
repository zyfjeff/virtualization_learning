# crash live 全 phase 实验设计矩阵

> 本文是 **12 个 phase 的 crash live 实验设计唯一来源**：每个 phase 一个结构取证
> 实验，复用 `scripts/crash/` 基础设施。方法论与生产纪律见 [`crash-live.md`](crash-live.md)；
> 入门黄金链实验见 [`practice/ex4-crash-live/`](practice/ex4-crash-live/README.md)。
>
> **版本基线**：机制引用 Linux 6.12.93；宿主实测 6.8.0-51-generic（结构以 DWARF
> 为准，发行版回迁见 crash-live.md §6）。VM 主轨 6.12.93 debug 内核可精确互证。
>
> **设计原则**（COURSE_FRAMEWORK §3.5 五段式）：每个实验取证**一条可证伪结论**，
> 预测先行、判据可判定、live 漂移判 INCONCLUSIVE 而非 FAIL。crash 只读天然合规
> AGENTS.md #15/#20（不写内存、不碰设备 BAR）。**取证 ex4 已覆盖之外的字段**，
> 避免重复（ex4.1 fd→kvm、ex4.2 VMCS cpu/revision、ex4.3 pi_desc nv/ndst、
> ex4.4 EPT 根双路径、ex4.5 xarray tag）。

---

## 基础设施

| 组件 | 作用 |
|---|---|
| `scripts/crash/common.sh` | vmlinux 探测 / 模块符号准备（`crash_prep_mod_symbols <cache> [mods...]`）/ KASLR 偏移 / QEMU 检测 |
| `scripts/crash/kvm-chain.sh` | 黄金链快照（fd→kvm→vcpu→vmx→VMCS/PI/EPT），KEY=VALUE + CROSS_* |
| `scripts/crash/crash-probe.sh` | 通用探针：`<cmdfile> [--env 快照] [--out 前缀] [--mods "vfio vhost"]`；`p EXPR` 自动解析为 KEY（表达式规范化），`@KEY@` 占位符替换 |
| `scripts/crash/experiment-lib.sh` | 五段式判据（ck/ck_ne/ck_range/ck_inc/verdict）+ `get_chain_snapshot` / `run_probe` |

每个 phase 实验目录：`practice/exN-crash-<slug>/`（`README.md` + `run.sh` + `probe.cmd`）。
`run.sh` source experiment-lib.sh，打印理论/预测 → 取快照 → 跑探针 → 判据 → 反馈。

**模块符号注意**：vfio/vhost/kvm_intel 的结构体类型在各自 `.ko` debuginfo 里，
不在 vmlinux——探针需 `--mods` 显式加载（已验证 vfio_device/vhost_dev/vmcs_config/
vfio_pci_core_device 可解析）。私有结构（iommu_group/vfio_group/dmar_domain）在
vmlinux DWARF 里可解析（已验证）。

---

## 实验矩阵

### phase0-kvm-framework — ex5-crash-kvm-struct
- **理论来源**：三层 fd / VM 全局链表 / memslot 双缓冲 + SRCU（kvm_host.h:762/782/784/854，annotations §memslot）。
- **预测**：① `vm_list` 上的 kvm 数 == 宿主运行中的 KVM VM 数；② 每个 kvm `created_vcpus ≥ online_vcpus`；③ `memslots[0]` RCU 指针指向 `__memslots[0][0]`（双缓冲 inactive 份内容一致）；④ 首个 memslot `base_gfn/npages/userspace_addr` 与 QEMU `info mtree` 一致；⑤ `vcpu->requests` 是 KVM_REQ_* 位掩码。
- **判据**：vm_list 计数对照 `crash_detect_qemu`；created≥online；memslot 指针自洽；npages>0。
- **探针**：`vm_list` 遍历、`kvm->created_vcpus/online_vcpus`、`memslots`/`__memslots`、`kvm_memory_slot` 字段、`vcpu->requests`。
- **环境**：任一 KVM VM。**增量**：ex4.1 只指认单个 kvm，本实验取证 VM 群体与 memslot 双缓冲。

### phase1-cpu-virt — ex6-crash-vmcs-cpuid
- **理论来源**：VMCS 软件缓存 / MSR 交集裁剪 / MSR Bitmap 打洞 / CPUID 过滤（vmcs.h:47/61/72，capabilities.h:56，vmx.c:504，asm/kvm_host.h:858）。
- **预测**：① 非嵌套时 `loaded_vmcs == &vmx->vmcs01`；② `controls_shadow` 的 pin/exec/secondary 与全局 `vmcs_config` 一致（MSR 交集裁剪结果）；③ `msr_bitmap` 读区 TSC(0x10) 位=0（放行）、写区 EFER(0xC0000080) 位=1（拦截）；④ `cpuid_entries` 含 KVM_SET_CPUID2 灌入的 leaf，leaf 1 的 VMX 位被清。
- **判据**：指针相等；shadow vs vmcs_config 位对照；bitmap 位 rd 解码；cpuid leaf 存在。
- **探针**：`vmx->vmcs01/loaded_vmcs`、`controls_shadow.*`、`vmcs_config.*`、`rd msr_bitmap`、`vcpu->arch.cpuid_entries[0..2]`。
- **环境**：KVM VM + `--mods kvm_intel`。**增量**：ex4.2 只做 cpu/revision/pin-bit7，本实验取证裁剪与 bitmap。

### phase2-mem-virt — ex7-crash-ept-spte
- **理论来源**：SPTE 位布局 / TDP 多根 / A/D 软件脏位（mmu_internal.h:52/80/83，asm/kvm_host.h:1474/337，spte.c:33）。
- **预测**：① `tdp_mmu_roots` 可遍历，每个 sp `role.direct=1`、`level∈{3,4,5}`；② 从 `sp->spt` rd 出的 SPTE 低位 R/W/X 与 memslot 权限一致；③ `shadow_dirty_mask` 在 A/D 关闭时非 0（软件脏位）；④ memslot `base_gfn→userspace_addr` 是 SPTE 解码对照基准。
- **判据**：role 解码；SPTE 位 rd；shadow_dirty_mask 全局读；gfn 换算。
- **探针**：`tdp_mmu_roots` list、`sp->role/gfn/spt`、`rd -p` SPTE（经 vtop）、`shadow_dirty_mask`、memslot。
- **环境**：KVM VM。**增量**：ex4.4 只做单根双路径，本实验**真正 rd 出 SPTE 做位解码**（补练习 1 不可行的 GDB 节）。

### phase3-iommu — ex5-crash-iommu-tables
- **理论来源**：RID 选表 / 两级翻译 / 默认域 vs 实际域（intel/iommu.h:559/575/601/712，iommu.c:47，iommu.h:208）。
- **预测**：① `intel_iommu->agaw` 与硬件能力一致；② 按设备 BDF 算索引 rd `root_entry/context_entry`，context 的 SSPTPTR 指向 `dmar_domain->pgd`；③ `iommu_group->domain` 与 `default_domain` 可不同（VFIO 接管后）；④ `dmar_domain->pgd` 逐级 rd 得 IOVA→HPA。
- **判据**：agaw∈{3,4,5}；context 指针==domain pgd；domain 指针对照 sysfs type。
- **探针**：`dmar_drhd_units` list→intel_iommu、`root_entry/context_entry` rd、`dmar_domain->pgd/agaw`、`iommu_group->domain/default_domain`。
- **环境**：物理 VT-d 宿主（本机有）。**增量最大**：硬件 root/context/页表只有 crash 能直读。

### phase4-pcie — ex5-crash-pci-topology
- **理论来源**：bus 号递归分配 / ACS cap 缓存 / PF-VF（pci.h:336/339/539/518/515/456/662/672）。
- **预测**：① `pci_root_bus->number=0`；② 子 bus 的 `self`（bridge pci_dev）`subordinate == 子bus->busn_res.end`、secondary==子bus number；③ 有 ACS cap 的设备 `acs_cap≠0`（无 cap 的 RCiEP 走 quirk，见 AGENTS #11）；④ VF `is_virtfn=1` 且 `physfn` 指向 PF。
- **判据**：bus 号不变量；acs_cap 对照 lspci；dev -p 树对照 lspci -t。
- **探针**：`pci_root_bus`、`children` list→pci_bus→self、`pci_dev->subordinate/acs_cap/ats_cap/is_virtfn/physfn`、`dev -p`。
- **环境**：宿主 PCIe。**增量**：ex1-4 用 lspci/setpci 用户态视角，本实验内核结构体直证。

### phase5-interrupts — ex7-crash-irte-irqfd
- **理论来源**：IRTE 两格式 / posted 标志区分 / irqfd 配对（dmar.h:201，irq_remapping.c:43/52，kvm_irqfd.h:39，kvm_host.h:695）。
- **预测**：① `kvm->irq_routing` 的 GSI 路由单目标 vCPU 才可 Posted 化；② VFIO IRQ 的 `irq_2_iommu.posted_vcpu=1`（guest PI）区别于 `posted_msi`（宿主）；③ `irte` 的 pst(IM)=1、pda 反推 pi_desc 物理地址；④ `kvm_kernel_irqfd` 的 consumer.token==eventfd。
- **判据**：irte pst 位；posted_vcpu vs posted_msi；irqfd token 对照。
- **探针**：`kvm->irq_routing`、`irq_2_iommu`、`intel_ir_data->irte_entry`、`irte` 位、`kvm_kernel_irqfd`。
- **环境**：VFIO 直通 VM（pi-test-vm，4b:00.0）+ `--mods kvm_intel`。**增量**：ex4.3 只做 pi_desc，本实验取证 IRTE 与 irqfd 接缝。

### phase6-virtio — ex2-crash-vhost
- **理论来源**：vhost 数据面卸载 / worker 线程 / ioeventfd-irqfd（vhost.h:174/93/87/39，net.c:133）。
- **预测**：① `vhost_dev->mm == QEMU 进程 mm`（kthread_use_mm 直访 guest）；② `vqs` 队列数 == virtio-net 队列对×2+ctrl；③ `vhost_virtqueue->kick/call_ctx` 挂接 eventfd；④ `vhost_vring_call->irq_bypass_producer` 与 KVM consumer 配对；⑤ worker 线程存在。
- **判据**：mm 指针相等；vq 计数；call/kick 非空；worker task 存在。
- **探针**：`vhost_dev->mm/umem/vqs/worker_xa`、`vhost_virtqueue->kick/call_ctx`、`vhost_vring_call`、`vhost_worker`。
- **环境**：vhost=on 的 VM（vhost-vm，tap）+ `--mods vhost vhost_net`。**增量**：现有只有 iperf 吞吐对比，本实验直证内核数据面结构。

### phase7-vfio — ex4-crash-vfio
- **理论来源**：容器/组/设备三层 / DMA ownership / IOVA→HPA（vfio.h:37，vfio_pci_core.h:58，vfio.h:70，type1.c:63/88，iommu.c:47）。
- **预测**：① `vfio_device->group/kvm` 关联正确；② `vfio_pci_core_device->pdev` 指向 4b:00.0；③ `vfio_group->iommu_group` 与 sysfs group 35 一致；④ `vfio_iommu->dma_list` 含 IOVA→pfn 映射；⑤ `iommu_group->owner_cnt` 反映认领。
- **判据**：pdev BDF==0x4b00；group 号；dma_list 非空；owner_cnt>0。
- **探针**：fd16→vfio_device_file→device、`vfio_pci_core_device->pdev`、`vfio_group`、`vfio_iommu->dma_list`、`iommu_group->owner_cnt/domain`。
- **环境**：VFIO VM + `--mods vfio_pci_core vfio_iommu_type1 vfio`。**增量**：现有 kprobe 时序结论的静态结构对照（呼应勘误 3）。

### phase8-timer-virt — experiment4-crash-kvmclock
- **理论来源**：kvmclock/pvclock / TSC offset-scaling / master clock / LAPIC timer（asm/kvm_host.h:1367/892/906/921/1389，pvclock-abi.h:26，lapic.h:45）。
- **预测**：① `kvm->arch.kvmclock_offset` 是 KVM_SET_CLOCK 后的偏移；② `use_master_clock` 与 `kvm_update_master_clock` tracepoint 一致；③ `vcpu->arch.tsc_offset/tsc_scaling_ratio` 满足 guest_TSC=host×ratio+offset；④ `hv_clock` pvclock version 偶数（seqlock 稳定）；⑤ `lapic_timer.period/timer_advance_ns` 非负。
- **判据**：pvclock version 偶数；tsc ratio≠0；master clock 布尔；period>0。
- **探针**：`kvm->arch.kvmclock_offset/use_master_clock/master_kernel_ns`、`vcpu->arch.tsc_offset/tsc_scaling_ratio`、`hv_clock`、`apic->lapic_timer.*`。
- **环境**：KVM VM。**增量**：experiment1-3 在 guest 侧读，本实验宿主侧结构直证。

### phase9-capstone — ex-crash-minivmm（project 配套）
- **理论来源**：minivmm ioctl 序列的内核落点 / irqchip 载体 / ioeventfd-irqfd（kvm_host.h:762，irq.h:49，ioapic.h:74，eventfd.c:700）。
- **预测**：① minivmm 进程 fd→kvm 链 `userspace_pid==minivmm pid`；② 无 MP 表时 `kvm->arch.vpic` 活跃（8259 tick）、装 MP 表后 `vioapic` 路由；③ ioeventfd/irqfd 实体存在（project2 下沉）；④ 与 QEMU VM 结构对比（同 KVM 不同 VMM）。
- **判据**：userspace_pid；vpic/vioapic 指针；ioeventfd 计数。
- **探针**：复用 kvm-chain（minivmm 自动检测）+ `kvm->arch.vpic/vioapic`、`kvm->ioeventfds`、`kvm->irq_routing`。
- **环境**：宿主跑 minivmm（或 VM 主轨 L2）。**增量**：把毕业作品自己的 ioctl 序列在活内核指认。

### phase10-performance — bench-crash-halt-ple（E6）
- **理论来源**：halt-polling 自适应 / PLE 窗口 / PML 门控（kvm_main.c:78/83/88/93，kvm_host.h:355/858/790，vmx.c:203/206，vmx.h:332/337）。
- **预测**：① 全局 `halt_poll_ns` 内存值 == /sys/module 实读；② `vcpu->halt_poll_ns ≤ kvm->max_halt_poll_ns`；③ `vmx->ple_window` 几何增长轨迹（vs 全局默认 4096）；④ `nr_memslots_dirty_logging=0` 时 PML 不记（pml_pg 可空）；⑤ halt stat 计数器非负。
- **判据**：全局值对照 sysfs；per-vcpu≤上限；ple_window≥默认；stat 单调。
- **探针**：全局参数变量、`vcpu->halt_poll_ns`、`kvm->max_halt_poll_ns`、`vmx->ple_window/pml_pg`、`kvm->nr_memslots_dirty_logging`、`vcpu->stat`。
- **环境**：KVM VM + `--mods kvm_intel`。**增量**：E1-E5 是 perf/bpftrace 测量，本实验结构级取证参数与窗口实际值（呼应 parameters.md 单一来源：只读存在性/实际值，默认值仍引 parameters.md）。

### phase11-debugging — ex4.6-crash-vcpu-stuck（续编）
- **理论来源**：vCPU 卡死的状态判据（kvm_host.h:335/343，mode/requests/wait）。
- **预测**：① 运行中 vCPU `mode=IN_GUEST(1)` 或 blocking `wait.task≠0`；② 卡死 vCPU `requests` 有未处理位且 `mode=OUTSIDE(0)` 持续；③ `wait.task` 指向阻塞的 task。
- **判据**：mode∈{0,1,2}；requests 位解码；wait.task 对照 task。
- **探针**：`vcpu->mode/requests/wait.task/preempted`、`vcpu->stat`。
- **环境**：KVM VM。**增量**：ex4.1-4.5 是结构指认，本实验是诊断场景应用（README 决策树的结构级分支）。

---

## 运行

```bash
# 单 phase（示例 phase3）
sudo phase3-iommu/practice/ex5-crash-iommu-tables/run.sh
# 全部（开发/回归）
sudo scripts/crash/run-all-experiments.sh
```

## 状态

| phase | 实验 | 状态（2026-12-01 宿主 6.8.0-51） |
|---|---|---|
| 0 | ex5-crash-kvm-struct | run.sh PASS（双缓冲 memslots[0]==&__memslots[0][node_idx]，vm_list 计数） |
| 1 | ex6-crash-vmcs-cpuid | run.sh PASS（loaded_vmcs==&vmcs01，pin shadow==config） |
| 2 | ex7-crash-ept-spte | run.sh PASS（真实 SPTE 位解码）+ **run-walk.sh PASS**（GPA 0x1100000→四级 EPT→PTE→HPA 0x956100000，物理内容 vs /proc/qemu/mem 互证） |
| 3 | ex5-crash-iommu-tables | run.sh PASS（root/context entry present，SSPTPTR 非 0） |
| 4 | ex5-crash-pci-topology | run.sh PASS（bridge->subordinate==子bus 指针） |
| 5 | ex7-crash-irte-irqfd | run.sh PASS（consumer.token==producer.token，nr_rt_entries=26） |
| 6 | ex2-crash-vhost | run.sh PASS（vhost_dev->mm==kvm->mm，nvqs=2） |
| 7 | ex4-crash-vfio | run.sh PASS（pdev=4b:00.0，owner_cnt=1，domain≠default_domain） |
| 8 | experiment4-crash-kvmclock | run.sh PASS（hv_clock.version 偶数，ratio=2^48） |
| 9 | ex-crash-minivmm | run.sh PASS（userspace_pid==minivmm，vpic/vioapic 非空） |
| 10 | bench-crash-halt-ple (E6) | run.sh PASS（halt_poll_ns 内存==sysfs，ple_window≥全局） |
| 11 | ex4.6-crash-vcpu-stuck | 集成进 ex4（mode/wait.task/preempted 判据） |

> 探针验证 = crash-probe 表达式在宿主 DWARF 实测取到值；run.sh PASS = 五段式
> 判据全 ✓。所有结构成员以 DWARF 为准（6.8 与 6.12.93 差异已在探针中处理：
> pci_dev->subordinate 是 pci_bus*、devfn 非 busfn、root/context entry 是 lo/hi、
> hv_clock 在 kvm_vcpu_arch、stat 计数器在 stat.generic、irqfds.items、
> vhost_dev 是 vhost_net 首成员可直接 cast）。
