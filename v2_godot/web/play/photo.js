"use strict";
// An AI token from a photo of the player (ROADMAP §7): the consent screen (English and Slovenian, 18 or older), the
// phone's own camera through a file input (plain HTTP allows no camera in the page), a square crop at most 1024 px
// re-encoded as JPEG (no EXIF or location survives; an iPhone's HEIC becomes JPEG), the upload in chunks on the
// socket, then the DM's work and the draft: use it, try again, or withdraw. An accepted token can be withdrawn later.
(function () {
  var A = window.App;
  if (!A || A.TV) return;
  var S = A.S, el = A.el, add = A.add, clear = A.clear, button = A.button;
  var MAX_SIDE = 1024;
  var QUALITY = 0.85;
  var CHUNK = 12 * 1024;
  var STYLES = [["realistic", "Realistic"], ["sticker", "Sticker"], ["classic", "Classic"], ["painted", "Painted"]];
  var consent = null;
  var shown = { step: "", status: "" };
  var P = window.__photo = { step: "", lang: "en+sl", adult: false, img: null, url: "", crop: null, style: "realistic", extra: "",
    job: "", sent: 0, total: 0, bytes: 0, size: [0, 0], error: "" };

  fetch("/app/consent.json").then(function (r) { return r.json(); }).then(function (c) { consent = c; render(); })
    .catch(function () { /* the button stays off without the consent text */ });

  // The identity card's entry: the button, or how far a photo got; with an accepted AI token, withdrawing it.
  A.photoEntry = function (cardEl) {
    var st = S.me && S.me.portrait;
    if (st) {
      var row = add(cardEl, el("div", "photostate"));
      add(row, el("span", "grow", "📷 " + st.text));
      if (st.state !== "removing") add(row, button("ghost small", st.state === "review" ? "See it" : "Open", open));
      return;
    }
    if (A.policy().portraits && consent) add(cardEl, button("ghost wide", "🎨 AI token from a photo", function () { P.step = "consent"; open(); }));
    // Like withdrawing a photo, this works on a paused phone too.
    if (A.sheet().portrait) add(cardEl, button("ghost wide", "Remove my AI token", confirmRemove)).id = "photo-remove";
  };

  // The consent screen promised it: the consent ends now, the DM deletes the token and the portrait.
  function confirmRemove() {
    var panel = A.openSheet("Remove my AI token", "remove");
    add(panel, el("p", "", "Your consent ends now. The DM deletes the token and the portrait made from your photo, and your " +
      "character gets a token from the library. Google's own copy expires after 55 days."));
    var go = add(panel, button("primary wide", "Withdraw my consent", function () {
      A.act({ t: "portrait_answer", answer: "remove", cb: function (a) {
        if (a.ok) A.toast("Your consent is withdrawn; the DM deletes your AI token.", "good");
        return false;
      } });
      A.closeSheet();
    }));
    go.id = "photo-remove-go";
  }

  function open() {
    var st = S.me && S.me.portrait;
    if (st && !(P.step === "send" && P.total > 0)) P.step = st.state === "review" ? "review" : "status";
    else if (!P.step) P.step = "consent";
    A.$("photo").classList.remove("hidden");
    document.body.classList.add("photo-on");
    render();
  }
  A.openPhoto = open;

  function close() {
    A.$("photo").classList.add("hidden");
    document.body.classList.remove("photo-on");
    if (!(S.me && S.me.portrait) && P.step !== "send") reset();
  }

  function reset() {
    if (P.url) URL.revokeObjectURL(P.url);
    P.step = "";
    P.img = null;
    P.url = "";
    P.crop = null;
    P.adult = false;
    P.error = "";
    P.total = 0;
    P.sent = 0;
  }

  function render() {
    var root = A.$("photo");
    if (root.classList.contains("hidden")) return;
    var top = root.scrollTop;
    clear(root);
    var box = add(root, el("div", "pbox"));
    var head = add(box, el("div", "phead"));
    add(head, el("h2", "grow", "🎨 Your AI token"));
    add(head, button("close", "✕", close));
    var body = add(box, el("div", "pbody"));
    var st = S.me && S.me.portrait;
    // The end of a job comes before the "me" without it: "done" stays.
    if (st && P.step !== "send" && P.step !== "done") P.step = st.state === "review" ? "review" : "status";
    if (P.step === "consent") consentStep(body);
    else if (P.step === "pick") pickStep(body);
    else if (P.step === "crop") cropStep(body);
    else if (P.step === "send") sendStep(body);
    else if (P.step === "review") reviewStep(body, st);
    else if (P.step === "done") doneStep(body);
    else statusStep(body, st);
    // The same step keeps the place the player scrolled to; a new step starts at the top.
    root.scrollTop = P.step === shown.step ? top : 0;
    shown.step = P.step;
    shown.status = JSON.stringify(st || null);
  }

  function consentStep(body) {
    if (!consent) { add(body, el("p", "muted", "Loading…")); return; }
    var langs = A.segment(body, [["en", "English"], ["sl", "Slovenščina"], ["en+sl", "Both"]], P.lang, function (v) { P.lang = v; render(); });
    langs.classList.add("langs");
    (P.lang === "en+sl" ? ["en", "sl"] : [P.lang]).forEach(function (l) {
      var t = consent.text[l];
      var sec = add(body, el("div", "consent"));
      add(sec, el("h3", "", t.title));
      add(sec, el("p", "", t.intro));
      var ul = add(sec, el("ul", ""));
      t.points.forEach(function (p) { add(ul, el("li", "", p)); });
    });
    var lab = add(body, el("label", "check"));
    var cb = add(lab, el("input"));
    cb.type = "checkbox";
    cb.id = "photo-adult";
    cb.checked = P.adult;
    add(lab, el("span", "", (P.lang === "sl" ? [consent.adult.sl] : (P.lang === "en" ? [consent.adult.en] : [consent.adult.en, consent.adult.sl])).join(" · ")));
    var row = add(body, el("div", "row"));
    var agree = add(row, button("primary grow", agreeText(), function () { P.step = "pick"; render(); }));
    agree.id = "photo-agree";
    agree.disabled = !P.adult;
    cb.addEventListener("change", function () { P.adult = cb.checked; agree.disabled = !cb.checked; });
    add(row, button("ghost", declineText(), function () {
      A.toast("No photo. Ask the DM for a token from the library.", "");
      reset();
      close();
    }));
  }

  function agreeText() { return P.lang === "sl" ? consent.text.sl.agree : (P.lang === "en" ? consent.text.en.agree : consent.text.en.agree + " · " + consent.text.sl.agree); }
  function declineText() { return P.lang === "sl" ? consent.text.sl.decline : consent.text.en.decline; }

  function pickStep(body) {
    add(body, el("p", "", "A photo of your face: look at the camera, good light, head and shoulders. It goes to the DM's laptop first."));
    var take = fileInput(true);
    var pick = fileInput(false);
    var b1 = add(body, button("primary wide", "📷 Take a photo", function () { take.click(); }));
    b1.id = "photo-take";
    var b2 = add(body, button("ghost wide", "🖼 Choose a photo", function () { pick.click(); }));
    b2.id = "photo-choose";
    add(body, take);
    add(body, pick);
    if (P.error) add(body, el("p", "warn", P.error));
  }

  // capture="user": the front camera opens directly where the phone supports it, else the chooser.
  function fileInput(camera) {
    var inp = el("input", "hidden");
    inp.type = "file";
    inp.accept = "image/*";
    inp.id = camera ? "photo-camera" : "photo-file";
    if (camera) inp.setAttribute("capture", "user");
    inp.addEventListener("change", function () {
      var f = inp.files && inp.files[0];
      if (f) load(f);
    });
    return inp;
  }

  function load(file) {
    P.error = "";
    if (P.url) URL.revokeObjectURL(P.url);
    P.url = URL.createObjectURL(file);
    var img = new Image();
    img.onload = function () {
      if (img.naturalWidth < 64 || img.naturalHeight < 64) { P.error = "That photo is too small."; render(); return; }
      P.img = img;
      var side = Math.min(img.naturalWidth, img.naturalHeight);
      P.crop = { side: side, x: (img.naturalWidth - side) / 2, y: (img.naturalHeight - side) / 2 };
      P.step = "crop";
      render();
    };
    // The browser could not read it (a HEIC on Android): a JPEG or a new photo works.
    img.onerror = function () { P.error = "This photo cannot be read here. Take a new one, or choose a JPEG."; render(); };
    img.src = P.url;
  }

  // A square of the photo: drag to move, the slider or two fingers to zoom.
  function cropStep(body) {
    add(body, el("p", "muted", "Move the photo so your face sits in the square."));
    var size = Math.min(320, Math.max(200, A.$("photo").clientWidth - 48));
    var cv = add(body, el("canvas", "crop"));
    cv.id = "photo-crop";
    cv.width = size;
    cv.height = size;
    cv.style.width = size + "px";
    cv.style.height = size + "px";
    var img = P.img, c = P.crop;
    var minSide = Math.min(img.naturalWidth, img.naturalHeight);
    function clamp() {
      c.side = Math.max(Math.min(minSide, 96), Math.min(minSide, c.side));
      c.x = Math.max(0, Math.min(img.naturalWidth - c.side, c.x));
      c.y = Math.max(0, Math.min(img.naturalHeight - c.side, c.y));
    }
    function draw() {
      clamp();
      var ctx = cv.getContext("2d");
      ctx.drawImage(img, c.x, c.y, c.side, c.side, 0, 0, size, size);
    }
    var zoom = add(body, el("input", "zoom"));
    zoom.type = "range";
    zoom.min = "1";
    zoom.max = "4";
    zoom.step = "0.05";
    zoom.value = String(minSide / c.side);
    zoom.addEventListener("input", function () {
      var cx = c.x + c.side / 2, cy = c.y + c.side / 2;
      c.side = minSide / Number(zoom.value);
      c.x = cx - c.side / 2;
      c.y = cy - c.side / 2;
      draw();
    });
    var pts = {};
    cv.addEventListener("pointerdown", function (e) { pts[e.pointerId] = [e.clientX, e.clientY]; try { cv.setPointerCapture(e.pointerId); } catch (err) { /* old browsers */ } });
    cv.addEventListener("pointermove", function (e) {
      if (!(e.pointerId in pts)) return;
      var ids = Object.keys(pts);
      var k = c.side / size;
      if (ids.length === 1) {
        c.x -= (e.clientX - pts[e.pointerId][0]) * k;
        c.y -= (e.clientY - pts[e.pointerId][1]) * k;
      } else if (ids.length === 2) {
        var o = pts[ids[0] === String(e.pointerId) ? ids[1] : ids[0]];
        var before = Math.hypot(pts[e.pointerId][0] - o[0], pts[e.pointerId][1] - o[1]);
        var after = Math.hypot(e.clientX - o[0], e.clientY - o[1]);
        if (before > 10 && after > 10) {
          var cx = c.x + c.side / 2, cy = c.y + c.side / 2;
          c.side *= before / after;
          c.x = cx - c.side / 2;
          c.y = cy - c.side / 2;
          zoom.value = String(minSide / Math.max(1, c.side));
        }
      }
      pts[e.pointerId] = [e.clientX, e.clientY];
      draw();
    });
    var up = function (e) { delete pts[e.pointerId]; };
    cv.addEventListener("pointerup", up);
    cv.addEventListener("pointercancel", up);
    draw();
    var row = add(body, el("div", "row"));
    add(row, button("primary grow", "Use this photo", function () { P.step = "send"; render(); })).id = "photo-use";
    add(row, button("ghost", "Another", function () { P.step = "pick"; render(); }));
  }

  function sendStep(body) {
    if (P.total > 0) {
      add(body, el("p", "", P.sent >= P.total ? "Sent. The DM gets it now…" : "Sending your photo…"));
      var bar = add(add(body, el("div", "hpbar")), el("div"));
      bar.style.width = Math.round(100 * P.sent / Math.max(1, P.total)) + "%";
      add(body, el("p", "muted", Math.round(P.bytes / 1024) + " KB, " + P.size[0] + "×" + P.size[1] + " px, no location or camera data."));
      return;
    }
    var prev = add(body, el("canvas", "crop small"));
    prev.width = 160;
    prev.height = 160;
    prev.getContext("2d").drawImage(P.img, P.crop.x, P.crop.y, P.crop.side, P.crop.side, 0, 0, 160, 160);
    add(body, el("h3", "", "Style"));
    A.segment(body, STYLES, P.style, function (v) { P.style = v; });
    add(body, el("h3", "", "Wishes (optional)"));
    var wish = add(body, el("input", ""));
    wish.type = "text";
    wish.maxLength = 200;
    wish.placeholder = "e.g. freckles, a red scarf";
    wish.value = P.extra;
    wish.addEventListener("input", function () { P.extra = wish.value; });
    var go = add(body, button("primary wide", "Send to the DM", function () { send(); }));
    go.id = "photo-send";
    add(body, el("p", "muted", "The DM sees the photo, confirms you are 18 or older and decides when to pay for the AI (a few cents)."));
  }

  // At most 1024 px, a fresh JPEG: only the pixels leave the phone.
  function send() {
    var side = Math.min(MAX_SIDE, Math.round(P.crop.side));
    var cv = document.createElement("canvas");
    cv.width = side;
    cv.height = side;
    cv.getContext("2d").drawImage(P.img, P.crop.x, P.crop.y, P.crop.side, P.crop.side, 0, 0, side, side);
    P.size = [side, side];
    cv.toBlob(function (blob) {
      if (!blob) { A.toast("The photo could not be prepared.", "bad"); return; }
      blob.arrayBuffer().then(function (buf) {
        var bytes = new Uint8Array(buf);
        P.bytes = bytes.length;
        var b64 = base64(bytes);
        var chunks = [];
        for (var i = 0; i < b64.length; i += CHUNK) chunks.push(b64.slice(i, i + CHUNK));
        P.job = hex(8);
        P.total = chunks.length;
        P.sent = 0;
        render();
        chunk(chunks, 0);
      });
    }, "image/jpeg", QUALITY);
  }

  function chunk(chunks, i) {
    A.act({ t: "upload", job: P.job, seq: i, last: i === chunks.length - 1, data: chunks[i], cb: function (a) {
      if (!a.ok && a.code === "rate_limited") { setTimeout(function () { chunk(chunks, i); }, 300); return true; }
      if (!a.ok) { P.total = 0; P.step = "pick"; P.error = a.msg || "The upload failed."; render(); return true; }
      P.sent = i + 1;
      render();
      if (i + 1 < chunks.length) setTimeout(function () { chunk(chunks, i + 1); }, i >= 30 ? 50 : 0);
      else request();
      return true;
    } });
  }

  function request() {
    A.act({ t: "portrait", job: P.job, consent: { lang: P.lang, text_version: consent.version, adult: P.adult }, style: P.style,
      extra: P.extra, cb: function (a) {
        P.total = 0;
        P.step = a.ok ? "status" : "pick";
        if (!a.ok) P.error = a.msg || "";
        render();
        return a.ok;
      } });
  }

  function statusStep(body, st) {
    if (!st) { add(body, el("p", "muted", "Nothing on its way.")); return; }
    add(body, el("p", "big", st.text));
    if (st.state === "generating") add(body, el("div", "spin"));
    add(body, button("ghost wide", "Withdraw my photo", function () { answer("withdraw"); })).id = "photo-withdraw";
  }

  function reviewStep(body, st) {
    if (!st || !st.url) { statusStep(body, st); return; }
    var img = add(body, el("img", "draft"));
    img.alt = "Your token";
    img.id = "photo-draft";
    img.src = st.url;
    add(body, el("p", "", "Your token as the table will show it."));
    var row = add(body, el("div", "row"));
    add(row, button("primary grow", "✓ Use this token", function () { answer("accept"); })).id = "photo-accept";
    add(row, button("ghost", "↻ Try again", function () { answer("retry"); })).id = "photo-retry";
    add(body, button("ghost wide", "Withdraw my photo", function () { answer("withdraw"); }));
  }

  function doneStep(body) {
    add(body, el("p", "big", P.error || "Done."));
    add(body, button("primary wide", "Close", function () { reset(); close(); }));
  }

  function answer(what) {
    var st = S.me && S.me.portrait;
    if (!st) return;
    A.act({ t: "portrait_answer", job: st.job, answer: what });
  }

  A.on("event", function (ev, fresh) {
    if (ev.kind !== "portrait" || !fresh) return;
    if (["accepted", "withdrawn", "rejected", "expired"].indexOf(ev.state) >= 0) {
      // An open photo screen says it itself.
      if (!A.$("photo").classList.contains("hidden")) {
        P.step = "done";
        P.error = ev.text || "";
      } else {
        A.toast(ev.text || "", ev.state === "accepted" ? "good" : "warn", 6000);
        reset();
      }
    }
    render();
  });
  // The table's other news (HP, turns) must not interrupt reading, cropping or typing.
  A.on("me", function () {
    if (JSON.stringify((S.me && S.me.portrait) || null) !== shown.status) render();
  });

  function base64(bytes) {
    var out = "";
    for (var i = 0; i < bytes.length; i += 0x6000) out += btoa(String.fromCharCode.apply(null, bytes.subarray(i, i + 0x6000)));
    return out;
  }

  function hex(n) {
    var a = new Uint8Array(n);
    crypto.getRandomValues(a);
    return Array.prototype.map.call(a, function (b) { return ("0" + b.toString(16)).slice(-2); }).join("");
  }
})();
