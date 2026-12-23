# host/ - Windows PowerShell scripts for Hyper-V GPU-PV

> **Experimental release candidate: not yet run on a real Windows host.** Written without access to a
> Windows machine. The CI workflow [`powershell.yml`](../.github/workflows/powershell.yml) parses every
> script and runs PSScriptAnalyzer; that shows they parse, not that they work. The reference VM was
> configured with [Mirage](https://github.com/Speedstu/mirage-gpupv)'s `host/mirage.ps1`, and the
> recommended reference is the manual sequence in [Windows host setup](../docs/windows-host-setup.md)
> (same settings as Mirage's script, which is what was actually run).
> Use `-WhatIf` first.

Run in an elevated Windows PowerShell 5.1 or PowerShell 7. All scripts use
`Set-StrictMode -Version Latest` and wrap every counted pipeline in `@(...)`.

| Script | Changes anything? | Purpose |
|---|---|---|
| `Install-GpuPv.ps1 [-VMName <vm>]` | yes, only after a Y/N for each step | guided wrapper (experimental): preflight, optional Windows features, VM choice, `Set-GpuPvVm.ps1` with `-WhatIf` preview, `Copy-GpuPvDrivers.ps1`, next steps; exit 0 / 1 / 2 not elevated / 4 stopped by you / 3010 restart Windows |
| `Test-GpuPvHost.ps1 [-VMName <vm>]` | no | preflight; exit 0 = no FAIL, 1 = at least one FAIL |
| `Set-GpuPvVm.ps1 -VMName <vm> [-GpuInstancePath <path>] [-WhatIf]` | yes (one VM, after a JSON backup) | attach a GPU partition, set cache/MMIO/checkpoint options; fail-closed |
| `Restore-GpuPvVm.ps1 -BackupPath <json> [-RemoveGpuOnly] [-WhatIf]` | yes (the same VM) | undo `Set-GpuPvVm.ps1` from its backup |
| `Copy-GpuPvDrivers.ps1 -Destination <empty dir>` | writes only the destination | stage your own WSL D3D12 libraries and AMD user-mode driver/encoder files for your own guest |

All scripts throw (non-zero exit) on any refusal or error and never stop, turn off or save a VM.
VM names are matched exactly, never as patterns: names containing `*`, `?`, `[` or `]` are refused
(rename the VM), and after the lookup every Hyper-V cmdlet gets the VM object (`-VM`), not the name.
`Set-GpuPvVm.ps1` and `Restore-GpuPvVm.ps1` support `-WhatIf` and `-Confirm`.

The files staged by `Copy-GpuPvDrivers.ps1` are proprietary Microsoft and AMD files from your own
installation. Do not share or commit them.

Documentation: [Windows host setup](../docs/windows-host-setup.md),
[Rollback](../docs/rollback.md#hyper-v-vm-settings-host).

Licence: GPL-2.0-only for the four scripts that follow Mirage's host script; `Install-GpuPv.ps1` is a
separate wrapper under [MITNC-1.0](../LICENSE). See the file headers and [NOTICE](../NOTICE).
