#!/usr/bin/env python3
"""Adeept Wi-Fi provisioning portal, served on the AP gateway (192.168.4.1:80).

It exists only while the robot's own hotspot is up (the NetworkManager hook starts
and stops it) and does two things: hand out the nearby network list, and store the
customer's Wi-Fi profile + kick off the join.

Everything after that belongs to /etc/NetworkManager/dispatcher.d/50-adeept-portal:
the hotspot disappears within a second of the join and this process goes with it,
so it never learns the outcome.
Standard library only: it must work even if the robot installer failed.
"""
import json
import os
import re
import subprocess
import threading
import time
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

SSID_HOTSPOT = os.environ.get("ADEEPT_HOTSPOT_SSID", "Adeept_Robot")
GATEWAY = os.environ.get("ADEEPT_PORTAL_GATEWAY", "192.168.4.1")
PORT = int(os.environ.get("ADEEPT_PORTAL_PORT", "80"))
IFACE = os.environ.get("ADEEPT_WIFI_IFACE", "wlan0")
HOSTNAME = os.environ.get("ADEEPT_HOSTNAME", "raspberrypi")
HTML = Path(__file__).with_name("portal.html")

BUSY = threading.Event()  # one submission at a time


def nmcli(*args, timeout=30):
    return subprocess.run(["nmcli", *args], capture_output=True, text=True, timeout=timeout)


def scan_networks():
    """Visible SSIDs, strongest first, the hotspot itself excluded."""
    try:
        out = nmcli("-t", "-e", "yes", "-f", "SSID,SIGNAL,SECURITY",
                    "device", "wifi", "list", "--rescan", "yes", timeout=30).stdout
    except Exception:
        return []
    best = {}
    for line in out.splitlines():
        parts = re.split(r"(?<!\\):", line)
        if len(parts) < 3:
            continue
        ssid = parts[0].replace("\\:", ":").replace("\\\\", "\\").strip()
        if not ssid or ssid == SSID_HOTSPOT:
            continue
        signal = int(parts[1]) if parts[1].isdigit() else 0
        if ssid not in best or signal > best[ssid]["signal"]:
            best[ssid] = {"ssid": ssid, "signal": signal, "security": parts[2].strip()}
    return sorted(best.values(), key=lambda n: n["signal"], reverse=True)


def save_profile(ssid, password):
    """Create or replace the NetworkManager profile. Never touches the radio."""
    nmcli("connection", "delete", ssid, timeout=20)  # a stale password must not win
    r = nmcli("connection", "add", "type", "wifi", "con-name", ssid,
              "ifname", IFACE, "ssid", ssid, timeout=30)
    if r.returncode:
        raise RuntimeError(r.stderr.strip() or "could not save the Wi-Fi settings")
    nmcli("connection", "modify", ssid, "connection.autoconnect", "yes",
          "ipv4.method", "auto", timeout=20)
    if password:
        r = nmcli("connection", "modify", ssid, "wifi-sec.key-mgmt", "wpa-psk",
                  "wifi-sec.psk", password, timeout=20)
        if r.returncode:
            raise RuntimeError(r.stderr.strip() or "could not save the password")


def start_join(ssid):
    """Bring the profile up; the radio switches to the customer's network here.

    The reply is already on its way and the AP - with this process - is about to
    vanish, so the result is only logged: the dispatcher decides what happens next.
    """
    try:
        r = nmcli("--wait", "25", "connection", "up", ssid, "ifname", IFACE, timeout=40)
        if r.returncode:
            print("[portal] join %s: %s" % (ssid, r.stderr.strip()), flush=True)
    except Exception as exc:
        print("[portal] join %s: %s" % (ssid, exc), flush=True)


class Handler(BaseHTTPRequestHandler):
    server_version = "AdeeptProvision/3.0"
    PROBES = ("/generate_204", "/hotspot-detect.html", "/connecttest.txt", "/ncsi.txt")

    def _send(self, code, body, ctype="application/json; charset=utf-8"):
        body = body.encode("utf-8") if isinstance(body, str) else body
        self.send_response(code)
        for k, v in (("Content-Type", ctype), ("Content-Length", str(len(body))), ("Cache-Control", "no-store")):
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def _json(self, payload, code=200):
        self._send(code, json.dumps(payload))

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path in ("/", "/index.html"):
            try:
                self._send(200, HTML.read_text(encoding="utf-8"), "text/html; charset=utf-8")
            except OSError:
                self._send(500, "portal page missing", "text/plain; charset=utf-8")
        elif path == "/api/info":
            self._json({"hostname": HOSTNAME, "hotspot": SSID_HOTSPOT})
        elif path == "/api/scan":
            self._json({"networks": scan_networks()})
        elif path in self.PROBES:  # captive-portal probes land on the setup page
            self.send_response(302)
            self.send_header("Location", "http://%s/" % GATEWAY)
            self.end_headers()
        else:
            self._send(404, "not found", "text/plain; charset=utf-8")

    def do_POST(self):
        if self.path.split("?", 1)[0] != "/api/connect":
            self._json({"ok": False, "message": "not found"}, 404)
            return
        try:
            body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))).decode("utf-8"))
        except Exception:
            self._json({"ok": False, "message": "invalid request"}, 400)
            return
        ssid = str(body.get("ssid", "")).strip()
        password = str(body.get("password", ""))
        if not ssid or len(ssid.encode("utf-8")) > 32 or "\n" in ssid:
            self._json({"ok": False, "message": "Invalid network name"}, 400)
            return
        if password and not 8 <= len(password) <= 63:
            self._json({"ok": False, "message": "Wi-Fi password must be 8-63 characters"}, 400)
            return
        if ssid == SSID_HOTSPOT:  # the profile is replaced on every attempt
            self._json({"ok": False, "message": "That is the robot's own hotspot, enter your home network"}, 400)
            return
        if BUSY.is_set():
            self._json({"ok": False, "message": "Already connecting, please wait"}, 409)
            return
        BUSY.set()
        try:
            save_profile(ssid, password)
        except Exception as exc:
            BUSY.clear()  # let the customer correct it and try again
            lines = str(exc).strip().splitlines()
            print("[portal] save %s failed: %s" % (ssid, exc), flush=True)
            self._json({"ok": False, "message": lines[0] if lines else "Could not save the Wi-Fi settings"}, 400)
            return
        # Answer first: what follows takes the radio (and this process) away.
        self._json({"ok": True})
        threading.Thread(target=start_join, args=(ssid,), daemon=True).start()

    def log_message(self, fmt, *args):
        print("[portal] " + (fmt % args), flush=True)


def main():
    print("[portal] starting on %s:%d (hotspot %s)" % (GATEWAY, PORT, SSID_HOTSPOT), flush=True)
    for attempt in range(20):  # the AP address may still be coming up
        try:
            server = ThreadingHTTPServer((GATEWAY, PORT), Handler)
            break
        except OSError as exc:
            if attempt == 0:
                print("[portal] waiting for %s: %s" % (GATEWAY, exc), flush=True)
            time.sleep(1)
    else:
        print("[portal] %s:%d never became available, exiting" % (GATEWAY, PORT), flush=True)
        return 0
    try:
        server.serve_forever()
    except Exception:
        traceback.print_exc()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
