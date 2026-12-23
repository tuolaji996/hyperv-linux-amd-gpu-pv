# Contributing

Thanks for your interest. This project is a technical preview. The most useful
contributions right now are **compatibility reports** from other hardware, and
bug reports with logs.

## Compatibility reports

The configuration has been demonstrated on one machine only (see
[docs/compatibility.md](docs/compatibility.md)). Reports from other GPUs, drivers,
Windows builds, guest distributions and RDP clients are welcome, **including
failures**. Open an issue with the *Compatibility report* template and fill in every
field you can: GPU, AMD driver version, Windows build, guest distribution and kernel,
Mesa version, gnome-remote-desktop version, RDP client, resolution, which encoder
was active, and what worked or failed.

Before you paste logs, remove user names, host names, IP addresses, e-mail
addresses and anything that identifies your machine or network.

## Bug reports

Use the *Bug report* template. Include `gpupv-ctl status` output and the relevant
`journalctl --user -u gnome-remote-desktop-headless.service` lines (sanitised).
Security problems do **not** belong in public issues; see [SECURITY.md](SECURITY.md).

## Code and documentation changes

1. Open an issue first for anything larger than a small fix, so we can agree on
   the approach.
2. Keep changes focused. Changes to gnome-remote-desktop belong in the patch
   series under `patches/` (`git format-patch` against the tag named in
   `patches/*/BASE`); keep the commit author of upstream work unchanged.
3. Shell scripts should pass `shellcheck`. CI also checks that both patch series
   still apply to the pinned upstream tag and produce the recorded tree.
4. Do not add binaries, proprietary libraries (AMD, Microsoft, WSL), credentials,
   certificates or personal data. See [NOTICE](NOTICE).
5. Do not overstate results. Every number in the documentation must trace to a
   file in `benchmarks/` or to a reproducible procedure.

### Developer Certificate of Origin

We recommend signing off your commits (`git commit -s`), which certifies the
[Developer Certificate of Origin 1.1](https://developercertificate.org/): that you
wrote the change or otherwise have the right to submit it under the licence of
the files it touches.

### Licence of contributions

Contributions follow the license of each file. Check [NOTICE](NOTICE) and
the file header before submitting changes. Preserve upstream credits and
license notices. Use `LicenseRef-MITNC-1.0` for new independent project files,
`GPL-2.0-only` for the Mirage-derived files and `GPL-2.0-or-later` for the
GNOME patches, encoder and associated GPL paths. Add an SPDX header where
the format supports comments. Keep MITNC material out of GPL derivatives.
Ask maintainers about unclear provenance before including third-party work.

### Request to contributors

Please avoid using Claude, Claude Code or other Anthropic services to
prepare, review or submit contributions. Please use another assistant
or work manually. This is a voluntary project preference. It adds no
condition to any license, including the GPL. Section 2(c) of
[MITNC-1.0](LICENSE) preserves independent users' choice of tools.

## Test isolation rule

Tests must **never** target a production installation. The project once had a
test suite whose initialisation failed and silently fell back to production
defaults; it restarted the live remote-desktop service. Since then:

- every test harness requires an explicit test mode (for example
  `GPUPV_REQUIRE_TEST=1`) and refuses to run without it;
- tests use their own systemd unit name, port and drop-in directory, and refuse
  the production unit, port 3389 and production configuration paths;
- a failed initialisation aborts the test; it never falls back to defaults.

New tests must follow the same rule and include a negative check that they refuse
a production target. Do not run tests on a machine whose remote desktop you rely
on unless you have read the test's guard code.

## Conduct

Be respectful and constructive. Assume good faith, keep discussions technical.
