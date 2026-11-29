# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 tuolaji996 and contributors
# Derived from mirage-gpupv (https://github.com/Speedstu/mirage-gpupv), GPL-2.0-only:
# active-driver lookup through the display class key (OpenGLDriverName), the WSL library locations
# and the payload layout (wsl/lib, wsl/drivers/<DriverStore-relative path>) follow host/mirage.ps1
# at commit 6276c419293ddc9bf469ab911cfd292914063aa4. This script only stages the files locally; it
# does not copy anything to a guest.
# Part of hyperv-linux-amd-gpu-pv: https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv
#
# STATUS: EXPERIMENTAL RELEASE CANDIDATE, NOT YET RUN ON A REAL WINDOWS HOST. Written without access to
# a Windows machine. CI (.github/workflows/powershell.yml) only parses it and runs PSScriptAnalyzer; that
# proves it parses, not that it works.

<#
.SYNOPSIS
    Stages YOUR OWN host's GPU-PV runtime files for transfer to YOUR OWN Linux guest.

.DESCRIPTION
    Copies, read-only from the sources, into an empty staging folder:
      <Destination>\wsl\lib\libdxcore.so, libd3d12.so, libd3d12core.so
            from C:\Windows\System32\lxss\lib or C:\Program Files\WSL\lib
      <Destination>\wsl\drivers\<package>.inf_amd64_<hash>\<subfolder>\amdxc64.so
      <Destination>\wsl\drivers\<package>.inf_amd64_<hash>\<subfolder>\libamdenc64.so   (if present)
            from the ACTIVE AMD DriverStore package, resolved from the registry, never from a
            hard-coded folder name
      <Destination>\MANIFEST.txt   source paths, sizes, SHA-256, driver version
    The wsl\ folder has the layout expected by guest/provision/install.sh.

    These files are proprietary (Microsoft, AMD). They are licensed to you with Windows and the AMD
    driver. This project never distributes them: do not upload, share or commit the staging folder.

.PARAMETER Destination
    An empty or non-existent folder.

.PARAMETER GpuInstanceId
    PnP InstanceId of the AMD display adapter (Get-PnpDevice -Class Display). Needed only if there
    is more than one AMD display adapter.

.PARAMETER SkipEncoderLibrary
    Do not stage libamdenc64.so (OpenGL only; no hardware video encoding in the guest).

.EXAMPLE
    .\host\Copy-GpuPvDrivers.ps1 -Destination "$env:USERPROFILE\gpupv-payload"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Destination,
    [string]$GpuInstanceId,
    [switch]$SkipEncoderLibrary
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Fail([string]$Message) { throw "Copy-GpuPvDrivers: $Message" }
function Info([string]$Message) { Write-Host "[gpupv] $Message" }
function Get-Prop($Object, [string]$Name) {
    if ($null -eq $Object) { return $null }
    $p = $Object.PSObject.Properties[$Name]
    if ($null -eq $p) { return $null }
    return $p.Value
}

# Destination must be empty (never overwrite)
if (Test-Path -LiteralPath $Destination) {
    $content = @(Get-ChildItem -LiteralPath $Destination -Force)
    if ($content.Count -gt 0) { Fail "destination is not empty: $Destination" }
}

# 1. AMD display adapter
$devs = @(Get-PnpDevice -Class Display -PresentOnly | Where-Object { [string](Get-Prop $_ 'InstanceId') -match '^PCI\\VEN_1002' })
if ($GpuInstanceId) { $devs = @($devs | Where-Object { [string](Get-Prop $_ 'InstanceId') -eq $GpuInstanceId }) }
if ($devs.Count -eq 0) { Fail 'no matching present AMD display adapter' }
if ($devs.Count -gt 1) {
    $list = ($devs | ForEach-Object { "  {0} [{1}]" -f (Get-Prop $_ 'FriendlyName'), (Get-Prop $_ 'InstanceId') }) -join "`n"
    Fail "more than one AMD display adapter; choose one with -GpuInstanceId:`n$list"
}
$dev = $devs[0]

# 2. Active DriverStore package (registry, as Mirage does)
$fileRepo = (Resolve-Path (Join-Path $env:WINDIR 'System32\DriverStore\FileRepository')).Path
$prop = Get-PnpDeviceProperty -InstanceId $dev.InstanceId -KeyName 'DEVPKEY_Device_Driver'
$driverKey = Get-Prop $prop 'Data'
if (-not $driverKey) { Fail 'Windows did not expose DEVPKEY_Device_Driver for the adapter' }
$reg = Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\Class\$driverKey"
$driverVersion = [string](Get-Prop $reg 'DriverVersion')
$driverDesc = [string](Get-Prop $reg 'DriverDesc')
# @() around the WHOLE pipeline: one surviving path must still be an array under StrictMode.
$oglPaths = @(@(Get-Prop $reg 'OpenGLDriverName') | Where-Object { $_ -and ([string]$_).StartsWith($fileRepo, [StringComparison]::OrdinalIgnoreCase) })
if ($oglPaths.Count -eq 0) { Fail 'the active AMD driver has no OpenGLDriverName inside the DriverStore' }
$packageName = ([string]$oglPaths[0]).Substring($fileRepo.Length).TrimStart('\').Split('\')[0]
$packageRoot = Join-Path $fileRepo $packageName

$umd = @(Get-ChildItem -LiteralPath $packageRoot -Recurse -File -Filter 'amdxc64.so' -ErrorAction SilentlyContinue)
if ($umd.Count -ne 1) { Fail ("expected exactly one amdxc64.so in the active package {0}, found {1}" -f $packageRoot, $umd.Count) }
$umdDir = $umd[0].DirectoryName
$files = New-Object System.Collections.Generic.List[string]
$files.Add($umd[0].FullName)
if (-not $SkipEncoderLibrary) {
    $enc = Join-Path $umdDir 'libamdenc64.so'
    if (Test-Path -LiteralPath $enc) { $files.Add($enc) }
    else { Write-Warning "libamdenc64.so is not next to amdxc64.so in ${umdDir}: hardware video encoding will not be available in the guest" }
}

# 3. WSL libraries
$libNames = @('libdxcore.so', 'libd3d12.so', 'libd3d12core.so')
$libRoot = $null
foreach ($r in @((Join-Path $env:WINDIR 'System32\lxss\lib'), (Join-Path $env:ProgramFiles 'WSL\lib'))) {
    $present = @($libNames | Where-Object { Test-Path -LiteralPath (Join-Path $r $_) })
    if ($present.Count -eq $libNames.Count) { $libRoot = $r; break }
}
if (-not $libRoot) { Fail 'WSL D3D12 libraries not found; install/update WSL first (docs/windows-host-setup.md)' }

# 4. Stage
$relDriverDir = $umdDir.Substring($fileRepo.Length).TrimStart('\')
$libDst = Join-Path $Destination 'wsl\lib'
$drvDst = Join-Path (Join-Path $Destination 'wsl\drivers') $relDriverDir
New-Item -ItemType Directory -Path $libDst, $drvDst -Force | Out-Null
$manifest = New-Object System.Collections.Generic.List[string]
$manifest.Add('# Proprietary files from this Windows host, for use in your own Hyper-V guest only. Do not redistribute.')
$manifest.Add("# AMD driver: $driverDesc $driverVersion")
$manifest.Add("# Active package: $packageRoot")
$manifest.Add("# WSL libraries: $libRoot")
$manifest.Add('# sha256  bytes  staged-path  <-  source')
foreach ($n in $libNames) {
    $src = Join-Path $libRoot $n
    Copy-Item -LiteralPath $src -Destination $libDst
    $h = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash.ToLowerInvariant()
    $manifest.Add(("{0}  {1}  wsl/lib/{2}  <-  {3}" -f $h, (Get-Item -LiteralPath $src).Length, $n, $src))
}
foreach ($src in $files) {
    Copy-Item -LiteralPath $src -Destination $drvDst
    $h = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash.ToLowerInvariant()
    $rel = ('wsl/drivers/' + $relDriverDir + '/' + (Split-Path $src -Leaf)) -replace '\\', '/'
    $manifest.Add(("{0}  {1}  {2}  <-  {3}" -f $h, (Get-Item -LiteralPath $src).Length, $rel, $src))
}
[System.IO.File]::WriteAllLines((Join-Path $Destination 'MANIFEST.txt'), $manifest.ToArray(), (New-Object System.Text.UTF8Encoding($false)))

Info "staged in $Destination"
Info "guest driver folder will be: /usr/lib/wsl/drivers/$($relDriverDir -replace '\\', '/')"
Info 'copy the wsl folder to the guest, for example (gives ~/gpupv-payload/wsl in the guest):'
Info '  ssh <user>@<guest> "mkdir -p ~/gpupv-payload"'
Info ("  scp -r `"{0}`" <user>@<guest>:gpupv-payload/" -f (Join-Path $Destination 'wsl'))
Info 'then in the guest: ./setup.sh   (or by hand: sudo bash guest/provision/install.sh ~/gpupv-payload/wsl)'
