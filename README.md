# Robot_Image_Builder_for_Raspberry

Shared image builder for all Adeept Raspberry Pi robot repositories.
One reusable GitHub Actions workflow + one pi-gen product stage build a
Raspberry Pi OS **Trixie (Debian 13), 64-bit** image — `lite` (no desktop) or
`desktop` (Raspberry Pi OS with desktop).

Robot repositories only add two tiny files (see `examples/robot-repo/`):

- `.github/workflows/build-image.yml` — calls the reusable workflow
- `packaging/image.env` (optional) — product overrides (hostname, password, hotspot SSID, ...)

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


## What the build does

1. Checks out the calling robot repo, this builder repo and `RPi-Distro/pi-gen@arm64`.
2. Copies `stage-adeept` into pi-gen, drops the robot source (without `.git`) into
   `01-robot/files/robot`, marks `SKIP_IMAGES` on every stage before the product stage
   so only `stage-adeept` exports an image.
3. Writes `pi-gen/config` from `config.base` + injected product values, the `STAGE_LIST`
   for the chosen `image_variant`, and build metadata
   (robot / setup / vision / pi-gen commit SHAs, build date).
4. Runs `sudo ./build-docker.sh` on the runner (native arm64 build).
5. Unpacks and loop-mounts the image with `files/verify-image.sh`, which checks the robot
   code, services, portal, Python packages, SPI/I2C in `config.txt`, release metadata and
   that no Wi-Fi profiles / provisioning files are baked in.
6. Uploads the `.img.xz` + `.sha256` and publishes the GitHub Release in the robot repo.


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


## Local notes

- Stage scripts are stored without the executable bit when committed from Windows; the
  workflow runs `chmod +x` on every `*.sh` after copying into pi-gen.
- Files created during a build (`pi-gen/work`, `pi-gen/deploy`, the robot source copy)
  are ignored via `.gitignore`.
- To try pi-gen locally on Linux/ARM: copy the stage like the workflow does, write
  `pi-gen/config`, then `sudo ./build.sh` or `sudo ./build-docker.sh` inside pi-gen.