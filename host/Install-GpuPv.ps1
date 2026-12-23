# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Copyright (C) 2026 tuolaji996 and contributors
# Part of hyperv-linux-amd-gpu-pv: https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv
#
# STATUS: EXPERIMENTAL RELEASE CANDIDATE, NOT YET RUN ON A REAL WINDOWS HOST. This guided wrapper was
# written without access to a Windows machine. CI (.github/workflows/powershell.yml) only parses it and
# runs PSScriptAnalyzer; that proves it parses, not that it works. It orchestrates Test-GpuPvHost.ps1,
# Set-GpuPvVm.ps1 and Copy-GpuPvDrivers.ps1 (same folder), which have not been run on a real host either.
# The guided flow has not been run end to end.
# The reference VM was configured with Mirage's own host script (https://github.com/Speedstu/mirage-gpupv).

<#
.SYNOPSIS
    Guided, step-by-step Windows host setup for AMD GPU-PV in a Hyper-V Linux VM.

.DESCRIPTION
    Walks a beginner through the host side. Every step is explained first and needs a Y/N answer.
      1. Read-only preflight (Test-GpuPvHost.ps1). Stops on problems it cannot fix.
      2. Missing Windows features: prints the exact Enable-WindowsOptionalFeature commands, runs them
         only after you agree, then stops: Windows must be restarted (you restart it yourself).
      3. VM selection: you pick one VM from a list. A running VM is never stopped by this script; you
         are asked to shut it down from inside the guest.
      4. GPU partition (Set-GpuPvVm.ps1): JSON backup first, a -WhatIf preview, then the real change.
      5. Driver files (Copy-GpuPvDrivers.ps1): stages YOUR OWN host's proprietary GPU-PV runtime files
         in a local folder and shows how to copy them into the guest.
      6. Next steps: start the VM (optional), copy the files, run setup.sh in the guest.
    Everything that is printed is also written to a log file (Start-Transcript).
    Works in Windows PowerShell 5.1 and PowerShell 7 (intended; see STATUS above).

.PARAMETER VMName
    Optional. Preselects this VM in step 3 (exact name; you still confirm it).

.PARAMETER PayloadDestination
    Staging folder for step 5. Default: %USERPROFILE%\gpupv-payload (a new, timestamped folder is used
    if it exists and is not empty).

.PARAMETER BackupDirectory
    Where Set-GpuPvVm.ps1 writes the VM settings backup. Default:
    %ProgramData%\hyperv-linux-amd-gpu-pv\backups

.PARAMETER LogDirectory
    Default: %ProgramData%\hyperv-linux-amd-gpu-pv\logs

.EXAMPLE
    # From an elevated PowerShell in the repository folder:
    Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
    .\host\Install-GpuPv.ps1

.NOTES
    Exit codes: 0 finished (or nothing left to do), 1 stopped on a problem, 2 not elevated,
    4 stopped by you, 3010 Windows features enabled - restart Windows, then run this again.
#>
[CmdletBinding()]
param(
    [string]$VMName,
    [string]$PayloadDestination = (Join-Path $env:USERPROFILE 'gpupv-payload'),
    [string]$BackupDirectory = (Join-Path $env:ProgramData 'hyperv-linux-amd-gpu-pv\backups'),
    [string]$LogDirectory = (Join-Path $env:ProgramData 'hyperv-linux-amd-gpu-pv\logs')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Transcript = $false
$script:StartTime = Get-Date
$here = $PSScriptRoot
$docs = Join-Path (Split-Path -Parent $here) 'docs'

# ---------------------------------------------------------------------------------------------
# Helpers
function Write-Step([string]$Number, [string]$Title) {
    Write-Host ''
    Write-Host ("=== Step {0}: {1} ===" -f $Number, $Title) -ForegroundColor Cyan
}
function Write-Info([string]$Message) { Write-Host "  $Message" }
function Write-Ok([string]$Message) { Write-Host "  [ OK ] $Message" -ForegroundColor Green }
function Write-Warn2([string]$Message) { Write-Host "  [WARN] $Message" -ForegroundColor Yellow }
function Write-Bad([string]$Message) { Write-Host "  [FAIL] $Message" -ForegroundColor Red }
function Write-Cmd([string]$Command) { Write-Host "    PS> $Command" -ForegroundColor White }

function Exit-Installer([int]$Code, [string]$Message) {
    if ($Message) {
        if ($Code -eq 0 -or $Code -eq 3010) { Write-Host $Message } else { Write-Host $Message -ForegroundColor Red }
    }
    if ($script:Transcript) {
        try { Stop-Transcript | Out-Null } catch { Write-Verbose 'transcript already stopped' }
        $script:Transcript = $false
    }
    exit $Code
}

# Y/N question. Returns $true for yes. Empty input = $Default.
function Read-YesNo([string]$Question, [bool]$Default = $false) {
    $hint = '[y/N]'
    if ($Default) { $hint = '[Y/n]' }
    while ($true) {
        $a = Read-Host ("  ? {0} {1}" -f $Question, $hint)
        if ($null -eq $a) { $a = '' }
        $a = $a.Trim()
        if ($a -eq '') { return $Default }
        if ($a -match '^(y|yes)$') { return $true }
        if ($a -match '^(n|no)$') { return $false }
        Write-Info 'Please answer y or n.'
    }
}

# StrictMode-safe property read: $null instead of an exception when the property is absent.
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

function Test-WslLibraries {
    $names = @('libdxcore.so', 'libd3d12.so', 'libd3d12core.so')
    foreach ($r in @((Join-Path $env:WINDIR 'System32\lxss\lib'), (Join-Path $env:ProgramFiles 'WSL\lib'))) {
        $present = @($names | Where-Object { Test-Path -LiteralPath (Join-Path $r $_) })
        if ($present.Count -eq $names.Count) { return $true }
    }
    return $false
}

function Get-PartitionableGpus {
    $cmd = Get-Command -Name Get-VMHostPartitionableGpu -ErrorAction SilentlyContinue
    if ($null -eq $cmd) { $cmd = Get-Command -Name Get-VMPartitionableGpu -ErrorAction SilentlyContinue }
    if ($null -eq $cmd) { return @() }
    return @(& $cmd.Name)
}

# Runs a sibling script; returns its exit code (0 if it did not call exit). Terminating errors propagate.
function Invoke-Sibling([string]$Script, [hashtable]$Arguments) {
    $global:LASTEXITCODE = 0
    # Out-Host: the child's pipeline output must not become part of this function's return value.
    & $Script @Arguments | Out-Host
    $code = $global:LASTEXITCODE
    if ($null -eq $code) { $code = 0 }
    return [int]$code
}

# Unexpected terminating errors: report, close the log, exit 1.
trap {
    Write-Host ("Unexpected error: {0}" -f $_.Exception.Message) -ForegroundColor Red
    Exit-Installer 1 'Stopped. Check the messages above; nothing after this point was done.'
}

# ---------------------------------------------------------------------------------------------
# Start
Write-Host 'hyperv-linux-amd-gpu-pv: guided Windows host setup' -ForegroundColor Cyan
Write-Host '(experimental release candidate, not yet run on a real Windows host; every change is shown and needs your Y/N first)'

if (-not (Test-IsAdmin)) {
    Write-Bad 'This installer must run in an elevated PowerShell.'
    Write-Info 'Start menu > type "PowerShell" > right-click > "Run as administrator", then in the repository folder:'
    Write-Cmd 'Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass'
    Write-Cmd '.\host\Install-GpuPv.ps1'
    exit 2
}

foreach ($s in @('Test-GpuPvHost.ps1', 'Set-GpuPvVm.ps1', 'Restore-GpuPvVm.ps1', 'Copy-GpuPvDrivers.ps1')) {
    if (-not (Test-Path -LiteralPath (Join-Path $here $s))) {
        Write-Bad "missing $s next to this script; use a complete copy of the repository"
        exit 1
    }
}

try {
    if (-not (Test-Path -LiteralPath $LogDirectory)) { New-Item -ItemType Directory -Path $LogDirectory -Force | Out-Null }
    $logPath = Join-Path $LogDirectory ("Install-GpuPv-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Start-Transcript -Path $logPath -Append | Out-Null
    $script:Transcript = $true
    Write-Info "Log file: $logPath"
} catch {
    Write-Warn2 ("could not start the log file ({0}); continuing without it" -f $_.Exception.Message)
    $logPath = $null
}

# ---------------------------------------------------------------------------------------------
# Step 1: preflight
Write-Step '1/6' 'Read-only host check (Test-GpuPvHost.ps1)'
Write-Info 'Checks Windows edition and build, virtualisation, Hyper-V and WSL features, partitionable GPUs,'
Write-Info 'the AMD driver package (amdxc64.so, libamdenc64.so) and the WSL D3D12 libraries. Nothing is changed.'
if (-not (Read-YesNo 'Run the host check now?' $true)) { Exit-Installer 4 'Stopped. Nothing was changed.' }
$preflightCode = 1
try {
    $preflightCode = Invoke-Sibling (Join-Path $here 'Test-GpuPvHost.ps1') @{}
} catch {
    Write-Bad ("Test-GpuPvHost.ps1 failed: {0}" -f $_.Exception.Message)
}

# Which Windows features are missing? Hyper-V is required. Virtual Machine Platform + WSL are only needed
# to obtain the WSL D3D12 libraries (libdxcore.so, libd3d12*.so) if they are not on this host yet.
$haveWslLibs = Test-WslLibraries
$missingFeatures = New-Object System.Collections.Generic.List[string]
if ((Get-FeatureState 'Microsoft-Hyper-V-All') -ne 'Enabled') { $missingFeatures.Add('Microsoft-Hyper-V-All') }
if (-not $haveWslLibs) {
    foreach ($f in @('VirtualMachinePlatform', 'Microsoft-Windows-Subsystem-Linux')) {
        if ((Get-FeatureState $f) -ne 'Enabled') { $missingFeatures.Add($f) }
    }
}

if ($preflightCode -eq 0) {
    Write-Ok 'host check passed (no FAIL lines)'
} elseif ($missingFeatures.Count -gt 0) {
    Write-Warn2 'the host check reported problems; missing Windows features are handled in step 2'
    Write-Info  'Other FAIL lines (for example "no partitionable GPU") often disappear once Hyper-V is enabled.'
} else {
    Exit-Installer 1 ("Stopped: the host check reported FAIL lines that this installer cannot fix. Fix them first; see {0} and {1}." -f (Join-Path $docs 'windows-host-setup.md'), (Join-Path $docs 'troubleshooting.md'))
}

# ---------------------------------------------------------------------------------------------
# Step 2: Windows features
Write-Step '2/6' 'Windows features'
if ($missingFeatures.Count -eq 0) {
    Write-Ok 'all required Windows features are enabled'
    if (-not $haveWslLibs) { Write-Warn2 'WSL D3D12 libraries not found; see step 5' }
} else {
    Write-Info 'These Windows features are missing:'
    foreach ($f in $missingFeatures) {
        switch ($f) {
            'Microsoft-Hyper-V-All' { Write-Info '  Microsoft-Hyper-V-All              Hyper-V itself (required)' }
            'VirtualMachinePlatform' { Write-Info '  VirtualMachinePlatform             needed for WSL, which provides the D3D12 libraries' }
            'Microsoft-Windows-Subsystem-Linux' { Write-Info '  Microsoft-Windows-Subsystem-Linux  WSL, which provides the D3D12 libraries' }
            default { Write-Info "  $f" }
        }
    }
    Write-Info 'Exactly these commands will run:'
    foreach ($f in $missingFeatures) { Write-Cmd "Enable-WindowsOptionalFeature -Online -FeatureName $f -All -NoRestart" }
    Write-Info 'Windows must be restarted afterwards. This installer does NOT restart Windows for you.'
    if (-not (Read-YesNo 'Enable these features now?' $false)) {
        Exit-Installer 4 'Stopped. Nothing was changed. Enable the features yourself (docs/windows-host-setup.md) and run this again.'
    }
    foreach ($f in $missingFeatures) {
        try {
            $r = Enable-WindowsOptionalFeature -Online -FeatureName $f -All -NoRestart
            Write-Ok ("{0} enabled (restart needed: {1})" -f $f, (Get-Prop $r 'RestartNeeded'))
        } catch {
            Exit-Installer 1 ("Enabling {0} failed: {1}" -f $f, $_.Exception.Message)
        }
    }
    Write-Host ''
    Write-Info 'Next:'
    Write-Info '  1. Restart Windows (Start > Power > Restart).'
    if (-not $haveWslLibs) {
        Write-Info '  2. After the restart, in an elevated PowerShell, install/update WSL (downloads from Microsoft):'
        Write-Cmd 'wsl --install --no-distribution'
        Write-Cmd 'wsl --update'
        Write-Cmd 'wsl --status'
        Write-Info '  3. Run .\host\Install-GpuPv.ps1 again.'
    } else {
        Write-Info '  2. Run .\host\Install-GpuPv.ps1 again.'
    }
    Exit-Installer 3010 'Windows features enabled. Restart Windows, then run this installer again.'
}

# ---------------------------------------------------------------------------------------------
# Step 3: choose the VM
Write-Step '3/6' 'Choose the Linux VM'
Write-Info 'Pick the Generation 2 Hyper-V VM with Ubuntu 26.04 that should get a GPU partition.'
Write-Info 'Only that VM is changed. vCPU, memory, disks, network and Secure Boot are never touched.'
if ($null -eq (Get-Command -Name Get-VM -ErrorAction SilentlyContinue)) {
    Exit-Installer 1 'The Hyper-V PowerShell module is missing (it is part of Microsoft-Hyper-V-All). Enable it, restart Windows, run this again.'
}
$vms = @(Get-VM | Sort-Object Name)
if ($vms.Count -eq 0) {
    Exit-Installer 1 ("No Hyper-V VM found. Create a Generation 2 VM with Ubuntu 26.04 first (see {0}, 'Create the VM'), shut it down, run this again." -f (Join-Path $docs 'windows-host-setup.md'))
}
$vm = $null
if ($VMName) {
    $match = @($vms | Where-Object { $_.Name -eq $VMName })
    if ($match.Count -eq 1) { $vm = $match[0] } else { Write-Warn2 ("-VMName '{0}' matches {1} VMs; choose from the list" -f $VMName, $match.Count) }
}
if ($null -eq $vm) {
    Write-Host ''
    Write-Info ('{0,-4} {1,-32} {2,-10} {3,-4} {4,-5} {5,-12} {6}' -f '#', 'Name', 'State', 'Gen', 'vCPU', 'Memory (MB)', 'GPU partition')
    for ($i = 0; $i -lt $vms.Count; $i++) {
        $v = $vms[$i]
        $gpa = @(Get-VMGpuPartitionAdapter -VM $v -ErrorAction SilentlyContinue)
        $hasGpu = 'no'
        if ($gpa.Count -gt 0) { $hasGpu = 'yes' }
        Write-Info ('{0,-4} {1,-32} {2,-10} {3,-4} {4,-5} {5,-12} {6}' -f ($i + 1), (Get-Prop $v 'Name'), (Get-Prop $v 'State'),
            (Get-Prop $v 'Generation'), (Get-Prop $v 'ProcessorCount'), ([int64](Get-Prop $v 'MemoryStartup') / 1MB), $hasGpu)
    }
    while ($null -eq $vm) {
        $a = Read-Host '  ? Number of the VM (or Q to quit)'
        if ($null -eq $a) { $a = '' }
        $a = $a.Trim()
        if ($a -match '^[Qq]$') { Exit-Installer 4 'Stopped. Nothing was changed.' }
        $n = 0
        if ([int]::TryParse($a, [ref]$n) -and $n -ge 1 -and $n -le $vms.Count) { $vm = $vms[$n - 1] }
        else { Write-Info ("Please type a number from 1 to {0}." -f $vms.Count) }
    }
}
$vmName = [string](Get-Prop $vm 'Name')
$vmId = Get-Prop $vm 'VMId'
# The sibling scripts take the name as -VMName and refuse wildcard characters, because the Hyper-V
# -Name/-VMName parameters would treat them as patterns. This script itself only passes the VM object.
if ($vmName.IndexOfAny([char[]]@('*', '?', '[', ']')) -ge 0) {
    Exit-Installer 1 ("The VM name '{0}' contains a wildcard character (* ? [ ]). Rename the VM in Hyper-V Manager, then run this again." -f $vmName)
}
$sameName = @($vms | Where-Object { [string]$_.Name -eq $vmName })
if ($sameName.Count -ne 1) {
    Exit-Installer 1 ("{0} VMs are named '{1}'. Give the VM a unique name in Hyper-V Manager, then run this again." -f $sameName.Count, $vmName)
}
if ((Get-Prop $vm 'Generation') -ne 2) {
    Exit-Installer 1 ("VM '{0}' is Generation {1}. GPU-PV here needs a Generation 2 VM." -f $vmName, (Get-Prop $vm 'Generation'))
}
if (-not (Read-YesNo ("Use VM '{0}'?" -f $vmName) $false)) { Exit-Installer 4 'Stopped. Nothing was changed.' }

# Must be Off. Never stopped, turned off or saved by this script.
while ($true) {
    $vm = Get-VM -Id $vmId
    $state = [string](Get-Prop $vm 'State')
    if ($state -eq 'Off') { Write-Ok "VM '$vmName' is off"; break }
    Write-Warn2 ("VM '{0}' is {1}. It must be shut down before its GPU settings can change." -f $vmName, $state)
    if ($state -eq 'Saved') {
        Write-Info 'It is in a saved state: start it, then shut it down from inside Ubuntu.'
    } else {
        Write-Info 'Shut it down cleanly from inside Ubuntu:  sudo poweroff'
        Write-Info 'or in Hyper-V Manager: right-click the VM > "Shut Down..." (NOT "Turn Off").'
    }
    Write-Info 'This installer never stops, turns off or saves a VM itself.'
    $a = Read-Host '  ? Press Enter to check again, or Q to quit'
    if ($null -ne $a -and $a.Trim() -match '^[Qq]$') { Exit-Installer 4 'Stopped. Nothing was changed.' }
}

# ---------------------------------------------------------------------------------------------
# Step 4: GPU partition (Set-GpuPvVm.ps1)
Write-Step '4/6' "Attach a GPU partition to '$vmName' (Set-GpuPvVm.ps1)"
$backupPath = $null
$existing = @(Get-VMGpuPartitionAdapter -VM $vm -ErrorAction SilentlyContinue)
$setArgs = @{ VMName = $vmName; BackupDirectory = $BackupDirectory }
$doStep4 = $true
if ($existing.Count -gt 0) {
    Write-Info ("'{0}' already has {1} GPU partition adapter(s)." -f $vmName, $existing.Count)
    if (Read-YesNo 'Replace them with the project defaults (the current ones are saved in the backup)?' $false) {
        $setArgs['ReplaceExistingAdapter'] = $true
    } else {
        Write-Info 'Keeping the existing GPU partition; skipping this step.'
        $doStep4 = $false
    }
}
if ($doStep4) {
    $gpus = @(Get-PartitionableGpus)
    if ($gpus.Count -eq 0) { Exit-Installer 1 'This host reports no partitionable GPU (see the host check output in step 1).' }
    if ($gpus.Count -gt 1) {
        Write-Info 'More than one partitionable GPU:'
        for ($i = 0; $i -lt $gpus.Count; $i++) { Write-Info ("  {0}  {1}" -f ($i + 1), (Get-Prop $gpus[$i] 'Name')) }
        $g = $null
        while ($null -eq $g) {
            $a = Read-Host '  ? Number of the GPU (or Q to quit)'
            if ($null -eq $a) { $a = '' }
            $a = $a.Trim()
            if ($a -match '^[Qq]$') { Exit-Installer 4 'Stopped. Nothing was changed.' }
            $n = 0
            if ([int]::TryParse($a, [ref]$n) -and $n -ge 1 -and $n -le $gpus.Count) { $g = $gpus[$n - 1] }
        }
        $setArgs['GpuInstancePath'] = [string](Get-Prop $g 'Name')
    }
    Write-Info 'What Set-GpuPvVm.ps1 changes (only on this VM):'
    Write-Info '  - adds a GPU partition adapter of the AMD GPU (Add-VMGpuPartitionAdapter) with Mirage''s'
    Write-Info '    Min/Max/Optimal partition values (Set-VMGpuPartitionAdapter)'
    Write-Info '  - Set-VM: GuestControlledCacheTypes on, LowMemoryMappedIoSpace 1 GB, HighMemoryMappedIoSpace 32 GB'
    Write-Info '  - disables automatic and new checkpoints (AutomaticCheckpointsEnabled off, CheckpointType Disabled);'
    Write-Info '    existing checkpoints are not deleted. See docs/windows-host-setup.md for why.'
    Write-Info ("  - writes a JSON backup of these settings to {0} BEFORE changing anything" -f $BackupDirectory)
    Write-Info '  - does not start the VM; vCPU, memory, disks and network stay as they are'
    $snaps = @(Get-VMSnapshot -VM $vm -ErrorAction SilentlyContinue)
    if ($snaps.Count -gt 0) { Write-Warn2 ("this VM has {0} checkpoint(s). Do not apply one taken before GPU-PV without reading docs/rollback.md." -f $snaps.Count) }

    Write-Info 'Preview first (-WhatIf, changes nothing):'
    Write-Cmd (".\host\Set-GpuPvVm.ps1 -VMName '{0}' -WhatIf{1}" -f $vmName, $(if ($setArgs.ContainsKey('ReplaceExistingAdapter')) { ' -ReplaceExistingAdapter' } else { '' }))
    try {
        [void](Invoke-Sibling (Join-Path $here 'Set-GpuPvVm.ps1') ($setArgs + @{ WhatIf = $true }))
    } catch {
        Exit-Installer 1 ("The preview failed, nothing was changed: {0}" -f $_.Exception.Message)
    }
    if (-not (Read-YesNo ("Apply these changes to '{0}' now?" -f $vmName) $false)) {
        Exit-Installer 4 'Stopped. Nothing was changed.'
    }
    try {
        [void](Invoke-Sibling (Join-Path $here 'Set-GpuPvVm.ps1') ($setArgs + @{ Confirm = $false }))
    } catch {
        Write-Bad ("Set-GpuPvVm.ps1 failed: {0}" -f $_.Exception.Message)
        $b = @(Get-ChildItem -LiteralPath $BackupDirectory -Filter '*.json' -ErrorAction SilentlyContinue |
               Where-Object { $_.LastWriteTime -ge $script:StartTime } | Sort-Object LastWriteTime -Descending)
        if ($b.Count -gt 0) {
            Write-Info 'If the VM was partly changed, restore it with:'
            Write-Cmd (".\host\Restore-GpuPvVm.ps1 -BackupPath `"{0}`" -WhatIf" -f $b[0].FullName)
        }
        Exit-Installer 1 'Stopped.'
    }
    $safeName = ($vmName -replace '[^A-Za-z0-9._-]', '_')
    $b = @(Get-ChildItem -LiteralPath $BackupDirectory -Filter "$safeName-*.json" -ErrorAction SilentlyContinue |
           Where-Object { $_.LastWriteTime -ge $script:StartTime } | Sort-Object LastWriteTime -Descending)
    if ($b.Count -gt 0) { $backupPath = $b[0].FullName; Write-Ok "backup: $backupPath" }
    else { Write-Warn2 "could not find the backup file in $BackupDirectory (Set-GpuPvVm.ps1 printed its path above)" }
    $vm = Get-VM -Id $vmId
    $after = @(Get-VMGpuPartitionAdapter -VM $vm -ErrorAction SilentlyContinue)
    if ($after.Count -eq 1) { Write-Ok "GPU partition adapter attached to '$vmName'" }
    else { Write-Warn2 ("expected 1 GPU partition adapter, found {0}" -f $after.Count) }
}

# ---------------------------------------------------------------------------------------------
# Step 5: stage the driver files (Copy-GpuPvDrivers.ps1)
Write-Step '5/6' 'Stage your own driver files for the guest (Copy-GpuPvDrivers.ps1)'
Write-Info 'Copies, read-only from their sources, into a local staging folder:'
Write-Info '  libdxcore.so, libd3d12.so, libd3d12core.so (from WSL) and amdxc64.so + libamdenc64.so'
Write-Info '  (from the ACTIVE AMD driver package). libamdenc64.so is what makes hardware video encoding work.'
Write-Info 'These files are proprietary (Microsoft, AMD) and licensed to you with Windows and the AMD driver.'
Write-Info 'Use them only in your own VM. Never upload, share or commit the staging folder.'
$dest = $PayloadDestination
if (Test-Path -LiteralPath $dest) {
    $content = @(Get-ChildItem -LiteralPath $dest -Force -ErrorAction SilentlyContinue)
    if ($content.Count -gt 0) { $dest = '{0}-{1}' -f $PayloadDestination, (Get-Date -Format 'yyyyMMdd-HHmmss') }
}
$copyArgs = @{ Destination = $dest }
$amdDisplay = @(Get-PnpDevice -Class Display -PresentOnly -ErrorAction SilentlyContinue |
                Where-Object { [string](Get-Prop $_ 'InstanceId') -match '^PCI\\VEN_1002' })
if ($amdDisplay.Count -gt 1) {
    Write-Info 'More than one AMD display adapter:'
    for ($i = 0; $i -lt $amdDisplay.Count; $i++) { Write-Info ("  {0}  {1} [{2}]" -f ($i + 1), (Get-Prop $amdDisplay[$i] 'FriendlyName'), (Get-Prop $amdDisplay[$i] 'InstanceId')) }
    $d = $null
    while ($null -eq $d) {
        $a = Read-Host '  ? Number of the adapter whose driver files to stage (or Q to quit)'
        if ($null -eq $a) { $a = '' }
        $a = $a.Trim()
        if ($a -match '^[Qq]$') { Exit-Installer 4 'Stopped before staging the driver files.' }
        $n = 0
        if ([int]::TryParse($a, [ref]$n) -and $n -ge 1 -and $n -le $amdDisplay.Count) { $d = $amdDisplay[$n - 1] }
    }
    $copyArgs['GpuInstanceId'] = [string](Get-Prop $d 'InstanceId')
}
Write-Cmd (".\host\Copy-GpuPvDrivers.ps1 -Destination `"{0}`"" -f $dest)
$staged = $false
if (Read-YesNo 'Stage the driver files now?' $true) {
    try {
        [void](Invoke-Sibling (Join-Path $here 'Copy-GpuPvDrivers.ps1') $copyArgs)
        $staged = $true
    } catch {
        Write-Bad ("Copy-GpuPvDrivers.ps1 failed: {0}" -f $_.Exception.Message)
        Write-Info ("Fix the cause (see {0}) and run Copy-GpuPvDrivers.ps1 or this installer again." -f (Join-Path $docs 'troubleshooting.md'))
    }
    if ($staged) {
        $enc = @(Get-ChildItem -LiteralPath (Join-Path $dest 'wsl\drivers') -Recurse -File -Filter 'libamdenc64.so' -ErrorAction SilentlyContinue)
        if ($enc.Count -gt 0) { Write-Ok "staged in $dest (with libamdenc64.so)" }
        else { Write-Warn2 "staged in $dest WITHOUT libamdenc64.so: OpenGL will work, hardware encoding will not (use setup.sh --mode software)" }
    }
} else {
    Write-Info 'Skipped. You can run the command above later.'
}

# ---------------------------------------------------------------------------------------------
# Step 6: next steps
Write-Step '6/6' 'Next steps'
$vm = Get-VM -Id $vmId
if ([string](Get-Prop $vm 'State') -eq 'Off') {
    if (Read-YesNo ("Start VM '{0}' now?" -f $vmName) $true) {
        try { Start-VM -VM $vm; Write-Ok "VM '$vmName' started" }
        catch { Write-Warn2 ("Start-VM failed: {0}" -f $_.Exception.Message) }
    } else {
        Write-Info ("Start it later with:  Start-VM -Name '{0}'" -f $vmName)
    }
}
Write-Host ''
if (-not $staged) { Write-Info ("(Stage the driver files first: .\host\Copy-GpuPvDrivers.ps1 -Destination `"{0}`")" -f $dest) }
Write-Info 'A. Copy the staged "wsl" folder into the guest. Inside Ubuntu, find its address with:  hostname -I'
Write-Info '   The guest needs an SSH server for this (sudo apt install openssh-server); any other way you trust works too.'
Write-Info '   Then, in this PowerShell window (Windows includes the OpenSSH client). The first command creates'
Write-Info '   ~/gpupv-payload in the guest; the second copies the wsl folder into it, giving ~/gpupv-payload/wsl'
Write-Info '   (the remote path is relative to your home directory in the guest; it survives a guest reboot):'
Write-Cmd 'ssh <user>@<guest-ip> "mkdir -p ~/gpupv-payload"'
Write-Cmd ("scp -r `"{0}\wsl`" <user>@<guest-ip>:gpupv-payload/" -f $dest)
Write-Info 'B. In the guest, get this repository and run the guided guest installer as your normal user:'
Write-Info '     git clone https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv.git'
Write-Info '     cd hyperv-linux-amd-gpu-pv'
Write-Info '     ./setup.sh --dry-run      # shows the whole plan, changes nothing'
Write-Info '     ./setup.sh                # finds ~/gpupv-payload/wsl by itself (or: --payload <dir>)'
Write-Info '   It provisions the guest drivers (asks for sudo), verifies OpenGL and the hardware encoder, builds'
Write-Info '   and deploys the hardware-encoding RDP service. See docs/installation.md and docs/linux-guest-setup.md.'
Write-Info 'C. On this host, Task Manager > Performance > GPU should show "Video Encode" activity while an RDP'
Write-Info '   client is connected with hardware encoding.'
Write-Host ''
if ($backupPath) {
    Write-Info 'Undo the VM changes later (VM must be off):'
    Write-Cmd (".\host\Restore-GpuPvVm.ps1 -BackupPath `"{0}`" -WhatIf" -f $backupPath)
    Write-Cmd (".\host\Restore-GpuPvVm.ps1 -BackupPath `"{0}`"" -f $backupPath)
}
if ($logPath) { Write-Info "Log of this run: $logPath" }
Exit-Installer 0 'Host setup finished.'
