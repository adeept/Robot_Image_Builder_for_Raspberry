#!/bin/bash
# Mount a built .img.xz read-only (loop) and assert the robot installer really
# produced what we expect. Prints one line per check and a summary.
#
#   ROBOT_DIR=Adeept_RaspClaws-Metal FIRST_USER_NAME=adeept verify-image.sh x.img.xz
set -uo pipefail

[ $# -ge 1 ] || { echo "usage: verify-image.sh <image.img.xz>" >&2; exit 2; }
IMG="$1"
ROBOT="${ROBOT_DIR:-robot}"
WORK="$(mktemp -d)"
LOOP=""
BOOTFS="${WORK}/boot"
ROOTFS="${WORK}/root"
PASS=0
FAIL=0

cleanup() {
  mountpoint -q "${ROOTFS}" && umount "${ROOTFS}"
  mountpoint -q "${BOOTFS}" && umount "${BOOTFS}"
  [ -n "${LOOP}" ] && losetup -d "${LOOP}"
  rm -rf "${WORK}"
}
trap cleanup EXIT

ok()   { PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; }
bad()  { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; }   # stdout: keeps log order

# need <path in image> — -L as well: unit symlinks point at absolute paths that
# do not resolve on the verification host.
need() {
  if [ -e "${ROOTFS}$1" ] || [ -L "${ROOTFS}$1" ]; then ok "$1"; else bad "missing $1"; fi
}
absent() {
  if [ -e "${ROOTFS}$1" ] || [ -L "${ROOTFS}$1" ]; then bad "unexpected $1"; else ok "absent $1"; fi
}
grep_file() {  # grep_file <pattern> <file>
  if [ -f "$2" ] && grep -q -- "$1" "$2"; then
    ok "${2#"${ROOTFS}"} ~ $1"
  else
    bad "${2#"${ROOTFS}"} !~ $1"
  fi
}
has_py() {     # has_py <name>: module dir (cv2/) or extension (sherpa_onnx*.so)
  # -print -quit instead of `| grep -q`: with pipefail, grep -q exits early,
  # find dies on SIGPIPE and the pipeline reports failure even on a match.
  if [ -n "$(find "${ROOTFS}/usr/local/lib" "${ROOTFS}/usr/lib/python3" -maxdepth 4 \
              \( -name "$1" -o -name "$1.*" \) -print -quit 2>/dev/null)" ]; then
    ok "python: $1"
  else
    bad "python: $1"
  fi
}

echo ">>> unpacking ${IMG}"
xz -dc "${IMG}" > "${WORK}/verify.img"
LOOP="$(losetup --find --show --partscan "${WORK}/verify.img")"
readarray -t PARTS < <(lsblk -lnpo NAME,TYPE "${LOOP}" | awk '$2 == "part" { print $1 }')
if [ "${#PARTS[@]}" -lt 2 ]; then
  echo "expected 2 partitions, found ${#PARTS[@]}" >&2
  exit 1
fi
mkdir -p "${BOOTFS}" "${ROOTFS}"
mount -o ro "${PARTS[0]}" "${BOOTFS}" && mount -o ro "${PARTS[1]}" "${ROOTFS}"

USER_NAME="${FIRST_USER_NAME:-pi}"
USER_HOME="$(awk -F: -v u="${USER_NAME}" '$1 == u { print $6 }' "${ROOTFS}/etc/passwd")"
[ -n "${USER_HOME}" ] || USER_HOME="/home/${USER_NAME}"
echo ">>> user ${USER_NAME} (home ${USER_HOME}), robot dir ${ROBOT}"

echo ">>> robot repository"
for f in install.py product.yml requirements.yml Server/Server.py Server/runtime.yml wifi_hotspot_manager.sh; do
  need "${USER_HOME}/${ROBOT}/${f}"
done
absent "${USER_HOME}/${ROBOT}/.git"

echo ">>> services created by install.py"
need "${USER_HOME}/startup.sh"
need "${USER_HOME}/wifi_hotspot_manager.sh"
for unit in wifi-hotspot-manager Adeept_Robot adeept-wifi-portal; do
  need "/etc/systemd/system/${unit}.service"
  need "/etc/systemd/system/multi-user.target.wants/${unit}.service"
done
grep_file "ExecStart=${USER_HOME}/wifi_hotspot_manager.sh" "${ROOTFS}/etc/systemd/system/wifi-hotspot-manager.service"
grep_file "ExecStart=${USER_HOME}/startup.sh" "${ROOTFS}/etc/systemd/system/Adeept_Robot.service"

echo ">>> provisioning portal"
need "/opt/adeept-provision/portal.py"
need "/opt/adeept-provision/portal.html"
need "/etc/adeept-provision.env"
need "/etc/NetworkManager/dispatcher.d/50-adeept-portal"
[ -x "${ROOTFS}/etc/NetworkManager/dispatcher.d/50-adeept-portal" ] \
  && ok "dispatcher is executable" || bad "dispatcher is not executable"

echo ">>> python packages"
has_py sherpa_onnx
has_py cv2

echo ">>> release metadata and boot config"
need "/etc/adeept-image/release"
for p in '^[[:space:]]*dtparam=i2c_arm=on' '^[[:space:]]*dtparam=spi=on'; do
  grep -Eq "$p" "${BOOTFS}/config.txt" && ok "config.txt ~ $p" || bad "config.txt !~ $p"
done
for f in /custom.toml /firstrun.sh; do
  [ -e "${BOOTFS}${f}" ] && bad "unexpected boot:${f}" || ok "absent boot:${f}"
done
if compgen -G "${ROOTFS}/etc/NetworkManager/system-connections/*.nmconnection" >/dev/null; then
  bad "image contains baked Wi-Fi profiles"
else
  ok "no baked Wi-Fi profiles"
fi

echo ">>> ${PASS} checks passed, ${FAIL} failed"
[ "${FAIL}" -eq 0 ] || { echo "IMAGE VERIFICATION FAILED" >&2; exit 1; }
echo "IMAGE VERIFICATION PASSED"