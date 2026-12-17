#!/bin/bash -e
# Host side (outside the chroot): copy the robot repository into the image and
# record the build metadata.
ROBOT_DIR_NAME="${ROBOT_DIR:-robot}"

# Resolve the image's first user (FIRST_USER_NAME) and its home from the image's own /etc/passwd
FIRST_USER="${FIRST_USER_NAME:-pi}"
PASSWD_ENTRY="$(awk -F: -v u="${FIRST_USER}" '$1 == u { print $6 ":" $3 ":" $4 }' "${ROOTFS_DIR}/etc/passwd")"
USER_HOME="${PASSWD_ENTRY%%:*}"
USER_UID="$(printf '%s' "${PASSWD_ENTRY}" | cut -d: -f2)"
USER_GID="$(printf '%s' "${PASSWD_ENTRY}" | cut -d: -f3)"
[ -n "${USER_HOME}" ] || USER_HOME="/home/${FIRST_USER}"
[ -n "${USER_UID}" ] || USER_UID=1000
[ -n "${USER_GID}" ] || USER_GID=1000

DEST="${ROOTFS_DIR}${USER_HOME}/${ROBOT_DIR_NAME}"

if [ ! -d files/robot ]; then
  echo "robot source missing in stage-adeept/01-robot/files/robot" >&2
  exit 1
fi

install -d -o "${USER_UID}" -g "${USER_GID}" -m 0755 "${DEST}"
cp -a files/robot/. "${DEST}/"
rm -rf "${DEST}/.git"
chown -R "${USER_UID}:${USER_GID}" "${DEST}"
# install.py and the services it creates are executed as root
chmod 0755 "${DEST}"

install -d -m 0755 "${ROOTFS_DIR}/etc/adeept-image"
cat > "${ROOTFS_DIR}/etc/adeept-image/release" <<EOF
IMAGE_NAME=${IMG_NAME:-}
IMAGE_VERSION=${IMAGE_VERSION:-}
IMAGE_ROBOT_REPO=${IMAGE_ROBOT_REPO:-}
IMAGE_ROBOT_REF=${IMAGE_ROBOT_REF:-}
IMAGE_ROBOT_SHA=${IMAGE_ROBOT_SHA:-}
IMAGE_SETUP_SHA=${IMAGE_SETUP_SHA:-}
IMAGE_VISION_SHA=${IMAGE_VISION_SHA:-}
IMAGE_PIGEN_SHA=${IMAGE_PIGEN_SHA:-}
IMAGE_BUILD_DATE=${IMAGE_BUILD_DATE:-}
IMAGE_USER=${FIRST_USER}
IMAGE_USER_HOME=${USER_HOME}
EOF
chmod 0644 "${ROOTFS_DIR}/etc/adeept-image/release"