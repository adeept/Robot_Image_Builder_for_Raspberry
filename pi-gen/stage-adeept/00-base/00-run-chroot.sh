#!/bin/bash -e
# Runs inside the pi-gen chroot (ARM64). Base tweaks shared by every robot.
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a

apt-get update
apt-get install -y --no-install-recommends \
  ca-certificates \
  curl \
  git \
  jq \
  network-manager \
  python3-pip \
  python3-yaml

# Extra apt packages requested by the robot repository (packaging/image.env EXTRA_APT)
if [ -n "${EXTRA_APT:-}" ]; then
  # shellcheck disable=SC2086
  apt-get install -y ${EXTRA_APT}
fi

# Wi-Fi regulatory domain (used by the AP hotspot and by the provisioning portal)
if [ -n "${WPA_COUNTRY:-}" ] && command -v raspi-config >/dev/null 2>&1; then
  raspi-config nonint do_wifi_country "${WPA_COUNTRY}" || true
fi

# Let the netdev group drive NetworkManager (the provisioning portal calls nmcli)
install -d -m 0755 /etc/polkit-1/rules.d
cat > /etc/polkit-1/rules.d/49-adeept-networkmanager.rules <<'EOF'
polkit.addRule(function(action, subject) {
  if (action.id.indexOf("org.freedesktop.NetworkManager.") === 0 && subject.isInGroup("netdev")) {
    return polkit.Result.YES;
  }
});
EOF
chmod 0644 /etc/polkit-1/rules.d/49-adeept-networkmanager.rules

# I2C (Robot HAT / PCA9685 / OLED / ADS7830) and SPI (WS2812 SPI driver).
# install.py enables both through raspi-config as well; this is the safety net.
BOOT_CONFIG=/boot/firmware/config.txt
[ -f "${BOOT_CONFIG}" ] || BOOT_CONFIG=/boot/config.txt
if [ -f "${BOOT_CONFIG}" ]; then
  grep -Eq '^[[:space:]]*dtparam=i2c_arm=on' "${BOOT_CONFIG}" || echo 'dtparam=i2c_arm=on' >> "${BOOT_CONFIG}"
  grep -Eq '^[[:space:]]*dtparam=spi=on' "${BOOT_CONFIG}" || echo 'dtparam=spi=on' >> "${BOOT_CONFIG}"
fi

# First user's home directory depends on FIRST_USER_NAME (never hard-code /home/pi).
# pi-gen's stage1/2 already created the user and its home, so resolve them from the system.
FIRST_USER="${FIRST_USER_NAME:-pi}"
USER_HOME="$(getent passwd "${FIRST_USER}" | cut -d: -f6 || true)"
USER_UID="$(id -u "${FIRST_USER}" 2>/dev/null || echo 1000)"
USER_GID="$(id -g "${FIRST_USER}" 2>/dev/null || echo 1000)"
[ -n "${USER_HOME}" ] || USER_HOME="/home/${FIRST_USER}"
install -d -o "${USER_UID}" -g "${USER_GID}" -m 0755 "${USER_HOME}"

install -d -m 0755 /etc/adeept-image