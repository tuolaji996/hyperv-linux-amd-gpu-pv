# Deployment kit: engineering history (reference machine, 2026-11-29)

Historic record of how the deployment kit (`deploy/`) was brought onto the reference machine. It is kept
for transparency; the operator documentation is [`deploy/DEPLOY.md`](../../deploy/DEPLOY.md). Times are UTC.
Paths of the development tree are written as `<dev tree>`.

## 1. Incident: the first test-suite run changed the live unit

**What happened.** The first run of `deploy/tests/run-suite.sh` acted on the live unit
`gnome-remote-desktop-headless.service` instead of the test units, between 05:51:48Z and 05:52:37Z. The
record is the gpupv-ctl history log ([`deployment/history-excerpt.txt`](deployment/history-excerpt.txt),
lines up to 05:52:37Z):

| Time (UTC) | Action on the live unit |
|---|---|
| 05:51:49 | `software` (restart → custom daemon) |
| 05:52:02 | `software --force` (restart) |
| 05:52:23 | `rollback` (restart → stock) |
| 05:52:26 | `software` (restart → custom daemon) |

- `avc444`/`avc420` were refused by the prerequisite check, so nothing hardware-related ran.
- The connected RDP client was dropped.
- The suite then died on `kill -KILL 0`, which hit only its own process group.

**State left behind.** The live unit ran the custom daemon in software mode with the drop-in, `encoder.conf`
and auto-rollback in place. This state was superseded by the planned deployment of the final snapshots
(from 08:15:25Z in the same log).

**Root cause.**
1. In `install.sh`, `ls` on a non-matching glob returned 2 under `set -e -o pipefail`, so install.sh aborted
   without a message.
2. `setup-test-env.sh` therefore aborted, and `run-suite.sh` did not check its exit status.
3. `source env-mock` failed, so the `GPUPV_*` test variables were unset, and gpupv-ctl fell back to its
   production defaults.
4. A `kill -KILL "$(mainpid)"` received MainPID 0.

**Guards added afterwards** (all in the released kit):
- `gpupv-ctl`: with `GPUPV_REQUIRE_TEST=1`, which the suite exports first, it refuses to run unless the
  unit and the rollback unit are `gpupv-test-*`, the port is not 3389, the drop-in dir is a `gpupv-test-*.d`
  dir and not the live one, and the config, snapshot and state dirs are not (under) the production
  `~/.config/gpupv`, `~/.local/lib/gpupv`, `~/.local/state/gpupv` (checked against `$HOME` and the passwd
  home). The unit-name check was the first guard; the remaining checks were added in the release review,
  after it was noticed that an env file setting only the unit, port and drop-in dir would still have
  written the live `encoder.conf` and rollback unit. `deploy/tests/guard-selftest.sh` exercises every
  refusing case with stubbed `systemctl`.
- `run-suite.sh`, independently: `assert_test_target` runs before every gpupv-ctl call and aborts unless
  the unit and rollback unit are `gpupv-test-*`, the port is set and not 3389, the drop-in dir is set and not
  the live one, `GPUPV_CONF_DIR`/`GPUPV_LIB_DIR`/`GPUPV_STATE_DIR` are set and not (under) the production
  dirs, and `GPUPV_REQUIRE_TEST` is 1.
- A setup failure aborts the suite, and the resolved target is printed to `00-target.txt`.
- `mainpid` never yields a value ≤ 1.
- The suite uses the kit's own `deploy/gpupv-ctl`, never `~/.local/bin/gpupv-ctl`.
- The live MainPID is recorded read-only before and after the run (`99-live-pid-check.txt`); in the
  corrected run it was unchanged.
- `install.sh`: the glob is fixed, and an ERR trap reports any unexpected failure with its line number.

## 2. Choosing the helper wrapper

All encoder tests before the deployment ran in an interactive shell, where `unshare -Urm` (the original
`helper-ns.sh`) works. Under the systemd user manager, Ubuntu 26.04's
`kernel.apparmor_restrict_unprivileged_userns=1` denies it (`apparmor="DENIED" ... profile="unprivileged_userns"
comm="unshare"`). `helper-bwrap.sh` (bubblewrap, allowed by the stock `bwrap-userns-restrict` profile) was
written for the service context; gpupv-ctl therefore tests each wrapper in a transient user unit before it
selects one (see `deploy/DEPLOY.md`, section 0).

## 3. Compiled-in data directory on the reference machine

The deployed daemon was built with a prefix inside the development tree (`<dev tree>/prefix-next`), so its
compiled-in `GRD_DATA_DIR` was `<dev tree>/prefix-next/share/gnome-remote-desktop`, which did not exist.
`install.sh` created it as a symlink to `~/.local/lib/gpupv/current/share/gnome-remote-desktop` (the only
kit file inside the development tree). The Vulkan shader could not be force-loaded on this VM (grd builds its
Vulkan hwaccel only after EGL succeeds on the Wayland platform with a render-node device), so the link was
proven by resolution instead: `deploy/tests/snapshot-selfcontained.sh` hides the development tree behind a
tmpfs, recreates the link exactly as install.sh does, shows that the compiled-in shader and data paths resolve
into the snapshot, and starts the daemon. Builds made with `scripts/build-grd.sh --prefix DIR` do not need the
link as long as `DIR` stays in place.

## 4. Test-suite reference run

`run-suite.sh` (test units on port 3393 only, about 10 min) last ran on the reference machine on 2026-11-29
at about 06:05Z with exit status 0. The transcripts are not shipped (machine-specific journal lines, paths and
host names); `deploy/DEPLOY.md` section 6 lists what each transcript proved. That run predates the extended
test-mode guard of section 1; the extended guard was verified with `deploy/tests/guard-selftest.sh` only.

## 5. Live validation

Evidence excerpts (sanitised) are in [`deployment/`](deployment/): the complete gpupv-ctl history log, the
live auto-rollback test and three real client sessions at 2560×1440. Summary:

- All four modes (`avc444`, `avc420`, `software`, `rollback`) were switched on the live unit, each passing
  the health check (08:15:25Z–08:17:08Z).
- `gpupv-ctl test-rollback` at 08:17:09Z: four failed starts, then OnFailure; the stock daemon served port
  3389 at 08:17:23Z, 13–14 s after the provoked failure.
- The final encoder + clipboard snapshot was activated at 08:22:09Z.
- Validated from a shell started with `env -i` (no session environment), not from a real SSH login.
