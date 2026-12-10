import json, os, subprocess, sys, threading, time, urllib.request
import rumps
import app as locsim

BASE = "http://127.0.0.1:%d" % locsim.PORT


def call(path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(BASE + path, data=data, headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            return json.load(r)
    except Exception:
        return None


def bg(fn):
    threading.Thread(target=fn, daemon=True).start()


class Bar(rumps.App):
    def __init__(self):
        super().__init__("LocSim", title="📍", quit_button=None)
        self.win = None
        self.st = {}
        self.sig = None
        self.status = rumps.MenuItem("Idle")
        self.toggle = rumps.MenuItem("Pause", callback=self.on_toggle)
        self.places = rumps.MenuItem("Saved places")
        self.routes = rumps.MenuItem("Saved routes")
        self.menu = [
            self.status, None,
            rumps.MenuItem("Open LocSim", callback=self.open_win),
            self.toggle, self.places, self.routes, None,
            rumps.MenuItem("Restore real location", callback=lambda _: bg(lambda: call("/clear", {}))),
            None,
            rumps.MenuItem("Quit LocSim", callback=self.quit_all),
        ]
        self.polling = False
        rumps.Timer(self.refresh, 2).start()

    def open_win(self, _=None):
        if self.win and self.win.poll() is None:
            return
        self.win = subprocess.Popen([sys.executable, os.path.join(locsim.HERE, "window.py")])

    def on_toggle(self, _):
        path = "/resume" if self.st.get("paused") else "/pause"
        bg(lambda: call(path, {}))

    def go_place(self, p):
        bg(lambda: call("/go", {"lat": p["lat"], "lng": p["lng"], "drift": 1.5}))

    def go_route(self, e):
        bg(lambda: call("/route", {"points": e["points"], "speed": e["speed"], "jitter": e["jitter"],
                                   "snap": e["snap"], "real": e["real"], "drift": e.get("drift", 1.5), "travel": e.get("travel", "walk")}))

    def fill(self, menu, items, cb):
        try:
            menu.clear()
        except Exception:
            pass
        if not items:
            menu.add(rumps.MenuItem("None yet"))
        for it in items:
            menu.add(rumps.MenuItem(it["name"], callback=lambda _, it=it: cb(it)))

    def refresh(self, _):
        self.tick(_)
        if self.polling: return
        self.polling = True
        def poll():
            try:
                self.pending_state = call("/state")
                self.pending_places = call("/saved") or []
                self.pending_routes = (call("/routes") or {}).get("saved", [])
            finally:
                self.polling = False
        bg(poll)

    def tick(self, _):
        s = self.pending_state if hasattr(self, "pending_state") else None
        if s:
            self.st = s
            live = s.get("live")
            self.title = "📍●" if live else "📍"
            self.status.title = ("Playback error: " + s["error"] if s.get("error") else "Paused" if s.get("paused") else "Idle" if s.get("mode") == "idle"
                                 else "Feed stopped" if not live
                                 else "Moving along route" if s.get("moving") else "Holding position")
            self.toggle.title = "Resume" if s.get("paused") else "Pause"
        sp, rt = getattr(self, "pending_places", []), getattr(self, "pending_routes", [])
        sig = json.dumps([sp, rt])
        if sig != self.sig:
            self.sig = sig
            self.fill(self.places, sp, self.go_place)
            self.fill(self.routes, rt, self.go_route)

    def quit_all(self, _):
        call("/clear", {})
        if self.win and self.win.poll() is None:
            self.win.terminate()
        rumps.quit_application()


if __name__ == "__main__":
    locsim.start_monitor()
    threading.Thread(target=lambda: locsim.app.run(port=locsim.PORT), daemon=True).start()
    time.sleep(1.5)
    bar = Bar()
    bar.open_win()
    bar.run()
