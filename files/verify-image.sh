#!/bin/bash
# Verify a built image by mounting its boot and root partitions (loop, read-only)
# and asserting that the robot installer really produced what we expect.
#
# Usage (as root):
#   ROBOT_DIR=Adeept_RaspClaws-Metal verify-image.sh <path/to/image.img.xz>
set -euo pipefail

IMG="$1"
ROBOT_DIR_NAME="${ROBOT_DIR:-Adeept_RaspClaws-Metal}"
WORK="$(mktemp -d)"
LOOPDEV=""
MNT_BOOT="${WORK}/boot"
MNT_ROOT="${WORK}/root"

cleanup() {
  set +e
  mountpoint -q "${MNT_ROOT}" && umount "${MNT_ROOT}"
  mountpoint -q "${MNT_BOOT}" && umount "${MNT_BOOT}"
  [ -n "${LOOPDEV}" ] && losetup -d "${LOOPDEV}"
  rm -rf "${WORK}"
}
trap cleanup EXIT

echo ">>> unpacking ${IMG}"
xz -dc "${IMG}" > "${WORK}/verify.img"

LOOPDEV="$(losetup --find --show --partscan "${WORK}/verify.img")"
BOOT_PART="$(lsblk -lnpo NAME,TYPE "${LOOPDEV}" | awk '$2 == "part" { print $1 }' | sed -n '1p')"
ROOT_PART="$(lsblk -lnpo NAME,TYPE "${LOOPDEV}" | awk '$2 == "part" { print $1 }' | sed -n '2p')"
test -n "${BOOT_PART}" && test -n "${ROOT_PART}"

mkdir -p "${MNT_BOOT}" "${MNT_ROOT}"
mount -o ro "${BOOT_PART}" "${MNT_BOOT}"
mount -o ro "${ROOT_PART}" "${MNT_ROOT}"

# First user comes from FIRST_USER_NAME; resolve its home from the image's /etc/passwd
FIRST_USER="${FIRST_USER_NAME:-pi}"
USER_HOME="$(awk -F: -v u="${FIRST_USER}" '$1 == u { print $6 }' "${MNT_ROOT}/etc/passwd")"
[ -n "${USER_HOME}" ] || USER_HOME="/home/${FIRST_USER}"
echo ">>> first user: ${FIRST_USER} (home ${USER_HOME})"

fail=0
check_root() {
  # -L too: unit symlinks point at absolute paths inside the image, which do
  # not resolve on the verification host, so plain -e would report them missing.
  if [ -e "${MNT_ROOT}$1" ] || [ -L "${MNT_ROOT}$1" ]; then echo "OK   $1"; else echo "MISS $1" >&2; fail=1; fi
}
check_root_absent() {
  if [ -e "${MNT_ROOT}$1" ] || [ -L "${MNT_ROOT}$1" ]; then echo "UNEXPECTED $1" >&2; fail=1; else echo "OK   absent $1"; fi
}
check_boot_absent() {
  if [ -e "${MNT_BOOT}$1" ]; then echo "UNEXPECTED boot:$1" >&2; fail=1; else echo "OK   absent boot:$1"; fi
}
check_boot_grep() {
  if grep -Eq "$1" "${MNT_BOOT}/config.txt"; then echo "OK   config.txt: $1"; else echo "MISS config.txt: $1" >&2; fail=1; fi
}

echo ">>> robot repository"
check_root "${USER_HOME}/${ROBOT_DIR_NAME}/install.py"
check_root "${USER_HOME}/${ROBOT_DIR_NAME}/product.yml"
check_root "${USER_HOME}/${ROBOT_DIR_NAME}/Server/Server.py"
check_root "${USER_HOME}/${ROBOT_DIR_NAME}/Server/runtime.yml"
check_root "${USER_HOME}/${ROBOT_DIR_NAME}/requirements.yml"
check_root "${USER_HOME}/${ROBOT_DIR_NAME}/wifi_hotspot_manager.sh"
check_root_absent "${USER_HOME}/${ROBOT_DIR_NAME}/.git"

echo ">>> services (created by the robot install.py)"
check_root "${USER_HOME}/startup.sh"
check_root "${USER_HOME}/wifi_hotspot_manager.sh"
# The unit files must point into the real user home, not a hard-coded /home/pi
if grep -q "ExecStart=${USER_HOME}/wifi_hotspot_manager.sh" "${MNT_ROOT}/etc/systemd/system/wifi-hotspot-manager.service" 2>/dev/null; then
  echo "OK   wifi-hotspot-manager.service ExecStart -> ${USER_HOME}"
else
  echo "MISS wifi-hotspot-manager.service ExecStart -> ${USER_HOME}" >&2; fail=1
fi
if grep -q "ExecStart=${USER_HOME}/startup.sh" "${MNT_ROOT}/etc/systemd/system/Adeept_Robot.service" 2>/dev/null; then
  echo "OK   Adeept_Robot.service ExecStart -> ${USER_HOME}/startup.sh"
else
  echo "MISS Adeept_Robot.service ExecStart -> ${USER_HOME}/startup.sh" >&2; fail=1
fi
check_root "/etc/systemd/system/wifi-hotspot-manager.service"
check_root "/etc/systemd/system/Adeept_Robot.service"
check_root "/etc/systemd/system/multi-user.target.wants/wifi-hotspot-manager.service"
check_root "/etc/systemd/system/multi-user.target.wants/Adeept_Robot.service"

echo ">>> provisioning portal"
check_root "/opt/adeept-provision/portal.py"
check_root "/opt/adeept-provision/portal.html"
check_root "/etc/adeept-provision.env"
check_root "/etc/systemd/system/adeept-wifi-portal.service"
check_root "/etc/systemd/system/multi-user.target.wants/adeept-wifi-portal.service"

echo ">>> python packages (installed by install.py)"
if find "${MNT_ROOT}/usr/local/lib" "${MNT_ROOT}/usr/lib/python3" -maxdepth 3 -name 'sherpa_onnx*' 2>/dev/null | grep -q .; then
  echo "OK   sherpa_onnx"
else
  echo "MISS sherpa_onnx" >&2; fail=1
fi
# cv2 may come from pip ( /usr/local/lib/python3.X/... ) or apt python3-opencv ( /usr/lib/python3/... )
if find "${MNT_ROOT}/usr/local/lib" "${MNT_ROOT}/usr/lib/python3" -maxdepth 4 \
     \( -type d -name 'cv2' -o -type f -name 'cv2*.so' \) 2>/dev/null | grep -q .; then
  echo "OK   cv2"
else
  echo "MISS cv2" >&2; fail=1
fi

echo ">>> release metadata"
check_root "/etc/adeept-image/release"

echo ">>> boot config"
check_boot_grep '^[[:space:]]*dtparam=i2c_arm=on'
check_boot_grep '^[[:space:]]*dtparam=spi=on'
# No baked credentials: the boot partition must not carry a provisioning file
check_boot_absent "/custom.toml"
check_boot_absent "/firstrun.sh"

# No saved Wi-Fi profiles baked into the image
if ls "${MNT_ROOT}"/etc/NetworkManager/system-connections/*.nmconnection >/dev/null 2>&1; then
  echo "UNEXPECTED baked NetworkManager profiles:" >&2
  ls -la "${MNT_ROOT}"/etc/NetworkManager/system-connections/ >&2
  fail=1
else
  echo "OK   no baked Wi-Fi profiles"
fi

echo ">>> release file"
cat "${MNT_ROOT}/etc/adeept-image/release"

if [ "${fail}" -ne 0 ]; then
  echo "IMAGE VERIFICATION FAILED" >&2
  exit 1
fi
echo "IMAGE VERIFICATION PASSED"