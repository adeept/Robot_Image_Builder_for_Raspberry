# Robot_Image_Builder_for_Raspberry

Shared image builder for all Adeept Raspberry Pi robot repositories.
One reusable GitHub Actions workflow + one pi-gen product stage build a
Raspberry Pi OS **Trixie (Debian 13), 64-bit** image — `lite` (no desktop).

Robot repositories only add two tiny files (see `examples/robot-repo/`):

- `.github/workflows/build-image.yml` — calls the reusable workflow
- `packaging/image.env` (optional) — product overrides (hostname, password, hotspot SSID, ...)

## Documentation

- [docs/getting-started.md](docs/getting-started.md) — download, flash, join Wi-Fi, log in

## Layout

```
.github/workflows/build-robot-image.yml   reusable workflow (workflow_call)
pi-gen/
  config.base                             pi-gen base config (trixie, xz, Lite stages)
  stage-adeept/
    prerun.sh                             copy previous stage rootfs
    EXPORT_IMAGE                          marks this stage as the image exporter
    00-base/00-run-chroot.sh              base packages, Wi-Fi country, NM polkit rule, SPI/I2C
    01-robot/00-run.sh                    copy robot repo into <user home>/<ROBOT_DIR>, write release metadata
    01-robot/00-run-chroot.sh             run <ROBOT_DIR>/install.py with chroot shims, enable services
    02-provision/00-run.sh                install the Wi-Fi portal, unit + NM dispatcher hook
    files/portal.py, portal.html          AP-hotspot provisioning portal (stdlib only)
    files/adeept-wifi-portal.service
    files/50-adeept-portal                NetworkManager hook: start/stop the portal, apply the join result
files/verify-image.sh                     loop-mount the built image and assert its contents
examples/robot-repo/                      templates to copy into a robot repository
docs/                                     customer and maintainer documentation
```

## Calling it from a robot repository

`.github/workflows/build-image.yml` in the robot repo:

```yaml
name: Build Robot Image
on:
  push:
    tags: ['v*']
  workflow_dispatch:
permissions:
  contents: write
jobs:
  image:
    uses: adeept/Robot_Image_Builder_for_Raspberry/.github/workflows/build-robot-image.yml@main
    with:
      image_name: adeept-raspclaws-metal
```

- Tag push (`v1.2.0`) → GitHub Release `v1.2.0` with `adeept-raspclaws-metal-v1.2.0.img.xz` + `.sha256`
- Branch / manual run → pre-release `<branch>-latest` with `<image_name>-<branch>-<sha>.img.xz`

### Workflow inputs

| Input | Default | Meaning |
|---|---|---|
| `image_name` | (required) | image / asset prefix |
| `image_variant` | `lite` | `lite` (stage0-2) or `desktop` (stage0-3, Raspberry Pi OS with desktop) |
| `runner` | `ubuntu-24.04-arm` | runner label; the desktop build needs more than its 14 GB disk |
| `robot_ref` | triggering ref | ref of the calling repo to build |
| `install_script` | `install.py` | installer inside the robot repo |
| `pi_gen_ref` | `arm64` | pi-gen ref; pin a commit SHA for reproducible builds |
| `builder_ref` | `main` | ref of this builder repo |
| `publish` | `true` | create/update the GitHub Release |


### `packaging/image.env` keys (all optional)

`IMG_NAME`, `TARGET_HOSTNAME`, `FIRST_USER_NAME`, `FIRST_USER_PASS`,
`LOCALE_DEFAULT`, `KEYBOARD_KEYMAP`, `TIMEZONE_DEFAULT`, `WPA_COUNTRY`,
`INSTALL_SCRIPT`, `ROBOT_DIR`, `EXTRA_APT`, `HOTSPOT_SSID`, `HOTSPOT_PSK`.


## Wi-Fi provisioning portal (AP hotspot)

The robot already falls back to the `Adeept_Robot` hotspot (gateway `192.168.4.1`,
password from `wifi_hotspot_manager.sh`) when no saved Wi-Fi connects. While running it serves a page on
`http://192.168.4.1/` and answers exactly three things:

| endpoint | purpose |
| --- | --- |
| `GET /api/info` | hostname for the page header |
| `GET /api/scan` | nearby SSIDs (nmcli scan), hotspot excluded |
| `POST /api/connect` | validate in, save the profile, start the join |


The verdict is logged with `logger -t adeept-portal`, so
`journalctl -t adeept-portal` shows which branch ran.
