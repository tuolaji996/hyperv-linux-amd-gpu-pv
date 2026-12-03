# Deployment kit: operator notes

The kit installs the patched gnome-remote-desktop 50.2 daemon and the hardware AVC helper for the user unit
`gnome-remote-desktop-headless.service` (RDP, port 3389) and switches between encoder modes with automatic
rollback. Everything is user-level; nothing needs root. The service is only ever changed through `gpupv-ctl`,
using one drop-in file that `gpupv-ctl rollback` removes again.

In the examples, `<build dir>` is the meson build directory of the patched daemon (`build_dir=` in the last
line of `scripts/build-grd.sh`) and `<helper dir>` the helper directory (`helper_dir=` of
`scripts/build-helper.sh`, with a filled-in `helper-ns.conf`).

| File | Purpose |
|---|---|
| `install.sh` | Idempotent. Copies the build to `~/.local/lib/gpupv/<version>/`, switches `current` atomically, installs `gpupv-ctl` and `gpupv-auto-rollback.service`. Restarts nothing. |
| `gpupv-ctl` | `status`, `avc444`, `avc420`, `software`, `rollback`, `logs`, `help`. Advanced: `test-rollback`, `install-units`, `probe [port]`; `port-check` is used internally. |
| `gpupv-preflight` | `ExecStartPre=` of the drop-in. It lives inside the snapshot. |
| `apparmor/gpupv-helper` | optional AppArmor profile for `helper-ns.sh`. Not needed with `helper-bwrap.sh`. |
| `tests/` | test suite against `gpupv-test-*` units on port 3393 (see section 6), `guard-selftest.sh` |

How the kit was brought onto the reference machine (including an early test-suite incident and the guards it
led to) is recorded in [`benchmarks/engineering/deploy-history.md`](../benchmarks/engineering/deploy-history.md).

## 0. Helper wrapper and the AppArmor user-namespace restriction

The helper must see AMD's `libamdenc64.so` next to the D3D12 user-mode driver `amdxc64.so`. The wrappers
bind-mount `AMD_SO_DIR` (from `helper-ns.conf`) **over** the driver-store directory, which hides everything
that was there, so **`AMD_SO_DIR` must contain both `amdxc64.so` and `libamdenc64.so`**; otherwise every
session silently falls back to x264. The wrappers, `install.sh`, `gpupv-ctl` and the preflight check both
files. If `AMD_SO_DIR` is the driver-store directory itself (the encoder library was copied there), no bind
mount is made.

The bind mount needs a user + mount namespace. Ubuntu 26.04 sets `kernel.apparmor_restrict_unprivileged_userns=1`:

- **`helper-ns.sh` (`unshare -Urm`) is denied under `systemd --user`,** i.e. where the daemon runs. The kernel
  logs `apparmor="DENIED" ... profile="unprivileged_userns" comm="unshare"`. It works only in interactive
  shells whose AppArmor label permits user namespaces, or with `apparmor/gpupv-helper` installed (root).
- **`helper-bwrap.sh` (bubblewrap) works under `systemd --user`** without root, through Ubuntu's stock
  `bwrap-userns-restrict` profile. The process tree is daemon → bwrap → grd-vaenc-next; the helper sets
  `PR_SET_PDEATHSIG` itself, so it dies when the daemon kills bwrap.

How the kit chooses a wrapper:

- `install.sh` copies every wrapper present in the helper dir. Each must honour `NEXT_HELPER_BIN` (used for the
  no-op test below).
- `gpupv-ctl avc444|avc420` runs each wrapper, bwrap first, as a **transient user unit** with a no-op helper
  (`systemd-run --user --wait -E NEXT_HELPER_BIN=/bin/true <wrapper>`), i.e. in the daemon's context.
- The first wrapper that works is written to `encoder.conf` (`GRD_AVC_HW_HELPER`, `GPUPV_WRAPPER`).
- If no wrapper works, the hardware modes are refused with exit 3 and nothing is changed.
- The preflight re-tests the configured wrapper on every start. It only warns, because the daemon falls back
  to x264 per session anyway.
- `gpupv-ctl status` shows the wrapper and the helper's parent (`parent bwrap pid N`); the helper's RSS and fd
  count are read from the real `grd-vaenc-next` process below the daemon.

## 1. Install and upgrade (no service impact; idempotent)

```
deploy/install.sh <build dir> <helper dir>
~/.local/bin/gpupv-ctl status          # first install: "Configured mode: stock (RFX, original service)"
```

What `install.sh` does:

- **Checks the inputs.** Daemon and helper must be executable; `helper-ns.conf` must set `AMD_SO_DIR` and
  `DRIVER_STORE_DIR`, and `AMD_SO_DIR` must contain `amdxc64.so` and `libamdenc64.so` (section 0); every
  wrapper must honour `NEXT_HELPER_BIN`.
- **Computes a content hash** over the daemon, helper, wrappers, conf, preflight, shader, `.ptx` files and
  `grd.conf`. If an installed version has the same hash, it is reused (no new snapshot; `current` points to
  it; `gpupv-ctl` and the units are refreshed only if changed). Running it twice is harmless.
- **Otherwise builds a new snapshot** in `.staging-<v>`: `bin/` (daemon), `helper/` (`grd-vaenc-next`,
  wrappers, a generated `helper-ns.conf` that references the AMD libraries by path; they are never copied),
  `libexec/gpupv-preflight`, `share/gnome-remote-desktop/` (shader, CUDA `.ptx` files, `grd.conf`, in
  meson-install layout), `share/ref/` (the gschema for the key comparison).
- **Verifies the staged copy:** `ldd` resolves everything and nothing from `$HOME`; `--version` and `--help`
  work; the binary contains `GRD_AVC_HW_HELPER`; its GSettings keys equal the system schema.
- **Writes a MANIFEST** (version, content hash, wrappers, compiled-in data directory, relocation support, SHA-256 sums).
- **Swaps the version in:** files read-only, staging dir renamed to `<version>`, `current` swapped by rename,
  the old target kept as `previous`. The 4 newest versions are kept.
- **Uses the packaged shader and CUDA data.** For a build that supports data relocation, `gpupv-ctl`
  sets `GPUPV_GRD_DATA_DIR` to `~/.local/lib/gpupv/current/share/gnome-remote-desktop` in its service
  environment. The daemon uses the original Meson paths when no absolute override is present.
  For legacy builds the installer still links a missing compiled-in data path under `$HOME` to
  the snapshot. It preserves existing directories and foreign symlinks.
- **Installs `~/.local/bin/gpupv-ctl`** (atomic replace) and `gpupv-auto-rollback.service`.

A daemon built against a sysroot of extracted `-dev` packages carries an unused RUNPATH into that sysroot;
install.sh prints a note and verifies that all libraries resolve to system paths.

**Upgrade.** Run `install.sh` with the new build and helper dirs, then `gpupv-ctl <mode>`: a running daemon
keeps its binary until then; gpupv-ctl sees the changed `GPUPV_SNAPSHOT` (or wrapper) in the generated config
and restarts. **Return to an older snapshot:** `install.sh --list`, `install.sh --activate <version>`, then
`gpupv-ctl <mode>`.

### Portable archive staging

Use Python 3.14 from Ubuntu 26.04 and a snapshot built with runtime data relocation.

```bash
deploy/gpupv-install pack "$HOME/.local/lib/gpupv/current" 1.1-test gpupv-1.1-test.tar.zst
deploy/gpupv-install verify gpupv-1.1-test.tar.zst
deploy/gpupv-install stage gpupv-1.1-test.tar.zst ./gpupv-staged
```

The archive contains the snapshot payload, controller, unit templates and
the staging script. Its versioned manifest lists every payload file by
SHA-256. The verifier checks integrity against the manifest. Obtain an
archive from a source you trust. Proprietary GPU files, local driver paths
and host configuration stay on the source machine.

Staging writes the verified files under the new directory you name.
Archive-to-service installation, upgrade with rollback, uninstall, and
acceptance on a second VM are still pending. Use the source installer above
for current service deployment.

## 2. Switching modes (first deployment)

Run it **from SSH**, or accept that your own RDP session drops for a few seconds (gpupv-ctl keeps running and
logs to `~/.local/state/gpupv/history.log`). The desktop session is never restarted.

1. `gpupv-ctl avc444`
   - Takes a lock (a parallel switch exits with code 4).
   - Checks prerequisites, changing nothing yet: snapshot, daemon `--version`, preflight, helper binary, both
     AMD libraries, `/dev/dxg` rw, `renderD128` rw, and the wrapper choice (section 0). Expect
     `using wrapper helper-bwrap.sh`.
   - Saves the previous config, writes `encoder.conf` and the drop-in atomically, runs daemon-reload and
     reset-failed, then restarts **only** the grd unit.
   - **Health check:** unit active; stable for 10 s with an unchanged main PID and restart count; port 3389
     listening and owned by the unit's process; the process is the snapshot daemon; an unauthenticated RDP
     probe gets a valid response (TPKT + X.224 CR with RDP_NEG_REQ, expects CC + RDP_NEG_RSP, completes a TLS
     handshake and closes before CredSSP; no user name, no credentials); no fatal lines in the journal.
   - If the check fails, it restores the previous config (also "stock") and re-checks; if that also fails it
     falls back to stock.
   - Exit codes: 0 ok, 1 usage, 2 no user manager, 3 prerequisites (nothing changed), 4 busy, 5 failed and
     previous restored, 6 stock fallback, 7 service down.
2. `gpupv-ctl status`. Expect `custom snapshot <v> ... mode avc444`, `Helper wrapper: helper-bwrap.sh`, and
   `Encoder in use: no active RDP session ...`.
3. Connect a client and work a little.
4. `gpupv-ctl status` again. Expect `Encoder in use: hardware AVC444v2 via helper pid N` and
   `Helper: pid N, RSS .., open fds .., parent bwrap pid M`. If it says `x264 software FALLBACK`, check
   `Last encoder event` and `gpupv-ctl logs`.
5. Optionally exercise the modes, reconnecting the client and checking `status` after each:
   ```
   gpupv-ctl avc420      # hardware AVC420 via helper
   gpupv-ctl software    # x264, no helper
   gpupv-ctl software    # "Already in mode software ... not restarted"
   gpupv-ctl rollback    # stock, drop-in removed, 50-no-d3d12.conf untouched
   gpupv-ctl avc444
   ```
6. Optionally prove the auto-rollback: `gpupv-ctl test-rollback`.
   - It puts `GPUPV_TEST_FAIL_PREFLIGHT=1` into `encoder.conf` and restarts; the preflight then fails on every
     start.
   - systemd retries every 3 s. The 5th start is refused (`start-limit-hit`), and only then does
     `OnFailure=gpupv-auto-rollback.service` fire. It removes the drop-in and starts the stock daemon.
   - Expect `auto-rollback worked after ~15 s`; `status` then shows stock and `Last auto-rollback: ... OK`.
   - `gpupv-ctl avc444` restores the hardware mode.
7. Optional reboot test. With avc444 configured, the unit comes up custom. During the first 5 min of uptime
   the post-start port check waits up to 180 s (see below).

### The drop-in written for the unit

`~/.config/systemd/user/gnome-remote-desktop-headless.service.d/60-gpupv.conf` (reference copy:
`units/60-gpupv.conf`; `/home/<user>` stands for `$HOME`):

```
[Unit]
StartLimitIntervalSec=1200
StartLimitBurst=4
OnFailure=gpupv-auto-rollback.service
[Service]
EnvironmentFile=/home/<user>/.config/gpupv/encoder.conf
ExecStartPre=/home/<user>/.local/lib/gpupv/current/libexec/gpupv-preflight
ExecStart=
ExecStart=/home/<user>/.local/lib/gpupv/current/bin/gnome-remote-desktop-daemon --headless
ExecStartPost=/home/<user>/.local/bin/gpupv-ctl port-check 3389 60
RestartSec=3
RestartMode=direct
TimeoutStartSec=240
```

`encoder.conf` for avc444 (generated; do not edit):

```
GPUPV_MODE=avc444
GPUPV_SNAPSHOT=<v>
GPUPV_PORT=3389
GPUPV_WRAPPER=helper-bwrap.sh
GRD_AVC_HW_HELPER=/home/<user>/.local/lib/gpupv/current/helper/helper-bwrap.sh
GRD_AVC_HW_REF_SCHEME=2
```

- avc420 instead sets `GRD_AVC_HW_AVC420=1`; software sets no `GRD_AVC_HW_*`.
- `50-no-d3d12.conf` (part of the guest desktop configuration, `guest/desktop-gpu/`) keeps unsetting
  `GALLIUM_DRIVER` etc. for the daemon; this also applies to `EnvironmentFile=` variables (verified on a test
  unit).

### Self-healing: systemd semantics (verified on systemd 259 with test units)

- **`Restart=on-failure` (stock) applies to every failure:** a crash, a failing ExecStartPre (including
  203/EXEC when the snapshot is deleted), a failing ExecStartPost port check, and a start timeout (Type=dbus
  name never acquired).
- **`RestartMode=direct` is required.** With the default `RestartMode=normal`, every crash passes through
  `failed` and OnFailure fires on the **first** crash (observed). `direct` keeps the unit in
  `activating (auto-restart)`, so OnFailure fires only on `start-limit-hit`.
- **The start limit counts manual starts too,** so gpupv-ctl runs `reset-failed` before every restart.
- **Post-start port check.** grd opens 3389 only once mutter's D-Bus services exist.
  - On interactive switches the shell is already up, so a 60 s wait detects a hung daemon quickly.
  - After boot the headless shell may still be starting. While system uptime is below 300 s, the wait is
    raised to 180 s, so a slow boot does not trigger a needless rollback to stock.
  - `TimeoutStartSec=240` covers ExecStartPost and stays above 180 s.
  - `StartLimitIntervalSec=1200` is above 5 × (240 + 3) s, so even starts that all time out still hit the
    limit, which is what triggers the rollback.
  - The reasoning is in a comment above `cmd_port_check` in `gpupv-ctl`.
- **What `gpupv-auto-rollback.service` does.** It is a oneshot. It takes gpupv-ctl's lock and skips if the unit
  is active again (an OnFailure fired during a failed switch waits, then sees the restored unit). It also skips
  while the user manager is stopping. Otherwise it removes the drop-in, runs daemon-reload and reset-failed,
  restarts, and waits for the port.
- **If gpupv-ctl is missing or broken,** an inline `/bin/sh` fallback does the same with plain systemctl. It
  does not use the snapshot.

## 3. Rollback (copy-paste over SSH)

```
~/.local/bin/gpupv-ctl status
~/.local/bin/gpupv-ctl avc420      # hardware AVC420 instead of AVC444
~/.local/bin/gpupv-ctl software    # custom daemon, software x264, no GPU
~/.local/bin/gpupv-ctl rollback    # original stock service (always safe)
```

- `rollback` needs nothing from `~/.local/lib/gpupv`. It works while the daemon crash-loops and when the
  snapshot is deleted.
- Over SSH it sets `XDG_RUNTIME_DIR` and the bus address itself.
- `~/.local/bin` must be on `PATH` for non-interactive SSH shells, or call it with its full path (see the
  `~/.bashrc` row in section 4).

Last resort, if gpupv-ctl is gone:

```
rm ~/.config/systemd/user/gnome-remote-desktop-headless.service.d/60-gpupv.conf && systemctl --user daemon-reload && systemctl --user restart gnome-remote-desktop-headless.service
```

Never remove `50-no-d3d12.conf`. See also [`docs/rollback.md`](../docs/rollback.md).

## 4. Every file the kit creates

| Path | When |
|---|---|
| `~/.local/bin/gpupv-ctl` | install.sh |
| `~/.local/lib/gpupv/<version>/` (bin, helper, libexec, share, MANIFEST), `current`, `previous` | install.sh |
| `<compiled-in GRD_DATA_DIR>` → `~/.local/lib/gpupv/current/share/gnome-remote-desktop` (legacy symlink) | install.sh, for builds without runtime relocation when that path is missing and lies under `$HOME` |
| `~/.config/systemd/user/gpupv-auto-rollback.service` | install.sh / first mode switch |
| `~/.config/gpupv/encoder.conf` | first mode switch |
| `~/.config/systemd/user/gnome-remote-desktop-headless.service.d/60-gpupv.conf` | only while a custom mode is active; removed by rollback |
| `~/.local/state/gpupv/history.log`, `switch.lock`, `switch.lock.pid`, `prev/`, `rolled-back/` | gpupv-ctl |
| transient units `gpupv-prereq-<pid>-<wrapper>.service` | during prerequisite checks; auto-collected |
| `/etc/apparmor.d/gpupv-helper` | only if root installs it (not needed with bwrap) |

Not created by the kit: `~/.bashrc` lines that put `~/.local/bin` on `PATH` for non-interactive SSH shells
(inserted before Ubuntu's "If not running interactively" return). On the reference machine they were added by
hand, with a backup of the previous `~/.bashrc`.

## 5. Fragile points

- **The wrapper must honour `NEXT_HELPER_BIN`,** or the no-op test would run the real helper without fds;
  install.sh refuses such a wrapper.
- **`AMD_SO_DIR` must hold both AMD libraries** (section 0).
- **bwrap after updates.** bwrap's user-namespace allowance comes from the stock `bwrap-userns-restrict`
  AppArmor profile. If a package update changes it, the hardware modes are refused at the next switch; the
  preflight only warns on restarts, and sessions fall back to x264.
- **Port check at boot.** If the headless gnome-shell needs more than 180 s, or RDP is disabled in GSettings,
  the custom unit rolls back to stock after 4 failed starts. That is safe; `status` and `logs` show it.
- **Detecting "encoder in use"** relies on the helper process (comm `grd-vaenc-next` below the daemon), TCP
  connections and grd log texts. Recycle counts come only from "AVC encode session closed" summaries.
- **The inline-fallback rollback does not write `history.log`.**
- **No `status --json`.**

## 6. Validation evidence

### Test suite: `tests/run-suite.sh` (port 3393, test units only, about 10 min)

Inputs: `GPUPV_TEST_BUILD` (grd build dir) and `GPUPV_TEST_HELPER` (helper dir with `helper-ns.conf`); see
`deploy/README.md`. Test units:

- `gpupv-test-grd.service` is Type=dbus with a BusName, like the real unit. It runs a mock daemon with
  switchable behaviours. Its mock `helper-bwrap.sh` runs **real bubblewrap** around a fake helper, so the
  process tree is daemon → bwrap → grd-vaenc-next. Its drop-in dir has a copy of `50-no-d3d12.conf`.
- `gpupv-test-real.service` runs the **real** stock daemon and a **real** snapshot built by `install.sh` from
  the given build and helper dirs, including the real `helper-bwrap.sh`. Both are isolated: private bus with a
  fake mutter, private XDG dirs, keyfile GSettings, random throw-away credentials.

The suite refuses production targets twice: `gpupv-ctl` with `GPUPV_REQUIRE_TEST=1` and the suite's own
`assert_test_target` (details in `deploy/README.md`). `tests/guard-selftest.sh` checks the gpupv-ctl guard
with stubbed `systemctl` (no unit is touched).

`run-suite.sh` writes its transcripts to `tests/transcripts/`. The transcripts of the reference run (exit
status 0) are not shipped, as they contain machine-specific journal lines, paths and host names; what each one
proved:

| Transcript | Proves |
|---|---|
| 00-setup, 00-target | test units created; resolved target printed (unit `gpupv-test-*`, port 3393, test drop-in dir, `GPUPV_REQUIRE_TEST=1`) |
| 01 | stock→avc444 with all health checks; the bwrap wrapper is chosen in the service context; drop-in and env contents; the daemon has no `GALLIUM_DRIVER` |
| 02 | avc444/avc420/software switches, idempotency, `--force`; bwrap broken → helper-ns.sh chosen; fixed → bwrap again |
| 03 | process tree daemon→bwrap→helper; status counts the helper alive with its own RSS/fds and `parent bwrap`; x264 fallback; logs |
| 04 | failed switch → previous custom mode restored (exit 5); failed switch → stock; concurrent switch rejected (exit 4) |
| 05 | isolated crash tolerated; crash loops (crash, hang without port, no bus name, immediate exit) → start-limit → auto-rollback; `test-rollback` |
| 06 | rollback with the snapshot deleted; restart with the snapshot deleted → auto-rollback; gpupv-ctl missing → inline fallback; manual rollback during a crash loop |
| 07 | `env -i`; no user manager (exit 2); colour only on a TTY; CLI errors; port-check boot window (short wait vs. extended wait) |
| 08 | real daemons: avc444 with the real `helper-bwrap.sh` passing the service-context test, the real snapshot passing all health checks (HYBRID/TLS 1.3 probe), software, avc420, rollback |
| 09 | install.sh: second run with identical inputs reuses the version; snapshot tree; MANIFEST; input errors |
| 10 | `GPUPV_DEV_DIR=/path/to/build-and-prefix deploy/tests/snapshot-selfcontained.sh /path/to/snapshot` hides the build and compiled-in data paths in a private mount namespace, checks runtime dependencies, and probes GRD on port 3393 in a private network namespace. The probe verifies RDP negotiation and TLS. |
| 11-teardown, 99-live-pid-check | all test units and dirs removed; the real unit's MainPID unchanged before and after the run |

Expected non-zero results in the transcripts: in 02 a deliberately broken bwrap wrapper; in 04 the deliberately
failed switches (exit 5) and the rejected concurrent switch (exit 4); in 07 the CLI error cases (exit 1/2) and
the port check on a port with no listener (exit 1); in 09 the bad build dir (exit 1).

### On the real unit (reference machine)

Sanitised excerpts are in [`benchmarks/engineering/deployment/`](../benchmarks/engineering/deployment/):

- All four modes were switched on the real unit, each passing the health check
  (`history-excerpt.txt`).
- `gpupv-ctl test-rollback` with the real bus name `org.gnome.RemoteDesktop.Headless`: four failed starts,
  start-limit hit, OnFailure; the stock daemon served port 3389 13–14 s after the provoked failure
  (`auto-rollback.txt`).
- Real client sessions at 2560×1440 used hardware AVC444v2 through the service-started helper
  (`real-client-sessions.txt`).
- The validation ran from a shell started with `env -i`, not from a real SSH login.

Not proven: boot timing (no reboot test was recorded) and the RDP probe against the production daemon itself
(it was proven against identical binaries on port 3393).
