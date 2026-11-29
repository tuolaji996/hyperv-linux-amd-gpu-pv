# Security policy

## Supported versions

This is a technical preview. Only the latest release candidate and the `main`
branch receive fixes.

| Version         | Supported |
|-----------------|-----------|
| 1.0.0-rc.x      | yes       |
| older snapshots | no        |

Security fixes in gnome-remote-desktop, FreeRDP, Mesa, the kernel, dxgkrnl or the
AMD / Microsoft components must come from those projects and your distribution.
Keep them updated; this project only adds patches on top of a pinned
gnome-remote-desktop release.

## Reporting a vulnerability

Please report vulnerabilities **privately** through GitHub:
**Security -> Report a vulnerability** on
https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv (GitHub private
vulnerability reporting / security advisories). Do not open a public issue.

Include the affected component (patch, encoder helper, deploy script, host or
guest script), the version or commit, how to reproduce it, and the impact you
expect. Remove personal data, host names and IP addresses from logs.

This is a volunteer project; we aim to acknowledge reports within 14 days. If a
problem belongs to an upstream project, we will help forward it there.

## Scope

In scope:

- the gnome-remote-desktop patch series in `patches/`
- the encoder helper in `encoder/` and its wrappers
- deployment, rollback, host and guest scripts in this repository

Out of scope (report upstream): vulnerabilities in gnome-remote-desktop itself,
FreeRDP, Mesa, x264, the Linux kernel, dxgkrnl, the AMD driver, Hyper-V or WSL
that are not caused by this project's changes.

## Security model and limits

- **Helper isolation is for resilience, not a security boundary.** The hardware
  encoder runs in a separate process (bubblewrap, or a user/mount namespace
  fallback) with a read-only sealed shared-memory view of the frames, so that a
  hung or crashing GPU driver does not take down the RDP session. It runs as the
  same user, has access to the GPU device and loads proprietary user-mode
  driver code. Do not rely on it to contain a malicious or compromised driver.
- **GPU partitioning is not a multi-tenant isolation guarantee.** This project
  makes no claims about isolation between VMs sharing a consumer GPU, SR-IOV or
  enterprise-grade separation.
- The project adds **no network endpoints**. Remote access goes through
  gnome-remote-desktop's RDP server, which requires authentication. The
  project never configures unauthenticated access, and you must not either.
- The scripts never download or redistribute proprietary binaries. They copy
  them from your own Windows host installation.

## Deployment guidance

- **Do not expose RDP port 3389 to the internet.** Reach the VM over a VPN, an
  SSH tunnel or a trusted local network only.
- Use a strong, unique RDP password. Keep RDP credentials and the TLS
  certificate and key of gnome-remote-desktop private; never commit them or
  paste them into issues.
- Keep the guest updated (kernel, Mesa, FreeRDP, gnome-remote-desktop
  dependencies) and rebuild the patched gnome-remote-desktop after security
  updates of its dependencies.
- Test tooling refuses production targets (see CONTRIBUTING.md). Do not
  disable those guards on a machine you depend on.
