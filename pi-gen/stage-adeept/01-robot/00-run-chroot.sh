#!/bin/bash
# Runs inside the chroot: execute the robot repository installer (install.py)
# exactly as a customer would on a real Pi, with two chroot-only shims so the
# installer does not abort on operations that cannot work without a running systemd.
set -uo pipefail
export DEBIAN_FRONTEND=noninteractive

# User and home depend on FIRST_USER_NAME (never hard-code pi / /home/pi)
FIRST_USER="${FIRST_USER_NAME:-pi}"
export SUDO_USER="${FIRST_USER}"
USER_HOME="$(getent passwd "${FIRST_USER}" | cut -d: -f6 || true)"
[ -n "${USER_HOME}" ] || USER_HOME="/home/${FIRST_USER}"
export HOME="${USER_HOME}"

ROBOT_DIR_NAME="${ROBOT_DIR:-Adeept_RaspClaws-Metal}"
cd "${USER_HOME}/${ROBOT_DIR_NAME}"

# --- chroot shims -----------------------------------------------------------
# install.py calls `systemctl daemon-reload` (fails offline, check=True -> abort)
# and `reboot` at the end. `systemctl enable` is forwarded to the real binary
# because it works offline (it only creates symlinks).
cat > /usr/local/sbin/systemctl <<'EOF'
#!/bin/sh
case "$1" in
  daemon-reload|start|restart|stop|try-restart|reload) exit 0 ;;
esac
exec /usr/bin/systemctl "$@"
EOF
printf '#!/bin/sh\nexit 0\n' > /usr/local/sbin/reboot
chmod +x /usr/local/sbin/systemctl /usr/local/sbin/reboot
export PATH="/usr/local/sbin:${PATH}"

INSTALLER="${INSTALL_SCRIPT:-install.py}"
if [ ! -f "${INSTALLER}" ]; then
  echo "installer not found: ${INSTALLER}" >&2
  rm -f /usr/local/sbin/systemctl /usr/local/sbin/reboot
  exit 1
fi

echo ">>> running ${INSTALLER} in chroot"
INSTALLER_RC=0
python3 "${INSTALLER}" || INSTALLER_RC=$?
if [ "${INSTALLER_RC}" -ne 0 ]; then
  echo ">>> ${INSTALLER} exited with ${INSTALLER_RC} (expected in chroot: the final reboot); verifying its artifacts below"
fi

# Always remove the shims again so they never end up in the final image
rm -f /usr/local/sbin/systemctl /usr/local/sbin/reboot

# The robot installer (not this stage) owns the WiFi hotspot service and the robot
# service. Here we only make sure they were created, are enabled, and fail the
# build if the robot repo stops producing them.
for unit in wifi-hotspot-manager.service Adeept_Robot.service; do
  if [ ! -f "/etc/systemd/system/${unit}" ]; then
    echo "ERROR: expected systemd unit not installed by ${INSTALLER}: ${unit}" >&2
    exit 1
  fi
  /usr/bin/systemctl enable "${unit}" || {
    mkdir -p /etc/systemd/system/multi-user.target.wants
    ln -sf "/etc/systemd/system/${unit}" "/etc/systemd/system/multi-user.target.wants/${unit}"
  }
done

# Final image sanity: installer must have left the server, startup script and
# the installed WiFi manager script (copied by install.py to the user home)
[ -f "${USER_HOME}/${ROBOT_DIR_NAME}/Server/Server.py" ] || { echo "Server/Server.py missing" >&2; exit 1; }
[ -f "${USER_HOME}/startup.sh" ] || { echo "${USER_HOME}/startup.sh missing" >&2; exit 1; }
[ -f "${USER_HOME}/wifi_hotspot_manager.sh" ] || { echo "${USER_HOME}/wifi_hotspot_manager.sh missing" >&2; exit 1; }