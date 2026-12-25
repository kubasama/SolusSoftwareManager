#!/usr/bin/env python3
"""A fake snapd with the parts of the REST API that sol-sm uses.

Usage: fake-snapd.py <socket path>

Changes finish after three polls. A snap named "denied" fails with 403.
/v2/find replies are chunked to test the client's decoding.
"""
import json, os, sys, socketserver, http.server, urllib.parse

def snap(name, version, revision, title, summary, status="active", type_="app", size=50_000_000,
         confinement="strict", publisher="Mozilla"):
    return {"name": name, "version": version, "revision": str(revision), "title": title, "summary": summary,
            "description": f"Description of {title}.", "status": status, "type": type_,
            "installed-size": size, "download-size": size // 2, "confinement": confinement,
            "install-date": "2026-11-06T10:20:30.123456789+01:00",
            "tracking-channel": "latest/stable", "channel": "stable", "license": "MPL-2.0",
            "website": f"https://example.org/{name}",
            "publisher": {"display-name": publisher, "validation": "verified"},
            "media": [{"type": "icon", "url": f"https://dl.example.org/{name}.png"},
                      {"type": "screenshot", "url": f"https://dl.example.org/{name}-1.png"}]}

INSTALLED = {
    "firefox": [snap("firefox", "140.0", 6000, "Firefox", "Mozilla Firefox web browser"),
                snap("firefox", "139.0", 5900, "Firefox", "Mozilla Firefox web browser", status="installed", size=30_000_000)],
    "core22": [snap("core22", "20251101", 2000, "core22", "Runtime environment based on Ubuntu 22.04",
                    type_="base", publisher="Canonical")],
}
STORE = {
    "firefox": snap("firefox", "141.0", 6100, "Firefox", "Mozilla Firefox web browser", status="available"),
    "spotify": snap("spotify", "1.3.8", 90, "Spotify", "Music for everyone", status="available",
                    confinement="classic", publisher="Spotify"),
    "vlc": snap("vlc", "3.0.21", 3700, "VLC", "The ultimate media player", status="available", publisher="VideoLAN"),
}
CHANGES = {}
BUSY = "busy-app"
LOG = []

def reply(h, status, body, chunked=False):
    data = json.dumps(body).encode()
    h.send_response(status)
    h.send_header("Content-Type", "application/json")
    if chunked:
        h.send_header("Transfer-Encoding", "chunked")
        h.end_headers()
        for i in range(0, len(data), 100):
            part = data[i:i + 100]
            h.wfile.write(b"%x\r\n" % len(part) + part + b"\r\n")
        h.wfile.write(b"0\r\n\r\n")
    else:
        h.send_header("Content-Length", str(len(data)))
        h.end_headers()
        h.wfile.write(data)

def sync(h, result, chunked=False):
    reply(h, 200, {"type": "sync", "status-code": 200, "status": "OK", "result": result}, chunked)

def error(h, status, message, kind=""):
    reply(h, status, {"type": "error", "status-code": status, "result": {"message": message, "kind": kind}})

def apply_change(c):
    for name in c.get("snaps") or [c["snap"]]:
        apply_one(name, c["action"], c.get("revision"))

def many_tasks(c):
    """Several snaps refreshed at once: "vlc" is set up while "firefox" still downloads."""
    p, out = c["polls"], []
    for i, n in enumerate(c["snaps"]):
        last = 3 if i == 0 else 1
        got = p >= last
        out += [{"id": f"{n}-d", "kind": "download-snap", "summary": f'Download snap "{n}" (7) from channel "stable"',
                 "status": "Done" if got else "Doing", "progress": {"done": min(p, last) * 1000, "total": last * 1000}},
                {"id": f"{n}-l", "kind": "link-snap", "summary": f'Make snap "{n}" (7) available to the system',
                 "status": "Done" if p >= last + 1 else ("Doing" if got else "Do"), "progress": {"done": 0, "total": 1}}]
    return out

def apply_one(name, action, rev):
    if action == "remove" and rev:
        INSTALLED[name] = [s for s in INSTALLED[name] if s["revision"] != rev]
    elif action == "remove":
        INSTALLED.pop(name, None)
    elif action in ("install", "refresh"):
        new = dict(STORE[name]); new["status"] = "active"
        old = [dict(s, status="installed") for s in INSTALLED.get(name, [])]
        INSTALLED[name] = [new] + old[:1]

class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def address_string(self): return "fake-snapd"

    def do_GET(self):
        u = urllib.parse.urlparse(self.path)
        q = urllib.parse.parse_qs(u.query)
        LOG.append("GET " + self.path)
        if u.path == "/v2/snaps":
            allrevs = q.get("select") == ["all"]
            out = [s for revs in INSTALLED.values() for s in revs if allrevs or s["status"] == "active"]
            # Like snapd: the store's data (media) isn't in the list of all revisions.
            if allrevs: out = [{k: v for k, v in s.items() if k != "media"} for s in out]
            return sync(self, out)
        if u.path == "/v2/find":
            if q.get("select") == ["refresh"]:
                out = [STORE[n] for n, revs in INSTALLED.items()
                       if n in STORE and revs and revs[0]["version"] != STORE[n]["version"]]
                return sync(self, out, chunked=True)
            if "name" in q:
                n = q["name"][0]
                if n in STORE: return sync(self, [STORE[n]], chunked=True)
                return error(self, 404, "snap not found", "snap-not-found")
            term = q.get("q", [""])[0].lower()
            out = [s for s in STORE.values() if term in s["name"] or term in s["summary"].lower()]
            if not out: return error(self, 404, "No matching snaps", "snap-not-found")
            return sync(self, out, chunked=True)
        if u.path.startswith("/v2/changes/"):
            c = CHANGES.get(u.path.rsplit("/", 1)[1])
            if not c: return error(self, 404, "no such change")
            # Like a snapd that restarts: a few connections end without a reply.
            if c["snap"] == "vlc" and c["polls"] == 1 and c.setdefault("away", 0) < 3:
                c["away"] += 1
                self.close_connection = True
                return
            c["polls"] += 1
            p = c["polls"]
            if c["snap"] == "spotify": p -= 1
            dl = {"id": "2", "kind": "download-snap", "summary": f'Download snap "{c["snap"]}" (7) from channel "stable"',
                  "status": "Done" if p >= 3 else "Doing",
                  "progress": {"label": c["snap"], "done": min(p, 3) * 1000, "total": 3000}}
            setup = {"id": "3", "kind": "link-snap", "summary": f'Make snap "{c["snap"]}" available',
                     "status": "Done" if p >= 3 else "Do", "progress": {"label": "", "done": 1 if p >= 3 else 0, "total": 1}}
            tasks = [dl, setup] if c["action"] != "remove" else [setup]
            if c["action"] == "install" and c["snap"] == "spotify":
                # Like real snapd: a base snap is pulled in, its download and setup
                # interleaved with the app's, several tasks Doing at once.
                tasks = [{"id": "10", "kind": "download-snap", "summary": 'Download snap "core24" (2322) from channel "stable"',
                          "status": "Done" if p >= 2 else "Doing", "progress": {"label": "core24", "done": min(p, 2) * 1000, "total": 2000}},
                         {"id": "11", "kind": "setup-profiles", "summary": 'Setup snap "core24" (2322) security profiles',
                          "status": "Done" if p >= 3 else ("Doing" if p == 2 else "Do"), "progress": {"done": 0, "total": 1}},
                         {"id": "12", "kind": "setup-profiles", "summary": "Process delayed security backend side effects for affected snaps",
                          "status": "Done" if p >= 3 else ("Doing" if p == 2 else "Do"), "progress": {"done": 0, "total": 1}}] + tasks
                if p == 0:   # no size until the store has answered
                    for t in tasks: t["progress"] = {"label": "", "done": 0, "total": 1}
            ready = p >= 3
            if c.get("snaps") is not None:
                tasks = many_tasks(c)
                ready = p >= 4 or not tasks
            if ready and not c["applied"]:
                apply_change(c); c["applied"] = True
            return sync(self, {"id": c["id"], "status": "Done" if ready else "Doing", "ready": ready,
                               "tasks": tasks, "err": ""})
        if u.path == "/v2/_log":
            return sync(self, LOG)
        error(self, 404, "not found")

    def do_POST(self):
        u = urllib.parse.urlparse(self.path)
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        LOG.append("POST %s %s interaction=%s" % (self.path, json.dumps(body, sort_keys=True),
                                                    self.headers.get("X-Allow-Interaction")))
        if u.path == "/v2/snaps":
            # Like snapd: one snap whose app is running fails the whole request.
            if BUSY in body["snaps"]:
                return error(self, 400, f'cannot refresh "{BUSY}": snap "{BUSY}" has running apps', "")
            cid = str(len(CHANGES) + 1)
            CHANGES[cid] = {"id": cid, "snap": "", "snaps": body["snaps"], "action": body["action"],
                            "polls": 0, "applied": False}
            return reply(self, 202, {"type": "async", "status-code": 202, "status": "Accepted", "change": cid})
        name = urllib.parse.unquote(u.path.rsplit("/", 1)[1])
        if name == "denied":
            return error(self, 403, "access denied", "")
        if body.get("action") == "install" and STORE.get(name, {}).get("confinement") == "classic" and not body.get("classic"):
            return error(self, 400, "snap requires classic confinement", "snap-needs-classic")
        if name == BUSY and body.get("action") == "refresh":
            return error(self, 400, f'snap "{name}" has running apps', "")
        cid = str(len(CHANGES) + 1)
        CHANGES[cid] = {"id": cid, "snap": name, "action": body["action"], "revision": body.get("revision"),
                        "polls": 0, "applied": False}
        reply(self, 202, {"type": "async", "status-code": 202, "status": "Accepted", "change": cid})

class Server(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True

if __name__ == "__main__":
    path = sys.argv[1]
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if os.path.exists(path): os.unlink(path)
    srv = Server(path, H)
    print("ready", flush=True)
    srv.serve_forever()
