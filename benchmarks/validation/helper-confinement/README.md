# Helper confinement baseline

The reference Ubuntu 26.04 guest ran the standalone hardware helper
for 120 AVC420 pictures through the default Bubblewrap wrapper. The
driver namespace and permissions were the existing user-level setup.
The trace followed only the processes descended from the standalone
test. It recorded file, network and ptrace syscalls.

```bash
python3 encoder/helper/tools/mkplan.py fixed 1 120 0 > "$plan"
strace -f -e trace=%file,%network,ptrace -o "$trace" \
  python3 encoder/helper/tests/helper_test.py 1920x1088 "$pairs" "$plan" \
    --helper "$GPUPV_HELPER_WRAPPER" --scheme 0 --pictures 1
```

The run encoded all 120 pictures without a timeout or encode error.
The helper opened the render node and `/dev/dxg`, read Mesa and the
Microsoft D3D12/DXCore runtime, and loaded the locally supplied AMD
user-mode and encode libraries from the mounted driver directory.
Keep the directory and path details local to the guest.

The AMD runtime attempted an abstract Unix datagram connection to
its developer service. The connection was refused and encoding
continued. The trace contains no successful network connection or
ptrace call from the helper. A prototype profile needs to verify that
a denied developer-service probe is equally harmless, and that
the inherited GRD control socket still works.

The existing namespace-wrapper profile passed parser-only validation
after substituting a sample attachment path.

```bash
sed 's|@HOME@|/home/test-user|g' deploy/apparmor/gpupv-helper > "$profile"
apparmor_parser --skip-kernel-load --skip-cache "$profile"
```

This profile only grants user namespace permission to the optional
wrapper. The trace and syntax check did not exercise confinement.
Test a separate helper transition in complain and enforce modes on a
disposable guest before shipping a new profile. Include startup,
watchdog recovery, recycling, fallback, and attempts to access home
files, create sockets and attach a debugger.
