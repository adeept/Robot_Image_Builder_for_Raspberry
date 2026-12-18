#!/bin/bash -e
# Host side: copy the robot repository into the image and record build metadata.
ROBOT="${ROBOT_DIR:-robot}"
FIRST_USER="${FIRST_USER_NAME:-pi}"

# The first user's home/uid/gid come from the image's own /etc/passwd, so a
# custom FIRST_USER_NAME is always honoured (nothing assumes pi or /home/pi).
IFS=: read -r USER_HOME USER_UID USER_GID <<<"$(
  awk -F: -v u="${FIRST_USER}" '$1 == u { print $6 ":" $3 ":" $4 }' "${ROOTFS_DIR}/etc/passwd")"
USER_HOME="${USER_HOME:-/home/${FIRST_USER}}"
USER_UID="${USER_UID:-1000}"
USER_GID="${USER_GID:-1000}"

[ -d files/robot ] || { echo "robot source missing: stage-adeept/01-robot/files/robot" >&2; exit 1; }

DEST="${ROOTFS_DIR}${USER_HOME}/${ROBOT}"
install -d -o "${USER_UID}" -g "${USER_GID}" -m 0755 "${DEST}"
cp -a files/robot/. "${DEST}/"
rm -rf "${DEST}/.git"
chown -R "${USER_UID}:${USER_GID}" "${DEST}"

install -d -m 0755 "${ROOTFS_DIR}/etc/adeept-image"
{
  for v in IMAGE_NAME IMAGE_VERSION IMAGE_ROBOT_REPO IMAGE_ROBOT_REF IMAGE_ROBOT_SHA \
           IMAGE_SETUP_SHA IMAGE_VISION_SHA IMAGE_PIGEN_SHA IMAGE_BUILD_DATE; do
    printf '%s=%s\n' "$v" "${!v:-}"
  done
  printf 'IMAGE_USER=%s\nIMAGE_USER_HOME=%s\n' "${FIRST_USER}" "${USER_HOME}"
} > "${ROOTFS_DIR}/etc/adeept-image/release"
chmod 0644 "${ROOTFS_DIR}/etc/adeept-image/release"