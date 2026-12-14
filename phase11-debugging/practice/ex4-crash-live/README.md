# ex4：crash live 结构状态取证

> 五段式（COURSE_FRAMEWORK §3.5）：理论 → 预测 → 操作 → 对照 → 反馈。
> 方法论与生产纪律：[`../../crash-live.md`](../../crash-live.md)。
> 全程**只读** `/proc/kcore`：不写内核内存、不碰设备（AGENTS.md 陷阱 #15）。

## 📋 取证总览

| 实验 | 验证的理论 | 预测 | 判据 |
|------|-----------|------|------|
| ex4.1 | 三层 fd 模型 → `private_data`（phase0；kvm_main.c:5511/4175-4181） | fd 表有 kvm-vm/kvm-vcpu:N；userspace_pid==QEMU pid；两条路径同一 kvm | 交叉验证全 PASS |
| ex4.2 | VMCS 本体不透明、软件缓存可读（phase1；vmcs.h:15-24/47） | loaded_vmcs->cpu==vcpu->cpu；revision==VMX_BASIC[30:0]；pin bit7 与 PI 一致 | 硬判据 PASS；rdmsr 缺失→INCONCLUSIVE |
| ex4.3 | PI nv 随 blocking 切换、ndst=APIC ID（phase5；posted_intr.c:116/166） | nv∈{242,241} 且与 wait.task 一致；ndst==apicid[vcpu->cpu] | 漂移→INCONCLUSIVE（非 FAIL） |
| ex4.4 | EPT 根双路径互证（phase2；asm/kvm_host.h:425/460/1474） | root.hpa 页对齐；role.level∈{3,4,5}、direct=1；sp->spt 物理==root.hpa | 单根时全 PASS |
| ex4.5 | xarray tag + 版本纪律（横切；xarray.h:1250-1264） | xa_head tag=10→节点减 2；count==vCPU 数；whatis 含 vcpu_array | 解码一致 PASS |

每个实验的【理论来源】【预测】由 `run.sh` 在观察前打印（预测先行）；
所有判据用**同一快照**（`kvm-chain.sh` 一次取证），避免 live 漂移污染对照。

## 🔧 环境准备（转移轨：宿主）

```bash
# 1. crash + 符号（Ubuntu）
apt install crash zstd
apt install linux-image-unsigned-$(uname -r)-dbgsym   # 需 ddebs 源
# 2. 可选：msr-tools（ex4.2 的 VMCS revision 对照）
apt install msr-tools && modprobe msr
# 3. 一个运行中的 KVM VM
../../scripts/vm/boot-vm.sh ubuntu --net user        # 或宿主上任意真实 VM
# 4. 检查
sudo ./run.sh --preflight
```

RHEL 系：`debuginfo-install kernel-$(uname -r)`（vmlinux 与模块符号都在
`/usr/lib/debug/lib/modules/<ver>/`）。脚本自动探测两种布局。

## 🚀 运行

```bash
sudo ./run.sh --dry-run        # 只看理论与预测
sudo ./run.sh                  # 全部 5 个实验（约 1-2 分钟，两次 crash 会话）
sudo ./run.sh ex4.3            # 单个实验
sudo ./run.sh all --save       # 结果存 reports/ex4-<内核版本>-<日期>.md
```

交互探索（黄金链命令见 crash-live.md §3）：

```bash
sudo ../../scripts/crash/crash-live.sh
```

## 🧹 清理纪律

本实验**只读**，内核侧无状态需要清理（对比 ftrace 实验的全局 tracefs 清场）。
临时文件在 `/tmp/ex4-crash.*`（快照 + 原始日志），可 `rm -rf`。
符号缓存在 `scripts/images/crash-symbols/`（gitignore，可保留复用）。

## 🖥️ VM 主轨（6.12.93 精确匹配，2026-12-01 已验证）

拓扑：L0 宿主（6.8.0-51）→ L1 实验 VM（6.12.93 debug 内核，**KVM 内建 =y**，
vmlinux 含全部 KVM 结构）→ L2（phase9 minivmm 引导）。L1 内 crash live
分析 L1 KVM，与课程源码基线逐行互证。坑与原理见 `crash-live.md` §7。

```bash
# ── 宿主 ──
./scripts/vm/build-kernel.sh --debug        # → images/debug/{bzImage,vmlinux}，不覆盖默认
# crash 捆绑包（jammy 仓库 crash 7.3.0 太旧）：crash 二进制 + ld.so + ldd 依赖 + strings
# 放入 scripts/shared/crash-bundle/，run-crash.sh 用捆绑 ld.so 启动（已备好）
cp scripts/images/debug/vmlinux scripts/shared/vmlinux-debug
./scripts/vm/boot-vm.sh ubuntu --memory 4G --cpus 4 --net user \
    --kernel scripts/images/debug/bzImage

# ── L1 内（串口控制台）──
cp -r /mnt/shared/crash-bundle /root/
ln -sf /root/crash-bundle/run-crash.sh /usr/local/bin/crash
ln -sf /root/crash-bundle/strings /usr/bin/strings   # crash 硬编码此路径
cp /mnt/shared/vmlinux-debug /root/vmlinux
echo 'kernel.kptr_restrict=0' > /etc/sysctl.d/99-crash-live.conf
sysctl kernel.kptr_restrict=0
cp -r /mnt/shared/vmtrack /root/vmtrack     # 脚本必须本地执行，勿直接在 9p 上跑
nohup /root/minivmm -k /mnt/shared/bzImage -i /mnt/shared/initramfs.img -m 512 \
  -c 'console=ttyS0 root=/dev/ram0 rdinit=/init' > /root/l2.log 2>&1 &
VMLINUX=/root/vmlinux bash /root/vmtrack/scripts/crash/kvm-chain.sh --out /root/vmchain
VMLINUX=/root/vmlinux bash /root/vmtrack/phase11-debugging/practice/ex4-crash-live/run.sh all --save
```

9p 挂载（rootfs 无自动挂载，fstab 持久化）：
`hostshare /mnt/shared 9p trans=virtio,version=9p2000.L,nofail 0 0`

实测（2026-12-01）：5/5 CROSS PASS；`PI_NV=242`（L2 活跃）；`ndst=256=1<<8`
（xAPIC 编码，apicid[cpu1]=1，posted_intr.c:97-99）；guest 无网络
（`# CONFIG_NETDEVICES is not set`），一切经 9p + 串口。

## 📖 实测记录

- **宿主转移轨**：2026-12-01，6.8.0-51-generic，crash 8.0.4，被观测 VM =
  pi-test-vm（QEMU 771290，2 vCPU，VFIO 4b:00.0）。**ex4.1–4.5 全 PASS**。
  关键实测：`nv=0xf1`（blocking）、`ndst` 随迁移 14/36→19/50→21/54、
  EPT 根双路径 `0x13100c000` 互证、VMCS revision 4 == IA32_VMX_BASIC[30:0]。
- **VM 主轨**：2026-12-01，6.12.93-kvm-study（debug 内核），L2 = minivmm
  （1 vCPU）。**ex4.1/4.4/4.5 PASS；ex4.2/4.3 INCONCLUSIVE**（L1 无
  msr-tools；blocking/nv 读取间 live 漂移——判据设计如此，非错误）。
  关键实测：`ndst=256=1<<8`（xAPIC 编码）、`PI_NV=242`（L2 活跃）。
- 报告见 `reports/`（两轨各一份，含完整快照）。
- crash 版本：捆绑包现为 **9.0.3**（6.12 自动 KASLR 正常，已验证）；
  8.0.4 在 6.12 需显式 `--kaslr`（脚本自动计算，两版兼容）。
