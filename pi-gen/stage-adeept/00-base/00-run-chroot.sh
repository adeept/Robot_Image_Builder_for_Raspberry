#!/bin/bash -e
# Inside the pi-gen chroot (ARM64): base tweaks shared by every robot image.
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a

apt-get update
apt-get install -y --no-install-recommends \
  ca-certificates curl git jq network-manager python3-pip python3-yaml

# Extra apt packages requested by the robot repository (packaging/image.env EXTRA_APT)
if [ -n "${EXTRA_APT:-}" ]; then
  # shellcheck disable=SC2086
  apt-get install -y ${EXTRA_APT}
fi

# Wi-Fi regulatory domain, needed by the AP hotspot and the provisioning portal
if [ -n "${WPA_COUNTRY:-}" ] && command -v raspi-config >/dev/null 2>&1; then
  raspi-config nonint do_wifi_country "${WPA_COUNTRY}" || true
fi

# Let the netdev group drive NetworkManager (the hotspot script and portal call nmcli)
install -d -m 0755 /etc/polkit-1/rules.d
cat > /etc/polkit-1/rules.d/49-adeept-networkmanager.rules <<'EOF'
polkit.addRule(function(action, subject) {
  if (action.id.indexOf("org.freedesktop.NetworkManager.") === 0 && subject.isInGroup("netdev")) {
    return polkit.Result.YES;
  }
});
EOF

# I2C (Robot HAT / PCA9685 / OLED / ADS7830) and SPI (WS2812). install.py enables
# both through raspi-config too; this is the safety net if that step fails.
BOOT_CONFIG=/boot/firmware/config.txt
[ -f "${BOOT_CONFIG}" ] || BOOT_CONFIG=/boot/config.txt
for opt in dtparam=i2c_arm=on dtparam=spi=on; do
  grep -Eq "^[[:space:]]*${opt}" "${BOOT_CONFIG}" || echo "${opt}" >> "${BOOT_CONFIG}"
done

# Home directory follows FIRST_USER_NAME; pi-gen already created the user.
FIRST_USER="${FIRST_USER_NAME:-pi}"
USER_HOME="$(getent passwd "${FIRST_USER}" | cut -d: -f6 || true)"
USER_UID="$(id -u "${FIRST_USER}" 2>/dev/null || echo 1000)"
USER_GID="$(id -g "${FIRST_USER}" 2>/dev/null || echo 1000)"
install -d -o "${USER_UID}" -g "${USER_GID}" -m 0755 "${USER_HOME:-/home/${FIRST_USER}}"

install -d -m 0755 /etc/adeept-image