"""A fake Linear GraphQL API for tests/tracker.sh. Not for real use.

Usage: python3 tests/tracker-fake-linear.py <state.json> <port file>

It answers the queries flow/tracker.sh sends (by operation name), keeps the
issues in <state.json> so a test can read and change them, and appends one
line per state change to <state.json>.moves. It refuses any request whose
Authorization header isn't the FAKE_KEY environment variable.
"""
import json
import os
import re
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

STATE = sys.argv[1]
TEAM = {"id": "team-1", "key": "DRI"}
STATES = [
    {"id": "s-backlog", "name": "Backlog", "type": "backlog"},
    {"id": "s-todo", "name": "Todo", "type": "unstarted"},
    {"id": "s-progress", "name": "In Progress", "type": "started"},
    {"id": "s-done", "name": "Done", "type": "completed"},
    {"id": "s-canceled", "name": "Canceled", "type": "canceled"},
    {"id": "s-duplicate", "name": "Duplicate", "type": "duplicate"},
]


def load():
    with open(STATE) as f:
        return json.load(f)


def save(d):
    with open(STATE, "w") as f:
        json.dump(d, f)


def state_named(name):
    return next(s for s in STATES if s["name"] == name)


def node(ident, d):
    st = state_named(d[ident]["state"])
    return {"id": "uuid-" + ident, "identifier": ident,
            "state": {"name": st["name"], "type": st["type"]}, "team": TEAM}


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def reply(self, code, obj):
        b = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)

    def do_POST(self):
        if self.headers.get("Authorization") != os.environ["FAKE_KEY"]:
            return self.reply(401, {"errors": [{"message": "Authentication required"}]})
        req = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        op = re.search(r"(query|mutation) (\w+)", req["query"]).group(2)
        v = req.get("variables") or {}
        d = load()
        if op == "TrackerIssues":
            nums = {int(n) for n in v["numbers"]}
            nodes = [node(i, d) for i in sorted(d)
                     if i.startswith(v["key"] + "-") and int(i.split("-")[1]) in nums]
            return self.reply(200, {"data": {"issues": {"nodes": nodes}}})
        if op == "TrackerStates":
            return self.reply(200, {"data": {"team": {"key": "DRI", "states": {"nodes": STATES}}}})
        if op == "TrackerViewer":
            return self.reply(200, {"data": {"viewer": {"id": "me"}, "teams": {"nodes": [
                {"id": "team-1", "key": "DRI", "states": {"nodes": [{"name": s["name"]} for s in STATES]}}]}}})
        if op == "TrackerMove":
            ident = v["id"].replace("uuid-", "")
            st = next(s for s in STATES if s["id"] == v["stateId"])
            old = d[ident]["state"]
            d[ident]["state"] = st["name"]
            d[ident].setdefault("history", []).append([old, st["name"]])
            save(d)
            with open(STATE + ".moves", "a") as f:
                f.write("%s %s -> %s\n" % (ident, old, st["name"]))
            return self.reply(200, {"data": {"issueUpdate": {"success": True, "issue": {
                "identifier": ident, "state": {"name": st["name"]}}}}})
        if op == "TrackerHistory":
            ident = v["id"]
            hist = [{"createdAt": "2026-12-04T10:00:%02dZ" % n, "actor": {"name": "Tester"},
                     "fromState": {"name": a}, "toState": {"name": b}}
                    for n, (a, b) in enumerate(d[ident].get("history", []))]
            return self.reply(200, {"data": {"issue": {"identifier": ident,
                                                       "state": {"name": d[ident]["state"]},
                                                       "history": {"nodes": list(reversed(hist))}}}})
        return self.reply(400, {"errors": [{"message": "unknown operation " + op}]})


srv = HTTPServer(("127.0.0.1", 0), H)
with open(sys.argv[2], "w") as f:
    f.write(str(srv.server_address[1]))
srv.serve_forever()
