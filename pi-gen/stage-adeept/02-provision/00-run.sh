#!/bin/bash -e
# Host side: the provisioning portal plus the NetworkManager hook that starts
# it only while the robot's own AP is up.
install -d -m 0755 "${ROOTFS_DIR}/opt/adeept-provision"
install -m 0755 ../files/portal.py "${ROOTFS_DIR}/opt/adeept-provision/portal.py"
install -m 0644 ../files/portal.html "${ROOTFS_DIR}/opt/adeept-provision/portal.html"

cat > "${ROOTFS_DIR}/etc/adeept-provision.env" <<EOF
ADEEPT_HOTSPOT_SSID=${HOTSPOT_SSID:-Adeept_Robot}
ADEEPT_PORTAL_GATEWAY=192.168.4.1
ADEEPT_PORTAL_PORT=80
ADEEPT_WIFI_IFACE=wlan0
ADEEPT_HOSTNAME=${TARGET_HOSTNAME:-raspberrypi}
# how long the dispatcher waits for the join to settle before it restores the AP
ADEEPT_JOIN_TIMEOUT=20
# the robot program restarted on success
ADEEPT_ROBOT_UNIT=Adeept_Robot.service
EOF
chmod 0644 "${ROOTFS_DIR}/etc/adeept-provision.env"

install -m 0644 ../files/adeept-wifi-portal.service "${ROOTFS_DIR}/etc/systemd/system/"
install -d -m 0755 "${ROOTFS_DIR}/etc/systemd/system/multi-user.target.wants"
ln -sf /etc/systemd/system/adeept-wifi-portal.service \
  "${ROOTFS_DIR}/etc/systemd/system/multi-user.target.wants/adeept-wifi-portal.service"

install -d -m 0755 "${ROOTFS_DIR}/etc/NetworkManager/dispatcher.d"
install -m 0755 ../files/50-adeept-portal "${ROOTFS_DIR}/etc/NetworkManager/dispatcher.d/50-adeept-portal"