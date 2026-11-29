# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 tuolaji996 and contributors
# Companion of Set-GpuPvVm.ps1, whose defaults are derived from mirage-gpupv
# (https://github.com/Speedstu/mirage-gpupv), GPL-2.0-only.
# Part of hyperv-linux-amd-gpu-pv: https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv
#
# STATUS: EXPERIMENTAL RELEASE CANDIDATE, NOT YET RUN ON A REAL WINDOWS HOST. Written without access to
# a Windows machine. CI (.github/workflows/powershell.yml) only parses it and runs PSScriptAnalyzer; that
# proves it parses, not that it works. Run it with -WhatIf first.

<#
.SYNOPSIS
    Restores the GPU-PV related VM settings saved by Set-GpuPvVm.ps1.

.DESCRIPTION
    Reads a JSON backup written by Set-GpuPvVm.ps1 and, for the same VM (matched by VMId):
      - removes the VM's current GPU partition adapter(s);
      - re-adds the adapter(s) recorded in the backup, with their Min/Max/Optimal values
        (none if the VM had none before);
      - restores GuestControlledCacheTypes, Low/HighMemoryMappedIoSpace,
        AutomaticCheckpointsEnabled and CheckpointType.
    The VM must be Off; it is never stopped, turned off or saved by this script. vCPU and memory are
    not touched (Set-GpuPvVm.ps1 never changes them). Supports -WhatIf and -Confirm.

.PARAMETER BackupPath
    The JSON file printed by Set-GpuPvVm.ps1 (default folder %ProgramData%\hyperv-linux-amd-gpu-pv\backups).

.PARAMETER RemoveGpuOnly
    Only remove the GPU partition adapter(s); leave all other settings as they are now.

.EXAMPLE
    .\host\Restore-GpuPvVm.ps1 -BackupPath "C:\ProgramData\hyperv-linux-amd-gpu-pv\backups\Ubuntu-GPU-20261129-120000.json" -WhatIf
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory = $true)]
    [string]$BackupPath,

    [switch]$RemoveGpuOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Fail([string]$Message) { throw "Restore-GpuPvVm: $Message" }
function Info([string]$Message) { Write-Host "[gpupv] $Message" }
function Get-Prop($Object, [string]$Name) {
    if ($null -eq $Object) { return $null }
    $p = $Object.PSObject.Properties[$Name]
    if ($null -eq $p) { return $null }
    return $p.Value
}

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Fail 'run this from an elevated PowerShell (Run as administrator)'
}
if (-not (Test-Path -LiteralPath $BackupPath)) { Fail "backup not found: $BackupPath" }
$b = Get-Content -LiteralPath $BackupPath -Raw | ConvertFrom-Json
$vmId = [string](Get-Prop $b 'VMId')
if (-not $vmId) { Fail "not a Set-GpuPvVm.ps1 backup: $BackupPath" }

# Resolved by VMId (never by name: the Hyper-V -VMName parameters interpret wildcards); every cmdlet
# below gets the VM object.
$vms = @(Get-VM | Where-Object { [string]$_.VMId -eq $vmId })
if ($vms.Count -ne 1) { Fail "the VM with VMId $vmId (name in backup: $(Get-Prop $b 'VMName')) was not found" }
$vm = $vms[0]
$name = $vm.Name
if ([string]$vm.State -ne 'Off') {
    Fail "VM '$name' is $($vm.State). Shut it down cleanly from inside the guest first; this script never stops a VM."
}

$current = @(Get-VMGpuPartitionAdapter -VM $vm -ErrorAction SilentlyContinue)
$saved = @(Get-Prop $b 'GpuPartitionAdapters' | Where-Object { $null -ne $_ })

Info "VM: $name ($vmId)"
Info ("current GPU partition adapters: {0}; in backup: {1}" -f $current.Count, $saved.Count)

if ($PSCmdlet.ShouldProcess($name, 'Restore GPU partition adapter(s) from backup')) {
    if ($current.Count -gt 0) {
        Info 'Remove-VMGpuPartitionAdapter'
        Remove-VMGpuPartitionAdapter -VM $vm
    }
    if (-not $RemoveGpuOnly) {
        foreach ($a in $saved) {
            $path = [string](Get-Prop $a 'InstancePath')
            Info "Add-VMGpuPartitionAdapter $path"
            if ($path) { Add-VMGpuPartitionAdapter -VM $vm -InstancePath $path }
            else { Add-VMGpuPartitionAdapter -VM $vm }
            $args2 = @{ VM = $vm }
            foreach ($res in @('VRAM', 'Encode', 'Decode', 'Compute')) {
                foreach ($kind in @('Min', 'Max', 'Optimal')) {
                    $n = "${kind}Partition$res"
                    $v = Get-Prop $a $n
                    if ($null -ne $v) { $args2[$n] = [uint64]$v }
                }
            }
            if ($args2.Count -gt 1) { Set-VMGpuPartitionAdapter @args2 }
        }
    }
}

if (-not $RemoveGpuOnly -and $PSCmdlet.ShouldProcess($name, 'Restore cache, MMIO and checkpoint settings from backup')) {
    $setVm = @{ VM = $vm }
    $v = Get-Prop $b 'GuestControlledCacheTypes'; if ($null -ne $v) { $setVm['GuestControlledCacheTypes'] = [bool]$v }
    $v = Get-Prop $b 'LowMemoryMappedIoSpace'; if ($null -ne $v) { $setVm['LowMemoryMappedIoSpace'] = [uint32]$v }
    $v = Get-Prop $b 'HighMemoryMappedIoSpace'; if ($null -ne $v) { $setVm['HighMemoryMappedIoSpace'] = [uint64]$v }
    $v = Get-Prop $b 'AutomaticCheckpointsEnabled'; if ($null -ne $v) { $setVm['AutomaticCheckpointsEnabled'] = [bool]$v }
    $v = [string](Get-Prop $b 'CheckpointType'); if ($v) { $setVm['CheckpointType'] = $v }
    Info 'Set-VM (restored values)'
    Set-VM @setVm
}
Info 'done. The VM was not started.'
