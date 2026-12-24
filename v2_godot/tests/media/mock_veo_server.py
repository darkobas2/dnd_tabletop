#!/usr/bin/env python3
"""Local mock of the Gemini API Veo and image endpoints (no network, no cost) for the Veo and portrait test suites.

  GET  /v1beta/models?pageSize=&pageToken=          -> the model list from --models (paginated)
  POST /v1beta/models/<model>:predictLongRunning     -> {"name": "models/<model>/operations/<id>"}
  GET  /v1beta/models/<model>/operations/<id>        -> done:false (--polls times), then the scenario's result
  GET  /v1beta/files/<id>:download?alt=media         -> 302 -> /blob/<id>.mp4
  GET  /blob/<id>.mp4                                -> the operation's video file
  POST /__mock/scenario {"mode", "polls", "video", "apply_to_existing"} -> operations submitted afterwards
                                                        (and existing ones with apply_to_existing)
  GET  /__mock/requests                              -> summaries of every generation request (no payloads)
  POST /v1beta/models/<model>:generateContent        -> the image scenario's answer
  POST /__mock/image_scenario {"mode", "image", "delay"} -> image requests made afterwards
  GET  /__mock/image_requests                        -> summaries of every image request (no payloads)
  The download site (SiteAccount): /api/gemini/v1beta/... is the API above with "Authorization: Bearer 5e_..." as
  the key; POST /api/login {"user", "pass"} -> a token when pass is "right"; GET /api/me; POST /api/logout.

Scenario modes: ok, block (safety filter), op_error, submit_500, quota (429), bad_request (400), download_404,
drop_poll (closes the connection on every poll), drop_poll_once (only the first poll), hang_poll (sleeps 5 s).
MOCK_BLOCK=1 in the environment makes "block" the default mode.
Image modes: png, jpeg (the scenario's "image" file as it is), thought (a thought image first, then the image),
image_safety (finishReason IMAGE_SAFETY), block (promptFeedback.blockReason), text_stop (a text refusal with STOP),
not_image, bad_request (400), quota (429), server_error (500), hang (sleeps "delay" seconds, then answers png),
site_limit (the site's daily limit, 429 SITE_LIMIT).

The API key is required on every API call but is NEVER logged or stored: only the first 12 hex digits of its
SHA-256 are recorded, so tests can prove the key was sent without the key ever touching the disk.
"""
import argparse, base64, hashlib, json, os, socket, sys, threading, time, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

ARGS = None
LOCK = threading.RLock()   # never held while sending a response (send_response() logs, and log() takes it too)
STATE = {"scenario": {"mode": "block" if os.environ.get("MOCK_BLOCK") == "1" else "ok", "polls": 2, "video": ""},
         "ops": {}, "requests": [], "models": [], "image_scenario": {"mode": "png", "image": "", "delay": 0},
         "image_requests": [], "tts_scenario": {"mode": "stream", "delay": 0.05}, "tts_requests": []}
# Streamed speech: these pieces of 16-bit PCM, one step.delta each (the last one has an odd length on purpose).
TTS_PIECES = (bytes(range(0, 200)), bytes(range(200, 256)) + bytes(100), bytes(51))
IMAGE_SIZES = ("1K", "2K", "4K")
# Gemini 3 image models; 1:4, 4:1, 1:8 and 8:1 are Nano Banana 2 only.
ASPECT_RATIOS = ("1:1", "2:3", "3:2", "3:4", "4:3", "4:5", "5:4", "9:16", "16:9", "21:9", "1:4", "4:1", "1:8", "8:1")
USAGE = {"promptTokenCount": 818, "candidatesTokenCount": 1120, "thoughtsTokenCount": 412, "totalTokenCount": 2350,
         "candidatesTokensDetails": [{"modality": "IMAGE", "tokenCount": 1120}]}
BAD_KEY = "BAD-KEY"


def log(msg):
    if ARGS.log:
        with LOCK, open(ARGS.log, "a") as f:
            f.write(time.strftime("%H:%M:%S ") + msg + "\n")


def key_hash(key):
    return hashlib.sha256(key.encode()).hexdigest()[:12] if key else ""


def image_summary(obj, key):
    img = obj.get(key)
    if img is None:
        raise ValueError(f"{key}: absent")
    if "inlineData" in img:
        raise ValueError("`inlineData` isn't supported by this model.")
    d = {"mimeType": img["mimeType"], "data": img["bytesBase64Encoded"]}
    raw = base64.b64decode(d["data"], validate=True)
    kind = "PNG" if raw[:8] == b"\x89PNG\r\n\x1a\n" else ("JPEG" if raw[:3] == b"\xff\xd8\xff" else "??")
    if d["mimeType"] not in ("image/png", "image/jpeg"):
        raise ValueError(f"{key}: bad mimeType {d['mimeType']}")
    if (kind == "PNG") != (d["mimeType"] == "image/png") or kind == "??":
        raise ValueError(f"{key}: mimeType {d['mimeType']} does not match the {kind} data")
    return {"mime": d["mimeType"], "kind": kind, "bytes": len(raw), "sha": hashlib.sha256(raw).hexdigest()[:12]}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def _json(self, code, obj, headers=None):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=UTF-8")
        self.send_header("Content-Length", str(len(body)))
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def _error(self, code, status, message, reason=None):
        err = {"code": code, "message": message, "status": status}
        if reason:
            err["details"] = [{"@type": "type.googleapis.com/google.rpc.ErrorInfo", "reason": reason,
                               "domain": "googleapis.com"}]
        return self._json(code, {"error": err})

    def _drop(self):
        self.close_connection = True
        try:
            self.connection.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass

    def _key_ok(self):
        key = self.headers.get("x-goog-api-key", "")
        auth = self.headers.get("Authorization", "")
        if not key and getattr(self, "via_site", False) and auth.startswith("Bearer 5e_"):
            key = auth[len("Bearer "):]
        if not key:
            self._error(403, "PERMISSION_DENIED", "Method doesn't allow unregistered callers (callers without "
                        "established identity). Please use API Key or other form of API consumer identity to call this API.")
            return None
        if key == BAD_KEY:
            self._error(400, "INVALID_ARGUMENT", "API key not valid. Please pass a valid API key.", "API_KEY_INVALID")
            return None
        return key

    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        body = self.rfile.read(n)
        if self._site(body):
            return
        path = urlparse(self.path).path
        if path == "/__mock/scenario":
            cfg = json.loads(body or b"{}")
            with LOCK:
                STATE["scenario"] = {"mode": cfg.get("mode", "ok"), "polls": int(cfg.get("polls", 2)),
                                     "video": cfg.get("video", "")}
                if cfg.get("apply_to_existing"):
                    for rec in STATE["ops"].values():
                        rec["scenario"] = dict(STATE["scenario"])
            log(f"SCENARIO {STATE['scenario']}")
            return self._json(200, {"ok": True})
        if path == "/__mock/image_scenario":
            cfg = json.loads(body or b"{}")
            with LOCK:
                STATE["image_scenario"] = {"mode": cfg.get("mode", "png"), "image": cfg.get("image", ""),
                                           "delay": float(cfg.get("delay", 0))}
            log(f"IMAGE SCENARIO {STATE['image_scenario']}")
            return self._json(200, {"ok": True})
        if path == "/__mock/tts_scenario":
            cfg = json.loads(body or b"{}")
            with LOCK:
                STATE["tts_scenario"] = {"mode": cfg.get("mode", "stream"), "delay": float(cfg.get("delay", 0.05))}
                STATE["tts_requests"] = []
            return self._json(200, {"ok": True})
        if path.endswith("/interactions"):
            return self._interactions(body)
        if path.endswith(":generateContent") and "tts" in path:
            return self._tts_unary(path, body)
        if path.endswith(":generateContent"):
            return self._generate_content(path, body)
        if not path.endswith(":predictLongRunning"):
            return self._error(404, "NOT_FOUND", "not found")
        key = self._key_ok()
        if key is None:
            return
        model = path.split("/models/")[1].split(":")[0]
        if not any(m["name"] == "models/" + model and "predictLongRunning" in m.get("supportedGenerationMethods", [])
                   for m in STATE["models"]):
            return self._error(404, "NOT_FOUND", f"models/{model} is not found for API version v1beta, or is not "
                               "supported for predictLongRunning. Call ListModels to see the list of available models "
                               "and their supported methods.")
        try:
            req = json.loads(body)
            inst = req["instances"][0]
            if not (isinstance(inst["prompt"], str) and inst["prompt"].strip()):
                raise ValueError("empty prompt")
            params = req.get("parameters", {})
            unknown = set(params) - {"aspectRatio", "resolution", "durationSeconds", "negativePrompt", "seed",
                                     "personGeneration", "numberOfVideos"}
            if unknown:
                raise ValueError(f"unknown parameters {sorted(unknown)}")
            summary = {"model": model, "params": params, "prompt": inst["prompt"],
                       "prompt_words": len(inst["prompt"].split()), "body_kb": n // 1024,
                       "image": image_summary(inst, "image"), "lastFrame": image_summary(inst, "lastFrame"),
                       "key_sha": key_hash(key)}
        except Exception as e:  # noqa: BLE001 - the mock reports every malformed body as 400
            return self._error(400, "INVALID_ARGUMENT", f"bad request: {e}")
        with LOCK:
            scen = dict(STATE["scenario"])
            STATE["requests"].append(summary)
        if scen["mode"] == "submit_500":
            return self._error(500, "INTERNAL", "Internal error encountered.")
        if scen["mode"] == "quota":
            return self._error(429, "RESOURCE_EXHAUSTED", "You exceeded your current quota, please check your plan "
                               "and billing details.")
        if scen["mode"] == "bad_request":
            return self._error(400, "INVALID_ARGUMENT", "Request contains an invalid argument.")
        op = uuid.uuid4().hex[:12]
        with LOCK:
            STATE["ops"][op] = {"polls": 0, "scenario": scen, "model": model}
        log(f"POST {model} body={n // 1024}KB words={summary['prompt_words']} params={json.dumps(params, sort_keys=True)}"
            f" image={summary['image']['kind']} {summary['image']['bytes'] // 1024}KB"
            f" lastFrame={summary['lastFrame']['kind']} key_sha={summary['key_sha']} mode={scen['mode']}")
        self._json(200, {"name": f"models/{model}/operations/{op}"})

    def _interactions(self, body):
        """Streamed speech (modes: stream, unsupported = 404, error = an error event after one piece, error_first = one
        before any audio, as 2.5 models answer, slow)."""
        key = self._key_ok()
        if key is None:
            return
        try:
            req = json.loads(body)
            assert req.get("stream") is True, "stream must be true"
            assert req["response_format"]["type"] == "audio", "response_format.type must be audio"
            text = req["input"][0]["content"][0]["text"]
            voice = req["generation_config"]["speech_config"][0]["voice"]
        except Exception as e:  # noqa: BLE001
            return self._error(400, "INVALID_ARGUMENT", f"bad request: {e}")
        with LOCK:
            scen = dict(STATE["tts_scenario"])
            STATE["tts_requests"].append({"kind": "stream", "model": req.get("model"), "text": text, "voice": voice,
                                          "key_sha": key_hash(key)})
        if scen["mode"] == "unsupported":
            return self._error(404, "NOT_FOUND", f"models/{req.get('model')} does not support streamed speech.")
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Transfer-Encoding", "chunked")
        self.end_headers()

        def send(obj):
            raw = ("data: " + json.dumps(obj) + "\r\n\r\n").encode()
            # split each event in two writes so a client must join pieces of a line
            for part in (raw[:7], raw[7:]):
                self.wfile.write(f"{len(part):x}\r\n".encode() + part + b"\r\n")
                self.wfile.flush()
                time.sleep(scen["delay"] / 2)

        try:
            send({"event_type": "interaction.created", "interaction": {"id": "i1", "status": "in_progress"}})
            for i, piece in enumerate(TTS_PIECES):
                if scen["mode"] == "error_first":
                    send({"event_type": "error", "error": {"code": "invalid_request",
                          "message": "Audio MIME type AUDIO_L16 is not supported for models/x"}})
                    break
                send({"event_type": "step.delta", "index": 0, "delta": {"type": "audio", "mime_type": "audio/l16",
                      "sample_rate": 24000, "data": base64.b64encode(piece).decode()}})
                if scen["mode"] == "error" and i == 0:
                    send({"event_type": "error", "error": {"code": "internal", "message": "mock failure"}})
                    break
                if scen["mode"] == "slow":
                    time.sleep(1.0)
            else:
                send({"event_type": "interaction.completed", "interaction": {"id": "i1", "status": "completed"}})
                raw = b"data: [DONE]\r\n\r\n"   # Google ends the stream like this
                self.wfile.write(f"{len(raw):x}\r\n".encode() + raw + b"\r\n")
            self.wfile.write(b"0\r\n\r\n")
            self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            log("TTS stream: the client hung up")
            with LOCK:
                STATE["tts_requests"].append({"kind": "hung_up"})

    def _tts_unary(self, path, body):
        key = self._key_ok()
        if key is None:
            return
        model = path.split("/models/")[1].split(":")[0]
        req = json.loads(body)
        gc = req.get("generationConfig", {})
        voice = gc.get("speechConfig", {}).get("voiceConfig", {}).get("prebuiltVoiceConfig", {}).get("voiceName")
        with LOCK:
            STATE["tts_requests"].append({"kind": "unary", "model": model, "text": req["contents"][0]["parts"][0]["text"],
                                          "voice": voice, "modalities": gc.get("responseModalities")})
        pcm = b"".join(TTS_PIECES)
        return self._json(200, {"candidates": [{"content": {"role": "model", "parts": [{"inlineData": {
            "mimeType": "audio/L16;codec=pcm;rate=24000", "data": base64.b64encode(pcm).decode()}}]}}]})

    def _generate_content(self, path, body):
        key = self._key_ok()
        if key is None:
            return
        model = path.split("/models/")[1].split(":")[0]
        if not any(m["name"] == "models/" + model and "generateContent" in m.get("supportedGenerationMethods", [])
                   for m in STATE["models"]):
            return self._error(404, "NOT_FOUND", f"models/{model} is not found for API version v1beta, or is not "
                               "supported for generateContent.")
        try:
            req = json.loads(body)
            unknown = set(req) - {"store", "contents", "generationConfig", "safetySettings", "systemInstruction"}
            if unknown:
                raise ValueError(f"Invalid JSON payload received. Unknown name {sorted(unknown)[0]!r}")
            parts = req["contents"][0]["parts"]
            texts = [p["text"] for p in parts if "text" in p]
            images = []
            for p in parts:
                if "inlineData" in p:
                    d = p["inlineData"]
                    raw = base64.b64decode(d["data"], validate=True)
                    kind = "PNG" if raw[:8] == b"\x89PNG\r\n\x1a\n" else ("JPEG" if raw[:3] == b"\xff\xd8\xff" else "??")
                    if (kind == "PNG") != (d["mimeType"] == "image/png") or kind == "??":
                        raise ValueError(f"mimeType {d['mimeType']} does not match the {kind} data")
                    images.append({"mime": d["mimeType"], "kind": kind, "bytes": len(raw),
                                   "sha": hashlib.sha256(raw).hexdigest()[:12], "exif": b"Exif" in raw[:4096]})
            gc = req.get("generationConfig", {})
            ic = gc.get("imageConfig", {})
            if ic.get("aspectRatio") not in ASPECT_RATIOS:
                raise ValueError(f"invalid aspectRatio {ic.get('aspectRatio')!r}")
            if ic.get("imageSize") not in IMAGE_SIZES:
                raise ValueError(f"invalid imageSize {ic.get('imageSize')!r} (an uppercase K is required)")
            summary = {"model": model, "store": req.get("store"), "texts": len(texts), "images": images,
                       "prompt": texts[0] if texts else "", "modalities": gc.get("responseModalities"),
                       "aspect": ic.get("aspectRatio"), "size": ic.get("imageSize"), "body_kb": len(body) // 1024,
                       "key_sha": key_hash(key), "via_site": getattr(self, "via_site", False)}
        except Exception as e:  # noqa: BLE001 - every malformed body is a 400
            return self._error(400, "INVALID_ARGUMENT", f"bad request: {e}")
        with LOCK:
            scen = dict(STATE["image_scenario"])
            STATE["image_requests"].append(summary)
        mode = scen["mode"]
        log(f"IMAGE {model} size={summary['size']} store={summary['store']} images={len(images)} "
            f"key_sha={summary['key_sha']} mode={mode}")
        if mode == "bad_request":
            return self._error(400, "INVALID_ARGUMENT", "Request contains an invalid argument.")
        if mode == "quota":
            return self._error(429, "RESOURCE_EXHAUSTED", "You exceeded your current quota, please check your plan "
                               "and billing details.")
        if mode == "site_limit":
            return self._error(429, "SITE_LIMIT", "You have made today's 10 AI portraits on 5e.illegal.audio.")
        if mode == "server_error":
            return self._error(500, "INTERNAL", "Internal error encountered.")
        if mode == "hang":
            time.sleep(scen["delay"] or 5)
            mode = "png"
        if mode == "block":
            return self._json(200, {"promptFeedback": {"blockReason": "SAFETY",
                                                       "blockReasonMessage": "The prompt was blocked (mock)."},
                                    "usageMetadata": {"promptTokenCount": 818, "totalTokenCount": 818}})
        cand = {"content": {"role": "model", "parts": []}, "finishReason": "STOP", "index": 0}
        if mode == "image_safety":
            cand["finishReason"] = "IMAGE_SAFETY"
            cand["finishMessage"] = "Unable to show the generated image (mock)."
        elif mode == "text_stop":
            cand["content"]["parts"].append({"text": "I can't create images of real people in this style (mock)."})
        elif mode == "not_image":
            cand["content"]["parts"].append({"inlineData": {"mimeType": "image/png",
                                                            "data": base64.b64encode(b"not an image").decode()}})
        else:
            with open(scen["image"], "rb") as f:
                data = f.read()
            mime = "image/png" if data[:8] == b"\x89PNG\r\n\x1a\n" else "image/jpeg"
            if mode == "thought":
                cand["content"]["parts"].append({"inlineData": {"mimeType": "image/png",
                                                                "data": base64.b64encode(b"\x89PNG\r\n\x1a\nthought").decode()},
                                                 "thought": True})
                cand["content"]["parts"].append({"text": "Here is the token.", "thought": True})
            cand["content"]["parts"].append({"text": "Here is your token."})
            cand["content"]["parts"].append({"inlineData": {"mimeType": mime, "data": base64.b64encode(data).decode()}})
        return self._json(200, {"candidates": [cand], "usageMetadata": USAGE, "modelVersion": model})

    def _site(self, body=b""):
        """The download site's own API, and its Gemini pass-through rewritten to the plain API; True = answered."""
        self.via_site = self.path.startswith("/api/gemini/")
        if self.via_site:
            self.path = self.path[len("/api/gemini"):]
            return False
        path = urlparse(self.path).path
        if path == "/api/login":
            cfg = json.loads(body or b"{}")
            if cfg.get("pass") != "right":
                self._json(401, {"error": "wrong_login", "message": "Wrong user or password."})
            else:
                self._json(200, {"token": "5e_mocktoken", "user": cfg.get("user", "")})
            return True
        if path == "/api/me":
            ok = self.headers.get("Authorization", "").startswith("Bearer 5e_")
            self._json(200 if ok else 401, {"user": "mock", "limits": {"portrait": 10, "figure": 2},
                                            "used": {"portrait": 3, "figure": 0}} if ok else
                       {"error": "signed_out", "message": "Sign in to 5e.illegal.audio again."})
            return True
        if path == "/api/logout":
            self._json(200, {"ok": True})
            return True
        if path.startswith("/api/figures") or path == "/__mock/figure_scenario" or path == "/__mock/figures":
            self._figures(path, body)
            return True
        return False

    def _figures(self, path, body):
        """3D figures through the site: queued, then two steps of work per poll, then done (or failed / over the limit)."""
        with LOCK:
            figs = STATE.setdefault("figures", {})
            scen = STATE.setdefault("figure_scenario", {"mode": "ok", "glb": ""})
            if path == "/__mock/figure_scenario":
                scen.update(json.loads(body or b"{}"))
                return self._json(200, {"ok": True})
            if path == "/__mock/figures":
                return self._json(200, {"figures": figs})
            if not self.headers.get("Authorization", "").startswith("Bearer 5e_"):
                return self._json(401, {"error": "signed_out", "message": "Sign in to 5e.illegal.audio again."})
            if path == "/api/figures" and self.command == "POST":
                if scen["mode"] == "limit":
                    return self._json(429, {"error": "limit", "message": "You have ordered today's 2 3D figures on 5e.illegal.audio. More tomorrow."})
                fid = "%024x" % (len(figs) + 1)
                figs[fid] = {"status": "queued", "polls": 0, "png": len(body), "name": parse_qs(urlparse(self.path).query).get("name", [""])[0],
                             "png_ok": body[:4] == b"\x89PNG", "deleted": False}
                return self._json(200, {"id": fid, "status": "queued", "stage": "", "progress": 0, "position": 2, "message": ""})
            parts = path.split("/")
            fid = parts[3] if len(parts) > 3 else ""
            f = figs.get(fid)
            if f is None or f["deleted"]:
                return self._json(404, {"error": "not_found", "message": "This figure is gone from 5e.illegal.audio."})
            if self.command == "DELETE":
                f["deleted"] = True
                return self._json(200, {"ok": True})
            if len(parts) > 4 and parts[4] == "glb":
                data = open(scen["glb"], "rb").read()
                self.send_response(200)
                self.send_header("Content-Type", "model/gltf-binary")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                return
            f["polls"] += 1
            steps = [("queued", "", 0.0), ("working", "views", 0.3), ("working", "mesh", 0.7)]
            if f["polls"] < len(steps):
                f["status"], stage, prog = steps[f["polls"]]
            elif scen["mode"] == "fail":
                f["status"], stage, prog = "failed", "", 0.0
            else:
                f["status"], stage, prog = "done", "done", 1.0
            return self._json(200, {"id": fid, "status": f["status"], "stage": stage, "progress": prog, "position": 1,
                                    "message": "The figure could not be made on the server. The daily count was given back."
                                    if f["status"] == "failed" else ""})

    def do_DELETE(self):
        if not self._site():
            self._json(404, {})

    def do_GET(self):
        if self._site():
            return
        u = urlparse(self.path)
        p = u.path
        if p == "/__mock/requests":
            with LOCK:
                reqs = list(STATE["requests"])
            return self._json(200, {"requests": reqs})
        if p == "/__mock/tts_requests":
            with LOCK:
                reqs = list(STATE["tts_requests"])
            return self._json(200, {"requests": reqs})
        if p == "/__mock/image_requests":
            with LOCK:
                reqs = list(STATE["image_requests"])
            return self._json(200, {"requests": reqs})
        if p == "/v1beta/models":
            if self._key_ok() is None:
                return
            q = parse_qs(u.query)
            size = min(int(q.get("pageSize", ["50"])[0]), ARGS.max_page_size)
            start = int(q.get("pageToken", ["0"])[0] or 0)
            page = STATE["models"][start:start + size]
            out = {"models": page}
            if start + size < len(STATE["models"]):
                out["nextPageToken"] = str(start + size)
            return self._json(200, out)
        if "/operations/" in p:
            if self._key_ok() is None:
                return
            op = p.rsplit("/", 1)[1]
            with LOCK:
                rec = STATE["ops"].get(op)
                if rec:
                    rec["polls"] += 1
            if rec is None:
                return self._error(404, "NOT_FOUND", f"Operation {op} not found.")
            mode = rec["scenario"]["mode"]
            if mode == "drop_poll" or (mode == "drop_poll_once" and rec["polls"] == 1):
                return self._drop()
            if mode == "hang_poll":
                time.sleep(5)
            name = p.split("/v1beta/", 1)[1]
            if rec["polls"] <= rec["scenario"]["polls"]:
                return self._json(200, {"name": name, "done": False,
                                        "metadata": {"@type": "type.googleapis.com/google.ai.generativelanguage.v1beta.PredictLongRunningMetadata"}})
            if mode == "block":
                return self._json(200, {"name": name, "done": True, "response": {
                    "@type": "type.googleapis.com/google.ai.generativelanguage.v1beta.PredictLongRunningResponse",
                    "generateVideoResponse": {"raiMediaFilteredCount": 1, "raiMediaFilteredReasons": [
                        "Your current safety settings for person generation blocked 1 video (mock)."]}}})
            if mode == "op_error":
                return self._json(200, {"name": name, "done": True, "error": {
                    "code": 13, "message": "Video generation failed due to an internal error (mock)."}})
            uri = f"http://127.0.0.1:{self.server.server_address[1]}/v1beta/files/{op}:download?alt=media"
            return self._json(200, {"name": name, "done": True, "response": {
                "@type": "type.googleapis.com/google.ai.generativelanguage.v1beta.PredictLongRunningResponse",
                "generateVideoResponse": {"generatedSamples": [{"video": {"uri": uri}}]}}})
        if ":download" in p:
            if self._key_ok() is None:
                return
            op = p.split("/files/")[1].split(":")[0]
            rec = STATE["ops"].get(op)
            if rec is None or rec["scenario"]["mode"] == "download_404":
                return self._error(404, "NOT_FOUND", "File not found (it may have expired).")
            self.send_response(302)
            self.send_header("Location", f"/blob/{op}.mp4")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if p.startswith("/blob/"):
            op = p[len("/blob/"):].split(".")[0]
            rec = STATE["ops"].get(op)
            video = (rec["scenario"]["video"] if rec and rec["scenario"]["video"] else ARGS.video)
            with open(video, "rb") as f:
                data = f.read()
            self.send_response(200)
            self.send_header("Content-Type", "video/mp4")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        self._error(404, "NOT_FOUND", "not found")

    def log_message(self, fmt, *args):
        log("HTTP " + (fmt % args))


def main():
    global ARGS
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=0, help="0 = pick a free port (see --port-file)")
    ap.add_argument("--port-file", default="", help="written with the bound port once listening")
    ap.add_argument("--video", required=True, help="default mp4 served as the generated video")
    ap.add_argument("--models", required=True, help="JSON file with {\"models\": [...]} as returned by ListModels")
    ap.add_argument("--log", default="", help="request log (never contains the API key)")
    ap.add_argument("--max-page-size", type=int, default=1000)
    ap.add_argument("--parent-pid", type=int, default=0, help="exit when this process is gone (test crashed)")
    ARGS = ap.parse_args()
    with open(ARGS.models) as f:
        STATE["models"] = json.load(f)["models"]
    class Server(ThreadingHTTPServer):
        def handle_error(self, request, client_address):   # clients that time out / hang up: log, no traceback
            log(f"connection error from {client_address}: {sys.exc_info()[1]!r}")

    srv = Server(("127.0.0.1", ARGS.port), Handler)
    srv.daemon_threads = True
    if ARGS.port_file:
        tmp = ARGS.port_file + ".tmp"
        with open(tmp, "w") as f:
            f.write(str(srv.server_address[1]))
        os.replace(tmp, ARGS.port_file)
    log(f"listening on {srv.server_address[1]}")
    if ARGS.parent_pid > 0:
        def watchdog():
            while True:
                time.sleep(1.0)
                try:
                    os.kill(ARGS.parent_pid, 0)
                except OSError:
                    log("parent gone, exiting")
                    os._exit(0)
        threading.Thread(target=watchdog, daemon=True).start()
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
