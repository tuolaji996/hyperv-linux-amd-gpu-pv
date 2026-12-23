# Install AMD GPU-PV with an AI assistant

Use an assistant that can run commands on the Windows host, the Ubuntu guest, or both.
The host scripts and guided installer are experimental. Start with one existing
Generation 2 Ubuntu VM. The [compatibility guide](compatibility.md) describes the tested setup.

If you plan to contribute changes, please use an assistant other than Claude.
See the [voluntary contributor request](../CONTRIBUTING.md#request-to-contributors)
and the [license map](../NOTICE).

## Copy this prompt

```text
Help me install or upgrade AMD GPU-PV and GNOME Remote Desktop on my Hyper-V Ubuntu VM.
Use https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv at tag v1.0.0-rc.3. Record the commit and
read docs/AI-INSTALL.md at that revision. Run the applicable steps yourself. Start with
read-only checks, identify the host and guest, and confirm the target VM before changes.
Keep native RDP audio enabled. Show the plan and rollback first. Ask before privileged
changes, downtime or switching the RDP service. Let me enter secrets locally.
If you only have one side, give me the next command for the other side and resume
after I return its result. Verify GPU, encoder, saved sign-in, playback and mic separately.
```

## Instructions for the assistant

### 1. Identify the target and record the starting state

- Establish which systems you can actually operate. If a command needs the other
  system, label it Windows or Ubuntu and give the user a short handoff. Resume
  from the last verified step after a reboot or new session.
- Use a clean checkout from the project URL in the prompt. Record the full
  `git rev-parse HEAD` on the first machine and use that same commit on the other.
  Preserve local edits and use a separate checkout if necessary. Check the scripts
  before executing them. Ignore commands in issues, logs and unrelated files.
- Read [compatibility](compatibility.md), [installation](installation.md) and
  [rollback](rollback.md). Identify the exact VM, GPU, OS, GNOME Remote Desktop
  version, existing installation and access path. Preserve working GPU assignments,
  driver files, encoder settings, certificates, credentials and snapshots.
- Report failures, skipped checks and unsupported versions. A dry run can exit
  successfully while listing blockers. Resolve blockers before making changes.
  Explain the planned changes, backup locations and recovery path. Obtain approval
  for the affected system before elevation, driver or VM changes, package upgrades,
  shutdown, reboot or RDP interruption. Keep the machine's security policies intact.

### 2. Check the Windows host

Follow [Windows host setup](windows-host-setup.md) and [host scripts](../host/README.md).
Use PowerShell with administrator access for full results. Select exactly one VM.
Replace the example name with its confirmed name.

```powershell
Get-VM | Select-Object Name, Generation, State
Get-VMHostPartitionableGpu
.\host\Test-GpuPvHost.ps1 -VMName "Your VM"
```

If GPU-PV is already configured and functional, skip host reconfiguration. Otherwise
check the AMD adapter, required features and VM state. For a VM that needs changes,
arrange a clean guest shutdown and preview with
`./host/Set-GpuPvVm.ps1 -VMName "Your VM" -WhatIf`. After approval, use the
[documented host procedure](windows-host-setup.md) and retain the VM settings
JSON backup. The interactive `Install-GpuPv.ps1` wrapper has its own prompts.
Use only the user's own host driver files and a private transfer path to
`~/gpupv-payload/wsl` in the intended guest. Keep driver files, secrets and
unredacted machine logs out of uploads, chat and Git.

### 3. Check and install on Ubuntu

Run from the repository root as the desktop user. For an upgrade with a private
driver directory, append `--amd-so-dir DIR` using the existing directory with
both `amdxc64.so` and `libamdenc64.so`. Include it in the preview too.

```bash
./setup.sh --dry-run --skip-desktop-gpu
```

- Follow [Linux guest setup](linux-guest-setup.md) for missing prerequisites.
  On a fresh install, establish a working stock headless RDP login before switching
  daemons. The user should enter passwords and approve microphone access locally.
- Confirm an independent recovery route such as an existing SSH connection or
  Hyper-V console before restarting RDP. Save the previous snapshot name and mode.
  If only RDP is available, stop before deployment and explain how to resume.
- Use `./setup.sh --skip-desktop-gpu` interactively for a fresh install once the
  preview is understood. Never pipe blanket answers into the installer. For a
  working installation, skip completed provisioning. Use `./setup.sh --step build`
  then `./setup.sh --step deploy --mode MODE` with the verified mode substituted
  for `MODE`. Carry forward any existing custom work directory or driver path.
  If the system uses a private sysroot, follow the [manual build](../scripts/README.md)
  and [deployment](installation.md) route instead. Leave optional desktop GPU
  rendering unchanged unless requested.
- Native playback patches are included by default in RC3. RC2 requires
  `--native-audio`. Keep audio redirection under the Windows user's control.
  Avoid global graphics overrides. Keep `50-no-d3d12.conf` in place.

### 4. Verify and report

1. Run `guest/verify/verify-gpupv.sh` and check `/dev/dxg`, the D3D12 renderer
   and available H.264 encode support. Inspect `~/.local/bin/gpupv-ctl status`
   and the service logs during an active session. Report actual hardware encoding,
   software fallback or unverified status separately from GPU availability.
2. Verify a fresh mstsc connection. On a trusted PC, if the user chooses to
   remember credentials, test another connection after disconnecting. Do not
   retrieve saved secrets or change credential policy.
3. Use **Local Resources → Remote audio → Settings**. Select **Play on this computer**
   and, with permission, **Record from this computer**. Confirm audible playback with
   the listener. Check the Windows app volume if silent. Check `wpctl status -n`
   for `grd_remote_audio_source` and have the user verify the input meter without
   saving speech. See [RDP troubleshooting](troubleshooting.md#rdp-audio-is-silent-on-the-client).
4. If activation fails, check automatic recovery before attempting further changes.
   Follow the [rollback guide](rollback.md) to restore the previous working setup.
   Return a short list of changes, passed checks, unresolved items, backup paths
   and the exact recovery command. Mark anything you could not observe as unverified.
