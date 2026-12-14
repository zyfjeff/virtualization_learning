# AGENTS.md — KVM 深度学习项目的 AI 协作指南

> 面向任意编码/写作 Agent，是本项目 AI 协作规范的唯一来源（`CLAUDE.md` 已指向此文件）。

## 项目定位

面向 **有用户态 VMM 经验（QEMU/crosvm）的读者**，基于 Linux 6.12.93 源码深入 KVM 内核态实现。产出物主要是**技术文档 + 可运行示例**，不是产品代码。因此**准确性 > 产出速度**。

```
phase0-kvm-framework/   KVM 框架层
phase1-cpu-virt/        VT-x 硬件基础 + CPU 虚拟化 (CPUID/MSR/指令)
phase2-mem-virt/        内存虚拟化 (EPT/TDP MMU)
phase3-iommu/           IOMMU 层 (phase7 VFIO 的地基)
phase4-pcie/            PCIe 总线与设备直通 (拓扑/ACS/ATS/SR-IOV)
phase5-interrupts/      中断虚拟化 + VT-d IR
phase6-virtio/          virtio / vhost / vhost-user
phase7-vfio/            VFIO 设备直通
phase8-timer-virt/      时钟虚拟化
phase9-capstone/        毕业建造：最小 VMM
phase10-performance/     性能测量方法论 + 独占机制 + 跨章结论索引
phase11-debugging/       KVM 运行时调试与诊断
examples/  scripts/  templates/   (notes/ 与根 shared/ 已清理，见 git 历史)
```

各 phase 下的 `practice/` 存放实践练习。实验 VM 环境在 `scripts/`：

| 目录 | 用途 |
|---|---|
| `scripts/vm/` | 构建内核与 rootfs、启动实验 VM（`boot-vm.sh` 默认启用 KVM） |
| `scripts/trace/` | 宿主侧观测脚本（ftrace + perf） |
| `scripts/images/` | 构建产物，已 gitignore |
| `scripts/shared/` | 9p 共享暂存区 → guest `/mnt/shared` |

入口文档：`scripts/README.md`。

## 强制要求：事实核查

**任何技术结论都必须有源码或规范支撑，禁止凭记忆或推断作答。**

参考资料（路径均已验证存在）：

| 资料 | 路径 | 用途 |
|---|---|---|
| Linux 内核源码 | `/root/code/linux-6.12.93/` | 实现、数据结构、调用流程 |
| QEMU 源码（基线） | `/root/code/qemu-10.1.0-rc2/` | VMM 侧实现、设备模拟、KVM API 调用 |
| QEMU 源码（新版） | `/root/code/qemu-11.1.0/` | vhost-user 新特性等需要较新行为的核查 |
| DPDK 源码 | `/root/code/dpdk/` | vhost-user 后端实现、用户态数据面 |
| Intel VMX 规范 | `spec/intel-vmx.pdf` | VMCS、VM-Exit/Entry、EPT/VPID、Posted Interrupt |
| Intel VT-d 规范 | `spec/intel-vtd.pdf` | IOMMU、中断重映射、IRTE/PI Descriptor |
| Virtio 规范 | `spec/virtio-v1.3-csd01.pdf` | virtqueue、设备类型、feature bits |
| AMD IOMMU 规范 | `spec/amd-virtualization.pdf` | AMD-Vi IOMMU、AVIC (Guest Virtual APIC)、IRTE 格式、GA Log |
| ARM SMMU v3 规范 | `spec/arm-smmuv3.pdf` | ARM SMMUv3 架构、Stage-1/2 翻译、STE/CD 格式、CMDQ 命令 |
| PCIe Base 规范 | `spec/pcie-base-spec-r6.0.pdf` | PCIe 6.0、TLP/DLLP、ACS/ATS/AER、MSI/MSI-X、配置空间 |

已有文档大多以 QEMU 10.1.0-rc2 为基线；phase5 的 `vhost-user-new-features-factcheck-v2.md` 与 `-usecases.md` 基于 11.1.0 + DPDK。**引用时必须写明版本**，两个版本行为不一致时说明差异。

核查流程：

1. **查源码** — grep 函数/结构定义，读实际代码，确认实现细节。
2. **查规范** — `pdftotext` 提取后 grep 章节，确认硬件行为。
3. **交叉验证** — 源码 vs 规范 vs 已有文档，三者必须一致。
4. **标注来源** — 文件路径 + 行号；规范章节号 + 图表号。差异要解释原因。

### 核心原则：硬件优化可能在软件里看不见

**代码只是硬件行为的一个子集。以规范为准，代码为辅。**

典型案例 —— Posted Interrupts 的零 VM-Exit：只看 KVM 的 `handle_external_interrupt_irqoff` 会误以为通知中断总是触发 VM-Exit。但 Intel SDM Section 30.6 明确：当 "process posted interrupts" = 1 且外部中断向量等于 posted-interrupt notification vector 时，硬件以不可中断的方式自动完成「清 ON → PIR→VIRR → 更新 RVI → 评估中断」，**不产生 VM-Exit**，KVM 代码根本不执行。那段 KVM 代码只处理向量不匹配、PI 未启用、嵌套虚拟化、vCPU 迁移等旁路情况。

## 已知陷阱（不要重犯）

1. **IRTE 模式选择位与 DM/DLM** — 区分 Remapped / Posted 的是 `IM` (IRTE Mode) @ bit 15，两种格式都有该位：Remapped 是 `IM=0`，Posted 是 `IM=1`。**不要写成 `DM=0`/`DM=1`**。Remapped 格式里 `DM` (Destination Mode) @ bit 2 与 `DLM` (Delivery Mode) @ bits 7:5 是两个不同字段，别把 DLM 叫成 DM。（VT-d Spec 9.9 / Figure 9-9 与 9.10 / Figure 9-10）Linux 源码里这个位**不叫 `IM`**，叫 `pst`（Posted 联合体里是 `p_pst`），见 `include/linux/dmar.h:212` 与 `:240` —— 搜不到 `IM` 不代表内核用了别的位。
2. **向量字段命名与取值（VV ≠ NV）** — IRTE 里是 `VV` (Virtual Vector) @ bits 23:16，是 **guest 中断向量**（写入 PIR 的位索引，spec 9.10："the vector associated with the interrupt requests posted through this IRTE"）；PI Descriptor 里才是 `NV` (Notification Vector) @ bits 279:272，是**宿主通知向量**（spec 9.11："the physical vector used for the notification event"）。**两者值不同**：内核 `irte_pi.p_vector = vcpu_pi_info->vector`（guest MSI 向量，`irq_remapping.c:1273`），而 `pi_desc.nv = POSTED_INTR_VECTOR`（`vmx.c:4879`，=0xf2，`irq_vectors.h:87`）。旧版本"值相同"的说法是错的（2026-11-25 核查更正）。（VT-d Spec 9.10 vs 9.11）
3. **向量空间** — 不存在"全局共享 256 个 vector"。每 CPU 独立 LAPIC、各约 230 个可用 vector，唯一性是 `(CPU_ID, vector)`。
4. **PDA 位范围** — `PDAL` bits 63:38（对应地址 bits 31:6），`PDAH` bits 127:96（对应地址 bits 63:32），共 58 位，64 字节对齐。（VT-d Spec 9.10）
5. **VFIO MSI-X 直通流程** — QEMU 始终在中间协调：Guest 写 MSI-X 表 → QEMU 拦截 (`msix_table_mmio_write`) → `KVM_SET_GSI_ROUTING` + `VFIO_DEVICE_SET_IRQS` → VFIO 内核驱动设置 IRTE。参考 `hw/pci/msix.c:221`、`hw/vfio/pci.c:487`、`accel/kvm/kvm-all.c:2198`、`drivers/iommu/intel/irq_remapping.c:1352`。
6. **PI 零 VM-Exit** — 见上文核心原则，正常 PI 路径 0 次 VM-Exit、延迟 <1μs。关键词 "without transferring control to the VMM"。（SDM 30.6、VT-d Spec 5.2.5）
7. **启动 VM 必须显式传 `-enable-kvm -cpu host`** — 缺 `-enable-kvm` 时 QEMU **静默**回退 TCG 纯软件模拟，不报任何错，但宿主侧 `kvm:kvm_exit` / `kvm:kvm_entry` 等 tracepoint 零事件，所有 KVM 追踪实验都会得出"没有 VM-Exit"的错误结论；缺 `-cpu host` 则 guest 内看不到 VMX（`VMX: 0 CPUs with VMX support`）。写文档给出 qemu 命令时不要漏掉这两个参数。判断某次运行是否真的走了 KVM：数 `/proc/<qemu-pid>/fd` 里指向 `/dev/kvm` 的引用，走 KVM 时 >0，TCG 时为 0。`scripts/vm/boot-vm.sh` 已默认带上并会在启动前自检。
8. **`CONFIG_X86_POSTED_MSI` 不是 KVM 的 PI** — 内核里有两条都叫 "posted" 的路径，别混：`CONFIG_X86_POSTED_MSI`（6.11+）是**宿主自己**的 MSI 合并优化，与 Guest 无关，在 alloc 阶段由 `posted_msi_supported()` 门控走 `prepare_irte_posted()`（`drivers/iommu/intel/irq_remapping.c:1111`、`:1377`），PDA 指向宿主 per-CPU PI Descriptor；KVM 的 Guest VT-d PI 走 `intel_ir_set_vcpu_affinity()`（`:1248`），PDA 指向 **vCPU 的** PI Descriptor。两者在 `struct irq_2_iommu` 里是**两个独立标志** `posted_msi` 与 `posted_vcpu`（`:48-49`）。写文档时必须说清是哪一条。
9. **对 `.isra` / `.constprop` / `.part` 符号下 kprobe，取参不可信** — 这些后缀表示编译器改过函数签名（`.isra` = 参数被标量化替换），**寄存器与源码形参的对应关系不能照原型推断**，而且可能存在多个同名符号（实测 `modify_irte.isra.0` 在本机有两个地址）。必须先在**已知答案的场景**上做对照验证再采信，例如抓 IRTE 时先检查 `SID` 字段是否等于设备 BDF。另外清理 ftrace 状态时 `kprobe_events` 与 `current_tracer` / `set_ftrace_filter` 是**独立**的，只清前者会让下一轮实验被上一轮残留的 `function` tracer 淹没。
10. **`PCI_EXP_TYPE_PCI_BRIDGE` 与 `PCI_EXP_TYPE_PCIE_BRIDGE` 的名字与含义正好相反** — `PCI_EXP_TYPE_PCI_BRIDGE` = 0x7 = "PCIe to PCI/PCI-X Bridge"，`PCI_EXP_TYPE_PCIE_BRIDGE` = 0x8 = "PCI/PCI-X to PCIe Bridge"（`include/uapi/linux/pci_regs.h:482-483`）。`lspci` 印的 "PCI-Express to PCI/PCI-X Bridge" 是**前者**。别照名字猜，用 `setpci -s <BDF> <PCIe_Cap+2>.w` 读 `PCI_EXP_FLAGS` bits 7:4 确认。
11. **ACS 判定：`ACSCap` 里的 `-` 不算失败** — `pci_acs_flags_enabled()` 先按设备声明的 `ACSCap` 掩掉要求集（`drivers/pci/pci.c:3598`，`acs_flags &= (cap | PCI_ACS_EC)`），**没声明的能力被当作硬连线已启用**。只有「Cap 里有、Ctl 里没开」才算不通过。另外 `REQ_ACS_FLAGS` 只含 SV/RR/CR/UF（`drivers/iommu/iommu.c:1383`），`TransBlk-` / `EgressCtrl-` 与判定无关。更靠前的一层是 **quirk**：`pci_acs_enabled()` 开头先调 `pci_dev_specific_acs_enabled()`（`drivers/pci/pci.c:3624`），命中就直接定论、PCIe 类型判断根本不执行。x86 上 `{ PCI_VENDOR_ID_INTEL, PCI_ANY_ID, pci_quirk_rciep_acs }`（`drivers/pci/quirks.c:5122`）把**所有 Intel RCiEP** 判成隔离成立，即使它们没有 ACS capability —— 分析 Intel 平台的分组结果时必须先查这一层。
12. **`pci_enable_acs()` 的 quirk 判据是反的** — 源码写的是 `if (pci_dev_specific_enable_acs(dev)) enable_acs = true;`（`drivers/pci/pci.c:1083`，外面还包着一层 `if (pci_acs_enable)` @ `:1082`）。`pci_dev_specific_enable_acs()` 命中 quirk 时返回 **0**、没命中返回 **-ENOTTY**（`drivers/pci/quirks.c:5438`），所以**「没有 quirk」才会走标准写入**，命中 quirk 反而跳过（quirk 自己写过寄存器了）。照返回值字面猜方向会得出完全相反的结论。另外 `pos = dev->acs_cap; if (!pos) return;`（`:1087-1089`）意味着没有 ACS capability 的设备根本走不到标准写入。
13. **ACS 不是只读的，真有内核参数能改它** — 与「ACS 是硬件能力、没法用参数打开」这句流传的话相反：检测到 IOMMU 时 `pci_request_acs()`（`drivers/iommu/intel/dmar.c:935` 调用）会让 `pci_acs_init()` → `pci_std_enable_acs()`（`drivers/pci/pci.c:1052`）在每次 probe 时**主动写 `ACS Control`**（SV/RR/CR/UF 按 cap 掩码全开；`TB` 只给 `external_facing` / `untrusted` 设备或 `pci=noats`），复位恢复路径 `pci_restore_state()`（`:1963`）还会再写一次。上游真实存在的两个参数是 `pci=disable_acs_redir=`（`Documentation/admin-guide/kernel-parameters.txt:4657`，文档自己标注 "this **removes** isolation"）与 `pci=config_acs=`（`:4666`，"this **may remove** isolation"）；`pcie_acs_override=` 仍然不是上游代码。**`config_acs` 的标志串是从右往左解析的**（`__pci_config_acs()` 的 `end = delimit - p - 1` / `end--`，`pci.c:976-997`），文档示例 `pci=config_acs=10x` 表示的是「RR 开、TB 关、SV 不动」，从左往右读会配反。
14. **ATS 的三个命名与时序坑** — (a) `STU` 是 **Smallest Translation Unit**，不是缓存粒度；寄存器里存的是位移量之差（`drivers/pci/ats.c:115`：`PCI_ATS_CTRL_STU(dev->ats_stu - PCI_ATS_MIN_STU)`，`PCI_ATS_MIN_STU`=12），字段值 `n` 表示 2^(12+n) 字节。(b) `PCI_ATS_CAP` 的 Page Aligned Request 在 **bit5**（`0x0020`，`include/uapi/linux/pci_regs.h`），不是 bit15。(c) Invalidate Queue Depth 的 `0` 有两种身份，别混：寄存器字段值 `0` 按 ATS spec 表示「可收 32 个 Invalidate Request」，`pci_ats_queue_depth()` 因此对 PF 返回 `PCI_ATS_MAX_QDEP` = 32（`ats.c:179`）；而**返回值** `0` 表示「该 function 不独占失效队列」，VF 走的就是这条路（`ats.c:175-176`：`if (dev->is_virtfn) return 0;`）。(d) VT-d spec Section 4.5.2 的关闭时序（quiesce → 清 `E` → global Device-TLB Invalidate + Wait → 改 context entry）用词是 "Recommended / should"，**Linux 的实现把第 3、4 步调换了**：`device_block_translation()`（`drivers/iommu/intel/iommu.c:3394`）在 `:3407` 清 `E`、`:3413` 清 context entry，Device-TLB 失效推迟到 `__context_flush_dev_iotlb()`（`pasid.c:885`），而它开头就有 `if (!info->ats_enabled) return;` —— 写文档时不要说成「Linux 严格按规范顺序做」。详见 [phase6 1.5](phase7-vfio/README.md#15-acs-与-ats直通依赖的两个-pcie-能力)。
15. **VFIO 直通实验：设备被内核驱动挂着时，禁止 unbind、禁止 `/dev/mem` 摸 BAR** — 2026-08-31 实测挂死事故：直通存储设备（`4b:00.0`）绑 `virtio-pci` 做对照时，udev 扫描 I/O 在途（设备恰好停止完成请求），此时发 unbind → `virtblk_remove→del_gendisk` 等 opener/在途 I/O 死等并**持有 device_lock**，随后任何访问该设备 sysfs 的进程（连 `cat driver_override` 都算，`driver_override_show→mutex_lock`）级联进 D 状态，整机不可操作、只能硬重启。规则：① unbind/复位前先确认无在途 I/O、无 opener（`udevadm settle`、`/sys/block/vdX/inflight`、`fuser`）；② 绝不通过 `/dev/mem` 读写正被驱动着的设备的 BAR（读寄存器也可能扰动设备状态），要看寄存器走 VFIO device fd；③ 对可疑设备的一切 sysfs 访问用 `timeout` 包裹，发现 D 状态级联立刻停手，改用 `/proc/<pid>/stack` 定位、PCI 级复位（FLR / bus reset）恢复；④ 实验结束把直通设备恢复到安全绑定（`vfio-pci`）再收工。完整复盘见 `phase9-capstone/corrections.md` F 节。
16. **直通设备的寄存器布局可能是动态的，禁止按"静态布局"做换算/截留** — `4b:00.0`（legacy virtio-pci）的 BAR0 布局随**自身** MSI-X Enable 切换：未启用时 config@0x14；`VFIO_DEVICE_SET_IRQS` 启用后 0x14/0x16 变为 config/queue 向量寄存器（默认 `0xFFFF`=NO_VECTOR）、config 移到 0x18（`msixdump -a` 实测，见 `phase9-capstone/corrections.md` G 节）。按静态布局做 `-4` 换算 + 截留向量寄存器曾同时造成两个故障：guest 容量低 32 位读成全 1（两个 `0xFFFF` 寄存器拼 32 位恰为 `0xFFFFFFFF`）、设备学不到队列→MSI-X 表项映射而「完成请求也不发中断」。规则：给直通设备写任何地址换算/截留逻辑前，先用 VFIO device fd 做「启用前/后」对照 dump 验证；本例的正确答案是**纯透传**。
17. **VFIO 的 `SET_IRQS` 对 MSI-X 没有 MASK/UNMASK，mask 位只能直写物理表** — `drivers/vfio/pci/vfio_pci_intrs.c:854-857` 对 MSI/MSI-X 的 `ACTION_MASK/UNMASK` 直接留空（"XXX Need masking support exported"）。guest 的 Vector Control 写要由 VMM 直接 `pwrite` 到物理 MSI-X 表（宿主内核对自家设备也是直写：`pci_msix_write_vector_ctrl`，`drivers/pci/msi/msi.h:43-55`）；物理表的 addr/data 归内核（宿主 MSI 消息），VMM 永不覆写。另有两个时序要点：(a) 武装（`SET_IRQS` TRIGGER）时内核 `request_irq(flags=0)` → `irq_startup` → `pci_msix_unmask` 会**无条件放行**所有武装向量（`vfio_pci_intrs.c:510`），而 guest 清 MASKALL 那一刻恰好是 `msix_mask_all` 写的全 mask（`msix_capability_init` 顺序 `drivers/pci/msi/msi.c:725→740→756→758`），武装后需把影子表 ctrl 同步写回物理表拉齐。(b) guest 启用 MSI-X 的时序判据是**清 Function Mask（W2）**，不是置 Enable（W1 = ENABLE|MASKALL 只是让表可访问，`msi.c:720-726`）。
18. **Posted IRTE 没有 destination 字段，vCPU 迁移不写 IRTE** — Posted 格式 IRTE（VT-d 9.10 Figure 9-10）字段只有 P/FPD/AVAIL/URG/IM/VV/PDA/SID/SQ/SVT，**没有 Dest_ID**；通知目标由 PDA 指向的 PI Descriptor 的 **NDST**（bits 319:288，属 PID 非 IRTE）决定。vCPU 迁移只由 `vmx_vcpu_pi_load()` 原子更新 NDST，**不写 IRTE、不刷 IEC**。`intel_ir_set_vcpu_affinity()`（`irq_remapping.c:1248`）只在路由变更（KVM_SET_GSI_ROUTING/irqfd）时调；`__intel_ir_reconfigure_irte()` 在 `posted_vcpu && !force_host` 时**直接 return**（`:1175-1177`），宿主亲和性变更也不动 guest 的 posted IRTE。"迁移要更新 IRTE Dest_ID"是错的（2026-11-25 核查，曾贯穿 phase5 多文件并被勘误误背书）。
19. **通知向量数值** — `POSTED_INTR_VECTOR=0xf2`、`POSTED_INTR_WAKEUP_VECTOR=0xf1`、`POSTED_INTR_NESTED_VECTOR=0xf0`（`arch/x86/include/asm/irq_vectors.h:87-89`）。旧文档写的 0xf7/0xf6 是错的，会误导 trace/grep 实验。
20. **crash live 三纪律 + 两个静默坑** — ① 符号三匹配：vmlinux/模块 debuginfo 必须与运行内核完全一致。Ubuntu 模块符号在 dbgsym 包（`/usr/lib/debug/lib/modules/<ver>/.../*.ko.zst`），crash 不认 zst，须先 `zstd -d` 再 `mod -s`；发行版会回迁补丁，**版本号 ≠ 结构布局**（实测 Ubuntu 6.8.0-51 已有 xarray `vcpu_array`、`kvm_mmu_root_info`），成员用 `whatis` 对着 DWARF 核，凭记忆会错（`vcpus`/`root_hpa` 都不存在，实际是 `vcpu_array`/`root.hpa`，`include/linux/kvm_host.h:785`、`arch/x86/include/asm/kvm_host.h:425,460`）。② 只读：永不 `wr`；`rd -p` 禁止落设备 BAR 物理地址（陷阱 #15 对 crash 同样成立）。③ live ≠ 快照：两次读之间状态会变（实测 vCPU 迁移 ndst 36→50→54），同一实验判据用同一快照，不一致先怀疑漂移判 INCONCLUSIVE。两个静默坑：crash 的 `p` 会吞顶层独立 `-` 号（减法包进括号或分开算）；xarray 节点指针带 bit1（`xa_mk_node`，`include/linux/xarray.h:1250`，减 2 还原），直接解引用读到错位字段。用法坑（banner 校验需固定 KBUILD_BUILD_VERSION、crash 硬编码 `/usr/bin/strings`、8.0.4 在 6.12 需显式 `--kaslr`、stdin 接串口 tty 会假死、脚本勿在 9p 上直接执行）见 `phase11-debugging/crash-live.md` §7.1。

## 文档规范

**课程内容结构**（统一学习循环、README 章节骨架、文件布局与命名、迁移计划）的唯一来源：
`COURSE_FRAMEWORK.md`，可复制模板在 `templates/phase-template/`。本节只规定引用格式与勘误流程。

引用格式：

```markdown
**源码引用**: `arch/x86/kvm/vmx/vmx.c:6912` → `vmx_sync_pir_to_irr()`
**规范引用**: intel-vtd.pdf, Section 9.10 (IRTE for Posted Interrupts), Figure 9-10
```

术语一律采用 Intel 规范写法：

- ✅ Posted 模式 / Remapped 模式 / IRTE Mode (IM) / Virtual Vector (VV) / Handle / Interrupt Format
- ❌ PI 模式（应为 Posted 模式）/ 在 Posted 上下文用 DM / 在 IRTE 上下文用 NV / "IRTE 索引" / "dmar_format"

代码示例必须摘自实际源码，并在首行注明来源：

```c
/* 来源: arch/x86/kvm/vmx/vmx.c:6912 */
int vmx_sync_pir_to_irr(struct kvm_vcpu *vcpu)
{
    ...
}
```

发现已有文档有错：**必须同步修正原文**。勘误记录按瘦身策略（2026-11-25 起）：

- `corrections.md` 只记三类：① **概念性错误**（错误直觉会重犯的陷阱类，带证据与引用）；
  ② **独家复盘/分析**（别处没有的内容，如事故复盘）；③ **待修复/待审计登记**。
- **机械性修复**（行号、phase 编号、typo、格式）只写 git commit message，不记勘误。
- 勘误自引用写"本章 corrections.md"，不带 phase 编号（免疫重编号）。
- **定期蒸馏**：反复出现的陷阱升级进本文件「已知陷阱」或 phase README「陷阱与勘误」节；
  corrections 留证据，读者-facing 的永远是蒸馏后的一行指针。
- 既有勘误条目与编号保留（跨章引用锚点），不回溯清理。

### 性能内容的单一来源

| 内容 | 唯一来源 | 其它章节怎么写 |
|---|---|---|
| 实测性能数字 | 该实验所属章节；跨章汇总在 `phase10-performance/index.md`（A/B/C/D 分级） | **只给指针，禁止复制数字**；没有实测就标"待实测" |
| 模块参数默认值与权限 | `phase10-performance/parameters.md` | 只写"存在吗 / 运行时可改吗"+ `file:line`，不抄默认值 |
| 测量方法（重复、噪声、观测者扰动、清场） | `phase10-performance/measurement.md` | 给指针 |

三条硬约束：

1. `tracing_on=0` **不等于**零开销。
2. tracefs 是**全局**状态：`set_event`、`set_ftrace_filter`、`set_event_pid` **三个**文件上
   带 `O_TRUNC` 的写（`echo x > file`、不带 `-a` 的 `tee`）都会先清掉**全部**已有配置 ——
   `set_event` 清掉所有已启用事件（`kernel/trace/trace_events.c:2411` → `:2422-2423`）；
   `set_ftrace_filter` 把 filter 换成只有本次写入的名字（`kernel/trace/ftrace.c:4536` →
   `:4579-4581`，收尾 `:6438`/`:6478-6479`）；`set_event_pid` 清掉所有已有 PID
   （`kernel/trace/trace_events.c:2432` → `:2442-2444`，但 `:2167-2168` 对空写直接返回，
   所以纯 `: >` 截断就是干净清空）。加用 `>>`，清场要显式写并注明。
   规则唯一来源：`phase10-performance/measurement.md` §5 第 3 条。
3. `kvm:kvm_exit` 在 **trace 文本**里打的是符号名（`reason MSR_WRITE`），在 **BPF** 里
   `args->exit_reason` 才是数字；6.12.93 **没有** `exit_reason_full` 这个字段。
   按 `reason=[0-9]` 去 grep trace 永远抓不到东西。字段与译名链路唯一来源：
   `phase11-debugging/annotations.md` §1.1。

## 常用命令

```bash
# 内核源码
grep -rn "function_name" /root/code/linux-6.12.93/
cd /root/code/linux-6.12.93 && git grep "struct kvm_vcpu {"

# QEMU 源码
grep -rn "VFIO_DEVICE_SET_IRQS" /root/code/qemu-10.1.0-rc2/hw/vfio/
grep -rn "KVM_SET_GSI_ROUTING" /root/code/qemu-10.1.0-rc2/accel/kvm/

# 规范 PDF（poppler-utils）
pdftotext spec/intel-vmx.pdf /tmp/vmx-spec.txt && grep -n "Posted-Interrupt Processing" /tmp/vmx-spec.txt
pdftotext spec/intel-vtd.pdf /tmp/vtd-spec.txt
pdftotext spec/amd-virtualization.pdf /tmp/amd-vtd-spec.txt && grep -n "AVIC\|Guest Virtual APIC\|IRTE.*GuestMode" /tmp/amd-vtd-spec.txt
pdftotext spec/virtio-v1.3-csd01.pdf /tmp/virtio-spec.txt
pdftotext spec/arm-smmuv3.pdf /tmp/smmuv3-spec.txt && grep -n "Stage-2\|STE\|Context Descriptor" /tmp/smmuv3-spec.txt
pdftotext spec/pcie-base-spec-r6.0.pdf /tmp/pcie-spec.txt && grep -n "ACS\|ATS\|MSI-X\|AER" /tmp/pcie-spec.txt

# 实验 VM 环境

> **重要**：VM 环境是所有 phase 实验的基础，必须确保能可靠访问。

### 快速开始

```bash
# 1. 构建镜像（首次需要）
cd scripts/vm
./build-kernel.sh                    # 编译内核（约 10-15 分钟）
sudo ./build-rootfs-ubuntu.sh        # 构建 Ubuntu rootfs（约 5-10 分钟）

# 2. 启动标准 VM
./boot-vm.sh ubuntu --memory 4G --cpus 4 --queues 4

# 3. 在 VM 串口控制台中登录
# 用户名: root
# 密码: root（或无密码，直接按回车）
```

### VM 启动配置

| 场景 | 命令 | 说明 |
|------|------|------|
| **标准实验** | `./boot-vm.sh ubuntu --net user` | 基础配置，user 网络 |
| **IOMMU 实验** | `./boot-vm.sh ubuntu --net user --qemu "-machine q35,kernel-irqchip=split -device intel-iommu,intremap=on"` | 启用 vIOMMU |
| **完整 IOMMU** | `./boot-vm.sh ubuntu --net user --qemu "-machine q35,kernel-irqchip=split -device intel-iommu,intremap=on,caching-mode=on"` | 启用 caching-mode |
| **性能测试** | `./boot-vm.sh ubuntu --net tap --queues 4 --memory 8G --cpus 8` | tap 网络，多队列 |
| **纯软件模拟** | `./boot-vm.sh ubuntu --tcg` | 不用 KVM，用于对比 |

### VM 访问方式

#### 方式 1：串口控制台（**推荐**，最可靠）

VM 启动后直接进入串口控制台，可以立即交互：

```bash
# 启动 VM（前台运行）
./boot-vm.sh ubuntu --net user

# VM 启动完成后，直接看到登录提示符：
# Ubuntu 22.04 LTS kvm-study ttyS0
# kvm-study login: root
# root@kvm-study:~#

# 退出 VM: Ctrl-A X
```

**优点**：
- 立即访问，无需等待 SSH 服务
- 可以看到完整的启动日志
- 适合调试和实验

**缺点**：
- 前台运行，占用终端
- 无法同时执行其他命令

#### 方式 2：后台运行 + 串口日志

```bash
# 后台启动 VM
./boot-vm.sh ubuntu --net user > /tmp/vm.log 2>&1 &
VM_PID=$!

# 查看启动进度
tail -f /tmp/vm.log

# 等待 VM 启动完成（看到 "login:" 提示符）
grep -q "login:" /tmp/vm.log && echo "VM 已就绪"

# 停止 VM
kill $VM_PID
```

#### 方式 3：SSH 访问（**不推荐**，经常失败）

```bash
# user 网络模式下，SSH 端口转发到 2222
ssh -p 2222 root@localhost

# 如果连接超时，等待 30-60 秒后重试
# SSH 服务在 VM 内可能启动较慢
```

**已知问题**：
- SSH 服务启动慢，经常超时
- 熵池不足导致 SSH 初始化延迟
- 建议使用串口控制台代替

### VM 管理脚本

```bash
# 查看 VM 状态
ps aux | grep qemu | grep kvm-study

# 查看端口监听
ss -tlnp | grep 2222

# 停止所有 VM
pkill -9 -f "qemu.*kvm-study"

# 查看 VM 日志
tail -100 /tmp/vm.log
```

### 共享目录

VM 自动挂载共享目录到 `/mnt/shared`：

```bash
# 在 host 上放置文件
echo "test data" > scripts/shared/test.txt

# 在 VM 内访问
cat /mnt/shared/test.txt

# 从 VM 复制文件到 host
cp /path/in/vm /mnt/shared/
```

### IOMMU 实验环境验证

```bash
# 在 VM 内验证 vIOMMU
dmesg | grep -i "DMAR\|IOMMU"
# 应该看到: DMAR: Intel(R) Virtualization Technology for Directed I/O

# 检查 IOMMU 组
ls /sys/kernel/iommu_groups/
# 应该看到多个组目录

# 检查域类型
for g in /sys/kernel/iommu_groups/*/type; do
  echo "$g: $(cat $g)"
done
# 应该看到: DMA 或 identity

# 检查设备
lspci | grep -i "DMA\|IOMMU"
```

### 常见问题

#### Q1: VM 启动后黑屏，无输出
**解决**：确保使用 `-nographic` 参数（boot-vm.sh 默认已包含）

#### Q2: SSH 连接超时
**解决**：使用串口控制台代替，或等待 60 秒后重试

#### Q3: vIOMMU 未识别
**解决**：
- 确保使用 `-machine q35` 参数
- 检查内核命令行是否包含 `intel_iommu=on`
- 在 VM 内执行 `dmesg | grep DMAR` 查看错误

#### Q4: 网络不通
**解决**：
- user 网络：检查端口转发配置
- tap 网络：检查 tap 设备和桥接配置
- 在 VM 内执行 `ip addr` 和 `ping 10.0.2.2`（user 网络网关）

#### Q5: 共享目录未挂载
**解决**：
```bash
# 在 VM 内手动挂载
mount -t 9p -o trans=virtio hostshare /mnt/shared
```

### 确认 KVM 加速

```bash
# 在 host 上检查 VM 是否使用 KVM（0 表示 TCG）
ls -l /proc/$(pgrep -f '^qemu-system-x86_64')/fd | grep -c kvm

# 在 VM 内检查
grep -E "vmx|svm" /proc/cpuinfo | head -1
# 应该看到 vmx 标志
```

# 观测脚本（宿主侧，ftrace + perf）
ls scripts/trace/   # trace-vmexit.sh, kvm-overview.sh 等
```

## 提交前检查清单

- [ ] 查过 Linux 内核源码
- [ ] 涉及 VMM 侧时查过 QEMU 源码
- [ ] 查过对应规范（VMX / VT-d / Virtio / SMMUv3 / PCIe）
- [ ] 字段命名与规范一致
- [ ] 位范围准确
- [ ] 术语符合规范
- [ ] 引用（路径:行号、章节号）完整
- [ ] 代码示例来自实际源码
- [ ] 未重犯上文已知陷阱
- [ ] 用户态与内核态交互描述正确

## 学习原则

1. **准确性优先** — 宁可慢，也要保证准确。
2. **规范为准** — Intel / Virtio 规范是最终标准。
3. **源码为证** — 用实际代码验证理论。
4. **持续改进** — 发现错误立即纠正并回写文档。
