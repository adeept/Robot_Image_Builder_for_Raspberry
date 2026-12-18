#!/usr/bin/env python3
"""Adeept Wi-Fi provisioning portal, served on the AP gateway (192.168.4.1:80).

The NetworkManager dispatcher starts this process when the robot's hotspot comes
up and stops it when the hotspot goes down, so it only ever runs while a customer
is actually provisioning. Standard library only: it must work even if the robot
installer failed.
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

STATE = {"state": "idle", "ssid": "", "message": "", "ip": ""}  # idle|connecting|connected|error
LOCK = threading.Lock()
STARTED = 0.0


def nmcli(*args, timeout=60):
    return subprocess.run(["nmcli", *args], capture_output=True, text=True, timeout=timeout)


def set_state(state, message="", ssid=None, ip=None):
    global STARTED
    with LOCK:
        STATE.update(state=state, message=message)
        if ssid is not None:
            STATE["ssid"] = ssid
        if ip is not None:
            STATE["ip"] = ip
        if state == "connecting":
            STARTED = time.time()


def status():
    with LOCK:
        payload = dict(STATE)
    payload["seconds"] = int(time.time() - STARTED) if payload["state"] == "connecting" else 0
    payload.update(hostname=HOSTNAME, hotspot=SSID_HOTSPOT)
    return payload


def scan_networks():
    """Visible SSIDs, strongest first, the hotspot itself excluded."""
    try:
        out = subprocess.run(
            ["nmcli", "-t", "-e", "yes", "-f", "SSID,SIGNAL,SECURITY",
             "device", "wifi", "list", "--rescan", "yes"],
            capture_output=True, text=True, timeout=30).stdout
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


def friendly(text):
    low = (text or "").lower()
    if "secrets were required" in low or "no secrets" in low or "wireless-security" in low:
        return "Incorrect password. Please check it and try again."
    if "no network with ssid" in low or "ssid not found" in low:
        return "Network not found. Move the robot closer to the router and scan again."
    if "timed out" in low or "timeout" in low:
        return "The connection timed out. Please try again."
    return (text or "Connection failed").strip()


def ipv4_of(ssid, tries=8):
    """Wait briefly for the DHCP lease to land."""
    for _ in range(tries):
        try:
            out = nmcli("-g", "IP4.ADDRESS", "connection", "show", ssid, timeout=15).stdout
        except Exception:
            out = ""
        for line in out.splitlines():
            if line.strip():
                return line.strip().split("/")[0]
        time.sleep(1)
    return ""


def join(ssid, password):
    """Refresh the NetworkManager profile and join the network."""
    set_state("connecting", "Joining %s ..." % ssid, ssid=ssid, ip="")
    try:
        nmcli("connection", "delete", ssid, timeout=20)  # a stale password must not win
        r = nmcli("connection", "add", "type", "wifi", "con-name", ssid,
                  "ifname", IFACE, "ssid", ssid, timeout=30)
        if r.returncode:
            raise RuntimeError(r.stderr.strip() or "nmcli connection add failed")
        nmcli("connection", "modify", ssid, "connection.autoconnect", "yes",
              "ipv4.method", "auto", timeout=20)
        if password:
            r = nmcli("connection", "modify", ssid, "wifi-sec.key-mgmt", "wpa-psk",
                      "wifi-sec.psk", password, timeout=20)
            if r.returncode:
                raise RuntimeError(r.stderr.strip() or "nmcli set password failed")
        # Bringing the STA profile up replaces the AP on the same radio.
        r = nmcli("connection", "up", ssid, "ifname", IFACE, timeout=90)
        if r.returncode:
            raise RuntimeError(r.stderr.strip() or "nmcli connection up failed")
        ip = ipv4_of(ssid)
        set_state("connected", "Joined %s." % ssid, ip=ip)
        print("[portal] joined %s (ip=%s)" % (ssid, ip or "dhcp pending"), flush=True)
    except Exception as exc:
        set_state("error", friendly(str(exc)), ssid=ssid)
        print("[portal] join %s failed: %s" % (ssid, exc), flush=True)
        try:  # bring the hotspot back so the customer can retry
            nmcli("connection", "up", SSID_HOTSPOT, "ifname", IFACE, timeout=30)
        except Exception:
            pass


class Handler(BaseHTTPRequestHandler):
    server_version = "AdeeptProvision/2.0"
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
        elif path == "/api/scan":
            self._json({"networks": scan_networks()})
        elif path == "/api/status":
            self._json(status())
        elif path in self.PROBES:  # captive-portal probes land on the setup page
            self.send_response(302)
            self.send_header("Location", "http://%s/" % GATEWAY)
            self.end_headers()
        else:
            self._send(404, "not found", "text/plain; charset=utf-8")

    def do_POST(self):
        path = self.path.split("?", 1)[0]
        if path == "/api/reset":
            set_state("idle")
            self._json({"ok": True})
            return
        if path != "/api/connect":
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
            self._json({"ok": False, "message": "Invalid SSID"}, 400)
            return
        if password and not 8 <= len(password) <= 63:
            self._json({"ok": False, "message": "Wi-Fi password must be 8-63 characters"}, 400)
            return
        with LOCK:
            busy = STATE["state"] == "connecting"
        if busy:
            self._json({"ok": False, "message": "Already connecting, please wait"}, 409)
            return
        threading.Thread(target=join, args=(ssid, password), daemon=True).start()
        self._json({"ok": True, "message": "Joining %s ..." % ssid})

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