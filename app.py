import atexit, functools, sys, uuid
import bisect, datetime, json, math, os, random, shutil, subprocess, tempfile, threading, time, urllib.request
from flask import Flask, jsonify, request

app = Flask(__name__)
HERE = os.path.dirname(os.path.abspath(__file__))
PM = shutil.which("pymobiledevice3") or os.path.join(os.path.dirname(sys.executable), "pymobiledevice3")
STORE = os.path.expanduser("~/.locsim/saved.json")
PORT = 5055
HOLD = 1800
S = {"proc": None, "mode": "idle", "full": [], "nmove": 0, "t0": 0.0, "idx": 0, "paused": False}
LOG = []
LOCK = threading.RLock()
PREVIEWS = {}
S.update(error="", gpx=None)

@app.before_request
def guard_mutation():
    if request.method in ("POST", "DELETE"):
        origin = request.headers.get("Origin")
        if origin and origin != request.host_url.rstrip("/"):
            return jsonify(ok=False, msg="Untrusted request origin"), 403

@app.errorhandler(ValueError)
@app.errorhandler(TypeError)
@app.errorhandler(KeyError)
def invalid_input(error):
    return jsonify(ok=False, msg=str(error)), 400

@app.errorhandler(RuntimeError)
def operation_failed(error):
    return jsonify(ok=False, msg=str(error)), 503


def coordinate(p):
    lat, lng = map(float, p)
    if not math.isfinite(lat) or not math.isfinite(lng) or not -85 <= lat <= 85 or not -180 <= lng <= 180:
        raise ValueError("Coordinates must be finite, latitude between -85 and 85, longitude between -180 and 180")
    return lat, lng


def number(value, low, high, name):
    v = float(value)
    if not math.isfinite(v) or not low <= v <= high:
        raise ValueError(f"{name} must be between {low} and {high}")
    return v


def actionable(raw):
    text = raw.strip()[-2000:]
    lower = text.lower()
    if "locked" in lower or "password" in lower:
        return "Unlock your iPhone and try again. " + text
    if "developer mode" in lower:
        return "Enable Developer Mode in iPhone Settings > Privacy & Security. " + text
    if "no device" in lower or "not found" in lower or "connection" in lower:
        return "Connect and unlock your iPhone, tap Trust, and check the tunnel. " + text
    return text or "Location service stopped. Check your iPhone connection and Developer Mode."


def atomic_json(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".locsim-")
    try:
        with os.fdopen(fd, "w") as f:
            json.dump(value, f)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp): os.unlink(tmp)



def logit(name, detail):
    LOG.append({"t": datetime.datetime.now().strftime("%H:%M:%S"), "name": name, "detail": detail, "dot": "", "app": ""})


def stop():
    p = S["proc"]
    if p and p.poll() is None:
        p.terminate()
        try:
            p.wait(2)
        except Exception:
            p.kill()
    S["proc"] = None
    if S.get("gpx"):
        try: os.unlink(S["gpx"])
        except FileNotFoundError: pass
        S["gpx"] = None


def meters(a, b):
    return math.hypot((b[0] - a[0]) * 111320, (b[1] - a[1]) * 111320 * math.cos(math.radians(a[0])))


def off(lat, lng, north=0, east=0):
    return (lat + north / 111320, lng + east / (111320 * math.cos(math.radians(lat))))


def noise(lat, lng, amp):
    return (lat + random.gauss(0, amp) / 111320, lng + random.gauss(0, amp) / (111320 * math.cos(math.radians(lat))))


def at(pts, cum, d):
    d = min(max(d, 0), cum[-1])
    i = bisect.bisect_left(cum, d)
    if i == 0:
        return pts[0]
    a, b = pts[i - 1], pts[i]
    sg = cum[i] - cum[i - 1]
    f = (d - cum[i - 1]) / sg if sg else 1
    return (a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f)


def snap(points, speed, travel=None):
    prof = {"walk": "foot", "run": "foot", "bike": "bike", "drive": "car"}.get(travel) or ("foot" if speed < 2.5 else "bike" if speed < 8 else "car")
    co = ";".join("%f,%f" % (p[1], p[0]) for p in points)
    url = "https://routing.openstreetmap.de/routed-%s/route/v1/driving/%s?overview=full&geometries=geojson" % (prof, co)
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "LocSim"})
        with urllib.request.urlopen(req, timeout=8) as r:
            g = json.load(r)["routes"][0]["geometry"]["coordinates"]
        return [(c[1], c[0]) for c in g], True
    except Exception:
        return list(points), False


def build(pts, vmax=0, jitter=0, human=False, drift=0):
    if not pts or len(pts) > 10000:
        raise ValueError("Choose between 1 and 10,000 route points")
    pts = [coordinate(p) for p in pts]
    vmax = number(vmax, 0, 400, "Speed")
    jitter = number(jitter, 0, 5, "Jitter")
    drift = number(drift, 0, 5, "Drift")
    cum = [0.0]
    for a, b in zip(pts, pts[1:]):
        cum.append(cum[-1] + meters(a, b))
    total = cum[-1]
    out = []
    d = v = 0.0
    target = vmax
    nxt = random.uniform(300, 700)
    pause = 0
    if total > 0 and vmax > 0:
        for _ in range(20000):
            out.append(noise(*at(pts, cum, d), jitter))
            if d >= total - 0.01:
                break
            if not human:
                d = min(total, d + vmax)
                continue
            if pause:
                pause -= 1
                continue
            if random.random() < 0.1:
                target = vmax * random.uniform(0.6, 1.0)
            st = min(nxt, total)
            cap = min(target, max(0.8, math.sqrt(4.0 * (st - d))))
            v = min(v + 1.5, cap) if v < cap else max(v - 2.5, cap)
            d = min(st, d + v)
            if st - d < 0.5 and st < total:
                pause = random.randint(5, 15)
                nxt += random.uniform(300, 700)
                v = 0
    if total > 0 and vmax > 0 and d < total - 0.01:
        raise ValueError("Route exceeds the 20,000-second playback limit. Shorten it or increase speed; no playback was started.")
    nmove = len(out)
    for _ in range(HOLD):
        out.append(noise(*pts[-1], drift))
    return out, nmove


def play(track):
    stop()
    t = datetime.datetime.now(datetime.timezone.utc)
    body = "".join(
        '<trkpt lat="%.7f" lon="%.7f"><time>%s</time></trkpt>' % (la, lo, (t + datetime.timedelta(seconds=k)).strftime("%Y-%m-%dT%H:%M:%SZ"))
        for k, (la, lo) in enumerate(track))
    gpx = '<?xml version="1.0"?><gpx version="1.1" creator="locsim"><trk><trkseg>' + body + "</trkseg></trk></gpx>"
    f = tempfile.NamedTemporaryFile("w", suffix=".gpx", delete=False)
    f.write(gpx)
    f.close()
    S["gpx"] = f.name
    S["error"] = ""
    try:
        proc = subprocess.Popen([PM, "developer", "dvt", "simulate-location", "play", f.name],
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    except OSError as e:
        stop()
        S["error"] = actionable(str(e))
        raise RuntimeError(S["error"])
    S["proc"] = proc
    def watch():
        lines = []
        for line in proc.stdout:
            lines.append(line)
            lines[:] = lines[-30:]
        code = proc.wait()
        with LOCK:
            if S["proc"] is proc:
                if code:
                    S["error"] = actionable("".join(lines))
                if S.get("gpx") == f.name: S["gpx"] = None
        try: os.unlink(f.name)
        except FileNotFoundError: pass
    threading.Thread(target=watch, daemon=True).start()
    time.sleep(0.25)
    if proc.poll() is not None and proc.returncode:
        raise RuntimeError(S["error"] or "Location service failed to start; check the device connection.")


def start(full, nmove, mode):
    play(full)
    S.update(full=full, nmove=nmove, mode=mode, idx=0, paused=False, t0=time.monotonic())


def cur():
    n = len(S["full"])
    if not n:
        return 0
    if S["paused"]:
        return S["idx"]
    return min(S["idx"] + int(time.monotonic() - S["t0"]), n - 1)


def hold_at(i):
    return [noise(*S["full"][i], 1.0) for _ in range(HOLD)]


def load_saved():
    try:
        with open(STORE) as f:
            return json.load(f)
    except Exception:
        return []


def write_saved(items):
    atomic_json(STORE, items)


DEV = {"v": "unknown"}


def devmode_loop():
    while True:
        try:
            r = subprocess.run([PM, "amfi", "developer-mode-status"], capture_output=True, text=True, timeout=15)
            out = r.stdout.lower()
            if r.returncode != 0:
                DEV["v"] = "none"
            elif "true" in out:
                DEV["v"] = "on"
            elif "false" in out:
                DEV["v"] = "off"
            else:
                DEV["v"] = "unknown"
        except Exception:
            DEV["v"] = "unknown"
        time.sleep(8)


def start_monitor():
    threading.Thread(target=devmode_loop, daemon=True).start()

atexit.register(stop)


@app.post("/devmode/reveal")
def devmode_reveal():
    r = subprocess.run([PM, "amfi", "reveal-developer-mode"], capture_output=True, text=True, timeout=20)
    return jsonify(ok=r.returncode == 0, msg=(r.stderr or r.stdout)[-200:])


@app.get("/status")
def status():
    try:
        with urllib.request.urlopen("http://127.0.0.1:49151/", timeout=1) as r:
            return jsonify(tunnel=bool(json.load(r)), dev=DEV["v"], device="detected" if DEV["v"] in ("on", "off") else DEV["v"])
    except Exception:
        return jsonify(tunnel=False, dev=DEV["v"], device="detected" if DEV["v"] in ("on", "off") else DEV["v"])


@app.get("/state")
def state():
    p = S["proc"]
    live = bool(p and p.poll() is None)
    i = cur()
    pos = S["full"][i] if S["full"] else None
    return jsonify(mode=S["mode"], live=live, pos=pos, i=i, nmove=S["nmove"], paused=S["paused"],
                   error=S.get("error", ""), position_source="generated track", moving=live and not S["paused"] and i < S["nmove"], logn=len(LOG))


@app.post("/pause")
def pause():
    if S["mode"] != "route" or S["paused"] or not S["full"]:
        return jsonify(ok=False, msg="nothing to pause")
    i = cur()
    play(hold_at(i))
    S.update(idx=i, paused=True)
    return jsonify(ok=True)


@app.post("/resume")
def resume():
    if not S["paused"]:
        return jsonify(ok=False, msg="not paused")
    play(S["full"][S["idx"]:])
    S.update(paused=False, t0=time.monotonic())
    return jsonify(ok=True)


@app.post("/seek")
def seek():
    if S["mode"] != "route" or not S["full"]:
        return jsonify(ok=False, msg="no route")
    i = max(0, min(int(request.json["i"]), S["nmove"]))
    play(hold_at(i) if S["paused"] else S["full"][i:])
    S.update(idx=i, t0=time.monotonic())
    return jsonify(ok=True)


@app.post("/go")
def go():
    d = request.json
    lat, lng = coordinate((d["lat"], d["lng"]))
    tr, n = build([(lat, lng)], drift=float(d.get("drift", 0)))
    start(tr, n, "hold")
    logit("Teleport", "%.5f, %.5f" % (lat, lng))
    return jsonify(ok=True)


def prepare_route(d):
    pts = [coordinate(p) for p in d["points"]]
    if not 2 <= len(pts) <= 100:
        raise ValueError("Choose 2 to 100 waypoints")
    sp = number(d["speed"], 0.1, 400, "Speed")
    ok = True
    if d.get("snap"):
        pts, ok = snap(pts, sp, d.get("travel"))
    track, n = build(pts, sp, float(d.get("jitter", 0)), bool(d.get("real")), float(d.get("drift", 0)))
    return pts, track, n, ok


@app.post("/route/preview")
def route_preview():
    d = request.json
    pts, tr, n, ok = prepare_route(d)
    token = uuid.uuid4().hex
    now = time.monotonic()
    PREVIEWS.clear()  # only the most recent preview can start playback
    PREVIEWS[token] = (now, d, pts, tr, n, ok)
    return jsonify(ok=True, token=token, path=pts, seconds=max(n-1, 0),
                   meters=sum(meters(a, b) for a, b in zip(pts, pts[1:])), snapfail=bool(d.get("snap")) and not ok)


@app.post("/route")
def route():
    d = request.json
    if d.get("preview"):
        entry = PREVIEWS.get(d["preview"])
        if not entry or time.monotonic() - entry[0] > 1800:
            raise ValueError("Preview expired. Preview the route again.")
        _, d, pts, tr, n, ok = entry
    else:
        pts, tr, n, ok = prepare_route(d)
    start(tr, n, "route")
    logit("Route", "%d waypoints, %.1f m/s" % (len(d["points"]), float(d["speed"])))
    remember(d)
    return jsonify(ok=True, path=pts, snapfail=bool(d.get("snap")) and not ok)


@app.post("/scenario")
def scenario():
    d = request.json
    n = d["name"]
    a = coordinate((d["lat"], d["lng"]))
    if n == "teleport":
        b = off(*a, north=804672 if a[0] < 50 else -804672)
        tr, k = build([b])
        label, info, pts = "Teleport 500 miles", "%.4f,%.4f to %.4f,%.4f instantly" % (a + b), [b]
    elif n == "impossible":
        pts = [a, off(*a, east=5000)]
        tr, k = build(pts, 300)
        label, info = "Impossible speed", "5 km at 300 m/s (about 670 mph)"
    elif n == "straight":
        pts = [a, off(*a, east=600)]
        tr, k = build(pts, 3)
        label, info = "Perfect straight line", "600 m at constant 3 m/s, zero jitter"
    else:
        pts, ok = snap([a, off(*a, north=1200, east=2500)], 13)
        tr, k = build(pts, 13, 1.5, True, 1.5)
        label, info = "Realistic drive", "accel/braking, random stops, " + ("road-snapped" if ok else "road snap failed, straight path")
    start(tr, k, "hold" if n == "teleport" else "route")
    logit(label, info)
    return jsonify(ok=True, path=pts)


@app.post("/clear")
def clear():
    stop()
    r = subprocess.run([PM, "developer", "dvt", "simulate-location", "clear"], capture_output=True, text=True, timeout=20)
    if r.returncode != 0:
        S["error"] = actionable(r.stderr or r.stdout)
        return jsonify(ok=False, msg=S["error"])
    S["error"] = ""
    S.update(mode="idle", full=[], nmove=0, idx=0, paused=False)
    return jsonify(ok=r.returncode == 0, msg=(r.stderr or r.stdout)[-200:])


@app.get("/log")
def log_get():
    return jsonify(LOG)


@app.post("/log/mark")
def log_mark():
    d = request.json
    if 0 <= d["i"] < len(LOG):
        LOG[d["i"]][d["k"]] = d["v"]
    return jsonify(ok=True)


@app.post("/log/export")
def log_export():
    folder = os.environ.get("LOCSIM_REPORT_DIR", os.path.join(HERE, "reports"))
    os.makedirs(folder, exist_ok=True)
    path = os.path.join(folder, "report-" + datetime.datetime.now().strftime("%Y%m%d-%H%M%S") + ".md")
    rows = "\n".join("| %s | %s | %s | %s | %s |" % (e["t"], e["name"], e["detail"], e["dot"] or "-", e["app"] or "-") for e in LOG)
    with open(path, "w") as f:
        f.write("# LocSim test report\n\n| Time | Action | Detail | Phone dot | App result |\n|---|---|---|---|---|\n" + rows + "\n")
    subprocess.Popen(["open", "-R", path])
    return jsonify(ok=True, path=path)


RSTORE = os.path.expanduser("~/.locsim/routes.json")


def load_routes():
    try:
        with open(RSTORE) as f:
            r = json.load(f)
    except Exception:
        r = {}
    return {"saved": r.get("saved", []), "recent": r.get("recent", [])}


def write_routes(r):
    atomic_json(RSTORE, r)


def route_entry(d, name=None):
    pts = [list(p) for p in d["points"]]
    km = sum(meters(a, b) for a, b in zip(pts, pts[1:])) / 1000
    label = name or "%s, %d pts, %.1f km" % (datetime.datetime.now().strftime("%H:%M"), len(pts), km)
    return {"name": label, "points": pts, "speed": d["speed"], "jitter": d.get("jitter", 1.5),
            "snap": bool(d.get("snap")), "real": bool(d.get("real")), "drift": d.get("drift", 1.5), "travel": d.get("travel", "walk")}


def remember(d):
    r = load_routes()
    e = route_entry(d)
    r["recent"] = [e] + [x for x in r["recent"] if x["points"] != e["points"]][:4]
    write_routes(r)


@app.get("/routes")
def routes_get():
    return jsonify(load_routes())


@app.post("/routes")
def routes_add():
    d = request.json
    r = load_routes()
    r["saved"].append(route_entry(d, d.get("name")))
    write_routes(r)
    return jsonify(ok=True)


@app.delete("/routes/<kind>/<int:i>")
def routes_del(kind, i):
    r = load_routes()
    if kind in r and 0 <= i < len(r[kind]):
        r[kind].pop(i)
        write_routes(r)
    return jsonify(ok=True)


@app.get("/saved")
def saved_list():
    return jsonify(load_saved())


@app.post("/saved")
def saved_add():
    items = load_saved()
    items.append(request.json)
    write_saved(items)
    return jsonify(ok=True)


@app.delete("/saved/<int:i>")
def saved_del(i):
    items = load_saved()
    if 0 <= i < len(items):
        items.pop(i)
        write_saved(items)
    return jsonify(ok=True)


@app.get("/")
def index():
    with open(os.path.join(HERE, "page.html"), encoding="utf-8") as f:
        return f.read()


# Serialize state changes, playback process ownership, and file read/modify/write operations.
for endpoint, fn in list(app.view_functions.items()):
    if endpoint != "static":
        def serialized(fn):
            @functools.wraps(fn)
            def wrapped(*args, **kwargs):
                with LOCK:
                    return fn(*args, **kwargs)
            return wrapped
        app.view_functions[endpoint] = serialized(fn)

@app.errorhandler(subprocess.TimeoutExpired)
@app.errorhandler(OSError)
def system_failure(error):
    return jsonify(ok=False, msg=actionable(str(error))), 503

if __name__ == "__main__":
    start_monitor()
    if "--server-only" in sys.argv:
        app.run(host="127.0.0.1", port=PORT)
    else:
        threading.Thread(target=lambda: app.run(host="127.0.0.1", port=PORT), daemon=True).start()
        time.sleep(1)
        from window import open_window
        open_window()
