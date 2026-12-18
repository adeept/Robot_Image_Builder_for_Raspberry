# Robot_Image_Builder_for_Raspberry

Shared image builder for all Adeept Raspberry Pi robot repositories.
One reusable GitHub Actions workflow + one pi-gen product stage build a
Raspberry Pi OS **Trixie (Debian 13), 64-bit** image — `lite` (no desktop) or
`desktop` (Raspberry Pi OS with desktop) — that contains the
robot code, runs the robot's own `install.py` during the build, adds an
AP-hotspot Wi-Fi provisioning portal and publishes the compressed image as a
GitHub Release in the robot repository.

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
    files/50-adeept-portal                NetworkManager hook: start/stop the portal with the AP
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
- Use `@v1` (a tag in this repo) instead of `@main` once you start cutting releases.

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

`image_variant: desktop` adds pi-gen `stage3` (the standard Raspberry Pi OS
with desktop: ~5.5 GB image, ~1.1 GB as `.img.xz`). Because pi-gen keeps one
rootfs copy per stage, the build peaks around **24 GB** on disk, so the
workflow requires **30 GB** free and fails fast otherwise. The free
`ubuntu-24.04-arm` hosted runner only has 14 GB, so point `runner` at a larger
or self-hosted arm64 runner for the desktop variant. Desktop builds also take
2–4 hours.

### `packaging/image.env` keys (all optional)

`IMG_NAME`, `TARGET_HOSTNAME`, `FIRST_USER_NAME`, `FIRST_USER_PASS`,
`LOCALE_DEFAULT`, `KEYBOARD_KEYMAP`, `TIMEZONE_DEFAULT`, `WPA_COUNTRY`,
`INSTALL_SCRIPT`, `ROBOT_DIR`, `EXTRA_APT`, `HOTSPOT_SSID`, `HOTSPOT_PSK`.

Restrictions enforced by the workflow: `FIRST_USER_PASS` 6–32 chars of
`[A-Za-z0-9@#%+=._-]`, `HOTSPOT_PSK` 8–32 chars of the same set,
`HOTSPOT_SSID` ≤ 32 bytes.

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

### How `install.py` is executed inside the chroot

`install.py` is executed exactly as on a real Pi (`python3 install.py`,
`SUDO_USER`/`HOME` set to the first user from `FIRST_USER_NAME`), which also
clones `Adeept_RaspberryPi_Setup` and `Adeept_RaspberryPi_Hardware_Vision` and
installs the apt/pip requirements. No path is hard-coded to `pi` or `/home/pi`:
the home directory is always resolved from `/etc/passwd` for `FIRST_USER_NAME`.
Two temporary shims in `/usr/local/sbin` make it work offline inside the chroot:

- `systemctl`: ignores `daemon-reload`/`start`/`restart`/`stop`, forwards everything else
  (`enable` works offline and creates the symlinks)
- `reboot`: no-op (the installer reboots at the end on a real machine)

The shims are removed again before the image is exported.

## Wi-Fi provisioning portal (AP hotspot)

The robot already falls back to the `Adeept_Robot` hotspot (gateway `192.168.4.1`,
password from `wifi_hotspot_manager.sh`) when no saved Wi-Fi connects. The portal
process only lives while that hotspot is up: `/etc/NetworkManager/dispatcher.d/50-adeept-portal`
starts `adeept-wifi-portal.service` on the hotspot `up` event and stops it on `down`,
so nothing keeps polling once the robot is on the customer's network (binding
`192.168.4.1:80` also fails on any other network). While running it serves a page on
`http://192.168.4.1/`:

- lists nearby SSIDs (nmcli scan) with a manual SSID field as fallback
- on submit: `nmcli connection add/modify/up` with the password, saves it with
  `connection.autoconnect yes`; the AP drops and the Pi joins the network
- on failure: brings the hotspot back and shows the error; credentials are never
  baked into the image

## Before the first push: checklist

- Repository must be **public** for the free `ubuntu-24.04-arm` hosted runner.
- Create a tag `v1` (`git tag v1 && git push origin v1`) and point robot repos at `@v1`.
- Only run this workflow on `push`/`workflow_dispatch` from trusted refs; never attach a
  self-hosted runner to a public repository that runs workflow code from forks.
- Release asset limit on GitHub is 2 GiB per file; check the compressed size in the build log.

## Local notes

- Stage scripts are stored without the executable bit when committed from Windows; the
  workflow runs `chmod +x` on every `*.sh` after copying into pi-gen.
- Files created during a build (`pi-gen/work`, `pi-gen/deploy`, the robot source copy)
  are ignored via `.gitignore`.
- To try pi-gen locally on Linux/ARM: copy the stage like the workflow does, write
  `pi-gen/config`, then `sudo ./build.sh` or `sudo ./build-docker.sh` inside pi-gen.