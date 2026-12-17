#!/bin/bash -e
# Host side: install the AP provisioning portal (served on the hotspot gateway
# when the robot falls back to its "Adeept_Robot" hotspot).
install -d -m 0755 "${ROOTFS_DIR}/opt/adeept-provision"
install -m 0755 ../files/portal.py "${ROOTFS_DIR}/opt/adeept-provision/portal.py"
install -m 0644 ../files/portal.html "${ROOTFS_DIR}/opt/adeept-provision/portal.html"

install -m 0644 ../files/adeept-wifi-portal.service "${ROOTFS_DIR}/etc/systemd/system/adeept-wifi-portal.service"
cat > "${ROOTFS_DIR}/etc/adeept-provision.env" <<EOF
ADEEPT_HOTSPOT_SSID=${HOTSPOT_SSID:-Adeept_Robot}
ADEEPT_PORTAL_GATEWAY=192.168.4.1
ADEEPT_PORTAL_PORT=80
ADEEPT_WIFI_IFACE=wlan0
EOF
chmod 0644 "${ROOTFS_DIR}/etc/adeept-provision.env"

install -d -m 0755 "${ROOTFS_DIR}/etc/systemd/system/multi-user.target.wants"
ln -sf /etc/systemd/system/adeept-wifi-portal.service \
  "${ROOTFS_DIR}/etc/systemd/system/multi-user.target.wants/adeept-wifi-portal.service"