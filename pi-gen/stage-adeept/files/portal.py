#!/usr/bin/env python3
"""Adeept Wi-Fi provisioning portal.

Runs quietly in the background. When the robot falls back to its AP hotspot
(Adeept_Robot on 192.168.4.1) this serves a small web page on the hotspot
gateway where the customer picks a Wi-Fi network and types the password.
The credentials are stored with NetworkManager (nmcli) and the Pi joins that
network; afterwards the AP goes down and the portal returns to idle.

Only the Python standard library is used so the portal does not depend on
anything install.py installs.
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
HTML_PATH = Path(__file__).with_name("portal.html")

STATE = {"state": "idle", "message": ""}
STATE_LOCK = threading.Lock()


def nmcli(*args, timeout=60):
    return subprocess.run(
        ["nmcli", *args], capture_output=True, text=True, timeout=timeout
    )


def hotspot_active():
    try:
        out = nmcli("-t", "-f", "NAME", "connection", "show", "--active", timeout=10).stdout
    except Exception:
        return False
    return SSID_HOTSPOT in [line.strip() for line in out.splitlines() if line.strip()]


def scan_networks():
    networks = {}
    try:
        out = subprocess.run(
            ["nmcli", "-t", "-e", "yes", "-f", "SSID,SIGNAL,SECURITY",
             "device", "wifi", "list", "--rescan", "yes"],
            capture_output=True, text=True, timeout=30,
        ).stdout
    except Exception:
        out = ""
    for line in out.splitlines():
        parts = re.split(r"(?<!\\):", line)
        if len(parts) < 3:
            continue
        ssid = parts[0].replace("\\:", ":").replace("\\\\", "\\").strip()
        if not ssid or ssid == SSID_HOTSPOT:
            continue
        try:
            signal = int(parts[1])
        except ValueError:
            signal = 0
        security = parts[2].strip()
        old = networks.get(ssid)
        if old is None or signal > old["signal"]:
            networks[ssid] = {"ssid": ssid, "signal": signal, "security": security}
    return sorted(networks.values(), key=lambda n: n["signal"], reverse=True)


def _set_state(state, message):
    with STATE_LOCK:
        STATE["state"] = state
        STATE["message"] = message


def connect_worker(ssid, password):
    """Create/refresh the NetworkManager profile and join the network."""
    _set_state("connecting", "Connecting to %s ..." % ssid)
    try:
        # Drop an old profile with the same name so the new password wins.
        nmcli("connection", "delete", ssid, timeout=20)
        r = nmcli(
            "connection", "add", "type", "wifi",
            "con-name", ssid, "ifname", IFACE, "ssid", ssid,
            timeout=30,
        )
        if r.returncode != 0:
            raise RuntimeError(r.stderr.strip() or "nmcli connection add failed")
        nmcli(
            "connection", "modify", ssid,
            "connection.autoconnect", "yes",
            "ipv4.method", "auto",
            timeout=20,
        )
        if password:
            r = nmcli(
                "connection", "modify", ssid,
                "wifi-sec.key-mgmt", "wpa-psk",
                "wifi-sec.psk", password,
                timeout=20,
            )
            if r.returncode != 0:
                raise RuntimeError(r.stderr.strip() or "nmcli set password failed")
        # Bringing up the STA profile replaces the AP connection on the same radio.
        r = nmcli("connection", "up", ssid, "ifname", IFACE, timeout=90)
        if r.returncode != 0:
            raise RuntimeError(r.stderr.strip() or "nmcli connection up failed")
        _set_state("connected", "Connected to %s. You can close this page now." % ssid)
    except Exception as exc:  # noqa: BLE001 - report any failure to the page
        _set_state("error", str(exc))
        # Bring the hotspot back so the customer can retry.
        try:
            nmcli("connection", "up", SSID_HOTSPOT, "ifname", IFACE, timeout=30)
        except Exception:
            pass


class Handler(BaseHTTPRequestHandler):
    server_version = "AdeeptProvision/1.0"

    def _send(self, code, body, content_type="application/json; charset=utf-8"):
        if isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _send_json(self, payload, code=200):
        self._send(code, json.dumps(payload))

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path in ("/", "/index.html"):
            try:
                self._send(200, HTML_PATH.read_text(encoding="utf-8"), "text/html; charset=utf-8")
            except OSError:
                self._send(500, "portal page missing", "text/plain; charset=utf-8")
        elif path == "/api/scan":
            self._send_json({"networks": scan_networks()})
        elif path == "/api/status":
            with STATE_LOCK:
                self._send_json(dict(STATE))
        elif path in ("/generate_204", "/hotspot-detect.html", "/connecttest.txt", "/ncsi.txt"):
            # Captive-portal probes land on the setup page
            self.send_response(302)
            self.send_header("Location", "http://%s/" % GATEWAY)
            self.end_headers()
        else:
            self._send(404, "not found", "text/plain; charset=utf-8")

    def do_POST(self):
        path = self.path.split("?", 1)[0]
        if path != "/api/connect":
            self._send_json({"ok": False, "message": "not found"}, 404)
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            payload = json.loads(self.rfile.read(length).decode("utf-8"))
        except Exception:
            self._send_json({"ok": False, "message": "invalid request"}, 400)
            return
        ssid = str(payload.get("ssid", "")).strip()
        password = str(payload.get("password", ""))
        if not ssid or len(ssid.encode("utf-8")) > 32 or "\n" in ssid:
            self._send_json({"ok": False, "message": "Invalid SSID"}, 400)
            return
        if password and not (8 <= len(password) <= 63):
            self._send_json({"ok": False, "message": "Wi-Fi password must be 8-63 characters"}, 400)
            return
        with STATE_LOCK:
            if STATE["state"] == "connecting":
                self._send_json({"ok": False, "message": "Already connecting, please wait"}, 409)
                return
        threading.Thread(target=connect_worker, args=(ssid, password), daemon=True).start()
        self._send_json({"ok": True, "message": "Connecting to %s ..." % ssid})

    def log_message(self, fmt, *args):
        print("[portal] " + (fmt % args), flush=True)


def main():
    print("[portal] started, hotspot SSID=%r gateway=%s port=%d" % (SSID_HOTSPOT, GATEWAY, PORT), flush=True)
    server = None
    while True:
        try:
            active = hotspot_active()
            if active and server is None:
                try:
                    server = ThreadingHTTPServer((GATEWAY, PORT), Handler)
                    threading.Thread(target=server.serve_forever, daemon=True).start()
                    _set_state("idle", "")
                    print("[portal] serving on http://%s:%d" % (GATEWAY, PORT), flush=True)
                except OSError as exc:
                    print("[portal] cannot bind %s:%d: %s" % (GATEWAY, PORT, exc), flush=True)
                    server = None
            elif not active and server is not None:
                server.shutdown()
                server.server_close()
                server = None
                print("[portal] hotspot is down, portal stopped", flush=True)
        except Exception:  # noqa: BLE001 - keep the daemon alive
            traceback.print_exc()
        time.sleep(3)


if __name__ == "__main__":
    main()