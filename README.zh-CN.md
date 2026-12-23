# Hyper-V Linux 虚拟机的 AMD GPU-PV

在普通 Hyper-V Linux 虚拟机中使用 AMD Radeon GPU。本项目整合 Hyper-V GPU 分区、Mesa D3D12、OpenGL、VA-API 视频编码和 GNOME Remote Desktop。

参考配置实现了以下功能：

- Ubuntu 虚拟机中的 OpenGL 4.6 硬件加速
- GNOME Remote Desktop 的 AMD H.264 硬件编码
- AVC420 和 AVC444v2 RDP 模式
- 硬件编码器不可用时自动回退到 x264 软件编码
- 编码辅助进程自动恢复，并可回滚到系统原版 RDP 服务
- 可选的无头 GNOME 桌面 GPU 渲染
- 可选的 Windows RDP 剪贴板修复，支持文本、图片、HTML 和 Unicode

**状态：v1.0.0-rc.2。** 这是技术预览版，不是通用安装程序。完整配置只在一台参考机器上完成过验证，其他显卡、主机版本、虚拟机系统和工作负载都尚未验证。开始前请先阅读[兼容性说明](docs/compatibility.md)。

[English](README.md) · 简体中文

**main 分支已默认启用原生 RDP 音频。** 已安装的用户需要重新构建并部署。
如需沿用上游的音频播放逻辑，可加上 `--no-native-audio`。
[RC2 发布版](https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv/releases/tag/v1.0.0-rc.2)
仍需加上 `--native-audio`。两个版本都会在无头会话登录成功后通知 Windows，方便在系统策略允许时复用已保存的凭据。
[没有声音？先检查 Windows 音量混合器。](docs/troubleshooting.md#rdp-audio-is-silent-on-the-client)

## 用 AI 助手安装

将下面的提示词复制给能执行终端命令的 AI 助手。它可以在当前机器上执行操作，
并指导你完成另一台机器上的步骤。[查看安装流程](docs/AI-INSTALL.md)。

```text
请帮我在 Hyper-V 的 Ubuntu 虚拟机上安装或升级 AMD GPU-PV。
使用 https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv 的 main 分支，
按照同一提交中的 docs/AI-INSTALL.md 执行，用中文回复。
请从只读检查开始，自动执行能完成的步骤。确认目标虚拟机并说明回滚方法。
需要提权、停机或中断远程桌面时先征得我的同意。密码由我在本机输入。
保留默认的原生 RDP 音频，分别验证 GPU、硬件编码、保存凭据后重连、声音播放和麦克风。
请列出未能验证的项目。
```

## 先看这里

| 问题 | 答案 |
|---|---|
| 这是普通的 Hyper-V 虚拟机吗？ | 是。虚拟机是第 2 代 Ubuntu 虚拟机，不是 WSL2。 |
| 这是 PCIe 直通吗？ | 不是。GPU-PV 对 GPU 进行分区，Windows 主机仍然可以使用这张显卡。 |
| 微软或 AMD 官方支持消费级硬件吗？ | 不支持。这是面向消费级硬件的社区配置方案。 |
| 哪套硬件经过验证？ | Windows 11、AMD Radeon RX 6900 XT，以及 Ubuntu 26.04.1 LTS。 |
| 主机脚本可以直接使用吗？ | 主机脚本仍处于实验阶段，尚未在真实 Windows 主机上运行。请先使用 `-WhatIf`，并阅读主机配置指南。 |
| 可以直接使用引导式安装程序吗？ | 它会逐步说明操作并支持 dry run，但尚未在全新虚拟机上完成端到端验证。手动流程是目前的参考流程。 |

如果你需要受官方支持的企业 GPU 分区部署，请使用[微软文档所列的硬件和操作系统](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/gpu-partitioning)。本项目不提供 SR-IOV 隔离、实时迁移、高可用或厂商支持。

## 项目包含什么

项目由三个相互独立的部分组成：

1. **虚拟机 GPU-PV。** 虚拟机加载 `dxgkrnl`、Mesa D3D12，以及从你自己的 Windows 安装中复制的用户态库。应用程序可以通过 GPU 分区使用 OpenGL 和 VA-API。
2. **远程桌面编码。** 打过补丁的 GNOME Remote Desktop 把帧交给独立的 VA-API 编码辅助进程。辅助进程通过 Mesa D3D12 使用 AMD 编码器，发生故障时回退到 x264。
3. **可选的桌面和剪贴板改进。** 一组作用域受限的 systemd 配置可以让无头 GNOME Shell 使用 D3D12 渲染。另一组独立补丁改善 Windows RDP 客户端的剪贴板互操作性。

桌面 GPU 渲染和 RDP 硬件编码彼此独立，可以分别启用。

## 已验证的参考机器

| 组件 | 参考配置 |
|---|---|
| CPU | AMD Ryzen 9 5900XT，16 核 / 32 线程 |
| GPU | AMD Radeon RX 6900 XT，16 GB |
| 主机 | Windows 11，AMD 驱动 32.0.21045.29003 |
| 虚拟机 | Hyper-V 第 2 代，8 个 vCPU，约 29 GB 内存 |
| 虚拟机系统 | Ubuntu 26.04.1 LTS，内核 7.0.0-44-generic |
| 图形 | Mesa 26.0.8 D3D12，OpenGL 4.6，渲染器为 `D3D12 (AMD Radeon RX 6900 XT)` |
| 远程桌面 | GNOME Remote Desktop 50.2，无头会话 |
| 编码 | 通过 Mesa D3D12 VA-API 使用 AMD H.264 编码器，测试过 AVC420 和 AVC444v2 |

主机和虚拟机的版本号分别来自各自系统，不能直接视为同一个版本标识。完整兼容性矩阵和报告模板见 [compatibility.md](docs/compatibility.md)。

## 工作原理

```mermaid
flowchart LR
  subgraph Host["Windows 主机"]
    G["AMD Radeon GPU"]
  end
  subgraph VM["Ubuntu Hyper-V 虚拟机"]
    S["GNOME Shell"] -->|"PipeWire 帧"| D["GNOME Remote Desktop"]
    D -->|"共享内存中的 NV12 帧"| H["编码辅助进程"]
    H -->|"VA-API"| M["Mesa D3D12"] --> X["/dev/dxg"]
    H -->|"H.264 AVC420 / AVC444v2"| D
    D -.->|"超时或崩溃"| F["x264 回退"]
  end
  X <-->|"通过 VMBus 的 GPU-PV"| G
  D -->|"RDP"| C["RDP 客户端"]
```

编码路径与 GNOME Remote Desktop 的主进程分开。它使用 CPU 可访问的共享内存帧，没有采用零拷贝 GPU 路径。这避开了 GPU-PV 虚拟机中不可靠的 GPU 互操作，也能把驱动或辅助进程故障限制在独立进程内。

## 开始前需要准备什么

你需要准备：

- 带有 Hyper-V 和可分区 AMD GPU 的 Windows 主机
- Ubuntu 第 2 代虚拟机
- Windows 管理员权限
- 虚拟机中的 `sudo` 权限
- 将主机上的 WSL 和 AMD 驱动文件复制到虚拟机的方法
- 已经可以工作的 GNOME 无头会话和 `gnome-remote-desktop-headless.service`

本项目不分发微软或 AMD 驱动文件。你必须从自己的 Windows 安装中复制这些文件，也不要提交或分享它们。

建议按以下顺序阅读：

1. [兼容性说明](docs/compatibility.md)
2. [Windows 主机配置](docs/windows-host-setup.md)
3. [Linux 虚拟机配置](docs/linux-guest-setup.md)
4. [安装与部署](docs/installation.md)
5. [故障排查](docs/troubleshooting.md)

## 快速开始

下面的命令描述完整流程。运行前请阅读对应的配置指南。

### 1. 准备 Windows 主机

在管理员 PowerShell 中启用所需 Windows 功能，并检查 Hyper-V 是否提供可分区 GPU：

```powershell
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All -NoRestart
Enable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -All -NoRestart
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Windows-Subsystem-Linux -All -NoRestart
# 重启 Windows，然后运行：
Get-VMHostPartitionableGpu | Format-List *
```

将 `Your VM` 替换为准确的虚拟机名称。先运行只读预检，虚拟机关机后再预览 GPU 配置变更。

```powershell
.\host\Test-GpuPvHost.ps1 -VMName "Your VM"
.\host\Set-GpuPvVm.ps1 -VMName "Your VM" -WhatIf
```

主机脚本仍处于实验阶段。手动操作步骤见 [windows-host-setup.md](docs/windows-host-setup.md)，目前以该文档作为参考流程。

### 2. 配置 Linux 虚拟机

将主机上整理好的 `wsl` 目录复制到虚拟机中的 `~/gpupv-payload/wsl`，然后以 root 身份运行配置脚本：

```bash
sudo bash guest/provision/install.sh ~/gpupv-payload/wsl
```

检查 GPU-PV 设备、OpenGL 和 VA-API：

```bash
guest/verify/verify-gpupv.sh
GALLIUM_DRIVER=d3d12 glxinfo -B
LIBVA_DRIVER_NAME=d3d12 GALLIUM_DRIVER=d3d12 vainfo
```

OpenGL 渲染器应包含 `D3D12 (AMD Radeon ...)`。如果显示 `llvmpipe`，说明该命令使用的是软件渲染。要使用 H.264 硬件编码，`vainfo` 必须报告 `EncSlice` 入口点，并且 `libamdenc64.so` 必须与 `amdxc64.so` 位于同一目录。

不要在 `/etc/environment` 或整个桌面会话中全局设置 `GALLIUM_DRIVER=d3d12`。安全的作用域配置见 Linux 虚拟机指南。

### 3. 配置 GNOME 无头 RDP

先配置 GNOME 无头会话，并使用系统原版服务连接一次，再部署项目补丁。证书和凭据的具体命令取决于你的环境，请按照 [Linux 虚拟机指南第 7 节](docs/linux-guest-setup.md#7-gnome-headless-remote-login-needed-before-the-rdp-deployment)操作。

### 4. 选择安装方式

#### 引导式安装

引导式安装程序会显示每个阶段，并支持只读 dry run：

```bash
git clone https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv.git
cd hyperv-linux-amd-gpu-pv
./setup.sh --dry-run
./setup.sh
```

请以桌面用户运行，不要使用 `sudo` 启动整个脚本。只有需要 root 权限的阶段会调用 `sudo`。脚本不会修改 SSH、防火墙、网络配置、RDP 凭据或证书。

引导式安装程序是实验性的候选发布版。如果它停止或某个阶段失败，请先按输出信息修复问题，再重新运行。经过验证的参考流程仍然是 [installation.md](docs/installation.md) 中的手动步骤。

#### 手动安装

手动流程如下：

1. 使用 `scripts/build-grd.sh` 构建 GNOME Remote Desktop 50.2。
2. 使用 `scripts/build-helper.sh` 构建编码辅助进程。
3. 使用 `deploy/install.sh` 部署两个构建结果。
4. 使用 `gpupv-ctl` 选择编码模式。

完整命令、依赖、升级流程和回滚行为见 [installation.md](docs/installation.md)。

### 5. 选择编码模式

```bash
~/.local/bin/gpupv-ctl status
~/.local/bin/gpupv-ctl avc444   # 客户端支持 AVC444 时优先使用
~/.local/bin/gpupv-ctl avc420   # 色彩细节较少，资源占用较低
~/.local/bin/gpupv-ctl software # x264，不使用 GPU 编码器
~/.local/bin/gpupv-ctl rollback  # 恢复系统原版服务
```

`status` 会显示已配置的模式，以及实际正在使用的编码器。使用 RDP 客户端连接虚拟机的 3389 端口。客户端没有协商 AVC444 时，会使用 AVC420 或其他可用模式。

### 6. 模式失败时如何恢复

通过 SSH 或其他终端登录虚拟机，然后切换模式：

```bash
~/.local/bin/gpupv-ctl avc420
~/.local/bin/gpupv-ctl software
~/.local/bin/gpupv-ctl rollback
```

`rollback` 会删除项目的 drop-in 配置并启动发行版自带服务。如果 `gpupv-ctl` 不可用，紧急 systemd 命令见 [troubleshooting.md](docs/troubleshooting.md)。

## 编码模式

| 模式 | 命令 | 适用场景 |
|---|---|---|
| 硬件 AVC444v2 | `gpupv-ctl avc444` | 客户端支持 AVC444 时，为文字和界面提供更好的色彩细节 |
| 硬件 AVC420 | `gpupv-ctl avc420` | 色彩细节较少，资源占用较低 |
| 软件 x264 | `gpupv-ctl software` | 硬件编码不可用，或正在排查 GPU 问题 |
| 系统原版服务 | `gpupv-ctl rollback` | 恢复发行版未修改的服务 |

AVC444v2 携带两个兼容 H.264 的 4:2:0 视图，即主视图和辅助视图。它不是原生 4:4:4 硬件编码，客户端会重新组合这两个视图来保留色彩细节。

## 参考机器上的结果

基准测试使用 Chrome 滚动和小动画作为负载，在 8-vCPU 虚拟机上交错运行三轮。FreeRDP 客户端在同一虚拟机内使用软件解码。

| 编码器 | 分辨率 | 编码器 CPU（核） | 平均 FPS / 1% low | 编码延迟 中位数 / P99（ms） | 带宽（Mbit/s） |
|---|---:|---:|---:|---:|---:|
| RFX，系统原版 | 1080p | 1.39 | 50.4 / 23.8 | 无 | 81.5 |
| x264 AVC444v2 | 1080p | 1.34 | 51.0 / 20.5 | 5.9 / 15.9 | 7.3 |
| 硬件 AVC420 | 1080p | 0.41 | 50.7 / 31.6 | 13.6 / 21.6 | 3.7 |
| 硬件 AVC444v2 | 1080p | 0.55 | 47.6 / 25.8 | 14.2 / 26.5 | 3.4 |
| RFX，系统原版 | 1440p | 1.38 | 27.3 / 14.1 | 无 | 71.3 |
| x264 AVC444v2 | 1440p | 1.33 | 25.8 / 10.9 | 10.3 / 29.2 | 9.3 |
| 硬件 AVC420 | 1440p | 0.41 | 28.4 / 16.9 | 22.4 / 33.1 | 4.6 |
| 硬件 AVC444v2 | 1440p | 0.63 | 28.9 / 18.0 | 22.3 / 34.0 | 4.7 |

在该负载下，硬件 AVC444v2 比系统原版 RFX 少使用约 60% 的编码器 CPU（1080p）和 54%（1440p），带宽分别减少约 96% 和 93%。这些结果只适用于参考机器和该测试负载，不能代表其他系统的性能。

方法、注意事项、原始数据和图表见 [benchmarks.md](docs/benchmarks.md)。

## 稳定性与恢复

已部署版本测试过以下场景：

- 31 分钟 AVC444v2 稳定性测试，处理 36,569 个硬件编码图像，没有辅助进程故障、超时或回退
- 编码辅助进程冻结时，使用 0.5 秒看门狗进行处理
- 辅助进程崩溃后回退到 x264，同时保持 RDP 会话连接
- 主动回收辅助进程，以限制 Mesa 26.0.x 的 eventfd 泄漏
- 人为制造崩溃循环后自动回滚到系统原版服务

Mesa 26.0.x 在这条路径中存在 eventfd 泄漏，也可能偶尔在 GPU fence 上卡住。辅助进程通过运行时机制规避了这两个问题。上游已在 Mesa 26.1.0 中修复泄漏，并在 Mesa 26.1.8 中加入相关的 fence 等待修复，而 Ubuntu 26.0.8 软件包尚未包含这些修复。详见 [stability.md](docs/stability.md)。

## 剪贴板补丁

剪贴板补丁与编码器补丁相互独立，解决 GNOME Remote Desktop 50.2 中的 Unicode 文本、图片传输、PNG 和透明通道、HTML 或富文本、超时、阻塞写入，以及一次 double-free 问题。

更新后的补丁也支持 CF_DIBV5，并在客户端只提供 DIB 时为 Linux 应用生成 PNG。

在原有的脚本化客户端测试矩阵中，补丁版本通过 68 项中的 62 项，系统原版通过 56 项中的 35 项。剩余失败项在系统原版中也会失败。原生 `mstsc` 和 macOS Windows App 的画面验证仍未完成。详情见 [clipboard.md](docs/clipboard.md)。

## 常用命令

| 命令 | 作用 |
|---|---|
| `gpupv-ctl status` | 显示所选模式、实际编码器、服务状态、客户端、辅助进程健康状况和近期故障 |
| `gpupv-ctl avc444` / `avc420` / `software` | 切换模式，执行前置检查和健康检查，失败时自动恢复 |
| `gpupv-ctl rollback` | 删除项目配置并运行系统原版服务 |
| `gpupv-ctl logs [-n N] [-f] [-a]` | 显示相关日志和操作历史 |
| `gpupv-ctl test-rollback` | 高级测试，主动中断 RDP 以验证自动回滚 |
| `gpupv-ctl install-units` | 高级命令，安装或修复自动回滚单元 |

完整命令参考和退出码见 [installation.md](docs/installation.md) 与 [rollback.md](docs/rollback.md)。

解码器兼容性测试可用 `gpupv-ctl avc444 --ref-scheme 0` 选择单参考链。详见[参考方案说明](docs/troubleshooting.md#avc444v2-client-shows-stale-or-smeared-regions)。

原生 RDP 客户端的画面与剪贴板测试步骤见[验证指南](docs/validation/native-clients.md)。

## 回归测试

运行 `tests/run.sh ci` 可执行无需 GPU 的检查。GPU 测试会在隔离的 RDP 会话中检查
画面稳定后的质量、编码辅助进程的恢复及轮换，并进行持续运行测试。依赖与各级测试的
运行方式见[测试指南](tests/README.md)。

## 已知限制

参考机上的 FreeRDP 测试验证了 4K 硬件 AVC420 和双显示器硬件 AVC444v2。4K AVC444v2 辅助进程启动失败后会回退到 x264。参见[显示测试结果](benchmarks/validation/display/README.md)。

- 目前只有 RX 6900 XT 参考配置完成过端到端验证。
- 主机脚本和引导式安装程序仍是实验性的候选发布版。
- 项目尚不是通用安装程序。
- 编码路径不是零拷贝。
- AVC444v2 使用两个 4:2:0 视图，不是原生 4:4:4 编码。
- 参考基准测试中，硬件编码延迟高于 x264。
- 4K、多显示器、多个 GPU 虚拟机、其他 Radeon 型号、NVIDIA、Intel，以及其他主机或虚拟机系统版本都尚未验证。
- 辅助进程隔离用于提高可靠性，不是安全边界。
- 原生 `mstsc` 和 macOS Windows App 的画面验证尚未完成。

完整列表见 [known-limitations.md](docs/known-limitations.md)。

## 常见问题

### 需要 WSL2 吗？

不需要。虚拟机是普通 Hyper-V 虚拟机。主机上的 WSL 组件可以提供虚拟机所需的 D3D12 运行时库，但 Linux 系统本身不运行在 WSL2 中。

### 这是显卡直通吗？

不是。GPU-PV 为虚拟机提供 GPU 的一个分区，主机仍然可以使用这张显卡。DDA 则会把整个 PCIe 设备交给一台虚拟机。

### 支持哪些显卡？

目前只有 AMD Radeon RX 6900 XT 完成过验证，其他显卡都尚未测试。编码路径还需要 AMD 的 `libamdenc64.so`。

### 可以只使用桌面 GPU 配置，不启用 RDP 硬件编码吗？

可以。作用域受限的 GNOME Shell 配置与 RDP 编码器彼此独立。使用 `guest/desktop-gpu/install-desktop-gpu.sh` 安装桌面配置，下一次无头会话启动时生效。详见 [Linux 虚拟机指南](docs/linux-guest-setup.md#6-optional-gnome-desktop-rendering-on-the-gpu-user-level)。

### 编码器卡住时会发生什么？

看门狗会在约 0.5 秒后结束辅助进程。当前图像会改用 x264 重新编码，RDP 会话继续保持连接，稍后会重新尝试启动辅助进程。

### 可以只使用剪贴板修复吗？

可以。剪贴板补丁可以独立于硬件编码路径构建和测试。

## 贡献与已有工作

GPU-PV、`dxgkrnl`、Mesa D3D12、VA-API、AVC444 和长期参考帧编码都早于本仓库存在。本项目的重点是把这些组件整合到消费级 AMD 硬件上的普通 Hyper-V Linux 虚拟机中，并记录部署、恢复和测量结果。

项目基于 Mirage、`staralt/dxgkrnl-dkms`、Microsoft WSL2 Linux 内核、GNOME Remote Desktop、Mesa、Mutter、PipeWire、FreeRDP、x264、FFmpeg 以及相关工作。完整归属和许可证信息见 [NOTICE](NOTICE) 与 [docs/prior-art.md](docs/prior-art.md)。

兼容性报告，包括失败报告，对项目很有帮助。请参见 [CONTRIBUTING.md](CONTRIBUTING.md)。安装和配置问题请在 [GitHub Discussions](https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv/discussions) 中提问，缺陷和兼容性报告请提交 issue。安全问题请参见 [SECURITY.md](SECURITY.md)。

## 路线图

v1.1 计划扩大验证范围，加入原生剪贴板测试，覆盖更多 GPU 和驱动，测试 4K、多显示器和端到端延迟，减少数据拷贝，并改进安装流程的可移植性。详情见 [ROADMAP.md](ROADMAP.md) 和 [CHANGELOG.md](CHANGELOG.md)。

## 许可证

本仓库使用多种许可证。独立原创部分采用 [MITNC-1.0](LICENSE)，不向 Anthropic 及第 2 条定义的其他被排除方授予许可。
GNOME 补丁、编码器及相关构建和部署文件保留 **GPL-2.0-or-later**，源自 Mirage 的文件保留 **GPL-2.0-only**。
各路径适用的条款见 [NOTICE](NOTICE)，GPL 全文见 [LICENSES/](LICENSES/)。已发布版本保留原有许可。

我们[建议贡献者避免使用 Claude](CONTRIBUTING.md#request-to-contributors)。此建议完全自愿。
MITNC 第 2(c) 条保留独立用户选择工具的权利。GPL 组件没有附加限制。
仓库不包含 AMD 或微软的专有驱动文件。
