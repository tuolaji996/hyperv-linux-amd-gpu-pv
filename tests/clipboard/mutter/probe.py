# SPDX-License-Identifier: GPL-2.0-or-later
"""Exercise selection transfers and clipboard persistence via Mutter, without RDP."""

import base64
import json
import os
import sys
import time

from gi.repository import Gio, GLib

ROOT = "org.gnome.Mutter.RemoteDesktop"
SESSION = f"{ROOT}.Session"
ROOT_PATH = "/" + ROOT.replace(".", "/")
PROBE_MIME = "application/x-gpupv-clipboard-probe"
PNG = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a9xQAAAAASUVORK5CYII="
)
BUS = Gio.bus_get_sync(Gio.BusType.SESSION, None)


def proxy(path, interface):
    return Gio.DBusProxy.new_sync(
        BUS, Gio.DBusProxyFlags.DO_NOT_LOAD_PROPERTIES,
        None, ROOT, path, interface, None,
    )


def call(target, operation, signature="()", *values):
    return target.call_sync(
        operation, GLib.Variant(signature, values),
        Gio.DBusCallFlags.NONE, 2000, None,
    )


def transfer_fd(target, operation, signature, *values):
    result, fds = target.call_with_unix_fd_list_sync(
        operation, GLib.Variant(signature, values), Gio.DBusCallFlags.NONE,
        2000, None, None,
    )
    return fds.get(result.unpack()[0])


def session():
    path, = call(proxy(ROOT_PATH, ROOT), "CreateSession").unpack()
    current = proxy(path, SESSION)
    call(current, "Start")
    call(current, "EnableClipboard", "(a{sv})", {})
    return current


def offer(current, mimes):
    call(current, "SetSelection", "(a{sv})", {"mime-types": GLib.Variant("as", mimes)})


def spin_until(condition, seconds):
    context = GLib.MainContext.default()
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        while context.pending():
            context.iteration(False)
        if condition():
            return True
        time.sleep(0.01)
    return False


def read_pipe(fd, timeout):
    os.set_blocking(fd, False)
    chunks = []

    def read_available():
        try:
            chunk = os.read(fd, 65536)
        except BlockingIOError:
            return False
        if chunk:
            chunks.append(chunk)
        return not chunk

    try:
        if not spin_until(read_available, timeout):
            raise RuntimeError("Mutter did not finish the selection read")
        return b"".join(chunks)
    finally:
        os.close(fd)


def exercise_transfer(owner, receiver, action):
    serials = []
    acknowledgements = []
    start = time.monotonic()

    def on_signal(_proxy, _sender, signal, params):
        if signal != "SelectionTransfer":
            return
        mime, serial = params.unpack()
        if mime != PROBE_MIME:
            return
        serials.append(serial)
        if action == "failure":
            call(owner, "SelectionWriteDone", "(ub)", serial, False)
            acknowledgements.append(round(time.monotonic() - start, 3))

    subscription = owner.connect("g-signal", on_signal)
    try:
        offer(owner, [PROBE_MIME])
        fd = transfer_fd(receiver, "SelectionRead", "(s)", PROBE_MIME)
        payload = read_pipe(fd, 22)
        elapsed = round(time.monotonic() - start, 3)
        if not serials:
            raise RuntimeError("Mutter never requested the selection")
        if action == "failure" and not acknowledgements:
            raise RuntimeError("Mutter did not acknowledge the failure report")
        late_error = None
        if action == "delay":
            try:
                late_fd = transfer_fd(owner, "SelectionWrite", "(u)", serials[-1])
            except GLib.Error as error:
                late_error = error.message
            else:
                os.close(late_fd)
        print(json.dumps({
            "case": action, "read_seconds": elapsed, "bytes_received": len(payload),
            "failure_ack_seconds": acknowledgements[0] if acknowledgements else None,
            "late_write_error": late_error,
        }), flush=True)
    finally:
        owner.disconnect(subscription)


def exercise_persistence(owner, receiver):
    payloads = {"text/plain;charset=utf-8": b"gpupv", "image/png": PNG}
    delivered = []

    def on_signal(_proxy, _sender, signal, params):
        if signal != "SelectionTransfer":
            return
        mime, serial = params.unpack()
        if mime not in payloads:
            return
        fd = transfer_fd(owner, "SelectionWrite", "(u)", serial)
        with os.fdopen(fd, "wb") as output:
            output.write(payloads[mime])
        call(owner, "SelectionWriteDone", "(ub)", serial, True)
        delivered.append(mime)

    owner.connect("g-signal", on_signal)
    offer(owner, list(payloads))
    if not spin_until(lambda: delivered, 4):
        raise RuntimeError("Mutter did not request a format for persistence")
    # The transfer completes asynchronously in the compositor after the writer closes.
    spin_until(lambda: False, 0.5)
    call(owner, "Stop")
    spin_until(lambda: False, 0.5)
    saved = []
    for mime, expected in payloads.items():
        try:
            fd = transfer_fd(receiver, "SelectionRead", "(s)", mime)
        except GLib.Error:
            continue
        if read_pipe(fd, 3) == expected:
            saved.append(mime)
    print(json.dumps({"case": "owner-stop", "offered": list(payloads), "requested": delivered, "saved": saved}), flush=True)


if len(sys.argv) != 2:
    raise SystemExit("Use run.sh to start the probe in its private GNOME session.")
pid, = BUS.call_sync(
    "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
    "GetConnectionUnixProcessID", GLib.Variant("(s)", (ROOT,)), None,
    Gio.DBusCallFlags.NONE, 2000, None,
).unpack()
if pid != int(sys.argv[1]):
    raise SystemExit("Mutter did not belong to the private test compositor")

receiver = session()
owner = session()
try:
    exercise_transfer(owner, receiver, "delay")
    exercise_transfer(owner, receiver, "failure")
    exercise_persistence(owner, receiver)
finally:
    call(receiver, "Stop")
