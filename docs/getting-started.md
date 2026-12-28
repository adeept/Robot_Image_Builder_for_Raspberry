# Getting started with an Adeept Raspberry Pi image

An Adeept image is Raspberry Pi OS **Trixie (Debian 13), 64-bit** with the robot
program, its Python dependencies, the SSH service and a Wi-Fi setup page already
installed. You flash one file, power the robot, join it to your network and start
using it — there is no separate installer to run.

## 1. What you need

- A Raspberry Pi 3, 4 or 5
- A microSD card of **16 GB or more**
- A card reader (USB or built into your PC)
- The power supply that matches your robot kit
- For the Wi-Fi setup step: a phone or a computer with a browser

## 2. What is already configured

| Item | Value |
| --- | --- |
| Login user | `adeept` |
| Login password | `raspberry` |
| Hostname | per product, see the table in [3. Download the image](#3-download-the-image) |
| SSH | enabled at boot, port 22 |
| Robot program | starts automatically through `Adeept_Robot.service` |
| Wi-Fi setup hotspot | SSID `Adeept_Robot`, password `12345678`, page at `http://192.168.4.1/` |
| Desktop / VNC | **not included** — the standard build is Lite |

## 3. Download the image

Pick your product in the table below and open its **Releases** page, then
download the image for the version you want.

| Product | Repository | `image_name` | Hostname | Default variant | Download |
| --- | --- | --- | --- | --- | --- |
| ADR015-RaspClaws Metal | `adeept/Adeept_RaspClaws-Metal` | `adeept-raspclaws-metal` | `RaspClaws` | lite | <a href="https://github.com/adeept/Adeept_RaspClaws-Metal/releases" target="_blank" rel="noopener noreferrer">Releases &#8599;</a> |
| ADR019-PiCar Pro V2.0 | `adeept/Adeept_PiCar-Pro` | `adeept-picar-pro` | `PiCarPro` | lite | <a href="https://github.com/adeept/Adeept_PiCar-Pro/releases" target="_blank" rel="noopener noreferrer">Releases &#8599;</a> |
| ADR034-RaspTank Metal | `adeept/Adeept_RaspTank_Metal` | `adeept-rasptank-metal` | `RaspTank` | lite | <a href="https://github.com/adeept/Adeept_RaspTank_Metal/releases" target="_blank" rel="noopener noreferrer">Releases &#8599;</a> |

Each release contains two files:

- `<image_name>-<version>.img.xz` — the image
- `<image_name>-<version>.img.xz.sha256` — its checksum

For example, release `v1.2.0` of RaspClaws Metal ships
`adeept-raspclaws-metal-v1.2.0.img.xz`. 

> The table is maintained by the Adeept team. A new product gets one row here;
> the `Download` column holds either the repository's **Releases** page or a
> direct link to the latest `.img.xz`.

## 4. Flash the card

1. Install **Raspberry Pi Imager** from <https://www.raspberrypi.com/software/>.
2. Click **CHOOSE OS**, scroll to the bottom of the list and pick **Use custom**,
   then select the `.img.xz` you downloaded. Imager unpacks `.xz` itself — do not
   decompress it by hand.

   ![](images/rasp-1.png)

   ![](images/rasp-2.png)

   ![](images/rasp-3.png)

3. Click **CHOOSE STORAGE** and select the microSD card. Make sure it is the card
   you inserted and not another disk.

   ![](images/rasp-4.png)

4. Click **NEXT** → **WRITE** and confirm the warning.

   ![](images/rasp-5.png)

   ![](images/rasp-6.png)

5. Wait 5–10 minutes. Imager writes the image and then verifies it; do not pull
   the card out before it says the write was successful.

   ![](images/rasp-7.png)

   ![](images/rasp-8.png)

> The username, password, hostname, SSH service and the Wi-Fi setup page are already inside the image. 

## 5. First boot

1. Take the card out of the reader and insert it into the **MICRO SD CARD** slot
   on the Raspberry Pi.
2. Power the robot with its Type-C cable or battery.
3. Wait 2–3 minutes. The first boot expands the file system to fill the card and
   the robot may restart once. This is normal.

## 6. Join your Wi-Fi

The robot does not know any network yet, so it opens its own hotspot.

1. On your phone or computer, connect to the Wi-Fi network **`Adeept_Robot`**,
   password **`12345678`**.
   The device may warn that the network has no internet access — stay connected
   anyway, and turn off mobile data if your phone keeps switching back.

   ![](images/wifi-1.png)

2. Open a browser and go to **`http://192.168.4.1/`**.


3. The page shows the networks the robot can see. Either pick one from
   **Nearby networks**, or type the name into **Wi-Fi name** by hand if it is
   hidden.

   ![](images/wifi-2.png)

4. Type the password twice (**Password** and **Password again**) and click
   **Connect**. For an open network, leave both password fields empty.

   ![](images/wifi-3.png)

5. The robot's hotspot switches off while it joins your network, and the page
   shows the steps it is going through. It ends on
   **"Robot is switching networks"** — the page cannot report the result,
   because the hotspot it is served from is gone by then.

   ![](images/wifi-4.png)

6. The `Adeept_Robot` network disappears from your Wi-Fi list. That means the
   robot left the hotspot and joined your network.

If `Adeept_Robot` **comes back** a few seconds later, the join failed: usually a
wrong password or too weak a signal. Reconnect to `Adeept_Robot`, open
`http://192.168.4.1/` again and repeat the step — the previous attempt is
replaced. Details are in [troubleshooting.md](troubleshooting.md).

## 7. Find the robot's IP address

- **Router:** open the router's client list and look for the hostname from the
  table in [3. Download the image](#3-download-the-image), e.g. `RaspClaws`.

   ![](images/wifi-5.png)

- **Phone app:** install a network scanner such as Fing, scan, and look for the
  hostname.
- **With a monitor:** log in on the Pi and run `hostname -I`.
   

Write the address down, for example `192.168.3.141`.

## 8. Log in over SSH

```bash
ssh adeept@192.168.3.141
```

Password: `raspberry`. Nothing is echoed while you type it.

![](images/wifi-7.png)

## 9. Start using the robot

The robot program is already running — `Adeept_Robot.service` starts it at every
boot:

```bash
systemctl status Adeept_Robot.service
```

- Web control page: **`http://<robot-ip>:5000/`** (static page plus the camera
  stream)

  ![](images/wifi-6.png)

- Control channel: WebSocket on port **8888** (what the Adeept app and the web
  page talk to)
- Robot log: `journalctl -u Adeept_Robot.service -f`

## 10. If something goes wrong

Before asking for help, collect:

```bash
cat /etc/adeept-image/release
journalctl -t adeept-portal -n 50
journalctl -u adeept-wifi-portal -n 50
journalctl -b -u Adeept_Robot.service -n 100
```

