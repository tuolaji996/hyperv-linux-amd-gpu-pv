# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 tuolaji996 and contributors
# Derived from mirage-gpupv (https://github.com/Speedstu/mirage-gpupv), GPL-2.0-only:
# the DriverStore lookup through the display class key (OpenGLDriverName) and the WSL library
# locations follow host/mirage.ps1 at commit 6276c419293ddc9bf469ab911cfd292914063aa4.
# Part of hyperv-linux-amd-gpu-pv: https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv
#
# STATUS: EXPERIMENTAL RELEASE CANDIDATE, NOT YET RUN ON A REAL WINDOWS HOST. Written without access to
# a Windows machine. CI (.github/workflows/powershell.yml) only parses it and runs PSScriptAnalyzer; that
# proves it parses, not that it works. Read-only. Report problems as issues.

<#
.SYNOPSIS
    Read-only preflight for AMD GPU-PV (GPU partitioning) of a Hyper-V Linux VM.

.DESCRIPTION
    Checks the Windows host and prints one line per check (PASS / WARN / FAIL / INFO / SKIP).
    Nothing is changed: no feature is enabled, no VM is touched, no file is written.

    Checks: elevation, Windows edition and build, hardware virtualisation (AMD SVM / Intel VT-x),
    DMA protection (IOMMU) as reported by Windows, Hyper-V, Virtual Machine Platform and WSL
    optional features, partitionable GPUs (Get-VMHostPartitionableGpu), AMD display adapters and
    driver version, the active AMD DriverStore package and whether it contains amdxc64.so and
    libamdenc64.so, the WSL D3D12 libraries (System32\lxss\lib or Program Files\WSL\lib) and,
    with -VMName, the current GPU-PV related settings of one VM.

    Works in Windows PowerShell 5.1 and PowerShell 7 (intended; see STATUS above).
    Run it from an elevated PowerShell for complete results; without elevation the optional-feature
    and Hyper-V checks are skipped.

.PARAMETER VMName
    Optional. Also report the GPU-PV related settings of this VM (read-only).

.EXAMPLE
    .\host\Test-GpuPvHost.ps1
.EXAMPLE
    .\host\Test-GpuPvHost.ps1 -VMName "Ubuntu-GPU"

.NOTES
    Exit code: 0 = no FAIL, 1 = at least one FAIL.
#>
[CmdletBinding()]
param(
    [string]$VMName
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Results = New-Object System.Collections.Generic.List[object]

function Add-Result([string]$Status, [string]$Check, [string]$Detail) {
    $script:Results.Add([pscustomobject]@{ Status = $Status; Check = $Check; Detail = $Detail })
    $color = switch ($Status) { 'PASS' { 'Green' } 'WARN' { 'Yellow' } 'FAIL' { 'Red' } default { 'Gray' } }
    Write-Host ('[{0,-4}] {1}: {2}' -f $Status, $Check, $Detail) -ForegroundColor $color
}

# StrictMode-safe property read: returns $null instead of throwing when the property is absent.
function Get-Prop($Object, [string]$Name) {
    if ($null -eq $Object) { return $null }
    $p = $Object.PSObject.Properties[$Name]
    if ($null -eq $p) { return $null }
    return $p.Value
}

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($id)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-FeatureState([string]$Name) {
    try {
        $f = Get-WindowsOptionalFeature -Online -FeatureName $Name -ErrorAction Stop
        if ($null -eq $f) { return 'NotPresent' }
        return [string](Get-Prop $f 'State')
    } catch {
        return 'Unknown'
    }
}

# Returns the root folder of the active AMD DriverStore package for one PnP display device,
# resolved from the device's class registry key (OpenGLDriverName), as Mirage does.
function Get-ActiveDriverPackageRoot($Device) {
    $fileRepo = Join-Path $env:WINDIR 'System32\DriverStore\FileRepository'
    $prop = Get-PnpDeviceProperty -InstanceId $Device.InstanceId -KeyName 'DEVPKEY_Device_Driver' -ErrorAction SilentlyContinue
    $driverKey = Get-Prop $prop 'Data'
    if (-not $driverKey) { return $null }
    $regPath = "HKLM:\SYSTEM\CurrentControlSet\Control\Class\$driverKey"
    $item = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue
    $ogl = Get-Prop $item 'OpenGLDriverName'
    # OpenGLDriverName may be REG_SZ or REG_MULTI_SZ. Wrap the WHOLE pipeline in @() so that a
    # single surviving entry is still an array (see docs/troubleshooting.md, StrictMode .Count).
    $paths = @(@($ogl) | Where-Object { $_ -and ([string]$_).StartsWith($fileRepo, [StringComparison]::OrdinalIgnoreCase) })
    if ($paths.Count -eq 0) { return $null }
    $relative = ([string]$paths[0]).Substring($fileRepo.Length).TrimStart('\')
    $packageName = $relative.Split('\')[0]
    return (Join-Path $fileRepo $packageName)
}

Write-Host 'hyperv-linux-amd-gpu-pv host preflight (read-only, nothing is changed)'
Write-Host ''

# 1. Elevation
$isAdmin = Test-IsAdmin
if ($isAdmin) { Add-Result 'PASS' 'Elevation' 'running as Administrator' }
else { Add-Result 'WARN' 'Elevation' 'not elevated: feature and Hyper-V checks will be skipped. Re-run from "Run as administrator".' }

# 2. Windows edition and build
$cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$edition = [string](Get-Prop $cv 'EditionID')
$build = [string](Get-Prop $cv 'CurrentBuildNumber')
$ubr = [string](Get-Prop $cv 'UBR')
$display = [string](Get-Prop $cv 'DisplayVersion')
$productName = [string](Get-Prop $cv 'ProductName')
Add-Result 'INFO' 'Windows' ("{0} (EditionID {1}), {2}, build {3}.{4}" -f $productName, $edition, $display, $build, $ubr)
if ($edition -match '^Core') {
    Add-Result 'FAIL' 'Edition' 'Windows Home editions do not include Hyper-V. Pro, Enterprise, Education or Server is required.'
} else {
    Add-Result 'PASS' 'Edition' "$edition can run Hyper-V"
}

# 3. Hardware virtualisation
$cs = Get-CimInstance -ClassName Win32_ComputerSystem
$cpu = @(Get-CimInstance -ClassName Win32_Processor)
if ($cpu.Count -gt 0) {
    Add-Result 'INFO' 'CPU' ("{0} ({1} cores / {2} threads)" -f ([string](Get-Prop $cpu[0] 'Name')).Trim(), (Get-Prop $cpu[0] 'NumberOfCores'), (Get-Prop $cpu[0] 'NumberOfLogicalProcessors'))
}
if ((Get-Prop $cs 'HypervisorPresent') -eq $true) {
    Add-Result 'PASS' 'Virtualisation' 'a hypervisor is running (SVM / VT-x is enabled in firmware)'
} elseif ($cpu.Count -gt 0 -and (Get-Prop $cpu[0] 'VirtualizationFirmwareEnabled') -eq $true) {
    Add-Result 'WARN' 'Virtualisation' 'enabled in firmware, but no hypervisor is running yet (enable Hyper-V and restart)'
} else {
    Add-Result 'FAIL' 'Virtualisation' 'not enabled in firmware. Enable "SVM Mode" (AMD) or "Intel Virtualization Technology" in BIOS/UEFI.'
}

# 4. DMA protection / IOMMU (informational only)
try {
    $dg = Get-CimInstance -Namespace 'root\Microsoft\Windows\DeviceGuard' -ClassName Win32_DeviceGuard -ErrorAction Stop
    $props = @(Get-Prop $dg 'AvailableSecurityProperties')
    if ($props -contains 3) {
        Add-Result 'INFO' 'IOMMU' 'Windows reports DMA protection as available (IOMMU present and enabled)'
    } else {
        Add-Result 'INFO' 'IOMMU' 'Windows does not report DMA protection. Not shown to be required for GPU-PV on client Windows; enable IOMMU in firmware if available.'
    }
} catch {
    Add-Result 'SKIP' 'IOMMU' 'Win32_DeviceGuard not available'
}

# 5. Optional features
if ($isAdmin) {
    foreach ($name in @('Microsoft-Hyper-V-All', 'VirtualMachinePlatform', 'Microsoft-Windows-Subsystem-Linux')) {
        $state = Get-FeatureState $name
        switch ($name) {
            'Microsoft-Hyper-V-All' {
                if ($state -eq 'Enabled') { Add-Result 'PASS' $name 'Enabled (required)' }
                else { Add-Result 'FAIL' $name "$state (required; see docs/windows-host-setup.md)" }
            }
            default {
                if ($state -eq 'Enabled') { Add-Result 'INFO' $name 'Enabled (used to obtain the WSL D3D12 libraries)' }
                else { Add-Result 'WARN' $name "$state (needed only if the WSL D3D12 libraries are not present yet)" }
            }
        }
    }
} else {
    Add-Result 'SKIP' 'Optional features' 'needs elevation'
}

# 6. Partitionable GPUs
$hyperVModule = @(Get-Module -ListAvailable -Name Hyper-V)
$partitionable = @()
if ($hyperVModule.Count -eq 0) {
    Add-Result 'FAIL' 'Hyper-V module' 'the Hyper-V PowerShell module is not installed (Microsoft-Hyper-V-All includes it)'
} elseif (-not $isAdmin) {
    Add-Result 'SKIP' 'Partitionable GPUs' 'needs elevation'
} else {
    $cmd = Get-Command -Name Get-VMHostPartitionableGpu -ErrorAction SilentlyContinue
    if ($null -eq $cmd) { $cmd = Get-Command -Name Get-VMPartitionableGpu -ErrorAction SilentlyContinue }
    if ($null -eq $cmd) {
        Add-Result 'FAIL' 'Partitionable GPUs' 'neither Get-VMHostPartitionableGpu nor Get-VMPartitionableGpu exists on this build'
    } else {
        # @() around the call: a host with exactly one GPU returns a single object, not an array.
        $partitionable = @(& $cmd.Name)
        if ($partitionable.Count -eq 0) {
            Add-Result 'FAIL' 'Partitionable GPUs' 'none. Update the GPU driver, check that Hyper-V is enabled, restart; see docs/troubleshooting.md.'
        } else {
            foreach ($g in $partitionable) {
                $detail = "{0} | partitions {1} (valid: {2}) | VRAM avail/total {3}/{4} | encode {5}/{6} | decode {7}/{8} | compute {9}/{10}" -f `
                    (Get-Prop $g 'Name'), (Get-Prop $g 'PartitionCount'), ((@(Get-Prop $g 'ValidPartitionCounts')) -join ','),
                    (Get-Prop $g 'AvailableVRAM'), (Get-Prop $g 'TotalVRAM'),
                    (Get-Prop $g 'AvailableEncode'), (Get-Prop $g 'TotalEncode'),
                    (Get-Prop $g 'AvailableDecode'), (Get-Prop $g 'TotalDecode'),
                    (Get-Prop $g 'AvailableCompute'), (Get-Prop $g 'TotalCompute')
                $status = 'PASS'
                if ([string](Get-Prop $g 'Name') -notmatch 'VEN_1002') { $status = 'INFO' }
                Add-Result $status 'Partitionable GPU' $detail
            }
            $amd = @($partitionable | Where-Object { [string](Get-Prop $_ 'Name') -match 'VEN_1002' })
            if ($amd.Count -eq 0) { Add-Result 'FAIL' 'Partitionable AMD GPU' 'no partitionable GPU with vendor ID 1002 (AMD)' }
            if ($amd.Count -gt 1) { Add-Result 'WARN' 'Partitionable AMD GPU' 'more than one: pass -GpuInstancePath to Set-GpuPvVm.ps1' }
        }
    }
}

# 7. AMD display adapters and driver version
$adapters = @(Get-CimInstance -ClassName Win32_VideoController | Where-Object { [string](Get-Prop $_ 'PNPDeviceID') -match '^PCI\\VEN_1002' })
if ($adapters.Count -eq 0) {
    Add-Result 'FAIL' 'AMD adapter' 'no AMD display adapter found (Win32_VideoController)'
} else {
    foreach ($a in $adapters) {
        $vram = Get-Prop $a 'AdapterRAM'
        Add-Result 'INFO' 'AMD adapter' ("{0} | driver {1} ({2}) | {3}" -f (Get-Prop $a 'Name'), (Get-Prop $a 'DriverVersion'), (Get-Prop $a 'DriverDate'), (Get-Prop $a 'PNPDeviceID'))
        if ($null -ne $vram) { Write-Verbose "AdapterRAM is a 32-bit field and is wrong for cards above 4 GB: $vram" }
    }
}

# 8. Active AMD DriverStore package with the Linux user-mode driver and the encoder library
$pnp = @(Get-PnpDevice -Class Display -PresentOnly -ErrorAction SilentlyContinue | Where-Object { [string](Get-Prop $_ 'InstanceId') -match '^PCI\\VEN_1002' })
foreach ($dev in $pnp) {
    $root = Get-ActiveDriverPackageRoot $dev
    if (-not $root) {
        Add-Result 'WARN' 'AMD driver package' ("could not resolve the active DriverStore package of {0}" -f (Get-Prop $dev 'FriendlyName'))
        continue
    }
    Add-Result 'INFO' 'AMD driver package' ("{0}: {1}" -f (Get-Prop $dev 'FriendlyName'), $root)
    $umd = @(Get-ChildItem -Path $root -Recurse -File -Filter 'amdxc64.so' -ErrorAction SilentlyContinue)
    $enc = @(Get-ChildItem -Path $root -Recurse -File -Filter 'libamdenc64.so' -ErrorAction SilentlyContinue)
    if ($umd.Count -eq 1) { Add-Result 'PASS' 'amdxc64.so' $umd[0].FullName }
    elseif ($umd.Count -eq 0) { Add-Result 'FAIL' 'amdxc64.so' 'not in the active package: this driver has no WSL/GPU-PV user-mode driver' }
    else { Add-Result 'WARN' 'amdxc64.so' ("{0} copies in the active package: {1}" -f $umd.Count, (($umd | ForEach-Object { $_.FullName }) -join '; ')) }
    if ($enc.Count -ge 1) {
        $same = @($enc | Where-Object { $umd.Count -ge 1 -and $_.DirectoryName -eq $umd[0].DirectoryName })
        if ($same.Count -eq 1) { Add-Result 'PASS' 'libamdenc64.so' ("{0} (same folder as amdxc64.so; needed for hardware encoding)" -f $same[0].FullName) }
        else { Add-Result 'WARN' 'libamdenc64.so' ("found, but not next to amdxc64.so: {0}" -f (($enc | ForEach-Object { $_.FullName }) -join '; ')) }
    } else {
        Add-Result 'WARN' 'libamdenc64.so' 'not in the active package: OpenGL can work, hardware video encoding will not'
    }
}
$allPackages = @(Get-ChildItem -Path (Join-Path $env:WINDIR 'System32\DriverStore\FileRepository') -Recurse -File -Filter 'amdxc64.so' -ErrorAction SilentlyContinue)
if ($allPackages.Count -gt 1) {
    Add-Result 'INFO' 'DriverStore' ("{0} DriverStore folders contain amdxc64.so (older driver versions). Use only the active package above." -f $allPackages.Count)
}

# 9. WSL D3D12 libraries
$libNames = @('libdxcore.so', 'libd3d12.so', 'libd3d12core.so')
$libRoots = @((Join-Path $env:WINDIR 'System32\lxss\lib'), (Join-Path $env:ProgramFiles 'WSL\lib'))
$found = $false
foreach ($r in $libRoots) {
    $present = @($libNames | Where-Object { Test-Path -LiteralPath (Join-Path $r $_) })
    if ($present.Count -eq $libNames.Count) {
        Add-Result 'PASS' 'WSL D3D12 libraries' $r
        $found = $true
        break
    } elseif ($present.Count -gt 0) {
        Add-Result 'WARN' 'WSL D3D12 libraries' ("{0} has only {1}" -f $r, ($present -join ', '))
    }
}
if (-not $found) {
    Add-Result 'FAIL' 'WSL D3D12 libraries' ("libdxcore.so, libd3d12.so, libd3d12core.so not found in {0}. Install/update WSL (docs/windows-host-setup.md)." -f ($libRoots -join ' or '))
}

# 10. Optional: one VM
if ($VMName) {
    if (-not $isAdmin) {
        Add-Result 'SKIP' "VM '$VMName'" 'needs elevation'
    } else {
        # No -Name/-VMName: those interpret * ? [ ] as wildcards. Exact match on the full list instead.
        $wildcardName = ($VMName.IndexOfAny([char[]]@('*', '?', '[', ']')) -ge 0)
        $vms = @()
        if (-not $wildcardName) { $vms = @(Get-VM | Where-Object { [string]$_.Name -eq $VMName }) }
        if ($wildcardName) {
            Add-Result 'FAIL' "VM '$VMName'" 'the name contains a wildcard character (* ? [ ]); rename the VM, the other scripts refuse such names'
        } elseif ($vms.Count -ne 1) {
            Add-Result 'FAIL' "VM '$VMName'" ("expected exactly one VM with this exact name, found {0}" -f $vms.Count)
        } else {
            $vm = $vms[0]
            $gen = Get-Prop $vm 'Generation'
            if ($gen -eq 2) { Add-Result 'PASS' 'VM generation' '2' } else { Add-Result 'FAIL' 'VM generation' "$gen (Generation 2 required)" }
            Add-Result 'INFO' 'VM state' ([string](Get-Prop $vm 'State'))
            Add-Result 'INFO' 'VM CPU/memory' ("{0} vCPU, startup {1} MB, dynamic memory {2}" -f (Get-Prop $vm 'ProcessorCount'), ([int64](Get-Prop $vm 'MemoryStartup') / 1MB), (Get-Prop $vm 'DynamicMemoryEnabled'))
            Add-Result 'INFO' 'VM settings' ("GuestControlledCacheTypes={0} LowMMIO={1}MB HighMMIO={2}MB AutomaticCheckpoints={3} CheckpointType={4} AutomaticStopAction={5}" -f `
                (Get-Prop $vm 'GuestControlledCacheTypes'), ([int64](Get-Prop $vm 'LowMemoryMappedIoSpace') / 1MB), ([int64](Get-Prop $vm 'HighMemoryMappedIoSpace') / 1MB),
                (Get-Prop $vm 'AutomaticCheckpointsEnabled'), (Get-Prop $vm 'CheckpointType'), (Get-Prop $vm 'AutomaticStopAction'))
            $gpa = @(Get-VMGpuPartitionAdapter -VM $vm -ErrorAction SilentlyContinue)
            if ($gpa.Count -eq 0) { Add-Result 'INFO' 'VM GPU partition adapter' 'none attached' }
            foreach ($a in $gpa) {
                Add-Result 'INFO' 'VM GPU partition adapter' ("{0} | VRAM {1}/{2}/{3} | encode {4}/{5}/{6} (min/max/optimal)" -f (Get-Prop $a 'InstancePath'),
                    (Get-Prop $a 'MinPartitionVRAM'), (Get-Prop $a 'MaxPartitionVRAM'), (Get-Prop $a 'OptimalPartitionVRAM'),
                    (Get-Prop $a 'MinPartitionEncode'), (Get-Prop $a 'MaxPartitionEncode'), (Get-Prop $a 'OptimalPartitionEncode'))
            }
        }
    }
}

Write-Host ''
$fails = @($script:Results | Where-Object { $_.Status -eq 'FAIL' })
$warns = @($script:Results | Where-Object { $_.Status -eq 'WARN' })
Write-Host ("Summary: {0} FAIL, {1} WARN. Nothing was changed." -f $fails.Count, $warns.Count)
if ($fails.Count -gt 0) { exit 1 }
exit 0
