"""Drives a real headless Chromium through the DevTools protocol for the end-to-end tests.
Commands arrive as JSON lines on stdin, one JSON result line goes to stdout per command:
  {"cmd": "open", "url": ..., "width": 1280, "height": 800, "profile_dir": "/abs/dir"}   (profile_dir optional)
  {"cmd": "wait", "expr": "<js>", "timeout": 10}   -> {"ok": bool, "value": ...}   (polls until truthy)
  {"cmd": "eval", "expr": "<js>"}                  -> {"ok": bool, "value": ...}
  {"cmd": "resize", "width": w, "height": h}
  {"cmd": "shot", "path": "/abs/file.png"}
  {"cmd": "logs"}                                  -> {"logs": [...]}  (console + browser log so far)
  {"cmd": "drag", "from": [x, y], "to": [x, y], "steps": 8, "touch": true}   (a finger, or the mouse)
  {"cmd": "tap", "at": [x, y], "touch": true}
  {"cmd": "press", "at": [x, y], "ms": 700, "touch": true}   (a finger held still)
  {"cmd": "files", "selector": "#photo-camera", "files": ["/abs/photo.jpg"]}   (a file input picks these files)
  {"cmd": "restart"}                               -> closes the browser; the next "open" starts a fresh one
  {"cmd": "quit"}                                  -> the browser is closed BEFORE the ack is printed
Chromium dies with this process (PR_SET_PDEATHSIG on Linux) and its profile folder is removed, so a
killed test never leaves a browser behind that keeps reconnecting to the player view.
Needs python3 with `websockets` and a Chromium/Chrome binary."""
import asyncio, base64, ctypes, json, os, shutil, signal, socket, subprocess, sys, tempfile, time, urllib.request
import websockets


def _die_with_parent():
    try:
        ctypes.CDLL("libc.so.6", use_errno=True).prctl(1, signal.SIGKILL)   # PR_SET_PDEATHSIG
    except Exception:  # noqa
        pass


def find_browser():
    for name in ("chromium", "chromium-browser", "google-chrome", "google-chrome-stable", "chrome"):
        p = shutil.which(name)
        if p:
            return p
    return None


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


class Browser:
    def __init__(self, width, height, profile_dir=None):
        self.width, self.height = width, height
        self.port = free_port()
        if profile_dir:
            os.makedirs(profile_dir, exist_ok=True)
        self.profile = tempfile.mkdtemp(prefix="chrome_", dir=profile_dir or None)
        exe = find_browser()
        if exe is None:
            raise RuntimeError("no chromium/chrome binary on PATH")
        # Headless needs no desktop: Mesa's device-select Vulkan layer would otherwise wait on the compositor.
        env = {k: v for k, v in os.environ.items() if k not in ("DISPLAY", "WAYLAND_DISPLAY")}
        env["NODEVICE_SELECT"] = "1"
        self.proc = subprocess.Popen(
            [exe, "--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check",
             "--disable-dev-shm-usage", "--autoplay-policy=no-user-gesture-required", "--mute-audio",
             f"--remote-debugging-port={self.port}", f"--user-data-dir={self.profile}",
             f"--window-size={width},{height}", "about:blank"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env, preexec_fn=_die_with_parent)
        self.ws = None
        self.n = 0
        self.logs = []

    async def connect(self):
        page = None
        for _ in range(100):
            try:
                targets = json.load(urllib.request.urlopen(f"http://127.0.0.1:{self.port}/json", timeout=1))
                page = [t for t in targets if t["type"] == "page"][0]
                break
            except Exception:
                await asyncio.sleep(0.2)
        if page is None:
            raise RuntimeError("chromium did not expose a page target")
        self.ws = await websockets.connect(page["webSocketDebuggerUrl"], max_size=2 ** 27)
        await self.call("Runtime.enable")
        await self.call("Log.enable")
        await self.call("Page.enable")
        await self.set_size(self.width, self.height)

    async def set_size(self, w, h):
        self.width, self.height = w, h
        await self.call("Emulation.setDeviceMetricsOverride",
                        {"width": w, "height": h, "deviceScaleFactor": 1, "mobile": w < 600})
        await self.call("Emulation.setTouchEmulationEnabled", {"enabled": w < 600, "maxTouchPoints": 5})

    async def pointer(self, kind, x, y, touch):
        if touch:
            pts = [] if kind == "end" else [{"x": x, "y": y, "id": 1}]
            await self.call("Input.dispatchTouchEvent", {"type": {"start": "touchStart", "move": "touchMove", "end": "touchEnd"}[kind],
                                                          "touchPoints": pts})
        else:
            t = {"start": "mousePressed", "move": "mouseMoved", "end": "mouseReleased"}[kind]
            await self.call("Input.dispatchMouseEvent", {"type": t, "x": x, "y": y, "button": "left",
                                                          "buttons": 0 if kind == "end" else 1, "clickCount": 1})

    async def drag(self, a, b, steps, touch):
        await self.pointer("start", a[0], a[1], touch)
        for i in range(1, steps + 1):
            await self.pointer("move", a[0] + (b[0] - a[0]) * i / steps, a[1] + (b[1] - a[1]) * i / steps, touch)
            await asyncio.sleep(0.016)
        await self.pointer("end", b[0], b[1], touch)

    def _note(self, m):
        method = m.get("method")
        p = m.get("params", {})
        if method == "Runtime.consoleAPICalled":
            self.logs.append("console.%s %s" % (p.get("type"), [a.get("value", a.get("description")) for a in p.get("args", [])]))
        elif method == "Log.entryAdded":
            e = p["entry"]
            self.logs.append("log.%s %s %s" % (e.get("level"), e.get("text", "")[:300], e.get("url", "")))
        elif method == "Runtime.exceptionThrown":
            self.logs.append("exception " + json.dumps(p)[:300])

    async def call(self, method, params=None):
        self.n += 1
        my = self.n
        await self.ws.send(json.dumps({"id": my, "method": method, "params": params or {}}))
        while True:
            m = json.loads(await self.ws.recv())
            self._note(m)
            if m.get("id") == my:
                return m

    async def evaluate(self, expr):
        r = await self.call("Runtime.evaluate", {"expression": expr, "returnByValue": True, "awaitPromise": True})
        res = r.get("result", {})
        if "exceptionDetails" in res:
            return False, res["exceptionDetails"].get("exception", {}).get("description", "exception")
        return True, res.get("result", {}).get("value")

    async def wait_for(self, expr, timeout):
        t_end = time.time() + timeout
        last = None
        while time.time() < t_end:
            ok, val = await self.evaluate(expr)
            last = val if ok else ("ERR " + str(val))
            if ok and val:
                return True, val
            await asyncio.sleep(0.1)
        return False, last

    async def screenshot(self, path):
        shot = await self.call("Page.captureScreenshot", {"format": "png"})
        data = shot.get("result", {}).get("data")
        if not data:
            return False
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as f:
            f.write(base64.b64decode(data))
        return True

    def close(self):
        try:
            self.proc.terminate()
            self.proc.wait(5)
        except Exception:  # noqa
            try:
                self.proc.kill()
                self.proc.wait(5)
            except Exception:  # noqa
                pass
        shutil.rmtree(self.profile, ignore_errors=True)


async def main():
    browser = None
    loop = asyncio.get_event_loop()
    reader = asyncio.StreamReader()
    protocol = asyncio.StreamReaderProtocol(reader)
    await loop.connect_read_pipe(lambda: protocol, sys.stdin)
    while True:
        line = await reader.readline()
        if not line:
            break
        line = line.decode("utf-8").strip()
        if not line:
            continue
        try:
            cmd = json.loads(line)
        except Exception as e:  # noqa
            print(json.dumps({"ok": False, "error": f"bad json: {e}"}), flush=True)
            continue
        out = {"id": cmd.get("id")}
        try:
            what = cmd.get("cmd")
            if what == "open":
                if browser is None:
                    browser = Browser(int(cmd.get("width", 1280)), int(cmd.get("height", 800)), cmd.get("profile_dir"))
                    await browser.connect()
                else:
                    await browser.set_size(int(cmd.get("width", browser.width)), int(cmd.get("height", browser.height)))
                await browser.call("Page.navigate", {"url": cmd["url"]})
                out["ok"] = True
            elif what == "wait":
                ok, val = await browser.wait_for(cmd["expr"], float(cmd.get("timeout", 10)))
                out.update({"ok": ok, "value": val})
            elif what == "eval":
                ok, val = await browser.evaluate(cmd["expr"])
                out.update({"ok": ok, "value": val})
            elif what == "resize":
                await browser.set_size(int(cmd["width"]), int(cmd["height"]))
                out["ok"] = True
            elif what == "shot":
                out["ok"] = await browser.screenshot(cmd["path"])
            elif what == "drag":
                await browser.drag(cmd["from"], cmd["to"], int(cmd.get("steps", 8)), bool(cmd.get("touch", True)))
                out["ok"] = True
            elif what == "tap":
                at = cmd["at"]
                await browser.pointer("start", at[0], at[1], bool(cmd.get("touch", True)))
                await browser.pointer("end", at[0], at[1], bool(cmd.get("touch", True)))
                out["ok"] = True
            elif what == "press":
                at = cmd["at"]
                await browser.pointer("start", at[0], at[1], bool(cmd.get("touch", True)))
                await asyncio.sleep(float(cmd.get("ms", 700)) / 1000.0)
                await browser.pointer("end", at[0], at[1], bool(cmd.get("touch", True)))
                out["ok"] = True
            elif what == "files":
                doc = await browser.call("DOM.getDocument", {"depth": 0})
                q = await browser.call("DOM.querySelector", {"nodeId": doc["result"]["root"]["nodeId"], "selector": cmd["selector"]})
                node = q.get("result", {}).get("nodeId", 0)
                if node:
                    await browser.call("DOM.setFileInputFiles", {"nodeId": node, "files": cmd["files"]})
                out["ok"] = bool(node)
            elif what == "logs":
                out.update({"ok": True, "logs": browser.logs[-50:] if browser else []})
            elif what == "restart":
                if browser is not None:
                    browser.close()
                    browser = None
                out["ok"] = True
            elif what == "quit":
                if browser is not None:
                    browser.close()
                    browser = None
                out["ok"] = True
                print(json.dumps(out), flush=True)
                break
            else:
                out.update({"ok": False, "error": "unknown command"})
        except Exception as e:  # noqa
            out.update({"ok": False, "error": f"{type(e).__name__}: {e}"})
        print(json.dumps(out), flush=True)
    if browser is not None:
        browser.close()


if __name__ == "__main__":
    asyncio.run(main())
