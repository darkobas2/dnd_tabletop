#!/usr/bin/env python3
"""Figure runner on the GPU server (darkllm:~/opt/mini3d/runner.py, systemd user unit figure-runner.service).

Takes 3D figure jobs from 5e.illegal.audio (/api/runner/, signed in as a user with runner = 1; the token in
~/opt/mini3d/runner/token), makes each one like pc_figure.sh does (front view with Qwen-Image-Edit, mesh with
Hunyuan3D-2, rig with Blender's bpy) and uploads the rigged .glb. Reports the stage and an estimated progress every
REPORT_S seconds; the estimates learn from the last runs (runner/durations.json). A job the player deleted stops.
--once: one job (if any), then exit. Standard library only.
"""
import fcntl, glob, json, os, subprocess, sys, threading, time, urllib.error, urllib.request

SITE = os.environ.get("DND_SITE_URL", "https://5e.illegal.audio").rstrip("/")
HOME = os.path.expanduser("~/opt/mini3d")
STATE = os.path.join(HOME, "runner")
WORK = os.path.join(STATE, "work")
POLL_S = 20
REPORT_S = 10
# Stages: name, share of the bar, first-guess seconds.
STAGES = [("views", 0.05, 10), ("mesh", 0.85, 120), ("rig", 0.07, 15), ("upload", 0.03, 5)]
STAGE_NAMES = {s[0] for s in STAGES}
# Shared with pc_figure.sh: one figure on the GPU at a time.
GPU_LOCK = os.path.join(HOME, ".gpu.lock")
ENV = dict(os.environ, TORCH_ROCM_AOTRITON_ENABLE_EXPERIMENTAL="1")


def log(*a):
    print(time.strftime("%Y-%m-%d %H:%M:%S"), *a, flush=True)


def call(method, path, body=None, ctype="application/json", raw=False):
    """(status, data): data is the parsed JSON, or bytes with raw."""
    tok = open(os.path.join(STATE, "token")).read().strip()
    if isinstance(body, (dict, list)):
        body = json.dumps(body).encode()
    req = urllib.request.Request(SITE + path, data=body, method=method,
                                 headers={"Authorization": "Bearer " + tok, "Content-Type": ctype,
                                          "User-Agent": "5e-figure-runner/1"})
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            data = r.read()
            return r.status, (data if raw else (json.loads(data) if data else {}))
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read() or b"{}")
        except ValueError:
            return e.code, {}


class Cancelled(Exception):
    pass


class Job:
    def __init__(self, job_id, name):
        self.id, self.name = job_id, name
        self.stage, self.stage_start, self.cancelled = "starting", time.time(), False
        self.durations = load_durations()
        self.proc = None
        self.lock = threading.Lock()

    def progress(self):
        done = 0.0
        for name, share, guess in STAGES:
            if name == self.stage:
                expect = self.durations.get(name, guess)
                return min(0.99, done + share * min(0.95, (time.time() - self.stage_start) / max(expect, 1)))
            done += share
        return 0.0

    def report(self):
        status, data = call("POST", f"/api/runner/{self.id}/progress", {"stage": self.stage, "progress": self.progress()})
        if status == 410:
            self.cancelled = True
            with self.lock:
                if self.proc and self.proc.poll() is None:
                    self.proc.kill()

    def enter(self, stage, report=True):
        if self.stage in STAGE_NAMES:
            took = time.time() - self.stage_start
            old = self.durations.get(self.stage)
            self.durations[self.stage] = took if old is None else 0.6 * old + 0.4 * took
        self.stage, self.stage_start = stage, time.time()
        if not report:
            return
        self.report()
        if self.cancelled:
            raise Cancelled()

    def run(self, cmd, cwd=HOME):
        log(cmd if isinstance(cmd, str) else " ".join(cmd))
        with self.lock:
            self.proc = subprocess.Popen(["bash", "-c", cmd if isinstance(cmd, str) else " ".join(cmd)], cwd=cwd, env=ENV,
                                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        out = self.proc.communicate()[0]
        if self.cancelled:
            raise Cancelled()
        if self.proc.returncode != 0:
            raise RuntimeError(out[-1500:])
        return out


def load_durations():
    try:
        return json.load(open(os.path.join(STATE, "durations.json")))
    except (OSError, ValueError):
        return {}


def save_durations(d):
    json.dump(d, open(os.path.join(STATE, "durations.json"), "w"))


def make(job):
    stem = "site_" + job.id
    for d in ("player_sprites", "views/player_sprites", "figures/player_sprites"):
        os.makedirs(os.path.join(HOME, d), exist_ok=True)
    token = os.path.join(HOME, "player_sprites", stem + ".png")
    status, png = call("GET", f"/api/runner/{job.id}/token", raw=True)
    if status != 200:
        raise Cancelled() if status == 410 else RuntimeError(f"token download: HTTP {status}")
    open(token, "wb").write(png)
    jobs = os.path.join(WORK, stem + ".json")
    json.dump([{"src": f"player_sprites/{stem}.png", "folder": "player_sprites", "stem": stem, "kind": "keep",
                "what": "a character"}], open(jobs, "w"))
    view = os.path.join(HOME, "views/player_sprites", stem + ".png")
    mesh = os.path.join(HOME, "figures/player_sprites", stem + ".glb")
    rigged = os.path.join(WORK, stem + ".glb")
    preview = os.path.join(WORK, stem + "_rig")
    try:
        job.enter("views")
        subprocess.run(["curl", "-s", "-X", "POST", "localhost:8080/api/models/unload"], capture_output=True)  # llama-swap reloads on demand
        job.run(f"source venv_edit/bin/activate && python views.py {jobs} . views")
        if not os.path.exists(view):
            raise RuntimeError("no front view came out")
        job.enter("mesh")
        job.run(f"source venv/bin/activate && python figs3d.py {jobs} views figures")
        if not os.path.exists(mesh):
            raise RuntimeError("no mesh came out")
        job.enter("rig")
        # The preview path must be given: bpy leaves the --options where the script would take them for one.
        job.run(["venv_rig/bin/python", "-I", "rig/rig_figure.py", mesh, rigged, preview, "--kind=humanoid", "--head=S"])
        job.enter("upload")
        with open(rigged, "rb") as f:
            status, data = call("PUT", f"/api/runner/{job.id}/glb", f.read(), ctype="model/gltf-binary")
        if status == 410:
            raise Cancelled()
        if status != 200:
            raise RuntimeError(f"upload: HTTP {status} {data}")
        job.enter("done", report=False)   # the site already says done (and answers 410 from now on)
        save_durations(job.durations)
    finally:
        for p in [token, jobs, view, mesh, rigged] + glob.glob(preview + "*"):
            if os.path.exists(p):
                os.remove(p)


def heartbeat(job, stop):
    while not stop.wait(REPORT_S):
        job.report()


def main():
    once = "--once" in sys.argv
    os.makedirs(WORK, exist_ok=True)
    log("figure runner for", SITE)
    while True:
        try:
            status, data = call("POST", "/api/runner/claim")
        except OSError as e:
            log("site unreachable:", e)
            time.sleep(POLL_S)
            continue
        if status != 200:
            if status != 204:
                log("claim: HTTP", status, data)
            if once:
                return 0
            time.sleep(POLL_S)
            continue
        job = Job(data["id"], data.get("name", ""))
        log("job", job.id, job.name)
        stop = threading.Event()
        threading.Thread(target=heartbeat, args=(job, stop), daemon=True).start()
        t = time.time()
        try:
            job.stage = "waiting for the GPU"
            with open(GPU_LOCK, "w") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                make(job)
            log("done", job.id, f"{time.time() - t:.0f}s")
        except Cancelled:
            log("cancelled", job.id)
        except Exception as e:  # noqa: BLE001 - every failure goes back to the player
            log("failed", job.id, str(e)[-600:])
            call("POST", f"/api/runner/{job.id}/fail", {"message": "The figure could not be made on the server. The daily count was given back."})
        finally:
            stop.set()
        if once:
            return 0


if __name__ == "__main__":
    sys.exit(main())
