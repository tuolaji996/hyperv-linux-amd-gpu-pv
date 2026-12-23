# scripts/ — build entry points

All scripts are non-interactive, never use sudo, never install outside the directory you give them and never
start, stop or reconfigure a service. They exit non-zero on failure.

Once their arguments are parsed, both build scripts end with one machine-readable line on stdout (paths are absolute
and never contain whitespace; such paths are refused):

```
RESULT build-grd status=ok build_dir=<meson build dir> prefix=<prefix>
RESULT build-grd status=fail exit=<code> build_dir=<dir, empty if not reached> prefix=<prefix>
RESULT build-helper status=ok helper_dir=<dir>
RESULT build-helper status=fail exit=<code> helper_dir=<dir>
```

```
scripts/make-sysroot.sh --out DIR
scripts/build-grd.sh --prefix DIR [--work DIR] [--src DIR] [--no-clipboard] [--native-audio | --no-native-audio] [--jobs N] [--sysroot DIR]
scripts/build-grd.sh --print-deps          # Ubuntu build dependencies (apt package names), one line
scripts/build-helper.sh --out DIR [--sysroot DIR] [--conf helper-ns.conf]
scripts/build-helper.sh --print-deps
```

## build-grd.sh

1. Clones `https://gitlab.gnome.org/GNOME/gnome-remote-desktop.git` at tag `50.2` into `--work`
   (default `./grd-work`), or uses `--src` (an existing clean clone), and checks that the tag resolves to
   `60423c896a54e3eacb65bd93167e91c1ce5e648c`.
2. Applies `patches/gnome-remote-desktop/series` with `git am` and verifies the resulting tree hash
   (`e337fc5f…`), then applies the clipboard series (`b7dc2e3d…`) unless `--no-clipboard` is set.
   Every build applies `patches/logon/series` for headless credential sign-in and verifies
   the matching result tree from `patches/logon/BASE`.
   The [native RDP playback patch](../docs/validation/rdp-audio.md) is enabled by default.
   Use `--no-native-audio` to skip it. Explicit `--native-audio` remains supported.
   Both combinations have separate pinned trees in `patches/audio/BASE`.
3. Configures with the reference options (`-Dbuildtype=debugoptimized -Drdp=true -Dx264=enabled -Dvnc=false
   -Dsystemd=false -Dman=false -Dtests=false`, all install dirs under `--prefix`), builds, `meson install`s into
   `--prefix`, checks `ldd`, `--version` and the presence of the helper client.
4. Prints the meson build directory — that is the `<grd build dir>` argument of `deploy/install.sh` (also
   `build_dir=` in the `RESULT` line).

Exit codes: 0 ok, 1 usage, 2 dependency/checkout problem, 3 patch did not apply or tree mismatch,
4 configure/build/install failed.

`scripts/make-sysroot.sh --out DIR` resolves both builders' package lists against
Ubuntu's configured APT indexes. It extracts the packages into a new directory
and writes resolved package versions to `DIR/.gpupv-sysroot`. The builders take
`--sysroot DIR` and use the guest's runtime libraries at launch. Enable Ubuntu
universe and multiverse in the package indexes. The sysroot includes
`libfdk-aac-dev` from multiverse, which has its own licence terms.

```sh
scripts/make-sysroot.sh --out "$HOME/gpupv-sysroot"
scripts/build-grd.sh --prefix "$HOME/gpupv-grd" --sysroot "$HOME/gpupv-sysroot"
scripts/build-helper.sh --out "$HOME/gpupv-helper" --sysroot "$HOME/gpupv-sysroot"
```

On a machine with the packages listed by `--print-deps` installed, leave
`--sysroot` out.

Verified (2026-11-29, in a scratch directory, with the reference sysroot): fresh clone, both series applied,
tree hashes matched, build and install succeeded, `GNOME Remote Desktop 50.2` reported; 71 compiler warnings,
the same count as the deployed build's log. The apt route passed in a clean
Ubuntu 26.04 container. See [build validation](../benchmarks/validation/build/README.md).

The compiled-in data directory of the result is `<prefix>/share/gnome-remote-desktop`; keep the prefix in
place (see `deploy/README.md`, "Portability").

## build-helper.sh

Wraps `encoder/helper/build.sh`. The output directory receives `grd-vaenc-next`, `grd-vaenc-next-testing`
(test hooks, never for production), `helper-bwrap.sh` and `helper-ns.sh`; with `--conf` also `helper-ns.conf`.
That directory is the `<helper dir>` argument of `deploy/install.sh` (also `helper_dir=` in the `RESULT` line).
Build dependencies: `build-essential gcc libva-dev`.

## Typical sequence

```
scripts/build-grd.sh --prefix "$HOME/.local/opt/grd-gpupv" --work "$HOME/src/grd-gpupv"
scripts/build-helper.sh --out "$HOME/.local/opt/grd-gpupv-helper" --conf my-helper-ns.conf
deploy/install.sh "<build_dir from the RESULT line of build-grd.sh>" "$HOME/.local/opt/grd-gpupv-helper"
~/.local/bin/gpupv-ctl status
```
