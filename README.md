# Legion Y700 Gen 3 Ubuntu (Android + Linux dual boot)

Ubuntu 26.04 LTS (GNOME 50) next to Android on the internal UFS of the **Lenovo Legion Tab Y700 Gen 3 (`TB321FU`, Snapdragon 8 Gen 3 / SM8650)**.

The kernel, boot images and hardware packages come from [vitalo233-eng/tb321fu-linux](https://github.com/vitalo233-eng/tb321fu-linux) at commit `7aaf3f5`. This repository holds what was built around it on one tablet: the backup, build and flash scripts, patches to upstream, and the fixes made after installing. The Android side (macOS-style PC Mode) is in [legion-y700-gen3-macos-pcmode](https://github.com/NurdyansaWink/legion-y700-gen3-macos-pcmode).

> [!CAUTION]
> Repartitioning the UFS wipes Android's userdata, and a wrong partition table can leave the tablet unbootable. Everything here was run on one tablet (ZUI 17.5.10.319, 228 GiB left to Android, `Y700BOOT` = `sda17`, `tb321fu-root` = `sda18`). Read each script before you run it, make the full backup first, and make sure you can reach fastboot.

## Screenshots

Captured on the tablet (`TB321FU`, 2560 × 1600) running this setup, and scaled down to 1600 × 1000 for the repository. The Wi-Fi name, personal file names and the YouTube account are blurred.

| Desktop (WhiteSur light, dock, macOS-style top bar) | Logo Menu with "Restart ke Android..." |
|---|---|
| ![Desktop](docs/screenshots/01_desktop.png) | ![Logo Menu with Restart ke Android](docs/screenshots/02_logo_menu_restart_to_android.png) |

| App grid | Quick Settings (Wi-Fi, Bluetooth, Power Mode, Night Light, Dark Style, Auto Rotate) |
|---|---|
| ![App grid](docs/screenshots/03_app_grid.png) | ![Quick Settings](docs/screenshots/04_quick_settings.png) |

| Files: no Android or firmware partitions in the sidebar | Global app menu in the top bar (Finder menu of Files) |
|---|---|
| ![Files without Android partitions](docs/screenshots/05_files_no_android_partitions.png) | ![Global app menu](docs/screenshots/06_global_app_menu.png) |

| Settings → About: Ubuntu 26.04.1 LTS, Cortex-X4 + 5 × A720 + 2 × A520, 15.2 GiB | iPad-width on-screen keyboard with the voice typing key |
|---|---|
| ![Settings About](docs/screenshots/07_settings_about.png) | ![On-screen keyboard with voice key](docs/screenshots/08_osk_ipad_width_voice_key.png) |

| Dark appearance (WhiteSur dark, shell and dock follow `color-scheme`) | Multitasking: Files, this README as a PDF in Papers, YouTube |
|---|---|
| ![Dark appearance](docs/screenshots/09_dark_mode.png) | ![Multitasking](docs/screenshots/11_multitasking.png) |

| Portrait (auto-rotate) with the on-screen keyboard | GRUB boot menu |
|---|---|
| <img src="docs/screenshots/10_portrait_osk.png" alt="Portrait with on-screen keyboard" width="320"> | <img src="docs/screenshots/12_grub_menu.png" alt="GRUB boot menu" width="320"> |

The GRUB menu cannot be captured on the tablet itself, because it runs before Linux. That picture is rendered in QEMU (UEFI, 1600 × 2560 like the panel) with this repository's `grub.cfg` and the tablet's 48 px menu font. The version line in its header is that of the Debian GRUB used for the render. The font holds only ASCII, so the help text shows gaps where ↑ and ↓ would be.

## Contents

| Path | Runs on | Purpose |
|---|---|---|
| `backup/` | laptop, ADB with root | Read-only full backup before repartitioning: GPT of every LUN, every partition except userdata (SHA-256 checked on both ends), the Magisk layer, apps with data, system state, internal storage. |
| `phase1-build-rootfs.sh` | laptop (x86-64, `qemu-user-static`) | Builds the Ubuntu 26.04 GNOME root file system with upstream's `build-rootfs.sh` and packs it as ext4 (label `tb321fu-root`). Takes 1–2 h. |
| `tablet-build/tb_native_build.sh` | tablet, Android root | The same build natively on the tablet, inside an existing Ubuntu chroot at `/data/local/ubuntu` (no qemu). |
| `phase2/write-linux-partitions.sh` | laptop, ADB with root | Writes `y700boot.img` to `Y700BOOT` and `rootfs.img` to `tb321fu-root`. Checks the SHA-256 of the pushed copies and reads each partition back. |
| `patches/` | | Changes to upstream files and to the Logo Menu GNOME extension (see below). |
| `grub-loader-fix/` | laptop + tablet | Fix for the random hang at "DBI dump table info not found" (see below). |
| `macos-gnome.sh` | tablet, Ubuntu | macOS look for GNOME: WhiteSur theme and extensions, all downloads pinned, `--revert` restores the previous settings. |
| `tablet/` | tablet, Ubuntu | Fixes added after installing. `rootfs/` mirrors `/`, `home/` mirrors `~`. |

## Install order

The scripts expect this repository at `~/legion-y700-linux`, with upstream checked out inside it:

```sh
git clone https://github.com/NurdyansaWink/legion-y700-gen3-ubuntu ~/legion-y700-linux
cd ~/legion-y700-linux
git clone https://github.com/vitalo233-eng/tb321fu-linux
git -C tb321fu-linux checkout 7aaf3f5
git -C tb321fu-linux apply ../patches/tb321fu-linux-install-fixes.patch
git -C tb321fu-linux apply ../patches/tb321fu-linux-pen-height-and-speaker-level.patch
```

1. **Back up:** `backup/backup_tb321fu.sh <adb-serial> <destination>`. It needs root through Magisk and Termux's `zstd` and `tar` on the tablet.
2. **Test boot (RAM only):** `fastboot boot tb321fu-linux/boot/boot.img`. The bootloader should hand off to UEFI, which shows a black console with `GetUsbProductString: Product string is NULL`. That line is harmless.
3. **Repartition:** use upstream `tools/repartition-gpt.py` with the dual-boot layout, write the GPT, then factory-reset Android so userdata is re-created at its new size. The `flash-gpt.sh` it generates is only valid for the disk it was made from, so it is not in this repository.
4. **Build the root file system:** `sudo ./phase1-build-rootfs.sh` on the laptop, or `tablet-build/tb_native_build.sh` on the tablet. Both use Ubuntu resolute's own debootstrap (1.0.142ubuntu1) unpacked in `work/debootstrap`. Each script's header lists what else it expects.
5. **Flash:** `ADB_SERIAL=<serial> phase2/write-linux-partitions.sh`.
6. **On Ubuntu:** run the patched `tb321fu-linux/install-fixes.sh`, then install `tablet/` (next section), the loader fix, and finally `./macos-gnome.sh` from the GNOME session.

## Fixes beyond upstream (`tablet/`)

| Area | Files | What it fixes |
|---|---|---|
| Sensors | `hexagonrpcd.service`, `hexagonrpcd.service.d/20-y700-sns-init.conf`, `y700-sns-init.service.d/20-tb321fu.conf` | The DSP sensor PD needs one registry pass with write access at every boot, and Ubuntu's hexagonrpcd 0.4.0 is read-only. The overlay's patched `y700-sns-init` now runs first. Otherwise iio-sensor-proxy times out and there is no accelerometer. |
| Boot time | `hexagonrpcd.service` (full unit override) | The packaged `After=multi-user.target` made GDM wait about 28 s and formed an ordering cycle. An empty `After=` in a drop-in cannot reset it, so the whole unit is overridden. |
| Audio | `91-y700-audio-ucm.rules`, `tb321fu-audio-wait`, `wireplumber.service.d/80-tb321fu-wait-audio-ucm.conf` | Boot race: if WirePlumber probes the card while the udev rule's `alsaucm` runs, the speaker profile is dropped. The rule now leaves a marker, and WirePlumber waits for it (at most 20 s). If it ever recurs: `systemctl --user restart wireplumber`. |
| Speakers | `90-tb321fu-speaker-eq.conf`, speaker level in `patches/` | The UCM amp level goes from 180 (about −22.5 dB) to 48. Linux has no Awinic speaker-protection DSP, so a PipeWire high-pass, EQ and lookahead limiter protect the speakers. They apply to the speaker sink only. |
| Auto-rotate | `autorotate-pointer@tb321fu`, `90-tb321fu-pen-mouse-ignore.rules` | Mutter rotates only in touch mode, and any pointer device ends touch mode on a tablet without a tablet-mode switch. The extension follows the accelerometer itself while a Bluetooth keyboard or mouse is connected. The pen's unused HID "Mouse" interface is ignored. |
| Pen and touch | `91-y700-touch-resolution.hwdb`, `90-y700-stylus-palm-rejection.rules`, pen height in `patches/` | Gives the touchscreen the same physical size as the pen digitizer (118 × 190 mm) and puts both in one libinput device group, so palm rejection works. |
| Files app | `90-tb321fu-hide-android-partitions.rules` | Hides the roughly 100 Android and firmware partitions from udisks. Clicking them used to mount `modem_b` and others read-write. Never mount Android partitions read-write from Linux. |
| Back to Android | `tb321fu-boot-android.{target,service}`, `tb321fu-boot-android-settle`, `tb321fu-reboot-guard`, `system-shutdown/tb321fu-boot-android`, `patches/logomenu-restart-to-android.patch` | The GRUB entry "Android" boots a minimal Linux that copies Android back to `boot_a` (only if `boot_b` matches the recorded hash), then reboots. It waits for the drivers to settle first, and a reboot guard and shutdown hook stop the restart from hanging. The patch adds "Restart ke Android..." to the Logo Menu. |
| Boot menu | `rootfs/boot/efi/grub.cfg`, `scripts/install_grub_menu.sh` | Large-font menu (Reboot, Power off, fallback DTB, Android, Ubuntu, camera test). Default is Ubuntu after 5 s. `console=ttyMSM0` is removed, because it stalled the kernel for 4.6 s. The installer writes all 5 copies of the config that this loader reads, and verifies them. |
| Camera | `camera/`, `libcamera/ipa/simple/*.yaml`, `*-camera-tuning.conf` | `dtb_wl2868c.sh` makes `platform-wl2868c.dtb`: this unit's camera PMIC is a WL2868C at 0x2f, not an ET5907 at 0x35. The default GRUB entry boots it, so make it before you install `grub.cfg`. `mkcam.py` builds the experimental 13 MP main camera DTB (GC13A0 + GT9772B autofocus) from a decompiled `platform-wl2868c.dtb`. Its boot test is still pending, and only the last GRUB entry uses it. Sensor gain is raised to its maximum of 16×. |
| Video | `patches/tb321fu-linux-install-fixes.patch` | The hardware VP9 decoder stalls without an error, so it is ranked out and VP9 decodes in software. H.264, H.265 and AV1 stay on hardware. The patch also removes the world-writable 777 modes that the overlay packages install. |
| Appearance | `tb321fu-appearance` + user units, `osk-ipad-width@tb321fu`, `menubar-align@tb321fu`, `scripts/osk_apply.sh` | macOS-style Auto appearance (light 06:00, dark 18:00), keeping WhiteSur, the shell theme, icons and the dock in step with `color-scheme`. Also an iPad-width on-screen keyboard and macOS-like menu placement. |
| Voice typing | `osk-voice@tb321fu`, `tb321fu-voice-transcribe` | Microphone key on the on-screen keyboard. Offline Indonesian speech-to-text with whisper.cpp (`small-q5_1`). Audio stays on the tablet. |
| Power | `tb321fu-refresh-auto`, `tb321fu-perf.{service,sh}`, `99-tb321fu-perf.conf` | 60 Hz on battery and 120 Hz on AC. Memory tuning for 16 GiB zram. `tb321fu-perf.sh` raises the GPU's minimum frequency to 422 MHz, which makes it smoother but costs battery: disable `tb321fu-perf.service` if battery life matters more. |

Install on the tablet, from a copy of this repository:

```sh
sudo cp -rv tablet/rootfs/etc tablet/rootfs/usr /
sudo systemctl daemon-reload && sudo systemd-hwdb update && sudo udevadm control --reload
sudo systemctl enable tb321fu-perf.service tb321fu-reboot-guard.service
sudo install -D -m 644 tb321fu-menu-48.pf2 /boot/efi/fonts/tb321fu-menu-48.pf2   # menu font, see below
sudo tablet/camera/dtb_wl2868c.sh && sudo tablet/scripts/install_grub_menu.sh

cp -rv tablet/home/. ~/
systemctl --user daemon-reload
systemctl --user enable tb321fu-appearance.service tb321fu-appearance-auto.timer tb321fu-refresh-auto.service
# after ./macos-gnome.sh:
patch -d ~/.local/share/gnome-shell/extensions/logomenu@aryan_k -p1 < patches/logomenu-restart-to-android.patch
tablet/scripts/osk_apply.sh
```

The large GRUB menu font is made on the laptop (package `grub-common`; the tablet has no `grub-mkfont`) and copied over. Without it, `grub.cfg` stays on the firmware's small text console.

```sh
grub-mkfont -s 48 -r 0x20-0x7E -o tb321fu-menu-48.pf2 /usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf
```

GNOME Shell loads new extensions only at login: log out, log in, then turn them on in Extensions. Voice typing also needs `whisper-cli` and the `small-q5_1` model.

## GRUB loader fix (`grub-loader-fix/`)

Sometimes Linux hung for good on the UEFI screen with "DBI dump table info not found". It was worst after a restart from Linux: 7 of 8 hung. The cause is upstream's GRUB loader. `linuxdirect` turns the MMU and caches off before it jumps to the kernel, but it cleans the kernel image only to the Point of Unification (`dc cvau`), so the kernel can start from stale RAM. The fix changes that instruction to `dc civac`, one byte at file offset `0x2411`.

```sh
grub-loader-fix/make-pocfix.sh                              # on the laptop: QCOMRAMP.EFI -> QCOMRAMP-pocfix.EFI
sudo grub-loader-fix/loader_fix_apply.sh QCOMRAMP-pocfix.EFI   # on the tablet
```

`loader_fix_apply.sh` backs up both loader files and a full image of the ESP, and writes a `revert.sh`. `RECOVERY.md` explains how to restore the ESP from fastboot if Linux no longer boots. `upstream-issue-linuxdirect-poc.md` has the full analysis.

## Booting

- Linux shows no kernel text. The UEFI line "DBI dump table info not found" stays on screen for 15–30 s until GNOME appears. This is normal. Do not press any button: a short press of Power turns the tablet off.
- To go back to Android, use "Restart ke Android..." in the Logo Menu, the GRUB entry "Android", or hold Volume Up + Volume Down for 10 s.
- To reach fastboot, hold Power + Volume Down until the tablet restarts, then let go of Power and keep holding Volume Down. Holding Power longer causes repeated PMIC resets.
- The Linux IP address changes at every boot. Reach it by mDNS (`<hostname>.local`).

## Not in this repository

- Upstream's images, kernel, DTBs and `.deb` packages: get them from upstream.
- Proprietary firmware. The hardware video decoder needs Lenovo's signed `vpu33_4v.mbn` from the tablet's own `vendor_a` partition, installed as `/usr/lib/firmware/qcom/vpu/vpu33_p4_lenovo.mbn` with `vpu33_p4.mbn` linked to it. The generic Qualcomm file is rejected by TrustZone.
- Anything specific to one device: GPT dumps, the Android boot image and its hash, backups, logs.

## Credits

- [vitalo233-eng/tb321fu-linux](https://github.com/vitalo233-eng/tb321fu-linux): kernel, UEFI boot chain and GRUB loader, overlay packages, install scripts.
- [WhiteSur](https://github.com/vinceliuice/WhiteSur-gtk-theme) and the GNOME extensions that `macos-gnome.sh` installs.

## License

The scripts, configuration and documentation written for this project are under the [MIT License](LICENSE). Files that come from or change other projects keep those projects' licenses:

- the patches in `patches/`, which change files of tb321fu-linux and of the Logo Menu extension;
- `hexagonrpcd.service`, a modified copy of the unit from Ubuntu's `hexagonrpcd` package;
- the libcamera tuning files in `tablet/rootfs/etc/tb321fu/libcamera/`, which are CC0-1.0 as their headers state.
