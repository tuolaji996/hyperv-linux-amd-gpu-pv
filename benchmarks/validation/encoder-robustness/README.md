# Encoder robustness: helper process group and shutdown accounting

Issue [#12](https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv/issues/12). Reference VM (RX 6900 XT, Mesa
26.0.8-1ubuntu0.3), isolated test daemon on port 3391 with a FreeRDP client, driven by
`tests/lib/gpu-suite.sh` (`gpu_exec` + `benchmarks/final/scripts/fpix.sh`). The production service was not
touched (its main PID was the same before and after every run).

## Forking helper (fault F6a2)

`HELPER=tests/fault/h_sleep_fork.sh` never becomes ready and sleeps in a **child** process. The daemon times
out its initialization twice (10 s and 20 s back-off), then the session ends.

| Daemon | Helper starts | Descendants alive 3 s after the daemon exited | Record |
|---|---:|---|---|
| encoder series 0001-0016 (v1.0.0-rc.1) | 2 | 2 (`sleep`, re-parented to the user manager) | [fork-old/](fork-old/) |
| with the process-group patch (now 0018) | 2 | none | [fork-new/](fork-new/) |

The patched daemon was built with the process-group patch directly on 0016 (before the runtime data
directory patch 0017 existed); 0018 touches only `grd-avc-hw-helper.c` and applies unchanged on top of 0017.
Both daemons exited 7 ms after the final SIGTERM. Session statistics for the patched run: 2 helper starts,
2 init failures, 0 other failures (`fork-new/helper-events.log`).

## Service stop counted as a failure

The production journal of 2026-11-29 shows the race: `Stopping gnome-remote-desktop-headless.service` at
03:15:56.909, then 32 ms later `Hardware AVC helper (pid …) failed during encoding after 1075 pictures
(connection lost, main view)` and `1 other failures` in the session statistics. With systemd's default
`KillMode=control-group` the helper receives SIGTERM at the same time as the daemon. Other stops on the same
day did not hit the race.

The drop-in written by `gpupv-ctl` now sets `KillMode=mixed`: SIGTERM goes to the daemon only, which ends the
helper itself; anything left afterwards gets SIGKILL. Checked on the reference VM with two transient user
units whose main process stops its child on SIGTERM: with `control-group` the child received SIGTERM
directly, with `mixed` it did not. **Not yet verified on the production unit**: it takes effect after the next
`gpupv-ctl <mode>` switch rewrites the drop-in, and needs a session that is encoding during a stop.

## Already in place (no change)

- Retry back-off: 10, 20, 40, 80 s between helper starts after failures, hardware encoding disabled for the
  session after 5 failures without a healthy helper in between; the counter resets once a helper encoded
  enough pictures or was retired by recycling (`hw_helper_count_failure`, `hw_helper_note_healthy`).
- The helper client is a separate unit (`src/grd-avc-hw-helper.c`); the x264 session owns it as fallback.
