# deploy/ — user-level deployment kit (gpupv-ctl, install.sh, auto-rollback)

## Interfaces (stable entry points)

```
deploy/install.sh <grd build dir> <helper dir>   # snapshot into ~/.local/lib/gpupv/<version>, install gpupv-ctl + rollback unit; restarts nothing
deploy/install.sh --list                         # installed snapshots, current, previous
deploy/install.sh --activate <version>           # point `current` at an installed snapshot
~/.local/bin/gpupv-ctl status | avc444 | avc420 | software | rollback | logs [-n N] [-f] [-a] | help
~/.local/bin/gpupv-ctl test-rollback | install-units | probe [port]      # advanced
```

- `<grd build dir>`: the meson build directory of the patched daemon (`scripts/build-grd.sh` prints it as
  `build_dir=` in its last line, `RESULT build-grd status=ok ...`). install.sh reads `src/gnome-remote-desktop-daemon`, `config.h`,
  `meson-info/meson-info.json`, the compiled shader and `data/grd.conf` from it.
- `<helper dir>`: a directory holding `grd-vaenc-next`, `helper-bwrap.sh` and/or `helper-ns.sh` and a filled-in
  `helper-ns.conf` (`scripts/build-helper.sh --out DIR` produces everything except the conf; see
  `encoder/helper/helper-ns.conf.example`). Its `AMD_SO_DIR` must contain **both** `amdxc64.so` and
  `libamdenc64.so`, because the wrappers mount it over the driver-store directory (or be that directory
  itself); install.sh refuses it otherwise.
- Nothing in install.sh or gpupv-ctl refers to a development path; all locations derive from `$HOME`
  (overridable with `GPUPV_*` variables that exist **only for the test suite**).
- Exit codes of gpupv-ctl: 0 ok, 1 usage, 2 no user manager, 3 prerequisites failed (nothing changed), 4 busy
  (lock), 5 switch failed / previous restored, 6 previous also failed / stock running, 7 service down.

Full operator notes (install/upgrade, mode switching, rollback, every file created, systemd semantics,
validation evidence) are in [`DEPLOY.md`](DEPLOY.md); the engineering history of the reference deployment is
in [`benchmarks/engineering/deploy-history.md`](../benchmarks/engineering/deploy-history.md). `gpupv-ctl-help.txt` is the `gpupv-ctl help` text (regenerated from this copy with
`HOME='~'`, so paths read `~/...`).

## Files

| File | Purpose |
|---|---|
| `gpupv-ctl` | the CLI (single bash script; python3 stdlib only for the unauthenticated RDP X.224/TLS probe) |
| `install.sh` | idempotent snapshot installer (content hash), keeps 4 versions, never restarts anything |
| `gpupv-preflight` | `ExecStartPre=` of the drop-in, shipped inside each snapshot |
| `units/60-gpupv.conf`, `units/gpupv-auto-rollback.service`, `units/encoder.conf.avc444` | **rendered reference copies** of what gpupv-ctl generates (`gen_dropin`, `cmd_install_units`, `gen_conf` in `gpupv-ctl`); `/home/<user>` stands for `$HOME`. Do not install them by hand. |
| `apparmor/gpupv-helper` | optional AppArmor profile, only for `helper-ns.sh`; contains an `@HOME@` placeholder to substitute (root needed). Not needed with `helper-bwrap.sh`. |
| `tests/` | test suite against `gpupv-test-*` units on port 3393 (mock daemon, isolated real daemon, test-unit generator, `run-suite.sh`, `snapshot-selfcontained.sh`), and `guard-selftest.sh` (negative tests of the test-mode guard; touches no unit) |

`50-no-d3d12.conf` (keeps Mesa D3D12 variables away from the daemon) is not created by this kit; it is part
of the guest desktop configuration (`guest/desktop-gpu/`). gpupv-ctl never touches it.

## Service thresholds (from `gpupv-ctl`)

| Setting | Value | Where |
|---|---|---|
| health check: stable with unchanged main PID | 10 s (`STABLE_SECS`) | `gpupv-ctl:28` |
| gpupv-ctl wait for `systemctl restart` | 300 s (`START_TIMEOUT`) | `gpupv-ctl:29` |
| ExecStartPost port wait (interactive) | 60 s (`PORT_WAIT`) | `gpupv-ctl:30` |
| port wait while uptime < 300 s (`BOOT_WINDOW`) | 180 s (`BOOT_PORT_WAIT`) | `gpupv-ctl:31-32`, `cmd_port_check` :270 |
| `StartLimitIntervalSec=` / `StartLimitBurst=` | 1200 s / 4 | `gpupv-ctl:33-34` |
| `RestartSec=` | 3 s | `gpupv-ctl:35` |
| `TimeoutStartSec=` | 240 s | `gpupv-ctl:36` |
| `RestartMode=direct` | OnFailure fires only on the final failure (start-limit-hit) | `gen_dropin` |
| installed snapshots kept | 4 (current and previous never pruned) | `install.sh:23` |

## Test tooling: fail-closed production refusal

The suite never targets `gnome-remote-desktop-headless.service` or port 3389. Guards (verified by reading and by
running only the refusing paths; the live unit's MainPID was unchanged before/after):

1. `gpupv-ctl` `main()` (`require_test_target`): with `GPUPV_REQUIRE_TEST=1`, before any command runs, it
   refuses (exit 1) unless the unit and the rollback unit are `gpupv-test-*` (never
   `gpupv-auto-rollback.service`), the port is not 3389, the drop-in dir is a `gpupv-test-*.d` directory and
   not the live drop-in dir, and the config, lib (snapshots) and state dirs are not (under) the production
   `~/.config/gpupv`, `~/.local/lib/gpupv`, `~/.local/state/gpupv`. Production paths are checked against
   both `$HOME` and the passwd home directory, so a fake `HOME` does not get around it. Without
   `GPUPV_REQUIRE_TEST=1` nothing changes. `tests/guard-selftest.sh` runs 15 refusing cases and one accepted
   case with stubbed `systemctl`/`journalctl`/`systemd-run`/`ss`/`flock` and an empty environment (`env -i`),
   so even a guard bug cannot reach a unit.
2. `tests/run-suite.sh` exports `GPUPV_REQUIRE_TEST=1` first and calls `assert_test_target` before **every**
   gpupv-ctl invocation: unit and rollback unit must match `gpupv-test-*`, port must be set and not 3389,
   drop-in dir must be set and not the live one, `GPUPV_CONF_DIR`, `GPUPV_LIB_DIR` and `GPUPV_STATE_DIR`
   must be set and not (under) the production dirs, `GPUPV_REQUIRE_TEST` must be 1. The refusing cases were
   exercised in isolation (function extracted, gpupv-ctl not called).
3. A failed test setup aborts the suite (no fall-through to defaults); `mainpid` never yields a PID ≤ 1.
4. New in the repository copy: `run-suite.sh` and `setup-test-env.sh` require `GPUPV_TEST_BUILD` and
   `GPUPV_TEST_HELPER` (no defaults pointing into a development tree) and exit before doing anything when
   they are missing (checked).

Suite inputs: `GPUPV_TEST_BUILD` (grd build dir), `GPUPV_TEST_HELPER` (helper dir with `helper-ns.conf`),
optional `GPUPV_TEST_AMD_SO_DIR` (default: `AMD_SO_DIR` from that `helper-ns.conf`), `GPUPV_TEST_ISO_DIR`
(isolated daemon state, default `/tmp/gpupv-iso-<uid>`), `TMPDIR`; `snapshot-selfcontained.sh` takes
`GPUPV_DEV_DIR` (the development tree it hides to prove a snapshot does not need it). Port 3393 must be free.
The reference run's transcripts are not shipped (machine-specific journal lines); `DEPLOY.md` §6 lists what
each transcript proved. Last reference run: 2026-11-29, exit status 0 (before the guard was extended; the
extended guard is covered by `guard-selftest.sh`).

## Portability: what the current snapshot layout depends on

This kit was built for and validated on one machine. It is **not a universal installer**. Known dependencies:

- **Compiled-in data directory.** grd has no run-time override for `GRD_DATA_DIR`/`GRD_SHADER_DIR` (meson
  `config.h` defines, `$prefix/share/gnome-remote-desktop`). The deployed snapshot was built with a prefix
  inside the development tree; install.sh therefore creates a symlink at that compiled-in path pointing to
  `~/.local/lib/gpupv/current/share/gnome-remote-desktop` (only if the path is under `$HOME` and does not
  exist). A snapshot is thus only self-contained together with that link. Building with
  `scripts/build-grd.sh --prefix DIR` and keeping `DIR` in place avoids the link (install.sh leaves an existing
  directory alone), but then `DIR` must stay.
- **AMD libraries outside the snapshot.** `helper-ns.conf` points at a directory holding `amdxc64.so` and the
  locally sourced `libamdenc64.so` (on the reference machine a directory in `$HOME`) and at the machine-specific D3D12
  driver-store directory. Neither is copied or shipped; both must exist at run time. Discovering them is
  guest provisioning (`guest/`), not this kit.
- **RUNPATH.** A daemon built against a sysroot of extracted `-dev` packages carries an unused RUNPATH into
  that sysroot (install.sh verifies all libraries resolve to system paths and prints a NOTE).
- **System libraries.** The daemon links against the system's FreeRDP 3, WinPR, PipeWire, libei, libva, x264
  etc. (Ubuntu 26.04 versions); the GSettings keys of the build must equal the system schema (install.sh
  refuses otherwise).
- **bubblewrap + AppArmor.** `helper-bwrap.sh` relies on Ubuntu's stock `bwrap-userns-restrict` profile;
  `helper-ns.sh` needs `deploy/apparmor/gpupv-helper` (root).
- **systemd ≥ 254** for `RestartMode=direct` (validated on systemd 259) and a user manager (lingering or a
  running headless session).
- **`~/.bashrc` PATH lines** for non-interactive SSH were added by hand on the reference machine (DEPLOY.md §4);
  install.sh does not do this.

A portable install would need: a prefix that ships with the snapshot (or a patched run-time data-dir
override), discovery of the AMD library and driver-store directory, version checks of the system libraries,
and a clean-install test on an independent machine. None of this has been done.
