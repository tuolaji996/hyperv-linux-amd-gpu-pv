# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 tuolaji996 and contributors
# Derived from mirage-gpupv (https://github.com/Speedstu/mirage-gpupv), GPL-2.0-only:
# the Add-VMGpuPartitionAdapter / Set-VMGpuPartitionAdapter / Set-VM values used as defaults here are
# the ones applied by host/mirage.ps1 at commit 6276c419293ddc9bf469ab911cfd292914063aa4.
# Part of hyperv-linux-amd-gpu-pv: https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv
#
# STATUS: EXPERIMENTAL RELEASE CANDIDATE, NOT YET RUN ON A REAL WINDOWS HOST. Written without access to
# a Windows machine. CI (.github/workflows/powershell.yml) only parses it and runs PSScriptAnalyzer; that
# proves it parses, not that it works. Run it with -WhatIf first.
# The reference VM was configured with Mirage's own host script, not with this one.

<#
.SYNOPSIS
    Attaches a GPU partition (GPU-PV) of a partitionable GPU to one Hyper-V Generation 2 VM.

.DESCRIPTION
    Fail-closed configuration of one VM for GPU-PV:
      1. requires elevation, an explicit -VMName that matches exactly one Generation 2 VM,
         and a VM in the Off state (it never stops, turns off or saves a VM);
      2. selects the partitionable GPU: the only one present, or the one named by -GpuInstancePath;
         refuses if the choice is ambiguous or the GPU is not AMD (unless -AllowNonAmdGpu);
      3. refuses if the VM already has a GPU partition adapter (unless -ReplaceExistingAdapter);
      4. writes a JSON backup of every setting it is about to change, and checks the backup can be
         read back, BEFORE changing anything (restore with Restore-GpuPvVm.ps1);
      5. Add-VMGpuPartitionAdapter + Set-VMGpuPartitionAdapter with the given allocation values;
      6. Set-VM -GuestControlledCacheTypes / -LowMemoryMappedIoSpace / -HighMemoryMappedIoSpace and,
         unless -KeepCheckpointSettings, -AutomaticCheckpointsEnabled $false -CheckpointType Disabled.
    vCPU count, memory (including dynamic memory), disks, network, Secure Boot and all other
    settings are not touched; the script verifies afterwards that vCPU and memory are unchanged.
    The VM is not started.

    Supports -WhatIf and -Confirm.

.PARAMETER VMName
    Exact name of the VM. Required; there is no default and no wildcard matching. Names containing
    * ? [ ] are refused (rename the VM first).

.PARAMETER GpuInstancePath
    The Name (instance path) of the partitionable GPU as printed by Get-VMHostPartitionableGpu,
    e.g. "\\?\PCI#VEN_1002&DEV_....". Required when the host has more than one partitionable GPU.

.PARAMETER PartitionMin
.PARAMETER PartitionMax
.PARAMETER PartitionOptimal
    Min/Max/Optimal values passed unchanged to Set-VMGpuPartitionAdapter for VRAM, Encode, Decode
    and Compute. Defaults 1 / 1000000000 / 500000000 are Mirage's values; the reference machine
    was configured by Mirage (as reported by the host owner). Microsoft does not document the units in detail;
    see docs/windows-host-setup.md before changing them.

.PARAMETER SkipPartitionValues
    Attach the adapter but do not call Set-VMGpuPartitionAdapter (Hyper-V defaults).

.PARAMETER LowMmioBytes
.PARAMETER HighMmioBytes
    MMIO space for the VM. Defaults 1GB / 32GB (Mirage's values).

.PARAMETER KeepCheckpointSettings
    Do not disable checkpoints. Not recommended: see docs/windows-host-setup.md.

.PARAMETER BackupDirectory
    Where the JSON backup is written. Default: %ProgramData%\hyperv-linux-amd-gpu-pv\backups

.EXAMPLE
    .\host\Set-GpuPvVm.ps1 -VMName "Ubuntu-GPU" -WhatIf
.EXAMPLE
    .\host\Set-GpuPvVm.ps1 -VMName "Ubuntu-GPU" -GpuInstancePath "\\?\PCI#VEN_1002&DEV_73BF#..."
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$VMName,

    [string]$GpuInstancePath,

    [uint64]$PartitionMin = 1,
    [uint64]$PartitionMax = 1000000000,
    [uint64]$PartitionOptimal = 500000000,
    [switch]$SkipPartitionValues,

    [uint32]$LowMmioBytes = 1GB,
    [uint64]$HighMmioBytes = 32GB,

    [switch]$KeepCheckpointSettings,
    [switch]$ReplaceExistingAdapter,
    [switch]$AllowNonAmdGpu,

    [string]$BackupDirectory = (Join-Path $env:ProgramData 'hyperv-linux-amd-gpu-pv\backups')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Fail([string]$Message) { throw "Set-GpuPvVm: $Message" }
function Info([string]$Message) { Write-Host "[gpupv] $Message" }

function Get-Prop($Object, [string]$Name) {
    if ($null -eq $Object) { return $null }
    $p = $Object.PSObject.Properties[$Name]
    if ($null -eq $p) { return $null }
    return $p.Value
}

function Get-AdapterRecord($Adapter) {
    $r = [ordered]@{ InstancePath = [string](Get-Prop $Adapter 'InstancePath') }
    foreach ($res in @('VRAM', 'Encode', 'Decode', 'Compute')) {
        foreach ($kind in @('Min', 'Max', 'Optimal')) {
            $n = "${kind}Partition$res"
            $r[$n] = Get-Prop $Adapter $n
        }
    }
    return $r
}

if ($PartitionMin -gt $PartitionOptimal -or $PartitionOptimal -gt $PartitionMax) {
    Fail 'require PartitionMin <= PartitionOptimal <= PartitionMax'
}

# 1. Elevation, VM selection, state
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Fail 'run this from an elevated PowerShell (Run as administrator)'
}

# Exact match only. The Hyper-V -Name/-VMName parameters interpret * ? [ ] as wildcards, so a name
# containing them is refused, the VM is resolved once from the full Get-VM list by equality, and every
# later cmdlet gets the VM object (-VM $vm), never the name.
if ($VMName.IndexOfAny([char[]]@('*', '?', '[', ']')) -ge 0) {
    Fail "the VM name '$VMName' contains a wildcard character (* ? [ ]). Rename the VM in Hyper-V Manager first; this script only works with plain names."
}
$vms = @(Get-VM | Where-Object { [string]$_.Name -eq $VMName })
if ($vms.Count -eq 0) { Fail "no VM named '$VMName'" }
if ($vms.Count -gt 1) { Fail "more than one VM is named '$VMName'; rename one first" }
$vm = $vms[0]
$vmId = Get-Prop $vm 'VMId'
if ((Get-Prop $vm 'Generation') -ne 2) { Fail "VM '$VMName' is not Generation 2" }
if ([string](Get-Prop $vm 'State') -ne 'Off') {
    Fail ("VM '{0}' is {1}. Shut it down cleanly from inside the guest first; this script never stops, turns off or saves a VM." -f $VMName, (Get-Prop $vm 'State'))
}

# 2. GPU selection
$cmd = Get-Command -Name Get-VMHostPartitionableGpu -ErrorAction SilentlyContinue
if ($null -eq $cmd) { $cmd = Get-Command -Name Get-VMPartitionableGpu -ErrorAction SilentlyContinue }
if ($null -eq $cmd) { Fail 'Get-VMHostPartitionableGpu is not available (Hyper-V module missing?)' }
$gpus = @(& $cmd.Name)
if ($gpus.Count -eq 0) { Fail 'the host reports no partitionable GPU (run Test-GpuPvHost.ps1)' }

if ($GpuInstancePath) {
    $chosen = @($gpus | Where-Object { [string](Get-Prop $_ 'Name') -eq $GpuInstancePath })
    if ($chosen.Count -ne 1) {
        $list = ($gpus | ForEach-Object { '  ' + (Get-Prop $_ 'Name') }) -join "`n"
        Fail "-GpuInstancePath does not match exactly one partitionable GPU. Available:`n$list"
    }
} else {
    if ($gpus.Count -gt 1) {
        $list = ($gpus | ForEach-Object { '  ' + (Get-Prop $_ 'Name') }) -join "`n"
        Fail "more than one partitionable GPU; choose one with -GpuInstancePath:`n$list"
    }
    $chosen = $gpus
}
$gpu = $chosen[0]
$instancePath = [string](Get-Prop $gpu 'Name')
if ($instancePath -notmatch 'VEN_1002' -and -not $AllowNonAmdGpu) {
    Fail "the selected GPU is not an AMD device (VEN_1002): $instancePath. This project is validated only on AMD; use -AllowNonAmdGpu to proceed anyway."
}

# 3. Existing adapters
$existing = @(Get-VMGpuPartitionAdapter -VM $vm -ErrorAction SilentlyContinue)
if ($existing.Count -gt 0 -and -not $ReplaceExistingAdapter) {
    Fail ("VM '{0}' already has {1} GPU partition adapter(s). Re-run with -ReplaceExistingAdapter to replace them (they are saved in the backup)." -f $VMName, $existing.Count)
}

# 4. Backup BEFORE any change
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$safeName = ($VMName -replace '[^A-Za-z0-9._-]', '_')
$backupPath = Join-Path $BackupDirectory "$safeName-$stamp.json"
$backup = [ordered]@{
    Tool                      = 'hyperv-linux-amd-gpu-pv/host/Set-GpuPvVm.ps1'
    Created                   = (Get-Date).ToString('o')
    ComputerName              = $env:COMPUTERNAME
    VMName                    = [string](Get-Prop $vm 'Name')
    VMId                      = [string](Get-Prop $vm 'VMId')
    Generation                = Get-Prop $vm 'Generation'
    ProcessorCount            = Get-Prop $vm 'ProcessorCount'
    MemoryStartup             = Get-Prop $vm 'MemoryStartup'
    DynamicMemoryEnabled      = Get-Prop $vm 'DynamicMemoryEnabled'
    MemoryMinimum             = Get-Prop $vm 'MemoryMinimum'
    MemoryMaximum             = Get-Prop $vm 'MemoryMaximum'
    GuestControlledCacheTypes = Get-Prop $vm 'GuestControlledCacheTypes'
    LowMemoryMappedIoSpace    = Get-Prop $vm 'LowMemoryMappedIoSpace'
    HighMemoryMappedIoSpace   = Get-Prop $vm 'HighMemoryMappedIoSpace'
    AutomaticCheckpointsEnabled = Get-Prop $vm 'AutomaticCheckpointsEnabled'
    CheckpointType            = [string](Get-Prop $vm 'CheckpointType')
    AutomaticStopAction       = [string](Get-Prop $vm 'AutomaticStopAction')
    GpuPartitionAdapters      = @($existing | ForEach-Object { Get-AdapterRecord $_ })
}

Info "VM:        $VMName (Generation 2, Off, $($backup.ProcessorCount) vCPU, dynamic memory $($backup.DynamicMemoryEnabled))"
Info "GPU:       $instancePath"
Info ("GPU-P:     Min/Max/Optimal {0}" -f $(if ($SkipPartitionValues) { 'not set (Hyper-V defaults)' } else { "$PartitionMin / $PartitionMax / $PartitionOptimal for VRAM, Encode, Decode, Compute" }))
Info ("Set-VM:    GuestControlledCacheTypes=True LowMMIO={0}MB HighMMIO={1}MB{2}" -f ($LowMmioBytes / 1MB), ($HighMmioBytes / 1MB), $(if ($KeepCheckpointSettings) { ' (checkpoint settings kept)' } else { ' AutomaticCheckpoints=False CheckpointType=Disabled' }))
Info "Backup:    $backupPath"

if ($PSCmdlet.ShouldProcess($backupPath, 'Write configuration backup')) {
    if (-not (Test-Path -LiteralPath $BackupDirectory)) { New-Item -ItemType Directory -Path $BackupDirectory -Force | Out-Null }
    $json = $backup | ConvertTo-Json -Depth 6
    [System.IO.File]::WriteAllText($backupPath, $json, (New-Object System.Text.UTF8Encoding($false)))
    $check = Get-Content -LiteralPath $backupPath -Raw | ConvertFrom-Json
    if ([string](Get-Prop $check 'VMId') -ne $backup.VMId) { Fail "backup verification failed: $backupPath" }
    Info 'backup written and verified'
} elseif (-not $WhatIfPreference) {
    Fail 'backup declined; nothing was changed'
}

# 5./6. Changes
if ($PSCmdlet.ShouldProcess($VMName, "Attach GPU partition of $instancePath and set GPU-PV VM options")) {
    if ($existing.Count -gt 0) {
        Info 'removing the existing GPU partition adapter(s) (saved in the backup)'
        Remove-VMGpuPartitionAdapter -VM $vm
    }
    Info 'Add-VMGpuPartitionAdapter'
    Add-VMGpuPartitionAdapter -VM $vm -InstancePath $instancePath
    if (-not $SkipPartitionValues) {
        Info 'Set-VMGpuPartitionAdapter'
        Set-VMGpuPartitionAdapter -VM $vm `
            -MinPartitionVRAM $PartitionMin -MaxPartitionVRAM $PartitionMax -OptimalPartitionVRAM $PartitionOptimal `
            -MinPartitionEncode $PartitionMin -MaxPartitionEncode $PartitionMax -OptimalPartitionEncode $PartitionOptimal `
            -MinPartitionDecode $PartitionMin -MaxPartitionDecode $PartitionMax -OptimalPartitionDecode $PartitionOptimal `
            -MinPartitionCompute $PartitionMin -MaxPartitionCompute $PartitionMax -OptimalPartitionCompute $PartitionOptimal
    }
    $setVm = @{
        VM                        = $vm
        GuestControlledCacheTypes = $true
        LowMemoryMappedIoSpace    = $LowMmioBytes
        HighMemoryMappedIoSpace   = $HighMmioBytes
    }
    if (-not $KeepCheckpointSettings) {
        $setVm['AutomaticCheckpointsEnabled'] = $false
        $setVm['CheckpointType'] = 'Disabled'
    }
    Info 'Set-VM'
    Set-VM @setVm

    # Verify: vCPU and memory unchanged, adapter present
    $after = Get-VM -Id $vmId
    foreach ($k in @('ProcessorCount', 'MemoryStartup', 'DynamicMemoryEnabled', 'MemoryMinimum', 'MemoryMaximum')) {
        if ([string](Get-Prop $after $k) -ne [string]$backup[$k]) {
            Write-Warning "$k changed from $($backup[$k]) to $(Get-Prop $after $k). This script did not set it; check the VM."
        }
    }
    $nowAdapters = @(Get-VMGpuPartitionAdapter -VM $after)
    if ($nowAdapters.Count -ne 1) { Write-Warning ("expected 1 GPU partition adapter, found {0}" -f $nowAdapters.Count) }
    Info 'done. The VM was not started. Next: start it, then provision the guest (docs/linux-guest-setup.md).'
    Info "Undo: .\host\Restore-GpuPvVm.ps1 -BackupPath `"$backupPath`""
}
