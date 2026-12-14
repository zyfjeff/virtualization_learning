# phase2 ex7：EPT SPTE 直读位解码

> crash live 结构取证实验（五段式）。设计来源：[`phase11-debugging/crash-live-experiments.md`](../../../phase11-debugging/crash-live-experiments.md)；
> 方法论与生产纪律：[`crash-live.md`](../../../phase11-debugging/crash-live.md)。只读，合规 AGENTS #15/#20。

## 验证的理论
kvm_mmu_page.role/gfn/spt、从 spt 直读真实 SPTE 做 R/W/X/A 位解码、shadow_dirty_mask（A/D 模式）。补练习1不可行的 GDB 节。

## 运行
```bash
sudo ./run.sh            # 完整五段式
sudo ./run.sh --dry-run  # 只看理论与预测
```

## 环境
KVM VM。

## 判据与反馈
见 `run.sh` 输出（预测先行 → 观察 → ✓/✗/~ 对照 → PASS/FAIL/INCONCLUSIVE → 下一问）。
探针命令在 `probe.cmd`；原始 crash 日志路径在运行结尾打印。

## 补充：GPA → EPT 走表 → HPA（`run-walk.sh`）

给定一个 GPA，逐级走 EPT 页表定位叶 PTE，算出它映射到的 HPA，并独立交叉验证。

```bash
sudo ./run-walk.sh                 # 默认 GPA=0x1100000，取 VFIO 直通 VM
sudo ./run-walk.sh 0x1100000 <pid> # 指定 GPA 与 VM pid（GPA 须已映射）
```

**走表原理**（SDM Vol.3C §29.3，四级 EPT）：

```
EPTP = root_mmu.root.hpa & 0x0000fffffffff000      （PML4 表物理地址）
PML4E = *(EPTP + ((GPA>>39)&0x1ff)*8)              present? → 下级表 = PML4E & phys_mask
PDPTE = *(PML4表 + ((GPA>>30)&0x1ff)*8)            PS(bit7)=1 → 1GB 大页
PDE   = *(PDPT表 + ((GPA>>21)&0x1ff)*8)            PS(bit7)=1 → 2MB 大页
PTE   = *(PD表  + ((GPA>>12)&0x1ff)*8)
HPA   = (PTE & 0x0000fffffffff000) + (GPA & 0xfff)
```

每级表都是 KVM 分配的普通内核页，经直接映射（`物理地址 + page_offset_base`）用
gdb 表达式读取——**不碰设备 BAR**（AGENTS #15/#20）。

**独立交叉验证**：扫描 `kvm->memslots[0]->id_hash[128]`（按 `node_idx` 取
`id_node` 双缓冲偏移）找到含该 GPA 的 memslot，得 `HVA = userspace_addr +
(GPA - base_gfn*4096)`；比较 **crash 读 HPA 物理页内容** 与 **`/proc/<qemu-pid>/mem`
读 HVA 内容**——同一物理页的两种视角必须一致。

**实测**（2026-12-01，pi-test-vm）：GPA `0x1100000` → PML4E `0x11e000907` →
PDPTE `0x13dc27907` → PDE `0x280c60907` → PTE `0x600000956100b77` →
HPA `0x956100000`；物理内容与 QEMU 进程内存均为 `0xffffffffffffffff` ✓ PASS。

**关键坑**：① EPT 物理地址掩码是 **bits 51:12 = `0x0000fffffffff000`**，不是
`0xfffffffffffff000`（后者会保留 bits 63:52 的软件位，叶 PTE 如 `0x600...` 会算错）；
② GPA 必须已映射（EPT 按需建表，未访问的 GPA 其 PDE 可能为 0）；③ memslot 是
双缓冲，`id_node[2]` 按 `node_idx` 索引；④ 大页时 PS=1，HPA 用对应级掩码（本实验
判 PS=0 走 4KB 路径，大页为扩展）。
