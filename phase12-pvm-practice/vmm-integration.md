# 工程实战：PVM 怎么交付到 6 个发行版

> **承接**：从 [`host-environment.md`](host-environment.md) §6 来——
> "推导出的宿主约束，在真实项目里变成了谁的配置？"
> **本文回答**：`pvm-context` 这个工程的职责边界、OOT 模块交付链、版本矩阵、
> 以及 Firecracker/Kata/CubeSandbox 三条验证链各自的判据。
> **引出**：哪些结论还没有实测 → [`corrections.md`](corrections.md) 待核实登记。
>
> **版本基线**：`pvm-context` @ `276edd0cb249ac2ad892e9296f9e566a8db3bd97`
> （本地 `/root/code/pvm-context/`，**77 个受版本控制的文件**）。

---

## 1. 第一件事：认清这个仓库**不是**内核源码

| 它有 | 它没有 |
|---|---|
| 构建/打包脚本（`scripts/`、`lib/`、`tools/`） | ❌ PVM hypervisor 源码 |
| 6 个发行版的 target manifest（`targets/`） | ❌ 任何 `.patch` 文件（实测 **0** 个） |
| CI 工作流（`.github/workflows/` 4 个） | ❌ `tools/pvm-oot/` 目录（实测不存在） |
| 文档与 repo-local skills（`docs/`、`skills/`） | ❌ Linux 源码 |

README 第一句就写明了：

> PVM kernel sources: [virt-pvm/linux](https://github.com/virt-pvm/linux).
> This repository provides the packaging and validation workflows for PVM
> out-of-tree (OOT) host modules.

**为什么这条要放在最前面**：manifest 里的 `profile=tools/pvm-oot/profiles/...`
看起来像本仓路径，实际指的是**base 仓库**（`virt-pvm/linux` 的 OOT 分支）里的路径。
照字面在本仓找会一无所获，然后容易误以为"资料缺失"。
→ 这是本章陷阱 #1，`practice/ex4` 会自动验证。

**取材分工**：

| 要核查什么 | 去哪 |
|---|---|
| PVM 实现（页表/事件/中断） | `virt-pvm/linux` 分支 `pvm-612`（本章其余文档） |
| OOT 适配补丁与 profile | `virt-pvm/linux` 的 `pvm-6.6-host-oot` / `pvm-6.12-host-oot` 分支 |
| 打包、版本矩阵、验证判据 | **本仓 `pvm-context`**（本文） |
| guest 内核 config | `virt-pvm/misc`（见 §3） |

---

## 2. OOT 交付链：为什么不做 in-tree 内核

PVM 的宿主侧以**out-of-tree 模块**形式交付：`kvm.ko` + `kvm-pvm.ko`。
Ubuntu 24.04 target 的配置直接写明：

```bash
# 来源: pvm-context/targets/ubuntu-24.04/6.8.0-139/config.sh
PVM_REQUIRED_MODULES='kvm.ko kvm-pvm.ko'
```

安装位置被严格校验——测试脚本要求模块**必须**来自 OOT 目录：

```bash
# 来源: pvm-context/scripts/firecracker-pvm-test.sh
module_path=$(modinfo -n "$PVM_MODULE")
[[ "$module_path" == /lib/modules/"$(uname -r)"/updates/pvm-oot/*.ko ]] || {
  echo "unexpected $PVM_MODULE module: $module_path" >&2
  exit 1
}
```

**为什么这条判据重要**：如果误加载了发行版自带的 `kvm-intel.ko`，
Firecracker 照样能启动，测试照样"通过"——但验的根本不是 PVM。
这与 AGENTS.md 陷阱 #7（缺 `-enable-kvm` 时 QEMU **静默**回退 TCG）是**同一类错误**：
**"能跑"不等于"跑的是被测对象"**。所以这里用模块路径做身份校验，而不是只看启动成功。

### 2.1 版本区间是硬门

`docs/test-env.md:119-122`：

> The default fixed releases are 6.6.144 and 6.12.33. The 6.6 OOT source is
> accepted only for running kernels in `[6.6, 6.12)`, and the 6.12 OOT source is
> accepted only for `[6.12, 7.0)`.

→ 两条 OOT 线，各自覆盖一个**左闭右开**区间。跨区间不保证兼容。

### 2.2 适配补丁的格式纪律（值得学的工程规范）

`docs/oot-profile-patches.md` 规定：

1. 从**干净导出树**生成补丁，**禁止**从 dirty build tree 生成。
2. 用 `git format-patch --numbered --no-signature` 生成**带邮件信封**的 `.patch`
   （`From <sha>` / `From:` / `Date:` / `Subject: [PATCH…]` / `---` / diff）。
3. **禁止** bare `git diff`、符号链接、或只写补丁路径文本。
4. `profile.json` 里逐文件记 SHA256；**补丁字节变了（包括邮件头）就要更新 SHA256**。
5. base 仓的 `tools/pvm-oot/prepare.py` 校验格式/SHA256/源码指纹，
   再做**有序** `git apply --check`，然后才导出 prepared code。

> **一句值得抄走的话**（原文）：
> "Do not hand-edit a generated diff to hide a mismatch; fix the source commit and regenerate it."
>
> 这与本课程"发现错误必须同步修正原文、不借迁移夹带"的纪律同源。

---

## 3. 版本矩阵：6 个 target，两条 base 线

| 发行版 | 宿主内核 | base 线 | `base_commit`（前 8 位） |
|---|---|---|---|
| Alibaba Cloud Linux 4 | `6.6.102-7.alnx4.x86_64` | `host-pvm-66-oot-pr29` | `81ef3645` |
| OpenCloudOS 9.4 | `6.6.119-52.9.oc9.x86_64` | `host-pvm-66-oot-pr29` | `2b93c344` |
| Ubuntu 24.04 LTS | `6.8.0-139-generic` | `host-pvm-66-oot-pr29` | `81ef3645` |
| CentOS Stream 10 | `6.12.0-267.el10.x86_64` | `host-pvm-612-oot-pr29` | `3f8daf19` |
| Amazon Linux 2023 | `6.18.54-121.166.amzn2023.x86_64` | `host-pvm-612-oot-pr29` | `d7518a5b` |
| Ubuntu 26.04 LTS | `7.0.0-30-generic` | `host-pvm-612-oot-pr29` | `d7518a5b` |

（全部取自 `targets/<distro>/<kernel>/manifest.txt`。）

### 3.1 两个容易读错的点

**① 同名 base ≠ 同一 commit。**
`host-pvm-66-oot-pr29` 在 alinux-4 / ubuntu-24.04 上 pin 的是 `81ef3645`，
在 opencloudos-9.4 上 pin 的是 `2b93c344`。612 线同理（`3f8daf19` vs `d7518a5b`）。
README 也明说：

> Each target pins its exact baseline and adaptation profile in
> `targets/<distribution>/<kernel>/manifest.txt`; builds do not follow branch
> tips automatically.

→ **base 名是"线"的标签，真正的基线是 per-target 的 commit。**
这与本课程"版本号 ≠ 结构布局"的教训（AGENTS.md #20）是同一个道理。

**② manifest 的键并不统一**（写解析脚本时不能假定键名一致）：

| target | `profile_commit` | `source_export_commit` | 宿主启动参数键 |
|---|---|---|---|
| alinux-4 / centos-stream-10 / ubuntu-24.04 | ✅ | — | — |
| opencloudos-9.4 | ✅ | — | `boot_requirement=nokaslr` |
| amazon-linux-2023 | ✅ | ✅ **两者都有** | `host_boot_argument=nokaslr` |
| ubuntu-26.04 | **缺失** | ✅ | — |

即：**只有 ubuntu-26.04 缺 `profile_commit`**（不是"其余五个都用它"）；
amazon 两个键都有；而"宿主启动参数"这一项在不同 target 用了**两个不同的键名**
（`boot_requirement` vs `host_boot_argument`），值都是 `nokaslr`。
→ `practice/ex4` 会把键名不统一报出来（不是 bug，是需要注意的事实）。

> **顺带强化 W1**：这两个 per-target 启动参数键**都只写 `nokaslr`、没有 `nopti`**，
> 而源码明确要求关 KPTI（`pvm.c:3271`）。所以"工程侧未表达 KPTI 要求"是**全仓一致**的现象，
> 不是个别文件遗漏。仍标待核实（可能目标发行版默认已关 PTI）。

### 3.2 guest 侧也 pin 死了

```bash
# 来源: pvm-context/pins/guest-config.env
PVM_GUEST_CONFIG_REPO=https://github.com/virt-pvm/misc.git
PVM_GUEST_CONFIG_COMMIT=ca464030f66fafeb1dac3e5a56a04f723031a911
PVM_GUEST_CONFIG_PATH=pvm-guest-6.12.33.config
PVM_GUEST_CONFIG_SHA256=17298e9751eb342a749d90bbae18d4f94453036e16e9b6a96be18f02294c6717
```

文件名 `pvm-guest-6.12.33.config` **与本章 PVM 源码基线（Linux 6.12.33）一致**——
这是一条可交叉验证的锚点：guest 内核与宿主 PVM 模块取自同一个 6.12.33 开发线。

> **对本课程的意义**：课程主线是 **6.12.93**，PVM 线是 **6.12.33**。
> 二者不是同一份 6.12。本章所有 PVM 行号只在 6.12.33 的 PVM 分支上成立。

---

## 4. 三条 VMM 验证链：判据比"能启动"严格得多

### 4.1 Firecracker：直接 boot

配置（`scripts/firecracker-pvm.json`）：

```json
"boot-source": {
  "kernel_image_path": "/opt/kata/share/kata-containers/vmlinux.pvm",
  "boot_args": "console=ttyS0 reboot=k panic=1 pci=off root=/dev/vda1 ro rootfstype=ext4 systemd.unit=kata-containers.target"
},
"machine-config": { "vcpu_count": 2, "mem_size_mib": 512, "smt": false, "track_dirty_pages": false }
```

**注意 `pci=off`**：与 phase6/phase7 的 virtio-pci 路线不同，这里走 **virtio-mmio**
（Firecracker 的既有设计）。→ 说明 PVM 不改变 VMM 的设备模型选择。

`scripts/firecracker-pvm-test.sh` 的判据链（**每一条都可证伪**）：

| # | 判据 | 防的是什么 |
|---|---|---|
| 1 | `/dev/kvm` 是字符设备 | 没有 KVM |
| 2 | `/proc/modules` 里有 `kvm_pvm`（或 `kvm_amd`） | 没加载 vendor 模块 |
| 3 | `modinfo -n` 路径在 `updates/pvm-oot/` | **加载了发行版自带模块**（§2） |
| 4 | 日志含 `Linux version .*pvm` | guest 起来了但**不是 PVM guest kernel** |
| 5 | 日志含 `Reached target .*kata-containers.target` 或 `ttRPC server started` | guest 内核起了但 agent 没就绪 |
| 6 | `dmesg` 无 `refcount|WARNING:|BUG:|Oops|general protection|Call Trace` | **宿主内核报错但 guest 看起来正常** |

第 6 条尤其值得学：**guest 侧成功不足以判定宿主侧健康**。
脚本在测试前 `dmesg -C` 清屏，测试后只看新增内容——这是干净的差分观测。

> **⚠️ 判据缺口（必须知道）**：第 2 条的候选列表是
> `for candidate in kvm_pvm kvm_amd`（`firecracker-pvm-test.sh:64`）——
> **把 `kvm_amd` 也当作"PVM 模块"**。所以这套判据**可能在 AMD SVM 后端下通过**，
> 单凭它不足以证明"跑的是 PVM"。模块路径判据（第 3 条）仍在，但后端候选被放宽了。

> **Firecracker 二进制来自官方发布**：
> `configs/ubuntu-24.04-basic.env:58` 的下载地址是
> `https://github.com/firecracker-microvm/firecracker/releases/download/v${VER}/firecracker-v${VER}-x86_64.tgz`，
> pin `FIRECRACKER_VERSION=1.17.0`（`:55`）；
> 完整性由 `configs/ubuntu-24.04-basic.env:59` 的 `FIRECRACKER_ARCHIVE_SHA256` pin 保证；
> `scripts/firecracker/install-firecracker.sh:21` 另校验 `--version` 与 pin 版本一致
> （**注意**：`--version` 只证版本号，**不能**证明"未打补丁"，SHA256 才是完整性证据）。
> **这是"KVM ABI 不变"的工程证据**：VMM 侧无需改动。
> **但"验证通过"本章拿不出**——本仓只有脚本、没有运行记录（见 §6 与 `corrections.md` W5）。

### 4.2 Kata：三个 hypervisor 各配一份

`scripts/kata/configure-pvm-runtime.sh` 为 **QEMU / Cloud Hypervisor / Dragonball**
各生成一份 TOML（`configuration-{qemu,clh,dragonball}-pvm.toml`），
统一替换 guest kernel 为 `vmlinux.pvm` 与 guest image。
支持 runtime-rs 与 legacy 两种配置布局（脚本里 `config_kind` 分支）。

`docs/test-env.md:110-112` 记录了一处**偏离上游默认**的选择：

> The generated QEMU configuration uses the supported `q35` machine, qboot
> firmware, and virtio-blk-pci instead of the upstream virtio-pmem root device.

→ 与 phase6（virtio 设备模型）、phase9（q35/引导）直接相关：
**换 hypervisor 后端时，设备模型也要落到被支持的组合上**。

### 4.3 CubeSandbox：模板创建 + **跨重启恢复**

`scripts/cubesandbox-pvm-test.sh` 用 `cubemastercli template create-from-image`
创建模板，再恢复。README 把这条列为独立步骤：

> Recreate the outer VM with the same writable disks and restore the same template.

**为什么这条最有价值**：它验证的是**持久化状态能跨 VM 重建恢复**，
而不只是"当前进程能跑"。对应本课程的迁移/恢复类问题（phase2 脏页、phase8 时钟跳变）。

**⚠️ 一个真实操作风险**：该脚本切换 vendor 模块时会执行

```bash
# 来源: pvm-context/scripts/cubesandbox-pvm-test.sh:59（保留原缩进）
    modprobe -r kvm_amd kvm_intel kvm_pvm kvm 2>/dev/null || {
      echo "cannot switch KVM vendor module; stop active VMs first" >&2
```

→ **必须先停掉所有活跃 VM**。这与 AGENTS.md 陷阱 #15 的纪律同源：
**有在途状态时不要卸载/解绑**。脚本自己给了明确错误信息，别忽略它去强推。

---

## 5. CI 分级：静态检查 / 镜像准备 / 完整验证 分开

`.github/workflows/` 四个工作流，职责分离（README + `docs/self-hosted-ci.md`）：

| 工作流 | 职责 | 触发 |
|---|---|---|
| `checks.yml` | 静态检查 | 常规 |
| `prepare-images.yml` | 准备并封存镜像 | **手动** |
| `rpm-test.yml` | 完整资格验证 | **手动** |
| `release.yml` | **冻结两条 OOT 分支的 tip** → 全 target 构建+测试 → 发布 RPM/校验和/manifest | 手动 |

> **`release.yml` 与 §3.1 的"不跟随分支 tip"不矛盾，但机制不同**：
> `pvm-ci run` 用 per-target 的固定 `base_commit`；而 `release.yml` 的第一步
> （`.github/workflows/release.yml:38` "Freeze both branch tips and previous release history"）
> 会**在发布开始时解析两条 OOT 分支的 tip 并冻结**
> （`tools/pvm-release.py:141-146`，注释："Resolve both branch tips before comparison
> or any build; never resolve again."）。分支 tip 决定 profile/工具链，
> 每个 target 的 `base_commit` 仍取自该 profile。
> ⇒ **"固定 pin"指的是冻结之后不再变，不是"永远用 manifest 里那个 commit"。**

配套纪律（`docs/self-hosted-ci.md`、`skills/pvm-validation/SKILL.md`）：

- 所有 VM 工作流共享 concurrency group `pvm-factory`（串行化，避免互相踩）。
- 镜像**一次准备、反复复用**；每个发行版用**独立 overlay**，base 盘 chmod 只读。
  `docs/test-env.md:102-105` 明确："Never attach that base directly as a writable QEMU drive."
- 资格验证结果放**被 gitignore 的 per-run artifacts**，**不写进受版本控制的 manifest**。
- 控制器**不编译、不跑 VM**，全部在独立的 KVM 验证宿主上执行。

> **可迁移到本课程的方法论**：把"贵且慢的准备"与"每次都跑的验证"分开，
> 并用只读 base + 独立 overlay 保证并行实验互不污染。
> 这与 [`../phase10-performance/measurement.md`](../phase10-performance/measurement.md)
> 的清场纪律是同一思路的不同层次（一个隔离磁盘状态，一个隔离 tracefs 全局状态）。

---

## 6. 本章能拿到的证据 vs 拿不到的

| 结论 | 证据强度 |
|---|---|
| VMM 侧无需改动（官方 Firecracker 发布产物） | ✅ 官方 releases URL + `FIRECRACKER_ARCHIVE_SHA256` pin + 版本校验 |
| 模块身份校验（防"跑错对象"） | ✅ 脚本判据原文 |
| 6 target 版本矩阵与 per-target pin | ✅ manifest 原文 |
| guest/宿主同属 6.12.33 线 | ✅ `pins/guest-config.env` 文件名 + 源码 `Makefile` |
| 宿主需 `nokaslr` | ✅ 配置 + 源码判断双向对上（措辞差异见 `host-environment.md` §6） |
| 宿主需 `nopti` | ⚠️ **源码要求明确，但工程配置里没写** → 待核实 |
| PVM 的任何性能数字 | ❌ **无实测**，按 phase10 分级不得进 A/B 级 |
| Kata/CubeSandbox 实际通过与否 | ❌ 本仓只有脚本，**没有运行记录**（结果在 gitignore 的 artifacts 里） |

→ 全部缺口登记在 [`corrections.md`](corrections.md)。

## 7. 下一步

- 交叉验证实验 → [`practice/ex4-packaging-factcheck.sh`](practice/ex4-packaging-factcheck.sh)
- 观测口径（vendor 模块切换后怎么确认被测对象）→ [`../phase11-debugging/README.md`](../phase11-debugging/README.md)
- 测量纪律与清场 → [`../phase10-performance/measurement.md`](../phase10-performance/measurement.md)