#!/bin/bash
# Inside the chroot: run the robot installer exactly as a customer would, with
# two shims for the few calls that cannot work without a booted systemd.
set -uo pipefail
export DEBIAN_FRONTEND=noninteractive

FIRST_USER="${FIRST_USER_NAME:-pi}"
USER_HOME="$(getent passwd "${FIRST_USER}" | cut -d: -f6)"
export HOME="${USER_HOME:-/home/${FIRST_USER}}"
export SUDO_USER="${FIRST_USER}"   # install.py reads the home from SUDO_USER
ROBOT="${ROBOT_DIR:-robot}"
cd "${HOME}/${ROBOT}"

# systemctl daemon-reload/start fail offline and install.py uses check=True;
# `enable` is forwarded to the real binary because it only creates symlinks.
# reboot at the end of install.py is a no-op here.
SHIM=/usr/local/sbin
cat > "${SHIM}/systemctl" <<'EOF'
#!/bin/sh
case "$1" in daemon-reload|start|restart|stop|try-restart|reload) exit 0 ;; esac
exec /usr/bin/systemctl "$@"
EOF
printf '#!/bin/sh\nexit 0\n' > "${SHIM}/reboot"
chmod +x "${SHIM}/systemctl" "${SHIM}/reboot"
export PATH="${SHIM}:${PATH}"

INSTALLER="${INSTALL_SCRIPT:-install.py}"
[ -f "${INSTALLER}" ] || {
  echo "installer not found: ${INSTALLER}" >&2
  rm -f "${SHIM}/systemctl" "${SHIM}/reboot"
  exit 1
}

echo ">>> running ${INSTALLER}"
python3 "${INSTALLER}" || echo ">>> ${INSTALLER} exited ${?} (the final reboot is expected in a chroot)"
rm -f "${SHIM}/systemctl" "${SHIM}/reboot"   # never ship the shims

# The robot installer (not this stage) owns the hotspot and robot units: this
# only verifies them and makes sure they start at boot.
for unit in wifi-hotspot-manager.service Adeept_Robot.service; do
  [ -f "/etc/systemd/system/${unit}" ] || { echo "installer did not create ${unit}" >&2; exit 1; }
  /usr/bin/systemctl enable "${unit}" 2>/dev/null || {
    mkdir -p /etc/systemd/system/multi-user.target.wants
    ln -sf "/etc/systemd/system/${unit}" "/etc/systemd/system/multi-user.target.wants/${unit}"
  }
done

for f in "${HOME}/${ROBOT}/Server/Server.py" "${HOME}/startup.sh" "${HOME}/wifi_hotspot_manager.sh"; do
  [ -f "${f}" ] || { echo "installer did not create ${f}" >&2; exit 1; }
done