# Windows host setup for AMD Radeon GPU-PV (Hyper-V GPU partitioning) with a Linux VM

How to prepare a Windows 11 Hyper-V host with a consumer AMD Radeon GPU so that a regular
Generation 2 Ubuntu VM can use the GPU through GPU-PV (Hyper-V GPU partitioning, `dxgkrnl`,
Mesa D3D12) for OpenGL and VA-API hardware video encoding.

> **Status: experimental release candidate.** The PowerShell scripts in [`host/`](../host/),
> including the guided `Install-GpuPv.ps1`, were written without access to a Windows machine and
> have **not yet been run on a real Windows host**. CI ([`powershell.yml`](../.github/workflows/powershell.yml))
> only parses them and runs PSScriptAnalyzer. The manual steps on this page are the validated
> reference. The reference VM was configured with the host script of
> [mirage-gpupv](https://github.com/Speedstu/mirage-gpupv) ("Mirage"), on which this part of
> the project is based. Run every script with `-WhatIf` first and read what it prints.

This is step 1 of 3. Next: [Linux guest setup](linux-guest-setup.md), then the RDP deployment
in [Installation](installation.md).

## Contents

- [What this is, and what it is not](#what-this-is-and-what-it-is-not)
- [Reference host](#reference-host)
- [1. Firmware (BIOS/UEFI): SVM and IOMMU](#1-firmware-biosuefi-svm-and-iommu)
- [2. Windows edition, build and administrator rights](#2-windows-edition-build-and-administrator-rights)
- [3. AMD driver](#3-amd-driver)
- [4. Windows features: Hyper-V, Virtual Machine Platform, WSL](#4-windows-features-hyper-v-virtual-machine-platform-wsl)
- [5. Read-only preflight](#5-read-only-preflight)
- [6. Is the GPU partitionable? (Get-VMHostPartitionableGpu)](#6-is-the-gpu-partitionable-get-vmhostpartitionablegpu)
- [7. Create the VM](#7-create-the-vm)
- [8. Attach the GPU partition and set the VM options](#8-attach-the-gpu-partition-and-set-the-vm-options)
- [9. Every VM setting explained](#9-every-vm-setting-explained)
- [10. Checkpoints](#10-checkpoints)
- [11. Gather the driver files for the guest](#11-gather-the-driver-files-for-the-guest)
- [12. Rollback](#12-rollback)

## What this is, and what it is not

Microsoft documents GPU partitioning for Windows Server with a short list of supported
data-centre GPUs (for AMD: Radeon PRO V710), and live migration of GPU-partitioned VMs
additionally needs IOMMU DMA-bit-tracking server CPUs such as AMD EPYC 7003 or 4th-gen Xeon:
[Partition and share GPUs with virtual machines on Hyper-V](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/gpu-partitioning).
Those live-migration CPU requirements do not apply to plain GPU-PV on one host.

This project uses the same Hyper-V cmdlets on a **Windows 11 workstation with a consumer
Radeon**. What that means:

- No enterprise GPU or server CPU was used in the demonstrated configuration.
- No full PCIe passthrough (DDA): the GPU stays usable by Windows while the VM runs.
- The guest is a **regular Hyper-V VM**, not WSL2. WSL components may still be installed on the
  host, but only to obtain three Microsoft runtime libraries (see [step 4](#4-windows-features-hyper-v-virtual-machine-platform-wsl)).
- It is **not** a Microsoft- or AMD-supported configuration. It makes no claim of SR-IOV
  isolation, multi-tenancy, high availability, live migration or Radeon PRO V710 compatibility.

## Reference host

| Item | Value | Source |
|---|---|---|
| CPU | AMD Ryzen 9 5900XT, 16 cores / 32 threads | as reported by the host owner; model string also visible in the guest (`/proc/cpuinfo`) |
| GPU | AMD Radeon RX 6900 XT, 16 GB | as reported by the host owner; guest renderer string `D3D12 (AMD Radeon RX 6900 XT)` and 16337 MB dedicated video memory reported by Mesa |
| Windows | Windows 11 Enterprise, build 26300 | **as reported by the host owner** (the guest kernel log shows `Hyper-V: Hypervisor Build 10.0.26100.10068`; the hypervisor build string is not necessarily the Windows build number) |
| AMD driver | 32.0.21045.29003 | **as reported by the host owner** (not visible from the guest) |
| VM | Generation 2, 8 vCPU, about 29 GB RAM, dynamic memory enabled | vCPU/RAM verified in the guest; dynamic memory as reported by the host owner |
| Host configuration tool | Mirage `host/mirage.ps1` | as reported by the host owner; guest-side traces of Mirage's guest installer are present |

## 1. Firmware (BIOS/UEFI): SVM and IOMMU

Restart into the firmware setup (usually `Del` or `F2` at power-on) and check:

- **SVM Mode** (AMD; called *Intel Virtualization Technology* / VT-x on Intel): **Enabled**.
  Hyper-V does not start without it.
- **IOMMU** (AMD-Vi; *VT-d* on Intel): set to **Enabled** (or *Auto*) where the board offers it.
  Microsoft lists IOMMU as a requirement for GPU partitioning with live migration on Windows
  Server. Whether plain GPU-PV on Windows 11 needs it has not been established by this project;
  the IOMMU state of the reference host was not recorded. Enabling it is the conservative choice.

Save and boot Windows. `Test-GpuPvHost.ps1` reports both (virtualisation as PASS/FAIL, IOMMU as
INFO from Windows' DMA-protection report).

## 2. Windows edition, build and administrator rights

- **Edition:** Windows 11 Pro, Enterprise or Education (Home has no Hyper-V). Windows Server
  editions also have Hyper-V but were not tested here.
- **Build:** the reference host ran build 26300 (as reported by the host owner). Mirage was tested by its author
  on Windows 11 build 26200. Older builds were not tested. Check yours with `winver`.
- **Administrator:** every command on this page except the reading of documentation needs an
  **elevated** PowerShell: Start menu, type *PowerShell*, right-click, *Run as administrator*.
- **Script execution:** if PowerShell refuses to run the downloaded `.ps1` files, allow them for
  this window only: `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass`.
- **Restarts:** plan for at least one restart after enabling Windows features and one after a
  driver installation.

## 3. AMD driver

Install a current AMD Software: Adrenalin Edition driver for your Radeon from AMD. The driver
package must contain the Linux user-mode driver **`amdxc64.so`** (used by Mesa D3D12 for
OpenGL) and, for hardware video encoding in the guest, **`libamdenc64.so`** in the same folder.
Both live in the Windows DriverStore (`C:\Windows\System32\DriverStore\FileRepository\<package>\...`)
and are proprietary AMD files: this project never ships them, you copy them from your own
installation (step 11).

The reference host used driver 32.0.21045.29003 (as reported by the host owner). Other versions were not
tested. After a driver update the DriverStore folder name changes, and the guest copy must be
refreshed (see [Troubleshooting](troubleshooting.md#driver-update-broke-the-guest)).

## 4. Windows features: Hyper-V, Virtual Machine Platform, WSL

In an elevated PowerShell:

```powershell
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All -NoRestart
Enable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -All -NoRestart
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Windows-Subsystem-Linux -All -NoRestart
```

Then restart Windows. After the restart, if you also want the current WSL package:

```powershell
wsl --install --no-distribution
wsl --update
wsl --status
```

`--no-distribution` installs WSL itself without downloading a Linux distribution; you do not
need one.

Which of these are actually needed (reasoning; the reference host had all of them as reported by the host owner,
and no component was removed to test the minimum):

| Component | Needed for | Required? |
|---|---|---|
| `Microsoft-Hyper-V-All` | Hyper-V itself, Hyper-V Manager, the `Hyper-V` PowerShell module with `Get-VMHostPartitionableGpu`, `Add-VMGpuPartitionAdapter` and friends | **Yes** |
| WSL (`Microsoft-Windows-Subsystem-Linux`, or the WSL package from `wsl --install`) | Provides `libdxcore.so`, `libd3d12.so`, `libd3d12core.so` in `C:\Windows\System32\lxss\lib` or `C:\Program Files\WSL\lib`. The guest needs these three Microsoft libraries; WSL is simply where Windows keeps them. | Only to **obtain the libraries**. Once they are copied to the guest, WSL is not used by the VM. |
| `VirtualMachinePlatform` | Running WSL2 distributions. A regular Hyper-V VM does not use it. `wsl --install` enables it anyway. | **Optional** for this project; harmless to enable |

The AMD files (`amdxc64.so`, `libamdenc64.so`) come from the AMD driver, not from WSL.

## 5. Read-only preflight

Download or clone this repository on the host, open an elevated PowerShell in its folder and run:

```powershell
.\host\Test-GpuPvHost.ps1
.\host\Test-GpuPvHost.ps1 -VMName "Ubuntu-GPU"     # after the VM exists
```

It changes nothing and prints one line per check: elevation, edition and build, firmware
virtualisation, IOMMU (info), the three Windows features, partitionable GPUs, AMD adapters and
driver version, the **active** AMD DriverStore package (resolved from the registry, the way
Mirage does it, never from a hard-coded folder name) with `amdxc64.so` / `libamdenc64.so`, the
WSL libraries and, with `-VMName`, the VM's current GPU-PV settings. Exit code 0 means no FAIL.

## 6. Is the GPU partitionable? (Get-VMHostPartitionableGpu)

```powershell
Get-VMHostPartitionableGpu | Format-List *
```

(Older Windows 10 builds name the cmdlet `Get-VMPartitionableGpu`.)

**Successful output** is one block per partitionable GPU. The output of the reference host was
not recorded, so the block below only shows the shape; the values are placeholders:

```text
Name                    : \\?\PCI#VEN_1002&DEV_xxxx&SUBSYS_xxxxxxxx&REV_xx#...
ValidPartitionCounts    : {<list>}
PartitionCount          : <number>
TotalVRAM               : <number>
AvailableVRAM           : <number>
MinPartitionVRAM        : <number>
MaxPartitionVRAM        : <number>
OptimalPartitionVRAM    : <number>
TotalEncode             : <number>
AvailableEncode         : <number>
...                     (the same Total/Available/Min/Max/Optimal fields for Decode and Compute)
```

How to read it:

- `Name` is the **instance path**. `VEN_1002` means AMD. If you have more than one GPU, this is
  the value you pass to `Set-GpuPvVm.ps1 -GpuInstancePath`.
- `PartitionCount` is how many partitions the GPU is currently split into, `ValidPartitionCounts`
  the values the driver allows. This project did not change the partition count.
- `Total*` / `Available*` describe VRAM, encode, decode and compute capacity in driver-defined
  units; `Available*` shrinks as VMs with GPU partitions run.
- Mirage's author notes that `CurrentPartitionCompute` stayed at 0 on their RX 9060 XT while
  rendering worked, so do not treat that value as a pass/fail signal; use the guest checks in
  [Linux guest setup](linux-guest-setup.md).

**No output at all** means Windows does not offer the GPU for partitioning. Typical causes: Hyper-V
not enabled or the host not restarted after enabling it, an old or generic (Microsoft Basic
Display) driver, or a GPU/driver combination without GPU-PV support. See
[Troubleshooting: Get-VMHostPartitionableGpu returns nothing](troubleshooting.md#get-vmhostpartitionablegpu-returns-nothing).

**Combinations not covered by this project:** the RX 6900 XT is the only GPU tested here and
Mirage's author tested an RX 9060 XT. Other Radeon generations, integrated Radeon graphics,
NVIDIA and Intel GPUs, and hosts with several GPUs were not tested. Please report results with
the compatibility issue template.

## 7. Create the VM

Create a **Generation 2** VM in Hyper-V Manager (or with `New-VM -Generation 2`), install
Ubuntu (reference: Ubuntu 26.04.1 LTS) and make sure you can log in over SSH. Shut the VM down
cleanly from inside the guest (`sudo poweroff`) before the next step.

## 8. Attach the GPU partition and set the VM options

Recommended order: preview, then apply.

```powershell
.\host\Set-GpuPvVm.ps1 -VMName "Ubuntu-GPU" -WhatIf
.\host\Set-GpuPvVm.ps1 -VMName "Ubuntu-GPU"
```

`Set-GpuPvVm.ps1` (experimental, see the status note at the top) is fail-closed:

- `-VMName` is mandatory and must match exactly one Generation 2 VM; there is no default. It is
  matched exactly, never as a pattern: names containing `*`, `?`, `[` or `]` are refused (rename the
  VM), and the Hyper-V cmdlets then get the VM object, not the name.
- The VM must be **Off**. The script never stops, turns off or saves a VM.
- With more than one partitionable GPU you must choose one with `-GpuInstancePath`; a non-AMD
  GPU is refused unless `-AllowNonAmdGpu`.
- An existing GPU partition adapter is replaced only with `-ReplaceExistingAdapter`.
- Before any change it writes a JSON backup of every setting it will change to
  `%ProgramData%\hyperv-linux-amd-gpu-pv\backups\` and reads it back.
- vCPU count, memory and dynamic memory, disks, network and Secure Boot are not touched; it
  checks afterwards that vCPU and memory are unchanged. It does not start the VM.

What it runs is equivalent to Mirage's settings, which the reference VM received:

```powershell
Add-VMGpuPartitionAdapter -VMName $VMName -InstancePath $instancePath
Set-VMGpuPartitionAdapter -VMName $VMName `
    -MinPartitionVRAM 1 -MaxPartitionVRAM 1000000000 -OptimalPartitionVRAM 500000000 `
    -MinPartitionEncode 1 -MaxPartitionEncode 1000000000 -OptimalPartitionEncode 500000000 `
    -MinPartitionDecode 1 -MaxPartitionDecode 1000000000 -OptimalPartitionDecode 500000000 `
    -MinPartitionCompute 1 -MaxPartitionCompute 1000000000 -OptimalPartitionCompute 500000000
Set-VM -VMName $VMName -GuestControlledCacheTypes $true -LowMemoryMappedIoSpace 1GB `
    -HighMemoryMappedIoSpace 32GB -AutomaticCheckpointsEnabled $false -CheckpointType Disabled
```

Then start the VM and continue with [Linux guest setup](linux-guest-setup.md).

If you prefer Mirage's own script (it also copies the driver files and runs the guest installer
over SSH), see its README; its `-CheckOnly` switch shows what it would select without changing
anything.

## 9. Every VM setting explained

| Setting | Value used | What it does / why |
|---|---|---|
| `Add-VMGpuPartitionAdapter -InstancePath` | the selected GPU | Gives the VM a paravirtualised GPU partition. In the guest it appears through `dxgkrnl` as `/dev/dxg`. |
| `Min/Max/OptimalPartitionVRAM` | 1 / 1000000000 / 500000000 | Bounds for the video memory share. The values are passed to Hyper-V unchanged. Microsoft does not document the unit in detail; community GPU-PV scripts, including Mirage, use 1000000000 as "up to all of it". With these values Mesa in the reference guest reports 16337 MB dedicated video memory, i.e. the whole card. |
| `Min/Max/OptimalPartitionEncode` | same | Share of the hardware video encoder. Hardware H.264 encoding in the guest worked with these values. |
| `Min/Max/OptimalPartitionDecode` | same | Share of the video decoder (not used by this project). |
| `Min/Max/OptimalPartitionCompute` | same | Share of the 3D/compute engines. |
| `GuestControlledCacheTypes` | `$true` | Lets the guest choose memory caching types (e.g. write-combining) for mapped device memory. GPU-PV guides, including Mirage, enable it. Running without it was not tested. |
| `LowMemoryMappedIoSpace` | 1 GB | MMIO window below 4 GB available to the VM's devices. |
| `HighMemoryMappedIoSpace` | 32 GB | MMIO window above 4 GB, used to map GPU memory into the guest. 32 GB worked with the 16 GB card. For cards with more VRAM a larger value may be needed (not tested). |
| `AutomaticCheckpointsEnabled` | `$false` | Stops Hyper-V from taking a checkpoint at every VM start (see [Checkpoints](#10-checkpoints)). |
| `CheckpointType` | `Disabled` | Disables checkpoints for this VM. |

The scripts let you change every value (`-PartitionMin/-PartitionMax/-PartitionOptimal`,
`-SkipPartitionValues`, `-LowMmioBytes`, `-HighMmioBytes`, `-KeepCheckpointSettings`). Only the
defaults above were in use on the reference VM; other values are untested. Per-GPU tuning is not
hard-coded anywhere.

## 10. Checkpoints

Mirage disables checkpoints for GPU-PV VMs, and `Set-GpuPvVm.ps1` does the same by default.
Community GPU-PV guides report that checkpoints and saved state are not usable while a GPU
partition adapter is attached; this project did not test either. Consequences:

- No Hyper-V checkpoint before risky changes. Instead: shut the VM down and copy its `.vhdx`, or
  use `Export-VM` while it is off.
- Do not rely on "Save" as the automatic stop action; shut the guest down cleanly. The preflight
  prints the VM's `AutomaticStopAction` so you can check it.
- `-KeepCheckpointSettings` leaves your checkpoint settings untouched, at your own risk.

## 11. Gather the driver files for the guest

The guest needs five files from **your own** host. They are proprietary (Microsoft and AMD);
this project does not distribute them, and you must not redistribute them either.

| File | From | Used for |
|---|---|---|
| `libdxcore.so`, `libd3d12.so`, `libd3d12core.so` | `C:\Windows\System32\lxss\lib` or `C:\Program Files\WSL\lib` | D3D12 runtime for Mesa |
| `amdxc64.so` | the active AMD DriverStore package | AMD user-mode driver (OpenGL works with it) |
| `libamdenc64.so` | the same folder as `amdxc64.so` | AMD video encoder; without it VA-API in the guest is **decode-only** |

```powershell
.\host\Copy-GpuPvDrivers.ps1 -Destination "$env:USERPROFILE\gpupv-payload"
```

It resolves the active driver package from the registry (no hard-coded folder names), refuses a
non-empty destination, and writes `wsl\lib\...`, `wsl\drivers\<package>\<subfolder>\...` and a
`MANIFEST.txt` with SHA-256 sums. The `wsl` folder has the layout that
[`guest/provision/install.sh`](../guest/provision/install.sh) expects. Copy it to the guest by any
means you trust, for example (first create the target, then copy the folder into it; the result in
the guest is `~/gpupv-payload/wsl`, which survives a guest reboot, unlike `/tmp`):

```powershell
ssh <user>@<guest> "mkdir -p ~/gpupv-payload"
scp -r "$env:USERPROFILE\gpupv-payload\wsl" <user>@<guest>:gpupv-payload/
```

Manual alternative (read-only):

```powershell
Get-ChildItem C:\Windows\System32\DriverStore\FileRepository -Recurse -Include amdxc64.so,libamdenc64.so |
    Select-Object FullName, Length, LastWriteTime
```

If several driver versions are listed, use the folder of the **active** driver (the preflight
shows it) and never mix files from different folders. Avoid pasting full DriverStore paths into
tools that interpret backslash escapes: a folder name like `u0206089...` contains `\u0206`, which
some tools turn into a Unicode character. Change into the folder with a wildcard instead
(`cd C:\Windows\System32\DriverStore\FileRepository\*<part-of-name>*`).

## 12. Rollback

```powershell
.\host\Restore-GpuPvVm.ps1 -BackupPath "<path printed by Set-GpuPvVm.ps1>" -WhatIf
.\host\Restore-GpuPvVm.ps1 -BackupPath "<path printed by Set-GpuPvVm.ps1>"
```

With the VM off, it removes the GPU partition adapter, re-adds the previous adapter (if there
was one) and restores the cache, MMIO and checkpoint settings from the backup.
`-RemoveGpuOnly` only removes the adapter. Without the scripts:

```powershell
Remove-VMGpuPartitionAdapter -VMName "Ubuntu-GPU"
```

The Windows features and the AMD driver are not changed by any script here; disable them through
*Turn Windows features on or off* if you no longer need them. More in [Rollback](rollback.md).
