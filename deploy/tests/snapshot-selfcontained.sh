#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# snapshot-selfcontained.sh [snapshot dir] : proves the snapshot does not need the development tree at run time
# (GPUPV_DEV_DIR, default ~/gpupv-bench, the reference machine's layout). Hides it behind an empty tmpfs in a private user+mount namespace, then runs ldd, --version and
# the GRD_DATA_DIR link (snapshot MANIFEST grd_data_dir=) inside the tmpfs, the daemon itself (isolate-grd.sh: private bus, fake mutter, private XDG dirs) on port 3393, probes it with
# gpupv-ctl's RDP probe and inspects /proc/<pid>/maps and fds. Kills only the processes it started.
set -u
SNAP=$(readlink -f "${1:-$HOME/.local/lib/gpupv/current}")
K=$(dirname "$(readlink -f "$0")")
if ss -Hltn "sport = :3393" | grep -q .; then echo "port 3393 is busy (stop the gpupv-test-* units first)" >&2; exit 1; fi
W=$(mktemp -d "${TMPDIR:-/tmp}/gpss.XXXX")   # short path: unix sockets
DEV=${GPUPV_DEV_DIR:-$HOME/gpupv-bench}   # development tree the snapshot must not need (hidden below)
[ -d "$DEV" ] || { echo "GPUPV_DEV_DIR $DEV does not exist" >&2; exit 1; }
cp "$K/isolate-grd.sh" "$K/mock-mutter.py" "$K/../gpupv-ctl" "$W/"
cat > "$W/inner.sh" <<IN
#!/bin/bash
D=$SNAP/bin/gnome-remote-desktop-daemon
mount -t tmpfs none $DEV || exit 1
echo "$DEV hidden: \$(ls -A $DEV | wc -l) entries visible"
DDIR=\$(sed -n 's/^grd_data_dir=//p' $SNAP/MANIFEST)
if [ -n "\$DDIR" ]; then
  case \$DDIR in $DEV/*) mkdir -p "\$(dirname "\$DDIR")"; ln -s $SNAP/share/gnome-remote-desktop "\$DDIR";; esac
  echo "compiled-in GRD_DATA_DIR \$DDIR (in binary: \$(grep -c "\$DDIR" \$D 2>/dev/null; strings $SNAP/bin/gnome-remote-desktop-daemon | grep -c "^\$DDIR/shaders\\\$") x shader dir)"
  echo "  -> \$(readlink "\$DDIR")   (link created inside the tmpfs exactly as install.sh creates it)"
  for f in shaders/grd-avc-dual-view_opt.spv grd-cuda-avc-utils_30.ptx grd-cuda-damage-utils_30.ptx grd.conf; do
    printf '  %-36s -> %s  same as stock /usr/share copy: %s\n' "\$f" "\$(readlink -f "\$DDIR/\$f")" "\$(cmp -s "\$DDIR/\$f" /usr/share/gnome-remote-desktop/\$f && echo yes || echo NO)"
  done
fi
echo "ldd: \$(ldd \$D | grep -c '$HOME') libs from \\\$HOME, \$(ldd \$D | grep -c 'not found') not found"
echo "--version: \$(\$D --version)"
GPUPV_ISO_DIR=$W/iso $W/isolate-grd.sh \$D --headless --rdp-port 3393 > $W/daemon.log 2>&1 &
R=\$!
for i in \$(seq 20); do sleep 0.5; P=\$(pgrep -f "^\$D" | head -1); [ -n "\$P" ] && ss -Hltn 'sport = :3393' | grep -q . && break; done
echo "daemon pid \$P (\$(readlink /proc/\$P/exe))"; ss -Hltnp 'sport = :3393'
echo "maps under $DEV: \$(grep -c "$DEV" /proc/\$P/maps)   open fds under $DEV: \$(ls -l /proc/\$P/fd | grep -c "$DEV")"
echo "probe: \$($W/gpupv-ctl probe 3393)"
kill \$P; sleep 1; kill \$R 2>/dev/null; wait
IN
chmod +x "$W/inner.sh"
timeout 60 unshare -Urm "$W/inner.sh"; rc=$?
grep -E 'RDP server|Message' "$W/daemon.log" | head -5
rm -rf "$W"; exit $rc
