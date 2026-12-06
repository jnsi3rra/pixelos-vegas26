<div align="center">

# PixelOS for the moto g power&nbsp;(2026)

**A clean, Pixel-style Android&nbsp;17 for the Motorola moto g power&nbsp;2026 (XT2617V, _vegas26_).**

![Android](https://img.shields.io/badge/Android-17-3DDC84?logo=android&logoColor=white)
![Device](https://img.shields.io/badge/device-XT2617V%20vegas26-1f6feb)
![SoC](https://img.shields.io/badge/SoC-MediaTek%20MT6835-ff7a18)
![Base](https://img.shields.io/badge/base-PixelOS-7c4dff)
![Flash](https://img.shields.io/badge/flash-fastboot-444)

A one-command installer that flashes the ROM over stock firmware, with checks at every
step, an optional backup, and optional Magisk root. It **never** touches the firmware,
modem, or IMEI partitions.

</div>

---

## Screenshots

<table>
  <tr>
    <td><img src="screenshots/01-home.png" width="240" alt="Home screen"></td>
    <td><img src="screenshots/02-appdrawer.png" width="240" alt="App drawer"></td>
    <td><img src="screenshots/04-settings.png" width="240" alt="Settings"></td>
  </tr>
  <tr>
    <td align="center">Home</td>
    <td align="center">App drawer</td>
    <td align="center">Settings</td>
  </tr>
  <tr>
    <td><img src="screenshots/06-android-version.png" width="240" alt="Android version"></td>
    <td><img src="screenshots/05-about.png" width="240" alt="About phone"></td>
    <td><img src="screenshots/07-device-identifiers.png" width="240" alt="Device identifiers"></td>
  </tr>
  <tr>
    <td align="center">Build info</td>
    <td align="center">About phone</td>
    <td align="center">Identifiers*</td>
  </tr>
</table>

<sub>*Serial, MAC and Bluetooth values are blurred in the screenshots only; the ROM leaves them intact on the device.</sub>

---

## Highlights

- **Pixel experience** - Pixel Launcher, dark theme, Material You, Android 17.
- **Foolproof installer** - checks the model, firmware, slot, battery and every image
  checksum before it writes anything, and refuses to run on the wrong device.
- **Your firmware stays put** - bootloader, preloader, modem, NVRAM, persist and the
  IMEI/calibration partitions are never written. Cellular keeps working.
- **Optional backup** - of your files, or of every small partition, with a progress bar.
- **Optional root** - installs Magisk and patches `init_boot` for you.
- **Everything is logged** - each run writes a full log to `logs/`.

---

## Requirements

- **Device:** moto g power&nbsp;2026, model **XT2617V** (codename `vegas26`). The script
  refuses any other model.
- **Unlocked bootloader.** Unlocking is done through Motorola and erases the phone; it is
  not covered here.
- **Stock firmware W1WEOS36.48-22-3-3-4-3** on the phone (the bootloader version string
  must contain it). The script refuses other firmware.
- Phone running from **slot A** (the default) and charged to **at least 50%**.
- A **Linux** computer with `bash` 4+, `adb` and `fastboot` 33 or newer
  ([platform-tools](https://developer.android.com/tools/releases/platform-tools)) and
  `sha256sum`; plus `xz` if the images come as `.img.xz`. For Magisk also `unzip`,
  `curl` and `apksigner`.
- A good **USB cable**, plugged straight into the computer (no hub).

> **Cellular / connectivity.** Mobile data, calls and your IMEI live in the modem and
> calibration partitions, which this installer never touches, so cellular keeps working
> after flashing. A carrier network unlock, if your phone is locked to an operator, is a
> separate matter and is not covered here.

---

## Download

**One file:** download [`pixelos17-vegas26-20261205.zip`](../../releases/latest) (~2&nbsp;GB) from the
latest release and unzip it. The folder inside has the installer, this guide and every image; run
`./flash-vegas26.sh` from it.

The images are **not stored in this repository**. If you cloned it instead, download the separate
`*.img.xz` files from the same release into this folder, next to `flash-vegas26.sh`. The script unpacks
and verifies them itself (unpacking needs about 1&nbsp;GB of free RAM).

---

## Install

1. **Prepare the phone.** Either boot it with **USB debugging** on
   (Settings&nbsp;›&nbsp;About phone&nbsp;›&nbsp;tap *Build number* 7&nbsp;times, then
   Settings&nbsp;›&nbsp;System&nbsp;›&nbsp;Developer options&nbsp;›&nbsp;USB debugging), or
   power it off and hold **Power&nbsp;+&nbsp;Volume&nbsp;Down** until the fastboot screen
   appears. A backup is only possible from Android.
2. **Connect** it and run, from this folder:

   ```bash
   ./flash-vegas26.sh
   ```

3. **Answer the prompts** - backup (none / files / partitions), erase data, and Magisk.
4. **Confirm and wait.** While the red warning is shown, **do not disconnect the phone,
   press its buttons, or close the window.** Ctrl+C is ignored during that time; the
   script tells you when it is safe.
5. The first start after erasing data spends **about 5 minutes** on the Motorola logo and
   the boot animation while storage is prepared and encrypted. This is normal.

All options: `./flash-vegas26.sh --help`. Every run is logged in `logs/`.

---

## What the script does

1. Checks the computer, the images (`SHA256SUMS`) and the phone: model, unlocked
   bootloader, stock firmware, slot A, battery and the current system.
2. Optional backup.
3. **Bootloader:** flashes `dtbo`, `vbmeta`, `vbmeta_system`, reloads the bootloader, then
   flashes `boot`, `init_boot`, `vendor_boot`.
4. **fastbootd:** resets the dynamic partition table (`super_empty.img`) and flashes
   `system`, `system_ext`, `product`, `vendor`, `vendor_dlkm`. All to slot&nbsp;A.
5. Optionally erases `userdata` and `metadata`; Android formats them on first start.
6. Starts Android, waits for it, and optionally installs Magisk.

> It never writes the bootloader, preloader, modem, nvram, nvdata, persist, protect,
> seccfg, frp or logo partitions, and never changes the active slot.

<details>
<summary><b>Why this flashing order</b></summary>

When flashing `boot`, `init_boot` or `vendor_boot`, the Motorola bootloader runs
"Preflash validation" and rejects any image whose hash does not match the installed
`vbmeta`. So `vbmeta` is written first and the bootloader is reloaded to re-read it; after
that this build's three images match and are accepted. They are written in the bootloader,
not in fastbootd, because the **stock fastbootd does not expose `init_boot`**
("Invalid partition"). All three must come from this build: the stock `vendor_boot`
expects a `system_dlkm` partition that this ROM does not have, and the phone would restart
on the Motorola logo forever.

</details>

---

## Backups

Offered only when the phone is in Android with USB debugging. Saved to
`backups/<device>-<serial>-<date>/`, with a progress bar.

- **files** - internal storage (photos, downloads, documents) plus `apps.txt`, the list of
  installed apps. App data is not saved; use the app's own backup or Google backup.
- **partitions** (needs root, ~2&nbsp;GB) - internal storage plus every partition except
  `userdata`, `metadata`, `super` and anything over 2&nbsp;GB, including `boot`,
  `init_boot`, `vendor_boot`, `vbmeta`, the modem and the IMEI/calibration partitions.
  Each image is verified against the phone with SHA-256; the flash does not start if any
  check fails.

> The partition backup contains your **IMEI and device keys** - keep it private. The stock
> system (`super`) is not saved; get it from the official firmware package for your model.

---

## Magisk (root)

With Magisk chosen, after Android starts the script:

1. Downloads the latest Magisk from [`github.com/topjohnwu/Magisk`](https://github.com/topjohnwu/Magisk)
   (or uses `--magisk-apk FILE`), checks its signature with `apksigner`, and refuses it
   unless the only signer is the Magisk developer's certificate.
2. Installs the app, patches this build's `init_boot.img` on the phone with Magisk's own
   `boot_patch.sh`, and saves the result as `magisk/init_boot-magisk.img`.
3. Flashes it from fastbootd and restarts Android.

Then open the Magisk app once: it finishes setup and reboots by itself.

> **Updating the ROM removes Magisk** (the clean `init_boot` is flashed). Choose Magisk
> again when you update. To remove it manually: `adb reboot fastboot`, then
> `fastboot flash init_boot_a init_boot.img` and `fastboot reboot`.

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| **Stopped during flashing** | Keep the phone connected and run the script again with the same answers. Every step is safe to repeat. If the phone left fastboot mode, hold Power&nbsp;+&nbsp;Volume&nbsp;Down until it returns. |
| **Restarts on the Motorola logo** | Run the script again and choose to erase data. |
| **"Preflash validation failed"** | An image was sent to the bootloader by hand. Use the script; do not flash `boot`/`init_boot`/`vendor_boot` yourself. |
| **fastboot stopped answering** | Hold Power&nbsp;+&nbsp;Volume&nbsp;Down for about 10&nbsp;seconds. |
| **Phone not found** | Try another cable or USB port; check your platform-tools udev rules; tap *Allow* on the USB-debugging prompt. |
| **Recovery / fastbootd won't start** (broken `boot`) | In the bootloader, flash the stock or build `boot`: `fastboot flash boot_a boot.img`. |

---

## Files

| File | Purpose |
|---|---|
| `flash-vegas26.sh` | the installer |
| `*.img` / `*.img.xz` | ROM images (downloaded from Releases; `.img.xz` are unpacked automatically) |
| `super_empty.img` | dynamic partition layout |
| `fastboot-info.txt`, `android-info.txt` | used by `fastboot flashall` for the same flashing order, without the script's checks or backup |
| `SHA256SUMS` | image checksums |
| `screenshots/` | images used in this README |

---

## Legal

> **Use at your own risk.** Flashing a custom ROM can leave the phone unusable and can
> erase everything on it. Nobody but you is responsible for your device or your data.

- **No warranty.** The script, the guide and the images are provided "as is", without warranty of any
  kind. The authors are not liable for bricked devices, lost data, voided warranties or carrier issues.
- **Unofficial.** This is a community build, not affiliated with or endorsed by Motorola, MediaTek,
  Google or the PixelOS project. Based on [PixelOS](https://pixelos.net/). Root by
  [Magisk](https://github.com/topjohnwu/Magisk).
- **Open source parts.** The images are built from [PixelOS](https://github.com/PixelOS-AOSP) (AOSP) and
  the device tree [aosp_device_motorola_vegas26](https://github.com/jnsi3rra/aosp_device_motorola_vegas26)
  (branch `pixelos`), under their own licenses (mostly Apache-2.0).
- **Linux kernel (GPL-2.0).** `boot.img` carries the unmodified Google GKI kernel
  `5.15.189-android13-8-00018-g9c82b71884fd-ab14885418` (release `android13-5.15-2025-09_r11`). Source:
  [android.googlesource.com/kernel/common](https://android.googlesource.com/kernel/common), branch
  `common-android13-5.15-2025-09`. The kernel modules in `vendor_boot` and `vendor_dlkm` are Motorola's
  stock modules for firmware `W1WEOS36.48-22-3-3-4-3`, unmodified; Motorola publishes their source at
  [github.com/MotorolaMobilityLLC](https://github.com/MotorolaMobilityLLC) (`kernel-mtk`,
  `motorola-kernel-modules`, tags `MMI-W1WEOS36.48-22-3-3-4-*`).
- **Proprietary parts.** The images contain Motorola and MediaTek vendor files and Google apps. They
  remain the property of their owners, are not covered by any open source license and are included only
  so the phone works; they are unmodified except where the device tree documents a compatibility patch.
  Nothing device-unique (IMEI, serial numbers, calibration, keys) is included.
- **Trademarks.** Motorola, moto and the M logo are trademarks of Motorola Trademark Holdings, LLC.
  Android, Google, Google Play and Pixel are trademarks of Google LLC. MediaTek is a trademark of
  MediaTek Inc. Names are used only to identify the software and the device.
- **Your device, your responsibility.** Install only on a phone you own.
- **Removal requests.** If you hold rights in any file published here and want it removed, open an issue in this repository; it will be taken down promptly.
