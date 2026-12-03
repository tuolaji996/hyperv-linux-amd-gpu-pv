#!/usr/bin/python3 -I
# SPDX-License-Identifier: GPL-2.0-or-later
"""Clipboard test matrix. Run inside its own dbus-run-session:
     dbus-run-session -- python3 -I matrix.py <stock|fix> [group ...]
groups: text image html big robust (default: all)
Results: $CLIP_TEST_ROOT/results/<variant>/matrix.{json,md} plus raw logs.

Directions: s2c = Linux desktop (server) -> RDP client, c2s = client -> Linux.
Client side emulates the format sets mstsc announces (CF_UNICODETEXT+CF_LOCALE+
CF_TEXT+CF_OEMTEXT for text; "PNG"+CF_DIB+CF_DIBV5 for Snipping-Tool images;
CF_DIB+CF_DIBV5 for PrintScreen; "HTML Format" for browser/Office copies).
"""
import json, os, struct, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from rig import Rig, CF, bench_locked
import payloads as P

variant = sys.argv[1]
groups = set(sys.argv[2:]) or {"text", "image", "html", "big", "robust", "pngsafety"}
OUT = f"{CF}/results/{variant}"
DATA = f"{OUT}/data"
os.makedirs(DATA, exist_ok=True)
ROWS = []
TMO = 60


def row(case, direction, ok, latency, mode="", detail=""):
    r = dict(case=case, dir=direction, result="PASS" if ok is True else ("FAIL" if ok is False else ok),
             latency_ms=None if latency is None else round(latency, 1), failure_mode=mode if ok is not True else "",
             detail=detail)
    ROWS.append(r)
    print(f"{r['result']:5} {direction:3} {case:45} {str(r['latency_ms']):>9} ms  {mode if ok is not True else ''} {detail}",
          flush=True)
    json.dump(ROWS, open(f"{OUT}/matrix.json", "w"), indent=1)


def safe(name):
    import re
    return re.sub(r"[^A-Za-z0-9_.-]", "_", name)


def wf(name, data):
    p = f"{DATA}/{safe(name)}"
    open(p, "wb").write(data)
    return p


rig = Rig(variant, OUT)
A = C = None


def reset_queues():
    A.drain()
    C.drain()


# ------------------------------------------------------------------ primitives
def linux_set(args, kind="set", settle=0.3):
    """Linux app copies. Returns the server format list the client ends up with
    (waits until no further CB_FORMAT_LIST arrives for `settle` s)."""
    reset_queues()
    A.send(f"{kind} {args}")
    if not A.expect(r"^SET ok", 10)[0]:
        return None
    t, m = C.expect(r"^SFORMATLIST", 10)
    if not t:
        return None
    while C.expect(r"^SFORMATLIST", settle)[0]:
        pass
    return C.last_formats


def client_paste(fid, outname, tmo=TMO):
    p = f"{DATA}/{safe(outname)}"
    if os.path.exists(p):
        os.unlink(p)
    C.send(f"paste {fid} {p}")
    t, m = C.expect(r"^PASTE 0x[0-9A-F]+ (OK|FAIL) (\d+) ([\d.]+)", tmo)
    if not t:
        return "HANG", None, None
    ok = m.group(1) == "OK"
    return ok, float(m.group(3)), (open(p, "rb").read() if ok and os.path.exists(p) else None)


def client_offer(spec, expect_mime=None):
    """Client (Windows) copies: spec = list of (fmt, bytes). Waits until the Linux
    side sees a remote selection (containing expect_mime if given) that is stable."""
    reset_queues()
    parts = []
    for i, (fmt, data) in enumerate(spec):
        parts.append(f"{fmt}={wf(f'offer{i}', data)}")
    C.send("offer " + " ".join(parts))
    if not C.expect(r"^OFFERED", 10)[0]:
        return None
    end = time.monotonic() + 10
    last, stable_since = None, None
    while time.monotonic() < end:
        A.send("formats")
        t, m = A.expect(r"^FORMATS (\S*) (\w+)", 5)
        cur = m.group(1).split(",") if (t and m.group(1) and m.group(2) == "remote") else None
        if cur and (expect_mime is None or expect_mime in cur):
            if cur == last and time.monotonic() - stable_since > 0.3:
                return cur
            if cur != last:
                last, stable_since = cur, time.monotonic()
        time.sleep(0.05)
    return last


def linux_get(mime, outname, tmo=TMO):
    p = f"{DATA}/{safe(outname)}"
    if os.path.exists(p):
        os.unlink(p)
    A.send(f"get {mime} {p}")
    t, m = A.expect(r"^GOT (ok|fail) (\S+) ([\d.]+)", tmo)
    if not t:
        return "HANG", None, None, "no answer"
    ok = m.group(1) == "ok"
    return ok, float(m.group(3)), (open(p, "rb").read() if ok else None), ("" if ok else m.group(2))


def text_offer(text):
    return [(P.CF_UNICODETEXT, P.win_text_utf16(text)), (P.CF_LOCALE, struct.pack("<I", 0x0409)),
            (P.CF_TEXT, text.replace("\n", "\r\n").encode("cp1252", "replace") + b"\0"),
            (P.CF_OEMTEXT, text.replace("\n", "\r\n").encode("cp437", "replace") + b"\0")]


def find_fmt(formats, name=None, fid=None):
    for k, v in (formats or {}).items():
        if (name is not None and v == name) or (fid is not None and k == fid):
            return k
    return None


# ------------------------------------------------------------------ cases
def case_text_s2c(name, text):
    fl = linux_set(wf(f"s2c_{name}.txt", text.encode()), "settext")
    if fl is None or P.CF_UNICODETEXT not in fl:
        return row(f"text {name}", "s2c", False, None, "no CF_UNICODETEXT offered", str(fl))
    ok, lat, data = client_paste(P.CF_UNICODETEXT, f"s2c_{name}.out")
    if ok is not True:
        return row(f"text {name}", "s2c", ok, lat, "paste failed (CB_RESPONSE_FAIL)" if ok is False else "no response")
    got = P.norm_from_win(data)
    same = got == text
    detail = f"{len(text.encode())}B sha {P.sha(text.encode())}" + ("" if same else f" got sha {P.sha(got.encode())} len {len(got)} vs {len(text)}")
    if not same:
        i = next((k for k in range(min(len(got), len(text))) if got[k] != text[k]), min(len(got), len(text)))
        detail += f" first diff @{i}: {text[i:i+20]!r} -> {got[i:i+20]!r}"
    row(f"text {name}", "s2c", same, lat, "" if same else ("truncated" if text.startswith(got) else "content altered"), detail)


def case_text_c2s(name, text, mime="text/plain;charset=utf-8"):
    mimes = client_offer(text_offer(text), "text/plain;charset=utf-8")
    if not mimes:
        return row(f"text {name} [{mime}]", "c2s", False, None, "Linux side saw no remote selection")
    ok, lat, data, err = linux_get(mime, f"c2s_{name}.out")
    if ok is not True:
        return row(f"text {name} [{mime}]", "c2s", ok, lat, f"read failed {err}")
    got = P.norm_from_linux(data)
    same = got == text
    detail = f"{len(text.encode())}B sha {P.sha(text.encode())}" + ("" if same else f" got {len(got.encode())}B sha {P.sha(got.encode())}")
    if not same:
        i = next((k for k in range(min(len(got), len(text))) if got[k] != text[k]), min(len(got), len(text)))
        detail += f" first diff @{i}: {text[i:i+16]!r} -> {got[i:i+24]!r}"
    row(f"text {name} [{mime}]", "c2s", same, lat, "" if same else ("truncated" if text.startswith(got) else "content altered"), detail)


def check_image(label, direction, img, data, lat, check_alpha):
    try:
        w, h, rgba, info = P.decode_any(data)
    except Exception as e:
        return row(label, direction, False, lat, "undecodable", repr(e))
    if check_alpha and (" via CF_DIBV5" in label or "pngonly via CF_DIB" in label
                        or ("dibv5-" in label and " as image/png" in label)):
        ok, why = P.compare_rgba_premul_tolerant(img, w, h, rgba)
    else:
        ok, why = P.compare_rgba(img, w, h, rgba, check_alpha)
    row(label, direction, ok, lat, "" if ok else "pixels differ", f"{len(data)}B {info} {why}")


def case_image_s2c(label, img, mode, check_alpha):
    """mode: texture (GTK4 app copying an image) | pngonly (GNOME screenshot / Chromium)"""
    pngf = wf(f"s2c_{label}.png", P.png_bytes(img))
    fl = linux_set(pngf if mode == "texture" else f"image/png={pngf}", "texture" if mode == "texture" else "set")
    names = {k: v for k, v in (fl or {}).items()}
    row(f"image {label} {mode}: formats offered", "s2c", "INFO", None, "", str({hex(k): v for k, v in names.items()}))
    # what a Windows app would take: "PNG" (registered) first, else CF_DIBV5, else CF_DIB
    win = [(find_fmt(fl, name="PNG"), "PNG"), (find_fmt(fl, fid=P.CF_DIBV5), "CF_DIBV5"), (find_fmt(fl, fid=P.CF_DIB), "CF_DIB")]
    usable = [(f, n) for f, n in win if f is not None]
    if not usable:
        return row(f"image {label} {mode} (Windows formats)", "s2c", False, None,
                   "no Windows-consumable image format (only FreeRDP-style 'image/png')")
    for fid, n in usable:
        ok, lat, data = client_paste(fid, f"s2c_{label}_{n}.out")
        if ok is not True:
            row(f"image {label} {mode} via {n}", "s2c", ok, lat, "paste failed")
            continue
        check_image(f"image {label} {mode} via {n}", "s2c", img, data, lat,
                    check_alpha and (n != "CF_DIB" or mode == "pngonly"))


def case_image_c2s(label, img, profile, mimes_to_try, check_alpha):
    if profile == "snip":       # Snipping Tool / browsers: PNG + DIB + DIBV5
        spec = [(f"{P.ID_PNG}:PNG", P.png_bytes(img)), (P.CF_DIB, P.dib_bytes(img, 32)), (P.CF_DIBV5, P.dib_bytes(img, 32, v5=True))]
    elif profile == "prtsc":    # PrintScreen: CF_DIB (BI_RGB 32bpp) + CF_DIBV5
        spec = [(P.CF_DIB, P.dib_bytes(img, 32)), (P.CF_DIBV5, P.dib_bytes(img, 32, v5=True))]
    elif profile == "dib-bitfields":
        spec = [(P.CF_DIB, P.dib_bytes(img, 32, bitfields=True))]
    elif profile == "dib24":
        spec = [(P.CF_DIB, P.dib_bytes(img, 24))]
    elif profile in ("dibv5-only", "dibv5-top-down"):
        spec = [(P.CF_DIBV5, P.dib_bytes(img, 32, v5=True, top_down=profile == "dibv5-top-down"))]
    mimes = client_offer(spec, "image/bmp")
    row(f"image {label} {profile}: mime types on Linux", "c2s", "INFO", None, "", str(mimes))
    for mime in mimes_to_try:
        if not mimes or mime not in mimes:
            row(f"image {label} {profile} as {mime}", "c2s", False, None, f"{mime} not offered to Linux apps")
            continue
        ok, lat, data, err = linux_get(mime, f"c2s_{label}_{profile}_{mime.replace('/', '_')}.out")
        if ok is not True:
            row(f"image {label} {profile} as {mime}", "c2s", ok, lat, f"read failed {err}")
            continue
        check_image(f"image {label} {profile} as {mime}", "c2s", img, data, lat, check_alpha and mime == "image/png")


def case_html():
    frag = "<b>bold</b> <i>中文</i> 😀 <a href='https://example.org/'>link</a>"
    fl = linux_set(f"text/html={wf('s2c.html', frag.encode())} text/plain;charset=utf-8={wf('s2c_html.txt', b'bold link')}")
    fid = find_fmt(fl, name="HTML Format")
    if fid is None:
        row("html (HTML Format)", "s2c", False, None, "HTML Format not offered", str(fl))
    else:
        ok, lat, data = client_paste(fid, "s2c_html.out")
        if ok is not True:
            row("html (HTML Format)", "s2c", ok, lat, "paste failed (CB_RESPONSE_FAIL)")
        else:
            try:
                got = P.parse_cf_html(data)
                row("html (HTML Format)", "s2c", frag in got, lat, "" if frag in got else "fragment mismatch", repr(got)[:100])
            except Exception as e:
                row("html (HTML Format)", "s2c", False, lat, "invalid CF_HTML", repr(e))
    mimes = client_offer([(f"{P.ID_HTML}:HTML Format", P.cf_html(frag))] + text_offer("bold link"))
    ok, lat, data, err = linux_get("text/html", "c2s_html.out")
    if ok is not True:
        row("html (text/html)", "c2s", ok, lat, f"read failed {err}", str(mimes))
    else:
        got = data.split(b"\0")[0].decode(errors="replace")
        row("html (text/html)", "c2s", frag in got, lat, "" if frag in got else "fragment mismatch", repr(got)[:120])


# ------------------------------------------------------------------ groups
def g_text():
    small = "Hello from the clipboard test"
    multi = P.make_text(4000, seed=7, multilingual=True)
    zh = "中文测试 你好世界 😀🚀👩‍💻 café naïve Ελληνικά русский עברית\nsecond line 🙂\n"
    esc = "printf(\"\\u00e9\\n\"); path C:\\users\\me; json {\"k\": \"\\ud83d\"}\n"
    crlf = "first line\nsecond line\n\nfourth line after empty\n"
    for name, t in [("small", small), ("zh+emoji (no backslashes)", zh), ("literal backslash-u escapes", esc),
                    ("multilingual(zh,emoji,\\u)", multi), ("lines LF/CRLF", crlf),
                    ("10KB", P.make_text(10_000, 3)), ("100KB", P.make_text(100_000, 4))]:
        case_text_s2c(name, t)
        case_text_c2s(name, t)
    case_text_c2s("multilingual(zh,emoji,\\u)", multi, "UTF8_STRING")
    case_text_c2s("small", small, "text/plain")


def g_big():
    for name, size in [("1MB", 1_000_000), ("10MB", 10_000_000)]:
        t = P.make_text(size, 11)
        case_text_s2c(name, t)
        case_text_c2s(name, t)
    for label, (w, h) in [("1080p", (1920, 1080)), ("4K", (3840, 2160))]:
        img = P.make_image(w, h, seed=w)
        case_image_s2c(label, img, "texture", False)
        case_image_c2s(label, img, "prtsc", ["image/bmp", "image/png"], False)
    # client/link speed emulation: client answers FormatDataRequests only after
    # size/throughput (data itself still travels over loopback)
    t = P.make_text(2_000_000, 12)
    for mbit in (100, 20):
        C.send(f"delay {8 * 1.048576 * 1000 / mbit:.1f} 0")
        C.expect("^DELAY", 5)
        case_text_c2s(f"2MB @ emulated {mbit} Mbit/s link", t)
        img = P.make_image(1920, 1080, seed=5)
        case_image_c2s(f"1080p @ emulated {mbit} Mbit/s link", img, "prtsc", ["image/bmp"], False)
    C.send(f"delay {8 * 1.048576 * 1000 / 50:.1f} 0")
    C.expect("^DELAY", 5)
    case_image_c2s("4K @ emulated 50 Mbit/s link", P.make_image(3840, 2160, seed=6), "prtsc", ["image/bmp"], False)
    C.send(f"delay {8 * 1.048576 * 1000 / 20:.1f} 0")
    C.expect("^DELAY", 5)
    case_text_c2s("10MB @ emulated 20 Mbit/s link", P.make_text(10_000_000, 13))
    C.send("delay 0 0")
    C.expect("^DELAY", 5)
    # client answers CB_RESPONSE_FAIL: how long does the Linux app wait?
    C.send("failall 1")
    C.expect("^FAILALL", 5)
    client_offer(text_offer("will fail"), "text/plain;charset=utf-8")
    ok, lat, data, err = linux_get("text/plain;charset=utf-8", "failresp.out", 40)
    row("client answers CB_RESPONSE_FAIL: Linux paste completes", "c2s", ok != "HANG" and lat is not None and lat < 1000,
        lat, "Linux app waits for Mutter's 15 s cleanup", f"read {ok} {len(data) if data else 0}B err={err}")
    C.send("failall 0")
    C.expect("^FAILALL", 5)


def g_image():
    small = P.make_image(64, 48, alpha=False, seed=3)
    trans = P.make_image(400, 300, alpha=True, seed=4)
    case_image_s2c("small", small, "texture", False)
    case_image_s2c("transparent", trans, "texture", True)
    case_image_s2c("small", small, "pngonly", False)
    case_image_s2c("transparent", trans, "pngonly", True)
    for prof in ("snip", "prtsc", "dib-bitfields", "dib24"):
        case_image_c2s("small", small, prof, ["image/png", "image/bmp"], False)
    case_image_c2s("transparent", trans, "snip", ["image/png", "image/bmp"], True)
    for profile in ("dibv5-only", "dibv5-top-down"):
        case_image_c2s("transparent", trans, profile, ["image/png", "image/bmp"], True)


def g_html():
    case_html()


def g_robust():
    global C
    s0 = rig.grd_stats()
    row("grd stats before repeated ops", "-", "INFO", None, "", str(s0))
    fails = []
    lat = []
    for i in range(100):
        t = f"repeat {i} ascii " + "x" * (i * 37 % 500)
        fl = linux_set(wf("rep.txt", t.encode()), "settext")
        ok, l, data = client_paste(P.CF_UNICODETEXT, "rep.out", 20)
        if ok is not True or P.norm_from_win(data) != t:
            fails.append(f"s2c#{i}:{ok}")
        else:
            lat.append(l)
        mimes = client_offer(text_offer(t + " back"), "text/plain;charset=utf-8")
        ok, l, data, err = linux_get("text/plain;charset=utf-8", "rep2.out", 20)
        if ok is not True or P.norm_from_linux(data) != t + " back":
            fails.append(f"c2s#{i}:{ok}:{(data or b'')[:30]!r}")
        else:
            lat.append(l)
    s1 = rig.grd_stats()
    lat.sort()
    row("100x alternating copy/paste (200 transfers, ASCII)", "both", not fails,
        lat[len(lat) // 2] if lat else None, f"{len(fails)} failed: {fails[:4]}",
        f"median of OK; p95 {lat[int(len(lat)*.95)] if lat else None} ms; grd before {s0} after {s1}")
    # large-transfer churn for memory
    big = P.make_text(1_000_000, 21)
    for i in range(10):
        linux_set(wf("rep_big.txt", big.encode()), "settext")
        client_paste(P.CF_UNICODETEXT, "rep_big.out", 30)
        client_offer(text_offer(big))
        linux_get("text/plain;charset=utf-8", "rep_big2.out", 30)
    s2 = rig.grd_stats()
    row("10x 1MB both directions (memory)", "both", "INFO", None, "", f"after {s2}")

    # Windows-clipboard-history-like behaviour: request data as soon as the
    # first CB_FORMAT_LIST after a Linux copy arrives
    res = {"new": 0, "stale": 0, "fail": 0, "other": 0}
    lats = []
    prev = None
    for i in range(30):
        val = f"eager value {i}"
        reset_queues()
        A.send(f"settext {wf('eager.txt', val.encode())}")
        A.expect(r"^SET ok", 10)
        t, m = C.expect(r"^SFORMATLIST", 10)
        ok, l, data = client_paste(P.CF_UNICODETEXT, "eager.out", 20)
        got = P.norm_from_win(data) if ok is True else None
        k = "new" if got == val else ("stale" if (got is not None and got == prev) else ("fail" if ok is not True else "other"))
        res[k] += 1
        if k == "new":
            lats.append(l)
        prev = val
        time.sleep(0.4)
    row("paste immediately on first FormatList after Linux copy (30x)", "s2c", res["new"] == 30,
        sorted(lats)[len(lats)//2] if lats else None, "stale content / CB_RESPONSE_FAIL", str(res))

    # clipboard changed during an active transfer (c2s): slow client, new copy mid-way
    C.send("delay 0 3000")
    C.expect("^DELAY", 5)
    client_offer(text_offer("OLD content"))
    p = f"{DATA}/chg.out"
    A.send(f"get text/plain;charset=utf-8 {p}")
    time.sleep(1.0)
    C.send("delay 0 0")
    C.expect("^DELAY", 5)
    t0 = time.monotonic()
    C.send(f"offer {P.CF_UNICODETEXT}={wf('new.u16', P.win_text_utf16('NEW content'))}")
    t, m = A.expect(r"^GOT (ok|fail) (\S+) ([\d.]+)", 30)
    new = client_offer(text_offer("NEW content"), "text/plain;charset=utf-8")
    first = m.group(0) if t else "HANG"
    ok, lat, data, err = linux_get("text/plain;charset=utf-8", "chg2.out", 20)
    got = P.norm_from_linux(data) if data else None
    row("clipboard changed during active c2s transfer", "c2s", ok is True and got == "NEW content" and t is not None, lat,
        "stale/hang", f"in-flight read: {first}; read after change: {got!r}")

    # clipboard changed during s2c transfer
    big = P.make_text(5_000_000, 22)
    linux_set(wf("chg.txt", big.encode()), "settext")
    C.send(f"paste {P.CF_UNICODETEXT} {DATA}/chg3.out")
    time.sleep(0.05)
    A.send(f"settext {wf('chg_new.txt', b'NEW linux content')}")
    t, m = C.expect(r"^PASTE 0x[0-9A-F]+ (OK|FAIL) (\d+) ([\d.]+)", 30)
    first = m.group(0) if t else "HANG"
    C.expect(r"^SFORMATLIST", 10)
    while C.expect(r"^SFORMATLIST", 0.3)[0]:
        pass
    ok, lat, data = client_paste(P.CF_UNICODETEXT, "chg4.out", 20)
    got = P.norm_from_win(data) if data else None
    row("clipboard changed during active s2c transfer", "s2c", t is not None and got == "NEW linux content", lat,
        "stale/hang", f"in-flight paste: {first}; paste after change: {got!r}")

    # slow Linux consumer during c2s: does the grd main loop block?
    big = P.make_text(4_000_000, 23)
    client_offer(text_offer(big))
    A.send("getstall text/plain;charset=utf-8 65536 6")
    t, m = A.expect(r"^STALL reading-paused", 30)
    time.sleep(0.5)
    # meanwhile Linux copies something and the client pastes it: needs grd main loop
    A.send(f"settext {wf('during_stall.txt', b'during stall')}")
    t0 = time.monotonic()
    t2, m2 = C.expect(r"^SFORMATLIST", 15)
    fl_delay = (time.monotonic() - t0) * 1000 if t2 else None
    ok, lat, data = client_paste(P.CF_UNICODETEXT, "stall.out", 20)
    t3, m3 = A.expect(r"^STALL (done|fail).*", 30)
    row("grd responsiveness while a Linux app reads slowly (4MB c2s)", "both",
        fl_delay is not None and fl_delay < 1000 and ok is True, fl_delay,
        "grd main loop blocked in write()", f"format list after {fl_delay} ms, paste {ok} {lat} ms; stalled reader: {m3.group(0) if t3 else 'HANG'}")

    # disconnect in the middle of a c2s transfer, reconnect, copy again
    C.send("delay 0 4000")
    C.expect("^DELAY", 5)
    client_offer(text_offer(P.make_text(3_000_000, 24)), "text/plain;charset=utf-8")
    A.send(f"get text/plain;charset=utf-8 {DATA}/disc.out")
    time.sleep(1.0)
    C.send("crash")
    t, m = A.expect(r"^GOT (ok|fail) (\S+) ([\d.]+)", 30)
    first = m.group(0) if t else "HANG"
    alive = rig.grd.alive()
    C = rig.connect_client()
    ok1 = lat1 = ok2 = None
    if alive:
        fl = linux_set(wf("after.txt", b"after reconnect"), "settext")
        ok1, lat1, data = client_paste(P.CF_UNICODETEXT, "after.out", 20)
        ok1 = ok1 is True and P.norm_from_win(data) == "after reconnect"
        client_offer(text_offer("from client after reconnect"), "text/plain;charset=utf-8")
        ok2, lat2, data, err = linux_get("text/plain;charset=utf-8", "after2.out", 20)
        ok2 = ok2 is True and P.norm_from_linux(data) == "from client after reconnect"
    row("disconnect mid c2s transfer + reconnect", "both", bool(alive and t and ok1 and ok2), lat1,
        "hang/crash/broken after reconnect", f"in-flight read: {first}; grd alive {alive}; s2c after {ok1}; c2s after {ok2}")
    # disconnect in the middle of s2c transfer
    big = P.make_text(10_000_000, 25)
    linux_set(wf("disc2.txt", big.encode()), "settext")
    C.send(f"paste {P.CF_UNICODETEXT} {DATA}/disc2.out")
    time.sleep(0.02)
    C.send("crash")
    time.sleep(2)
    alive = rig.grd.alive()
    C = rig.connect_client()
    fl = linux_set(wf("after3.txt", b"after s2c disconnect"), "settext")
    ok3, lat3, data = client_paste(P.CF_UNICODETEXT, "after3.out", 20)
    ok3 = ok3 is True and P.norm_from_win(data) == "after s2c disconnect"
    row("disconnect mid s2c transfer + reconnect", "s2c", bool(alive and ok3), lat3, "hang/crash", f"grd alive {alive}; paste after reconnect {ok3}")
    s3 = rig.grd_stats()
    row("grd stats at end", "-", "INFO", None, "", str(s3))


def g_pngsafety():
    """Review follow-up: 4K PNG-only -> CF_DIB, 16-bit PNG, PNG bombs."""
    img = P.make_image(3840, 2160, seed=9)
    case_image_s2c("4K", img, "pngonly", False)
    t = f"{CF}/tests/png2dib"
    # 16-bit RGBA PNG (64x48): reference = high byte of each 16-bit channel
    data16 = open(f"{t}/rgba16.png", "rb").read()
    import struct as st
    w, h = 64, 48
    ref = bytearray()
    for y in range(h):
        for x in range(w):
            for v in (x*1000 % 65536, y*1300 % 65536, (x+y)*500 % 65536, (x*y*97) % 65536):
                ref.append((v * 255 + 32767) // 65535)
    fl = linux_set(f"image/png={t}/rgba16.png")
    for fid, n in ((find_fmt(fl, name="PNG"), "PNG"), (find_fmt(fl, fid=P.CF_DIB), "CF_DIB")):
        if fid is None:
            row(f"image 16-bit RGBA PNG-only via {n}", "s2c", False, None, "format not offered", str(fl)); continue
        ok, lat, out = client_paste(fid, f"s2c_rgba16_{n}.out")
        if ok is not True:
            row(f"image 16-bit RGBA PNG-only via {n}", "s2c", ok, lat, "paste failed"); continue
        if n == "PNG":
            row(f"image 16-bit RGBA PNG-only via {n}", "s2c", out == data16, lat, "bytes differ", f"{len(out)}B pass-through")
            continue
        ww, hh, rgba, info = P.decode_any(out)
        bad = 0
        for i in range(0, len(ref), 4):
            a = ref[i + 3]
            if abs(rgba[i + 3] - a) > 1: bad += 1; continue
            if a <= 2: continue  # colour is not representable at alpha 1-2 after premultiplication
            tol = 1 + (0 if a == 255 else (255 + a - 1) // a)
            if max(abs(ref[i + k] - rgba[i + k]) for k in range(3)) > tol: bad += 1
        row(f"image 16-bit RGBA PNG-only via {n}", "s2c", bad == 0 and (ww, hh) == (w, h), lat, "pixels differ",
            f"{len(out)}B {info} {bad} px outside 8-bit rounding + premultiplication tolerance")
    # PNG bombs: CF_DIB must fail cleanly and fast, "PNG" must still work, grd alive, no RSS jump
    for name in ("bomb32767.png", "bomb24000.png"):
        before = rig.grd_stats()
        fl = linux_set(f"image/png={t}/{name}")
        ok, lat, out = client_paste(P.CF_DIB, f"s2c_{name}.dib", 60)
        alive = rig.grd.alive()
        after = rig.grd_stats()
        okp, latp, outp = client_paste(find_fmt(fl, name="PNG"), f"s2c_{name}.png", 60)
        good = ok is False and lat is not None and lat < 1000 and alive and after and \
            after["rss_kb"] - before["rss_kb"] < 200_000 and okp is True and outp == open(f"{t}/{name}", "rb").read()
        row(f"PNG bomb {name} (decoded >2 GB): CF_DIB refused, PNG ok", "s2c", good, lat,
            "allocation/abort/slow", f"CF_DIB {ok} in {lat} ms; grd alive {alive}; rss {before and before['rss_kb']} -> {after and after['rss_kb']} kB; PNG {okp} {len(outp or b'')}B")


def write_md():
    with open(f"{OUT}/matrix.md", "w") as f:
        f.write(f"# Clipboard matrix: {variant}\n\n| case | dir | result | latency ms | failure mode | detail |\n|---|---|---|---|---|---|\n")
        for r in ROWS:
            d = r["detail"].replace("|", "/")[:220]
            f.write(f"| {r['case']} | {r['dir']} | {r['result']} | {r['latency_ms'] if r['latency_ms'] is not None else ''} | {r['failure_mode']} | {d} |\n")


try:
    if bench_locked():
        print("BENCH_RUNNING present - not starting")
        sys.exit(3)
    rig.start_server()
    C = rig.connect_client()
    A = rig.agent
    for g in ("text", "image", "html", "big", "pngsafety", "robust"):
        if g in groups:
            if bench_locked():
                print("BENCH_RUNNING appeared - stopping before group", g)
                break
            globals()[f"g_{g}"]()
finally:
    write_md()
    rig.shutdown()
