# AMD GPU-PV Acceleration for Hyper-V Linux Virtual Workstations（Hyper-V Linux 虚拟工作站的 AMD GPU-PV 加速）

**企业级风格的 GPU 加速，消费级硬件。**

面向 Hyper-V Linux 虚拟机的 AMD Radeon GPU-PV：OpenGL 4.6、具备容错能力的硬件 AVC444v2 RDP 编码、自动恢复，
以及增强的剪贴板支持。在普通的 Ubuntu Hyper-V 虚拟机（不是 WSL2）中使用 Hyper-V GPU 分区、Mesa D3D12 和 VA-API，
为 GNOME Remote Desktop 提供硬件 H.264（AVC420 和 AVC444v2）编码。

**状态：v1.0.0-rc.1 —— 候选发布版 / 技术预览。** 已在一台参考机器上端到端验证；尚不是通用安装程序。
[English](README.md) | 简体中文

---

## 目录

- [这是什么](#这是什么)
- [消费级硬件与微软官方支持的 GPU 分区](#消费级硬件与微软官方支持的-gpu-分区)
- [已验证的参考硬件](#已验证的参考硬件)
- [工作原理](#工作原理)
- [在 Ubuntu 上使用 AMD Radeon 显卡的 Hyper-V GPU 分区](#在-ubuntu-上使用-amd-radeon-显卡的-hyper-v-gpu-分区)
- [GNOME 远程桌面（RDP）的 AMD 硬件编码加速](#gnome-远程桌面rdp的-amd-硬件编码加速)
- [基准测试](#基准测试)
- [稳定性与自动恢复](#稳定性与自动恢复)
- [修复 GNOME RDP 剪贴板（图片复制粘贴、Unicode 中文）](#修复-gnome-rdp-剪贴板图片复制粘贴unicode-中文)
- [gpupv-ctl 命令参考](#gpupv-ctl-命令参考)
- [故障排查与紧急恢复](#故障排查与紧急恢复)
- [已知限制](#已知限制)
- [常见问题](#常见问题)
- [本项目的原创工作](#本项目的原创工作) · [已有工作](#已有工作) · [致谢](#致谢) · [路线图](#路线图) · [参与贡献](#参与贡献) · [许可证](#许可证)

## 这是什么

一个面向**普通 Hyper-V 虚拟机**的端到端 GPU 加速 Linux 虚拟工作站方案 —— 不只是 GPU-PV 教程，也不是 WSL2
桌面。它包括：

- **Hyper-V 第二代 Ubuntu 虚拟机中的 AMD GPU-PV**（dxgkrnl + Mesa D3D12 + 从你自己的 Windows 主机本地获取的
  驱动文件），在 Radeon RX 6900 XT 上**已验证 OpenGL 4.6 硬件加速**。
- 无头（headless）GNOME 会话的 **GPU 加速桌面渲染**，带作用域限制和启动前探测，并有独立的回滚方式（已安装在参考
  机器上，但在其下次重启之前**尚未生效**）。
- 通过 Mesa D3D12 VA-API 为 **GNOME Remote Desktop 提供 AMD 硬件 H.264 编码**，支持 **AVC420 和 AVC444v2**，
  AVC444v2 采用按视图的长期参考帧。
- **容错的编码器管理**：独立的编码器进程、0.5 秒看门狗、在不断开 RDP 会话的情况下自动回退到 x264、码流校验，
  以及针对驱动 fd 泄漏的主动回收。
- 针对 Windows RDP 客户端的**剪贴板修复**：Unicode 文本、图片（PNG / CF_DIB）、HTML、超时和卡顿。
- **用户级部署**，带健康检查、手动和自动回滚到系统原版服务。

桌面 GPU 渲染与 RDP 硬件编码**相互独立**：可以只用其中之一。

**适用人群：**消费级 Radeon 显卡用户、想要快速 Linux 桌面虚拟机的 Hyper-V 用户、Linux 开发者和远程工作站用户、
家庭实验室（homelab），以及希望在已有硬件上探索私有云/VDI 或 GPU 虚拟化的人。

## 消费级硬件与微软官方支持的 GPU 分区

微软的 [Hyper-V GPU 分区文档](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/gpu-partitioning)
针对的是 Windows Server 和特定的数据中心 GPU（例如 AMD Radeon PRO V710 以及受支持的 NVIDIA 服务器 GPU）。
GPU 分区的实时迁移还需要受支持的服务器 CPU（例如 AMD EPYC 7003 及以后、第四代 Intel Xeon SP）。

本项目展示了在该支持矩阵之外的可用功能：

| | 微软官方支持的 GPU 分区 | 本项目（已演示） |
|---|---|---|
| GPU | 列出的数据中心 GPU | 消费级 AMD Radeon RX 6900 XT |
| 主机 | Windows Server 2025 | Windows 11（客户端版） |
| 虚拟机系统 | Windows、Ubuntu 18.04–22.04 | Ubuntu 26.04.1，普通 Hyper-V 第二代虚拟机 |
| 主机仍可使用该 GPU | 是 | 是 —— **不是 PCIe 直通（DDA）** |
| 需要企业级 GPU/CPU | 是 | **否** |
| SR-IOV 隔离、实时迁移、高可用、多租户、厂商支持 | 是 | **否 —— 不作此声明** |

主机上可能仍需要 WSL 组件，但仅用于获取 D3D12 运行时库；Linux 系统本身是普通 Hyper-V 虚拟机，不是 WSL。
这是低成本的工作站功能，不是经过认证的企业基础设施，也不是微软或 AMD 的官方配置。

## 已验证的参考硬件

| 组件 | 参考机器 |
|---|---|
| CPU | AMD Ryzen 9 5900XT（16 核 / 32 线程） |
| GPU | AMD Radeon RX 6900 XT 16 GB |
| 主机 | Windows 11，AMD 驱动 32.0.21045.29003。系统版本 **26300（由主机所有者提供）**；虚拟机内核另外报告 **Hyper-V hypervisor build 10.0.26100.10068**。两者是不同的标识，不视为等同；无法从虚拟机内部确认主机版本。 |
| 虚拟机 | Hyper-V 第二代，8 个 vCPU，约 29 GB 内存 |
| 虚拟机系统 | Ubuntu 26.04.1 LTS，内核 7.0.0-44-generic |
| 图形 | Mesa 26.0.8 D3D12：`OpenGL core profile version: 4.6`，渲染器 `D3D12 (AMD Radeon RX 6900 XT)` |
| 远程桌面 | GNOME Remote Desktop 50.2（无头会话），FreeRDP 3.32.2 |
| 硬件编码 | 通过 Mesa D3D12 VA-API 使用 AMD H.264 编码器：1080p 与 1440p 下的 AVC420 和 AVC444v2 |

其他配置均未测试 —— 参见 [docs/compatibility.md](docs/compatibility.md)，欢迎提交
[兼容性报告](CONTRIBUTING.md#compatibility-reports)。

## 工作原理

```mermaid
flowchart LR
  subgraph Host["Windows 11 主机"]
    G["AMD Radeon GPU<br/>+ Windows 驱动"]
  end
  subgraph VM["Ubuntu 虚拟机（Hyper-V 第二代）"]
    S["GNOME Shell<br/>（CPU 或 D3D12 渲染）"] -->|PipeWire 帧| D["GNOME Remote Desktop<br/>（打补丁的 50.2）"]
    D -->|"密封的共享内存<br/>NV12 图像"| H["编码辅助进程<br/>grd-vaenc-next"]
    H -->|VA-API| M["Mesa D3D12"] --> X["/dev/dxg (dxgkrnl)"]
    H -->|H.264 AVC420 / AVC444v2| D
    D -.->|"超时 / 崩溃时回退"| F["x264（CPU）"]
  end
  X <-->|"经 VMBus 的 GPU-PV"| G
  D -->|RDP| C["RDP 客户端<br/>（mstsc、Windows App、FreeRDP）"]
```

GNOME Remote Desktop 自带的硬件编码路径需要与 GPU 之间的 Vulkan/dma-buf 互操作，而 GPU-PV 虚拟机无法可靠提供。
本项目改为获取 CPU 可访问的帧，把变化区域转换为共享内存中的 NV12 图像，再交给一个**独立的编码进程**，由它通过
Mesa D3D12 VA-API 驱动 AMD 编码器。它**不是零拷贝**，但不需要 GPU 互操作，因此对 CPU 渲染和 GPU 渲染的桌面都适用，
并且驱动卡死时可以通过结束辅助进程来隔离故障。详见 [docs/architecture.md](docs/architecture.md)。

## 在 Ubuntu 上使用 AMD Radeon 显卡的 Hyper-V GPU 分区

分为三个权限层级：

1. **Windows 主机（管理员）：** Hyper-V、AMD 驱动，以及为虚拟机分配 GPU 分区。
2. **Linux 虚拟机（root，一次性）：** dxgkrnl、Mesa D3D12、从你自己主机复制的驱动文件。
3. **RDP 部署（普通用户，无需 sudo）：** 守护进程快照、编码辅助进程、`gpupv-ctl`。

### Windows 主机前置条件（PowerShell）

在固件中开启虚拟化（AMD SVM / Intel VT-x）。在**以管理员身份运行**的 PowerShell 中：

```powershell
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All -NoRestart
Enable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -All -NoRestart
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Windows-Subsystem-Linux -All -NoRestart
# 重启 Windows，然后检查 GPU 是否可分区：
Get-VMHostPartitionableGpu | Format-List *
```

哪些功能是必需的、哪些只用于获取 WSL 运行时库，请参见 [docs/windows-host-setup.md](docs/windows-host-setup.md)。
[`host/`](host/) 目录包含引导式安装脚本（`Install-GpuPv.ps1`）、只读的主机预检脚本（`Test-GpuPvHost.ps1`）、
虚拟机 GPU 分区配置脚本（`Set-GpuPvVm.ps1`）、驱动文件复制辅助脚本和回滚脚本；它们的行为与安全检查记录在主机配置指南中。
**所有主机脚本都是实验性的候选发布版，尚未在真实的 Windows 主机上运行过**（CI 只做语法解析和静态检查）；参考虚拟机是用
Mirage 的主机脚本配置的。主机配置指南中的手动步骤描述的是同样的设置，是推荐的参考流程，但它们同样是通过 Mirage 的脚本应用的，并未逐步手动执行。

### Linux 虚拟机配置与 OpenGL 验证

虚拟机侧的配置（通过 DKMS 安装 dxgkrnl、Mesa D3D12、从你自己主机获取的 D3D12 运行时与 AMD 用户态驱动文件）基于
[Mirage](https://github.com/Speedstu/mirage-gpupv)；参见 [docs/linux-guest-setup.md](docs/linux-guest-setup.md)
和 [`guest/provision/`](guest/provision/)。本仓库不分发任何 AMD 或微软的专有文件。

验证 OpenGL 是否运行在 GPU 上（**不要**全局设置 `GALLIUM_DRIVER=d3d12`）：

```sh
ls -l /dev/dxg
GALLIUM_DRIVER=d3d12 glxinfo -B          # 或：GALLIUM_DRIVER=d3d12 eglinfo -B -p surfaceless
# 预期：OpenGL renderer string: D3D12 (AMD Radeon ...)，OpenGL 版本 4.6；出现 "llvmpipe" 表示 CPU 渲染
GALLIUM_DRIVER=d3d12 LIBVA_DRIVER_NAME=d3d12 vainfo
# 预期出现 VAProfileH264... : VAEntrypointEncSlice（需要 libamdenc64.so 与 amdxc64.so 位于同一目录）
```

编码时，主机任务管理器中该 GPU 的 *Video Encode*（视频编码）引擎会显示负载。

## GNOME 远程桌面（RDP）的 AMD 硬件编码加速

### 快速开始

**引导式安装（实验性）。** `host/Install-GpuPv.ps1` 和 `setup.sh` 是实验性的候选发布版：两者都还没有完整地端到端运行过，
主机脚本也尚未在真实的 Windows 主机上运行过。每一步都会先显示并需要你回答 Y/N；请先从 dry run 开始。

主机（带 AMD Radeon 显卡的 Windows 11 专业版/企业版，在仓库目录中**以管理员身份运行**的 PowerShell）：

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\host\Install-GpuPv.ps1
```

虚拟机（Ubuntu 26.04，gnome-remote-desktop 50.2，以普通用户身份，最好通过 SSH），先按主机安装脚本的提示把整理好的
`wsl` 目录复制到 `~/gpupv-payload/wsl`：

```sh
git clone https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv.git
cd hyperv-linux-amd-gpu-pv
./setup.sh --dry-run     # 显示每一步和每条命令，不做任何更改
./setup.sh               # 每一步前都会询问；只有驱动配置和 apt 需要 sudo
```

随时恢复：`~/.local/bin/gpupv-ctl rollback`（恢复原版 RDP 服务）。删除用户级部分：`./setup.sh --uninstall`。

**手动安装（经过验证的参考流程）。** 即引导式安装脚本所封装的步骤；每个组件都已在参考机器上验证：

1. 使用 [`patches/gnome-remote-desktop/`](patches/gnome-remote-desktop/)（以及可选的
   [`patches/clipboard/`](patches/clipboard/)）通过 `scripts/build-grd.sh`
   构建 GNOME Remote Desktop 50.2，并通过 `scripts/build-helper.sh` 构建 [`encoder/helper/`](encoder/helper/) 中的辅助进程。
2. 用 [`deploy/install.sh`](deploy/) 安装用户级快照（不会重启任何服务）。
3. 切换正在运行的 RDP 服务：`gpupv-ctl avc444`，然后执行 `gpupv-ctl status`。

完整步骤、前置条件和检查见 [docs/installation.md](docs/installation.md)。开始前的兼容性检查见
[docs/compatibility.md](docs/compatibility.md)。

### 连接

使用任意 RDP 客户端连接虚拟机的 3389 端口（mstsc、Windows App、FreeRDP/Remmina）。支持带 AVC444 的 RDP 图形
管线的客户端会使用硬件 AVC444v2；其他客户端会协商 AVC420 或回退。`gpupv-ctl status` 显示**实际正在使用**的编码器
（例如 "hardware AVC444v2 via helper pid N" 或 "x264 software FALLBACK"）。

### GNOME Remote Desktop 中的 AVC444v2：选择编码器

| 模式 | 命令 | 适用场景 |
|---|---|---|
| 硬件 AVC444v2（默认，推荐） | `gpupv-ctl avc444` | 全彩色文字和界面，同时保持低 CPU 和低带宽 |
| 硬件 AVC420 | `gpupv-ctl avc420` | CPU 占用最低；1 像素级的颜色细节会丢失（4:2:0） |
| 软件 x264 | `gpupv-ctl software` | 不涉及 GPU；打补丁的守护进程使用 CPU 编码 |
| 原版 | `gpupv-ctl rollback` | 发行版自带、未修改的守护进程（RFX Progressive） |

AVC444v2 在一个码流中发送两个与 H.264 兼容的 4:2:0 视图（主视图 + 辅助视图）—— 它不是原生 4:4:4 硬件编码。
每个视图保留自己的参考帧（辅助视图作为长期参考帧），因此颜色更新不需要付出接近 IDR 帧大小的代价。

## 基准测试

所有编码器使用相同负载（Chrome 滚动 + 小动画），3 次交错运行取平均，虚拟机 8 个 vCPU，FreeRDP 客户端在同一虚拟机
内软件解码：

| 编码器 | 分辨率 | 编码器 CPU（核） | FPS 平均 / 1% low | 编码延迟 中位数 / P99（ms） | Mbit/s | 色度 Cb/Cr（dB） |
|---|---|---|---|---|---|---|
| RFX（原版） | 1080p | 1.39 | 50.4 / 23.8 | 无 | 81.5 | 41.7 / 42.0 |
| x264 AVC444v2 | 1080p | 1.34 | 51.0 / 20.5 | 5.9 / 15.9 | 7.3 | 35.1 / 35.5 |
| 硬件 AVC420 | 1080p | 0.41 | 50.7 / 31.6 | 13.6 / 21.6 | 3.7 | 22.8 / 23.7 |
| 硬件 AVC444v2 | 1080p | 0.55 | 47.6 / 25.8 ¹ | 14.2 / 26.5 | 3.4 | 35.1 / 35.4 |
| RFX（原版） | 1440p | 1.38 | 27.3 / 14.1 | 无 | 71.3 | 41.4 / 41.7 |
| x264 AVC444v2 | 1440p | 1.33 | 25.8 / 10.9 | 10.3 / 29.2 | 9.3 | 34.8 / 35.4 |
| 硬件 AVC420 | 1440p | 0.41 | 28.4 / 16.9 | 22.4 / 33.1 | 4.6 | 22.3 / 23.0 |
| 硬件 AVC444v2 | 1440p | 0.63 | 28.9 / 18.0 | 22.3 / 34.0 | 4.7 | 34.6 / 34.9 |

¹ 来自后续补充测试（原始测试中因另一个会话造成 CPU 争用，结果为 43.9 / 21.2；补充测试中配对的 AVC420 为
48.5 fps，相差约 2%）。参见 [docs/benchmarks.md](docs/benchmarks.md)。

在该负载下，硬件 AVC444v2 比 RFX **少用 60.4%（1080p）和 54.3%（1440p）的编码器 CPU**²，**带宽减少 95.8% / 93.4%**；
硬件 AVC420 的编码器 CPU 约少 70%。AVC444v2 的色彩质量接近软件 AVC444v2（x264）。

² 按表中四舍五入后的数值计算；按 [`benchmarks/final/summary.csv`](benchmarks/final/summary.csv) 中未取整的数据计算为
−60.8% / −54.1%。

<p>
<img src="docs/img/chart-encoder-cpu.svg" width="49%" alt="编码器 CPU 核数：1080p RFX 1.39、x264 1.34、硬件 AVC420 0.41、硬件 AVC444v2 0.55；1440p RFX 1.38、x264 1.33、硬件 AVC420 0.41、硬件 AVC444v2 0.63">
<img src="docs/img/chart-bandwidth.svg" width="49%" alt="带宽 Mbit/s（对数坐标）：1080p RFX 81.5、x264 7.3、硬件 AVC420 3.7、硬件 AVC444v2 3.4；1440p RFX 71.3、x264 9.3、硬件 AVC420 4.6、硬件 AVC444v2 4.7">
<img src="docs/img/chart-fps.svg" width="49%" alt="FPS 平均与 1% low：1080p RFX 50.4/23.8、x264 51.0/20.5、硬件 AVC420 50.7/31.6、硬件 AVC444v2 47.6/25.8；1440p RFX 27.3/14.1、x264 25.8/10.9、硬件 AVC420 28.4/16.9、硬件 AVC444v2 28.9/18.0">
<img src="docs/img/chart-chroma-psnr.svg" width="49%" alt="彩色文字色度 PSNR Cb/Cr（dB）：1080p RFX 41.7/42.0、x264 35.1/35.5、硬件 AVC420 22.8/23.7、硬件 AVC444v2 35.1/35.4；1440p RFX 41.4/41.7、x264 34.8/35.4、硬件 AVC420 22.3/23.0、硬件 AVC444v2 34.6/34.9">
</p>

**请阅读注意事项：**编码器 CPU 不是系统总 CPU；客户端在同一虚拟机内软件解码；编码延迟只是服务器端的，且硬件编码器
的单帧延迟**高于** x264；RFX 的色度 PSNR 仍然最高；结果只适用于该负载和该机器，不构成与其他项目的优劣比较。
方法、原始数据和早期参考帧方案实验：[docs/benchmarks.md](docs/benchmarks.md)、[`benchmarks/`](benchmarks/)。

## 稳定性与自动恢复

- **31 分钟浸泡测试**（AVC444v2，1080p，生产环境上下文）：36,569 个硬件编码图像，**辅助进程故障、超时、回退均为 0**，
  客户端全程保持连接，最大帧间隔 139 ms，守护进程内存（RSS）258 → 259 MB，辅助进程 135 → 137 MB，画质稳定。
  （编码图像数不等于显示帧数；31 分钟不能证明可以无限期运行。）
- **在已部署版本上注入故障：**冻结辅助进程造成一次约 540 ms 的停顿，杀死辅助进程造成 70 ms 停顿；会话以 IDR 帧
  在 x264 上继续，之后画面正确。
- **故障测试：**在第一版辅助进程设计上约 115 次，在最终架构上约 70 次，另有 5 次针对已部署版本的回归测试；
  独立运行 70,000 个主/辅混合图像和 30,000 个 AVC420 图像，无卡死、无解码错误；以及带辅助进程替换的 100,000 个图像。
- **已知的驱动问题（已隔离）：**Mesa 26.0.x（Ubuntu 26.04 自带）的 D3D12 编码器每编码一个图像泄漏一个 eventfd（辅助进程在
  100,000 个图像或达到 fd 上限一半时被回收替换），并且偶尔会在 GPU fence 上卡死（0.5 秒看门狗）。该泄漏已在上游
  Mesa 26.1.0 中修复（[MR !40756](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/40756)）；一个可能相关的
  fence 等待修复已进入 Mesa 26.1.8（[MR !43005](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/43005)）。两者都不在 Ubuntu 的 26.0.8 软件包中。
- **部署：**在实际系统上测试了全部四种模式和手动回滚；人为制造的崩溃循环在约 13–14 秒后自动回滚到原版服务。

详情（包括开发过程中一次测试隔离事故及其修复）：[docs/stability.md](docs/stability.md)。

## 修复 GNOME RDP 剪贴板（图片复制粘贴、Unicode 中文）

一组独立、可单独撤销的 10 个补丁，修复 GNOME Remote Desktop 50.2 与 Windows 客户端之间的六个根本原因：非 ASCII
文本（中文、emoji 等）损坏（FreeRDP 的 `text/plain` 约定）、图片无法从 Linux 粘贴到 Windows、从 Windows 到 Linux
缺少 PNG/透明通道、固定 4 秒超时导致 15 秒后得到空粘贴、HTML/富文本失败，以及阻塞写入导致整个会话卡顿。
它还修复了一次重复释放（double free），并在解码前拒绝超过 6400 万像素的 PNG“炸弹”。脚本化客户端测试矩阵：
**62 通过 / 6 失败**（原版：35 / 21）；剩余 6 个失败在原版中同样失败。原生 mstsc / macOS Windows App 的验证尚未完成。
参见 [docs/clipboard.md](docs/clipboard.md)。

## gpupv-ctl 命令参考

| 命令 | 作用 |
|---|---|
| `gpupv-ctl status` | 已配置的模式**以及**实际使用的编码器、服务状态、运行时长、重启次数、端口、客户端、辅助进程 PID/内存/fd、24 小时内的故障/回退/回收次数、快照、最近一次自动回滚 |
| `gpupv-ctl avc444` / `avc420` / `software` | 切换模式：加锁、检查前置条件、原子写入配置、**只**重启 RDP 守护进程、健康检查、失败时恢复之前的配置（`--force` 即使模式已生效也重启） |
| `gpupv-ctl rollback` | 删除 drop-in 并运行原版守护进程；即使快照已被删除也能工作 |
| `gpupv-ctl logs [-n N] [-f] [-a]` | 相关日志行和操作历史 |
| `gpupv-ctl test-rollback` | 高级：人为制造崩溃循环以验证自动回滚 —— **会中断 RDP** |
| `gpupv-ctl install-units` | 高级：（重新）安装自动回滚单元 |

退出码：0 成功，1 用法错误，2 无用户管理器，3 前置条件失败（未做任何修改），4 忙（锁被占用），5 切换失败且已恢复之前
配置，6 之前配置也失败 / 已运行原版，7 服务未运行。完整参考：[docs/installation.md](docs/installation.md) 和
[docs/rollback.md](docs/rollback.md)。

## 故障排查与紧急恢复

使用硬件编码器时黑屏或无法连接？通过 SSH 登录后执行以下任意一条：

```sh
~/.local/bin/gpupv-ctl avc420      # 用硬件 AVC420 代替 AVC444v2
~/.local/bin/gpupv-ctl software    # x264，不涉及 GPU
~/.local/bin/gpupv-ctl rollback    # 原版服务（始终安全）
# 如果 gpupv-ctl 丢失，最后手段（纯 systemd）：
rm ~/.config/systemd/user/gnome-remote-desktop-headless.service.d/60-gpupv.conf \
  && systemctl --user daemon-reload \
  && systemctl --user restart gnome-remote-desktop-headless.service
```

不要删除该目录中的 `50-no-d3d12.conf`。常见问题 —— `Get-VMHostPartitionableGpu` 没有输出、找不到 `/dev/dxg`、
显示 `llvmpipe` 而不是 D3D12、`vainfo` 没有编码入口、status 显示 "x264 software FALLBACK" —— 见
[docs/troubleshooting.md](docs/troubleshooting.md)。

## 已知限制

仅在一台参考机器上验证的候选发布版；尚无通用安装程序；不是零拷贝；AVC444v2 是两个 4:2:0 视图而非原生 4:4:4；
硬件编码延迟高于 x264；驱动泄漏和偶发卡死只是被规避而非修复；mstsc 与 macOS Windows App 未做画面验证；4K、多显示器、
其他 GPU、多个 GPU 虚拟机均未验证；辅助进程隔离用于提高可靠性，不是安全边界。完整列表：
[docs/known-limitations.md](docs/known-limitations.md)。

## 常见问题

**Hyper-V 的 Linux 虚拟机能用 AMD Radeon 显卡做 GPU-PV（显卡虚拟化 / GPU 分区）吗？**
可以 —— 本仓库在 Windows 11 和 Ubuntu 26.04 上用 RX 6900 XT 演示了这一点（通过 Mesa D3D12 实现 OpenGL 4.6，
外加硬件视频编码）。其他 Radeon 型号未测试，欢迎反馈。

**需要 WSL2 吗？**
Linux 系统是普通 Hyper-V 虚拟机，不是 WSL。主机上的 WSL 安装只是方便获取虚拟机所需的 D3D12 运行时库；哪些是必需的
见 [docs/windows-host-setup.md](docs/windows-host-setup.md)。

**这和 AMD 显卡直通（DDA）一样吗？**
不一样。GPU-PV 是对 GPU 分区，主机仍然在使用它；离散设备分配（DDA，显卡直通）会把整个 PCIe 设备交给一台虚拟机。

**微软或 AMD 官方支持吗？**
不支持。微软官方支持的 GPU 分区针对的是 Windows Server 上的特定数据中心 GPU。这是消费级硬件上的社区方案。

**能用 mstsc / Windows App 远程桌面吗？**
三次真实的 Windows 客户端会话（2560 × 1440）使用了硬件 AVC444v2，没有出现编码器故障，但画面正确性只用 FreeRDP 验证过。
mstsc 和 macOS Windows App 的画面验证计划在 v1.1 进行。如果某个客户端显示异常，请使用 `gpupv-ctl avc420`。
本版本中 `gpupv-ctl avc444` 固定使用参考帧方案 2（已验证的方案）；其他方案属于工程选项，可选择参考帧方案计划在 v1.1
提供（见 [ROADMAP.md](ROADMAP.md)）。

**支持哪些显卡？**
已演示：仅 AMD Radeon RX 6900 XT。编码路径依赖 AMD 的 `libamdenc64.so`；NVIDIA 和 Intel 主机未测试。

**是零拷贝吗？**
不是。帧经过 CPU 内存和共享内存中转。这会消耗一些 CPU，但避免了 GPU-PV 虚拟机无法可靠提供的 GPU 互操作。

**AVC444v2 是真正的 4:4:4 硬件编码吗？**
不是。AVC444v2 用两个 H.264 4:2:0 图像（主 + 辅助）承载完整色度，由客户端重新组合。

**桌面本身是在 GPU 上渲染的吗？**
可选。一个带作用域限制的配置可以让无头 GNOME Shell 使用 Mesa D3D12 渲染；在参考机器上已安装，但要在下次重启后才生效。
硬件编码对 CPU 渲染和 GPU 渲染的桌面都适用。

**如果 GPU 编码器卡死会怎样？**
0.5 秒后辅助进程被结束，该图像改用 x264 重新编码，会话继续；10 秒后尝试启动新的辅助进程。

**可以只使用剪贴板修复吗？**
可以。剪贴板补丁系列独立于编码器补丁系列。

## 本项目的原创工作

GPU-PV、dxgkrnl、基于 D3D12 的 OpenGL、VA-API、AVC444 和长期参考帧此前都已存在（见[已有工作](#已有工作)）；
本项目不声称拥有其中任何一项。本项目新增的是：

- **在消费级 AMD 硬件上的整合：**在普通 Hyper-V Linux 虚拟机中实现 Radeon GPU-PV，基于 Mirage 的虚拟机驱动
  配置并补充了 AMD 编码库；桌面 GPU 渲染与 RDP 硬件编码可分别控制。
- **无需 GPU 互操作的 RDP 硬件编码：**从 GNOME Remote Desktop 经共享内存到 Mesa D3D12 上独立 VA-API 编码进程的
  路径，适用于 CPU 渲染和 GPU 渲染的桌面（不是零拷贝）。
- **AMD 编码器上的 AVC444v2：**主视图与辅助视图，按视图的长期参考帧（方案 2），每次启动辅助进程时校验 IDR，
  并逐帧检查码流。
- **容错：**0.5 秒看门狗、在不断开 RDP 会话的情况下回退到 x264、重试退避、只读密封共享内存，以及辅助进程的
  bubblewrap 封装（用于提高可靠性，不是安全边界）。
- **资源自愈：**针对 Mesa D3D12 eventfd 泄漏主动回收辅助进程。
- **部署与恢复工具**（`gpupv-ctl`、自动回滚）以及针对 Windows 客户端的**剪贴板修复**，另有支撑上述内容的测量与
  故障注入结果。

## 已有工作

在普通 Hyper-V Linux 虚拟机中使用 GPU-PV 实现 OpenGL、Mesa D3D12 VA-API、硬件 AVC444（包括原生 GPU 上的
GNOME Remote Desktop 和 xrdp-vaapi-encode）以及长期参考帧编码，此前都已存在。据我们所知，本项目是最早公开记录的、
在普通 Hyper-V Linux 虚拟机中实现 AMD Radeon GPU-PV 加速并在 GNOME Remote Desktop 上提供可靠硬件 AVC444v2 编码的
端到端方案之一。来源与比较：[docs/prior-art.md](docs/prior-art.md)。

## 致谢

本项目建立在他人的工作之上：

| 项目 / 个人 | 我们使用了什么 |
|---|---|
| [Mirage (Speedstu/mirage-gpupv)](https://github.com/Speedstu/mirage-gpupv) —— GPL-2.0-only | 虚拟机 GPU-PV 配置方法和脚本，我们的主机/虚拟机配置文件由其派生 |
| [staralt/dxgkrnl-dkms](https://github.com/staralt/dxgkrnl-dkms) —— GPL-2.0 | Mirage 虚拟机安装所用的 dxgkrnl DKMS 打包（固定提交 `02565c968e19af86d84fe074d9fba8f059af65a2`） |
| [Microsoft WSL2 Linux 内核](https://github.com/microsoft/WSL2-Linux-Kernel) —— GPL-2.0 | dxgkrnl 驱动（`/dev/dxg`） |
| [GNOME Remote Desktop](https://gitlab.gnome.org/GNOME/gnome-remote-desktop) —— GPL-2.0-or-later | 我们打补丁的 RDP 服务器；Pascal Nowack 的 VA-API 编码会话和 NAL 写入器是辅助进程编码核心的参照；维护者包括 Pascal Nowack 和 Jonas Ådahl |
| Cong Zhang —— [GNOME Remote Desktop MR !433](https://gitlab.gnome.org/GNOME/gnome-remote-desktop/-/merge_requests/433) | 我们向后移植并用作回退的 x264 软件 AVC 编码会话；剪贴板系列中的 MR !440 也出自其手 |
| 上游剪贴板作者：hkang4628（MR !455）、Pascal Nowack（提交 487778f） | 向后移植 / 挑选的剪贴板修复，保留原作者 |
| [Mesa](https://mesa3d.org/) D3D12 与 VA-API 开发者 —— MIT | D3D12 上的 OpenGL 4.6 和 H.264 VA-API 编码器 |
| [Mutter](https://gitlab.gnome.org/GNOME/mutter) 与 [PipeWire](https://pipewire.org/) | 远程会话的屏幕捕获 |
| [FreeRDP](https://github.com/FreeRDP/FreeRDP) —— Apache-2.0 | GNOME Remote Desktop 内部的 RDP 协议栈以及我们的测试客户端 |
| [x264](https://www.videolan.org/developers/x264.html) —— GPL-2.0-or-later | 软件回退编码器 |
| [FFmpeg](https://ffmpeg.org/) —— LGPL/GPL | 测试客户端中的软件 H.264 解码以及测试工具中的一致性检查（辅助进程不链接 FFmpeg） |
| [xrdp-vaapi-encode](https://github.com/pletch/xrdp-vaapi-encode) —— Apache-2.0 | 在 VA-API 上使用按视图长期参考帧实现硬件 AVC444 的已有工作（未使用其代码） |
| [lamco-rdp-server](https://github.com/lamco-admin/lamco-rdp-server) —— BSL-1.1 | 带硬件 AVC444 的 Wayland RDP 服务器的已有工作（未使用其代码） |

许可证与声明：[NOTICE](NOTICE)。

## 路线图

v1.0 已完成；v1.1 侧重验证（mstsc/macOS 画面、原生剪贴板、更多 GPU 和驱动、4K、多显示器、端到端延迟、
GPU 渲染桌面的基准测试）、减少拷贝、可移植安装和向上游报告问题。路线图中的条目是计划，不是已有功能：
[ROADMAP.md](ROADMAP.md)。变更记录：[CHANGELOG.md](CHANGELOG.md)。

## 参与贡献

目前最有价值的贡献是兼容性报告（包括失败的情况）。参见 [CONTRIBUTING.md](CONTRIBUTING.md) 和 issue 模板；
安全问题请参见 [SECURITY.md](SECURITY.md)。安装和配置问题请到
[GitHub Discussions](https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv/discussions) 提问，让 issue 专注于缺陷和兼容性报告。

## 许可证

仅提供源代码 —— 不分发任何二进制文件。本仓库采用 **GPL-2.0-or-later** 许可，但由 Mirage 派生的主机和虚拟机配置文件
采用 **GPL-2.0-only**（以 SPDX 头标注）。补丁保留其原作者。绝不包含 AMD 和微软的专有驱动文件；你需要从自己的
Windows 安装中复制。参见 [LICENSE](LICENSE)、[LICENSES/](LICENSES/) 和 [NOTICE](NOTICE)。
