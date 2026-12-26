"""Exercise an unmodified release bundle under Xvfb with real keyboard input."""

import subprocess
import sys
import time
from pathlib import Path

import numpy as np
from PIL import Image
from Xlib import X, display, protocol

scene, api = sys.argv[1:]
out = Path("results") / api
out.mkdir()
log = out / "engine.log"
binary, = Path("play").glob("*/*.x86_64")
width, height = (480, 320) if scene == "gallery" else (400, 360)


def xdo(*args):
    return subprocess.check_output(["xdotool", *args], text=True, timeout=100).strip()


def frame():
    if proc.poll() is not None:
        raise RuntimeError(f"Engine stopped before capture ({proc.returncode})")
    data = conn.screen().root.get_image(x, y, width, height, X.ZPixmap, 0xffffffff)
    return Image.frombytes("RGB", (width, height), data.data, "raw", "BGRX")


def pixels(image):
    # Leave out the controls at the bottom of the window.
    return np.asarray(image, dtype=np.float32)[:height * 4 // 5, :, :3]


def capture(name, condition, timeout=60):
    # Poll the presented window until the requested change is actually visible.
    deadline = time.monotonic() + timeout
    while True:
        image = frame()
        rgb = pixels(image)
        if condition(rgb):
            break
        if time.monotonic() >= deadline:
            image.save(out / f"timeout-{name}.png")
            raise RuntimeError(f"No response in {name}, mean {rgb.mean():.3f}, std {rgb.std():.3f}")
        time.sleep(0.10)
    image.save(out / f"{name}.png")
    print(f"{scene} {api} {name} mean={rgb.mean():.3f} std={rgb.std():.3f}", flush=True)
    return rgb


def press(key, name, condition):
    xdo("keydown", key)
    try:
        return capture(name, condition)
    finally:
        xdo("keyup", key)


def gallery(start):
    # V selects the low camera. B hides the tour ball, leaving a still view.
    low = press("v", "low", lambda a: np.abs(a - start).mean() > 15)
    def reds(a):
        return ((a[:, :, 0] > 220) & (a[:, :, 1] < 95) & (a[:, :, 2] < 80)).sum()

    still = press("b", "still", lambda a: reds(a) < reds(low) * 0.6)
    indirect = press("i", "indirect", lambda a: 10 < a.mean() < still.mean() - 10)
    # Check the whole viewport above the controls while the camera is fixed.
    # An idle DX12 regression progressively darkened this view in RC1.
    for sample in range(1, 4):
        time.sleep(4)
        after = capture(f"idle-{sample}", lambda a: True)
        delta = np.abs(after - indirect).mean()
        if sample == 1:
            # Allow the initial history to settle, then watch for continued drift.
            settled = after
        elif np.abs(after - settled).mean() > 0.1:
            raise RuntimeError("Settled indirect view continued to change")
        print(f"Idle RGB mean absolute difference {delta:.5f}", flush=True)
        if delta > 1:
            raise RuntimeError("Indirect lighting drifted while idle")
    spec = press("i", "reflections", lambda a: 0.5 < a.mean() < indirect.mean() * 0.7)
    normal = press("F4", "scene", lambda a: a.mean() > spec.mean() + 40)
    press("Right", "rotate", lambda a: np.abs(a - normal).mean() > 5)
    press("0", "reset", lambda a: np.abs(a - normal).mean() < 2)
    press("space", "shot", lambda a: reds(a) > reds(still) + 60)


def cornell(start):
    # I twice must restore the scene. The fixed lamp on J/K must still work.
    indirect = press("i", "indirect", lambda a: 5 < a.mean() < start.mean() - 12)
    # Wait for the animated sphere to move after key release before
    # pressing the same key again. Otherwise both events can share a tick.
    capture("moving", lambda a: np.abs(a - indirect).mean() > 0.8, timeout=20)
    restored = press("i", "scene", lambda a: abs(a.mean() - start.mean()) < 4)
    press("j", "dim", lambda a: a.mean() < restored.mean() - 6)
    press("k", "restore", lambda a: abs(a.mean() - restored.mean()) < 4)


def exercise():
    global x, y
    window = xdo("search", "--sync", "--onlyvisible", "--limit", "1", "--pid", str(proc.pid))
    xdo("windowfocus", "--sync", window)
    geometry = dict(line.split("=", 1) for line in xdo("getwindowgeometry", "--shell", window).splitlines())
    x, y = int(geometry["X"]), int(geometry["Y"])
    start = capture("start", lambda a: a.std(axis=(0, 1)).mean() > 35 and a.mean() > 25, timeout=180)
    (gallery if scene == "gallery" else cornell)(start)

    # Send the window manager close event even though Xvfb runs without a WM.
    win = conn.create_resource_object("window", int(window))
    win.send_event(protocol.event.ClientMessage(
        window=win, client_type=conn.intern_atom("WM_PROTOCOLS"),
        data=(32, [conn.intern_atom("WM_DELETE_WINDOW"), 0, 0, 0, 0])))
    conn.sync()
    if proc.wait(timeout=45):
        raise RuntimeError(f"Exit code {proc.returncode}")


conn = display.Display()
with log.open("w") as stream:
    proc = subprocess.Popen([str(binary.resolve()), f"--graphics-adapter={api}",
                             f"--config=display.width={width}", f"--config=display.height={height}",
                             "--config=display.high_dpi=0", "--config=display.vsync=0"],
                            cwd=binary.parent, stdout=stream, stderr=subprocess.STDOUT)
    try:
        exercise()
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        messages = log.read_text(errors="replace")
        print(messages[:2600], messages[2600:][-1000:])

required = [f"ADAPTER_FAMILY_{api.upper()}'", f"DRP GI loaded /{scene}/{scene}.giz"]
if scene == "gallery":
    required.append("DRP relightable reflection texels: 51072")
for message in required:
    if message not in messages:
        raise RuntimeError(f"Missing log marker {message}")
if "ERROR:" in messages or "WARNING:" in messages:
    raise RuntimeError("Engine reported errors or warnings")
print(f"PASS {scene} on {api}")
