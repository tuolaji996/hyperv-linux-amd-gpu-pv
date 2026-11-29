#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# setup-test-env.sh <state dir>
#   Creates the test units gpupv-test-grd.service (mock daemons, Type=dbus like the live unit) and
#   gpupv-test-real.service (REAL stock daemon / REAL custom snapshot, isolated by isolate-grd.sh, Type=simple),
#   both on port 3393, plus a mock snapshot library. Never touches the live unit.
#   Then: source <state dir>/env-mock (or env-real) and run gpupv-ctl against the test unit.
# teardown: setup-test-env.sh --teardown <state dir>
set -euo pipefail
UD=$HOME/.config/systemd/user
ISO=${GPUPV_TEST_ISO_DIR:-/tmp/gpupv-iso-$(id -u)}   # isolated daemon state (gpupv-test-real.service)
K=$(dirname "$(readlink -f "$0")")
if [ "${1:-}" = --teardown ]; then
  T=${2:?state dir}
  for u in gpupv-test-grd.service gpupv-test-real.service gpupv-test-auto-rollback.service gpupv-test-real-auto-rollback.service; do
    systemctl --user stop "$u" 2>/dev/null || true
    systemctl --user reset-failed "$u" 2>/dev/null || true
    rm -rf "${UD:?}/$u" "${UD:?}/$u.d"
  done
  systemctl --user daemon-reload
  chmod -R u+w "$T" 2>/dev/null || true; rm -rf "${T:?}" "${ISO:?}"
  echo "teardown done"; exit 0
fi
T=$(readlink -f "${1:?state dir}")
: "${GPUPV_TEST_BUILD:?set GPUPV_TEST_BUILD}" "${GPUPV_TEST_HELPER:?set GPUPV_TEST_HELPER}"
# AMD library dir for the mock snapshot's helper-ns.conf (the prerequisite check looks for libamdenc64.so there):
# GPUPV_TEST_AMD_SO_DIR, default AMD_SO_DIR from the real helper dir's helper-ns.conf.
AMD_TEST_DIR=${GPUPV_TEST_AMD_SO_DIR:-$(sed -n 's/^AMD_SO_DIR=//p' "$GPUPV_TEST_HELPER/helper-ns.conf" 2>/dev/null | tail -n 1)}
[ -n "$AMD_TEST_DIR" ] || { echo "setup-test-env.sh: set GPUPV_TEST_AMD_SO_DIR" >&2; exit 1; }
mkdir -p "$T"/{conf,state,stock,lib}
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=gpupv-mock -keyout "$T/key.pem" -out "$T/cert.pem" >/dev/null 2>&1
echo healthy > "$T/behaviour"
install -m 755 "$K/mock-grd.py" "$T/stock/gnome-remote-desktop-daemon"

# mock snapshot "mock-1": mock daemon, fake helper script named grd-vaenc-next, real preflight
M=$T/lib/mock-1; mkdir -p "$M"/{bin,helper,libexec}
install -m 755 "$K/mock-grd.py" "$M/bin/gnome-remote-desktop-daemon"
printf '#!/bin/sh\n# fake helper (comm = grd-vaenc-next)\nwhile :; do sleep 1; done\n' > "$M/helper/grd-vaenc-next"
chmod 755 "$M/helper/grd-vaenc-next"
printf '#!/bin/sh\n# mock helper wrapper (honours NEXT_HELPER_BIN like the real one, no namespace)\nd=$(dirname "$(readlink -f "$0")")\nexec "${NEXT_HELPER_BIN:-$d/grd-vaenc-next}" "$@"\n' > "$M/helper/helper-ns.sh"
chmod 755 "$M/helper/helper-ns.sh"
printf 'AMD_SO_DIR=%s\nDRIVER_STORE_DIR=/nonexistent\n' "$AMD_TEST_DIR" > "$M/helper/helper-ns.conf"
install -m 755 "$K/../gpupv-preflight" "$M/libexec/gpupv-preflight"
# mock bwrap wrapper: REAL bubblewrap (namespace + bind mount + --die-with-parent) around the fake helper, so the
# process tree is daemon -> bwrap -> grd-vaenc-next as with helper-bwrap.sh; "$T/bwrap-broken" makes it fail
cat > "$M/helper/helper-bwrap.sh" <<EOF
#!/bin/sh
# mock helper-bwrap.sh (honours NEXT_HELPER_BIN like the real one)
[ -e "$T/bwrap-broken" ] && { echo "mock helper-bwrap.sh: broken on purpose" >&2; exit 1; }
d=\$(dirname "\$(readlink -f "\$0")")
exec bwrap --dev-bind / / --bind "\$d" "\$d" --die-with-parent -- "\${NEXT_HELPER_BIN:-\$d/grd-vaenc-next}" "\$@"
EOF
chmod 755 "$M/helper/helper-bwrap.sh"
echo "version=mock-1" > "$M/MANIFEST"
ln -sfn mock-1 "$T/lib/current"

# real snapshot (for gpupv-test-real.service), made by the kit's install.sh from the real build and helper dirs
GPUPV_LIB_DIR=$T/libreal GPUPV_BIN_DIR=$T/bin GPUPV_NO_UNITS=1 GPUPV_DATA_LINK=0 \
  "$K/../install.sh" "${GPUPV_TEST_BUILD:?set GPUPV_TEST_BUILD}" "${GPUPV_TEST_HELPER:?set GPUPV_TEST_HELPER}" | sed 's/^/  /'
install -m 755 "$K/isolate-grd.sh" "$T/isolate-grd.sh"; install -m 644 "$K/mock-mutter.py" "$T/mock-mutter.py"

cat > "$UD/gpupv-test-grd.service" <<EOF
# TEST ONLY (gpupv deploy kit). Mimics gnome-remote-desktop-headless.service with mock daemons on port 3393.
[Unit]
Description=gpupv TEST mimic of gnome-remote-desktop-headless (mock, port 3393)

[Service]
Type=dbus
BusName=org.gpupv.TestGrd
Environment=GALLIUM_DRIVER=d3d12 LIBVA_DRIVER_NAME=d3d12
Environment=GPUPV_MOCK_CERT=$T/cert.pem GPUPV_MOCK_KEY=$T/key.pem GPUPV_MOCK_BEHAVIOUR=$T/behaviour GPUPV_MOCK_HELPER_FAIL=$T/helper-fail
ExecStart=$T/stock/gnome-remote-desktop-daemon --role stock --headless --rdp-port 3393
Restart=on-failure
EOF
mkdir -p "$UD/gpupv-test-grd.service.d"
cat > "$UD/gpupv-test-grd.service.d/50-no-d3d12.conf" <<'EOF'
# foreign drop-in (copy of the live 50-no-d3d12.conf): must survive every gpupv-ctl operation
[Service]
UnsetEnvironment=GALLIUM_DRIVER GSK_RENDERER LIBVA_DRIVER_NAME MESA_LOADER_DRIVER_OVERRIDE
EOF

cat > "$UD/gpupv-test-real.service" <<EOF
# TEST ONLY (gpupv deploy kit). REAL stock gnome-remote-desktop daemon, isolated (private bus, private XDG
# dirs, keyfile GSettings, fake mutter), port 3393. Type=simple: no name on the user's session bus.
[Unit]
Description=gpupv TEST real stock daemon, isolated (port 3393)

[Service]
Type=simple
Environment=GPUPV_ISO_DIR=$ISO
ExecStart=$T/isolate-grd.sh /usr/libexec/gnome-remote-desktop-daemon --headless --rdp-port 3393
Restart=on-failure
EOF
mkdir -p "$UD/gpupv-test-real.service.d"
cp "$UD/gpupv-test-grd.service.d/50-no-d3d12.conf" "$UD/gpupv-test-real.service.d/"

common="GPUPV_PORT=3393 GPUPV_STATE_DIR=$T/state GPUPV_STABLE_SECS=5 GPUPV_RESTART_SEC=1 GPUPV_START_LIMIT_BURST=3 GPUPV_START_LIMIT_INTERVAL=60 GPUPV_UNIT_START_TIMEOUT=10 GPUPV_PORT_WAIT=8 GPUPV_START_TIMEOUT=30"
cat > "$T/env-mock" <<EOF
export GPUPV_UNIT=gpupv-test-grd.service GPUPV_DROPIN_DIR=$UD/gpupv-test-grd.service.d GPUPV_CONF_DIR=$T/conf GPUPV_LIB_DIR=$T/lib GPUPV_ROLLBACK_UNIT=gpupv-test-auto-rollback.service $common
export GPUPV_DAEMON_ARGS="--role custom --headless --rdp-port 3393"
EOF
cat > "$T/env-real" <<EOF
export GPUPV_UNIT=gpupv-test-real.service GPUPV_DROPIN_DIR=$UD/gpupv-test-real.service.d GPUPV_CONF_DIR=$T/confreal GPUPV_LIB_DIR=$T/libreal GPUPV_ROLLBACK_UNIT=gpupv-test-real-auto-rollback.service $common
export GPUPV_DAEMON_ARGS="--headless --rdp-port 3393" GPUPV_EXEC_PREFIX="$T/isolate-grd.sh"
EOF
systemctl --user daemon-reload
echo "test env ready in $T"
