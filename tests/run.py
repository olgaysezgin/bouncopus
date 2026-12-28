#!/usr/bin/env python3
"""Drives the real app with a made-up session list. Octopuses show up in your Dock for about 40 seconds."""
import json, os, plistlib, shutil, subprocess, sys, tempfile, time
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
tmp = Path(tempfile.mkdtemp(prefix="bouncopus test ")).resolve()  # the space is on purpose
data, sessions = tmp / "data", tmp / "sessions.json"
fake = tmp / "claude"
fake.write_text(f'#!/bin/sh\nexec cat "{sessions}"\n')
fake.chmod(0o755)
failed = False


def cli(*a):
    r = subprocess.run([REPO / "scripts/bouncopus", data, *a], capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def put(items):
    t = tmp / "t"
    t.write_text(json.dumps(items))
    t.replace(sessions)


def session(i, status, name=None):
    return dict(pid=900000 + i, sessionId=str(i), kind="interactive", name=name or f"Test {i}", status=status, cwd="/x/y")


def icons():
    """(label, color index, number shown) of every running octopus."""
    ps = subprocess.run(["ps", "-axww", "-o", "command="], capture_output=True, text=True).stdout
    out = []
    for a in (data / "run").glob("*/*.app"):
        if f"/run/{a.parent.name}/" in ps:
            p = plistlib.loads((a / "Contents/Info.plist").read_bytes())
            out.append((a.stem, p["OctoColor"], p["OctoNumber"]))
    return sorted(out)


def check(name, get, want, timeout=14):
    global failed
    end = time.time() + timeout
    while (got := get()) != want and time.time() < end:
        time.sleep(0.3)
    ok = got == want
    failed |= not ok
    print("ok  " if ok else "FAIL", name, "" if ok else f"\n     want {want}\n     got  {got}", flush=True)


manager = None
try:
    data.mkdir()
    dead = subprocess.Popen(["true"])
    dead.wait()
    (data / "build.lock").write_text(f"{dead.pid}\n")
    check("builds, despite a lock left behind", lambda: cli("build"), (0, ""), 1)
    check("a second build does nothing", lambda: cli("build"), (0, ""), 1)
    put([session(i, "idle") for i in range(1, 12)])
    app = next((data / "app").glob("*/Bouncopus.app"))
    exe = app / "Contents/MacOS/manager"
    env = {**os.environ, "BOUNCOPUS_CLAUDE": str(fake)}
    manager = subprocess.Popen([exe], env=env)
    time.sleep(3)
    check("idle sessions get no icon", lambda: len(icons()), 0, 0)
    check("a second manager quits at once", lambda: subprocess.run([exe], env=env, timeout=5).returncode, 0, 1)
    put([session(i, "busy") for i in range(1, 12)])
    check("11 working sessions get 10 icons", lambda: len(icons()), 10)
    check("every icon has its own color", lambda: len({c for _, c, _ in icons()}), 10)
    put([session(1, "idle"), session(2, "waiting", "..API/test: 100% v1.2 🐙")])
    check("closed sessions leave, titles follow", lambda: [n for n, _, _ in icons()], ["API:test\ua789 100% v1.2 🐙", "Test 1"], 20)
    put([])
    check("quits after the last session", manager.poll, 0, 18)
    check("no icon is left behind", lambda: len(icons()), 0)
    check("off", lambda: (cli("off")[0], cli("hook"), (data / "pid").exists()), (0, (0, ""), False), 1)
finally:
    if manager and manager.poll() is None:
        manager.terminate()
        manager.wait(5)
    log = data / "bouncopus.log"
    if failed and log.exists():
        print(log.read_text())
    shutil.rmtree(tmp, ignore_errors=True)
sys.exit(failed)
