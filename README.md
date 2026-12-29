# NuVo P200 (Tesla) Root & LED Toolkit

Tools and notes from rooting a **NuVo P200 / Tesla** wireless zone player (`OMAP3` / `Linux 2.6.37`) over its external USB port, getting persistent key-only SSH access as `root`, making the boot path reboot-safe, and controlling the front-panel RGB LED.

Tested on a P200 with:

- MAC `00:25:ED:1C:12:B9` (eth0 / hostname `nu-0025ed1c12b9`)
- Linux `2.6.37` (custom Tesla build, `armv7l`)
- U-Boot firmware with `dofwupdate` USB legacy flashing support

> **Use only on hardware you own or are explicitly authorized to test.**
> The `firmware/` directory includes the stock NuVo firmware image and prebuilt modified images for a complete recovery/build package. Stock firmware is proprietary to NuVo/Legrand — verify you have redistribution rights before publishing this repository publicly. Private keys are **not** included.

---

## What works

- **Root over SSH** as `root` using an RSA key (Dropbear on port 22, key-only via `-s`).
- **Persistence across reboot**: the rootfs is remounted rw and the key is installed in both OpenSSH and Dropbear locations.
- **Boot-loop-safe U-Boot environment**: bypasses the `tlv_boot` boot-count/factory-reset path that otherwise erases the database partition after repeated failed boots.
- **USB recovery still works**: `bootcmd` checks for `dofwupdate` on USB before falling through to direct NAND boot.
- **Front-panel RGB LED control** via the CAP1166 LED class, including solid colors, custom RGB, blink/breathe/heartbeat, and a smooth rainbow mode.
- **Auto-discovery over Ethernet**: `scripts/connect_nuvo.sh` finds the player's changing link-local IP via SSDP and opens SSH.

---

## Repository layout

```text
nuvo-p200-root/
├── README.md
├── BUILDING.md              # full build tutorial from the included stock image
├── .gitignore
├── firmware/
│   ├── README.md            # image descriptions, hashes, usage
│   ├── stock/
│   │   ├── tlvupdate        # official complete stock TLV image
│   │   └── uImage           # stock kernel uImage
│   └── modified/
│       ├── tlvupdate        # full modified TLV (only kernel chunk replaced)
│       ├── uImage           # modified kernel uImage (payload5 + helper3)
│       └── embedded_authorized_key.pub
├── scripts/
│   ├── connect_nuvo.sh      # SSDP discovery + SSH wrapper
│   └── nuvo_led.sh          # front-panel RGB LED control + rainbow mode
└── exploit/
    ├── build.sh             # builds helper3 + payload5 + patched uImage + full TLV
    ├── payload5.c           # init_post hook payload (mounts tmpfs, writes helper)
    ├── helper3.c            # user-mode ELF run as init; root listeners + persistence
    ├── entry.s              # payload entry wrapper (ARM)
    ├── data3.s / data5.s    # .incbin "nuvo_ssh_key.pub"
    ├── extract_stock.py     # extract stock kernel.bin + vmlinux.bin from tlvupdate
    ├── patch_full_tlv.py    # build full modified TLV from stock + patched kernel
    ├── tlv_common.py        # TLV parser/validator
    ├── build_kernel_tlv.py  # patches vmlinux/zImage/uImage
    ├── zimage_build.py      # rebuilds zImage with correct relocation table
    └── fixenv.sh            # U-Boot env changes for safe direct NAND boot
```

### Included firmware images

| File | Description | SHA-256 |
|---|---|---|
| `firmware/stock/tlvupdate` | Official complete stock TLV (72,911,292 bytes) | `f50db06b6f3fc6f0e2f2d578c4cc1b4dd096fea5b292049fa005ef017ad40490` |
| `firmware/stock/uImage` | Stock kernel uImage | `f7110ef0cb157cf51e835c852af66ce7dcc41d72dd0220cc3a6e43ecb6a67ec6` |
| `firmware/modified/uImage` | Patched kernel uImage (payload5 + helper3) | `c566e4855cf841ab892c9f7c76de7ef0e778e4b7af755488dc2d26b297fb2ffe` |
| `firmware/modified/tlvupdate` | Complete modified TLV (only kernel chunk changed) | `2ef768a5a287a7b994d2b9e462713a73680023c40882626541e614585dd0330b` |
| `firmware/modified/embedded_authorized_key.pub` | Public key embedded in prebuilt modified images | `075f7373e28d6cccc11a1a0be91539b5d5c3fd2d6f55765f8db296c1fea8f312` |

The prebuilt modified images embed `embedded_authorized_key.pub`; its private key is not published. Use your own key by rebuilding with `exploit/build.sh` (see [`BUILDING.md`](BUILDING.md)).

---

## Quick start (already rooted device)

### 1. SSH key

Place your private key at `~/.ssh/nuvo_p200_key` (or set `NUVO_KEY=/path/to/key`):

```sh
ssh-keygen -t rsa -b 2048 -f ~/.ssh/nuvo_p200_key -N "" -C nuvo-p200-access
```

The key that was embedded during rooting must match this private key. On the rooted device it is installed at:

- `/home/root/.ssh/authorized_keys`
- `/etc/dropbear/authorized_keys`

Dropbear is started with `-s` (`DROPBEAR_EXTRA_ARGS="-s"` in `/etc/default/dropbear`), so **password authentication is disabled**. Public-key auth is required.

### 2. Connect

The player auto-selects a link-local IPv4 address (`169.254.x.x`) on the direct Ethernet link and it can change after a reboot/link flap. The wrapper discovers it via SSDP:

```sh
./scripts/connect_nuvo.sh 'id; uname -a'
./scripts/connect_nuvo.sh            # interactive root shell
```

Environment overrides:

```sh
NUVO_IFACE=en8             # macOS Ethernet interface to use (default: en8)
NUVO_HOST=169.254.x.x      # skip SSDP discovery and use a fixed IP
NUVO_KEY=~/.ssh/my_key     # private key path
```

Notes:

- SSH banner takes about 10 seconds to arrive on this Dropbear/kernel; the script uses `ConnectTimeout=30`.
- Legacy SSH algorithms are required (`diffie-hellman-group1-sha1`, `ssh-rsa`); the wrapper passes them for you.
- `connect_nuvo.sh` waits up to ~20 seconds for the interface to obtain a `169.254.x.x` address (macOS may briefly have no IPv4 while DHCP times out after a link change).

### 3. Control the LED

The front-panel RGB LED is exposed by the CAP1166 driver at:

```text
/sys/class/leds/nuvo:red/brightness
/sys/class/leds/nuvo:green/brightness
/sys/class/leds/nuvo:blue/brightness
```

Brightness is `0–255` per channel. Available triggers: `none`, `timer`, `heartbeat`, `breathe`, `timer-advanced` (the `nand-disk` trigger is also present but not useful here).

```sh
./scripts/nuvo_led.sh red
./scripts/nuvo_led.sh green
./scripts/nuvo_led.sh blue
./scripts/nuvo_led.sh white
./scripts/nuvo_led.sh orange
./scripts/nuvo_led.sh purple
./scripts/nuvo_led.sh warm
./scripts/nuvo_led.sh off

# custom RGB / hex
./scripts/nuvo_led.sh 255 128 0
./scripts/nuvo_led.sh '#8a2be2'

# blink / breathe / heartbeat
./scripts/nuvo_led.sh blink blue
./scripts/nuvo_led.sh breathe purple
./scripts/nuvo_led.sh heartbeat red

# rainbow mode
./scripts/nuvo_led.sh rainbow            # 50 ms per step (~6-7 s per cycle)
./scripts/nuvo_led.sh rainbow 25000      # faster: 25 ms per step
./scripts/nuvo_led.sh rainbow-stop

# any solid/blink command also stops an active rainbow
./scripts/nuvo_led.sh green
```

How rainbow mode works:

- `nuvo_led.sh` uploads `/tmp/nuvo_rainbow.sh` to the player.
- It runs in the background (`nohup`) so it survives SSH disconnect.
- It cycles 120 HSV hue steps (red → yellow → green → cyan → blue → magenta → red), writing the three sysfs brightness files and sleeping with BusyBox `usleep`.
- It stops on reboot and can be stopped any time with `rainbow-stop` or by setting another color.

Note: the NuVo services may override the LED on zone state changes, and the color resets on reboot. Re-run the script as needed.

---

## Rooting overview (how it was done)

### Attack surface

1. **HTTP firmware channel hijack** (`/firmwaresave.fcgi` + `/api/master` `firmwareDownload`) proved arbitrary firmware URL fetch, but the official update path enforces versions/encryption.
2. **U-Boot legacy USB update**: U-Boot's `legacy_boot` checks a USB FAT partition for a `dofwupdate` file. If present it runs `flashall`, which calls `flashuImage` and then `nandboot`:
   - `flashuImage`: `fatload usb 0 ${tlv_load_addr} uImage` → erase `kernel` partition → `nand write`
   - `nandboot`: `nand read` kernel → `bootm ${tlv_load_addr}`
3. **Kernel patch**: the stock kernel `uImage` contains a zImage (ARM `head.S` decompressor + gzip'd `vmlinux`). We rebuild the zImage so its layout/relocation table is valid, patch `init_post` to run our payload before the init handoff, and flash the result as `uImage`.

This avoids needing the TLV AES key or reflashing rootfs/bootloader.

### Payload design (`exploit/payload5.c` + `helper3.c`)

- `payload5.c` runs at `init_post` entry (`0xc036ed24` on this kernel):
  - writes the SSH key to 5 candidate locations on the rootfs (best effort)
  - mounts a tmpfs on the first working candidate (`/tmp`, `/var/tmp`, `/mnt`, `/run`, `/var/run`, `/dev/shm`, `/media`, `/opt`)
  - writes a tiny static ARM ELF (`helper3`) to `<tmpfs>/.x`
  - sets `execute_command` (`0xc04a4ec4`) to that path and leaves `ramdisk_execute_command` (`0xc04a4ec8`) NULL
  - if no tmpfs/helper write succeeds, it leaves `execute_command` untouched and normal `/sbin/init` runs
- `helper3` runs as init (executed by the kernel from `/tmp/.x`):
  - attempts `mount("ubi0:nuvo-tesla-rootfs", "/", "ubifs", MS_REMOUNT, NULL)` to make the rootfs writable
  - writes the SSH key to candidate locations
  - patches `/etc/shadow` root hash to a known fallback password (`nuvoaccess`) and ensures root's shell is `/bin/sh` (only if rw)
  - starts unauthenticated emergency root shell listeners on TCP **2323, 2324, 2325, 2222, 2223**
  - `execve`s the normal init (`/sbin/init`, `/etc/init`, `/bin/init`, `/usr/sbin/init`)
- If helper exec fails, `init_post` falls back to normal `/sbin/init` — no crash loop.

Key implementation detail: the helper ELF must have `p_offset` congruent to `ELF_PAGEOFFSET(p_vaddr)` modulo page size. The helper is linked with `-Ttext=0x00010054 -N` so `p_offset=0x54`, `p_vaddr=0x10054`; `do_mmap` rejects non-page-aligned effective offsets, and mapping the wrong offset would execute garbage. `build.sh` and `payload5.c` rely on this.

Payload/heap layout in the patched kernel:

- `sys_init_module` at `0xc0091430` is overwritten (unused at boot) with `payload5` (`<= 0xc0091c00`)
- `helper3` ELF is embedded at `0xc0091c00`..`~0xc0092aa0` (within the same unused function body)
- `init_post` BL is written at `0xc036ed24` → `0xc0091430`

### Building the patched kernel and full TLV

The included `firmware/stock/tlvupdate` is enough to reproduce everything. Full step-by-step tutorial: [`BUILDING.md`](BUILDING.md). Short version:

```sh
cd exploit
python3 extract_stock.py ../firmware/stock/tlvupdate .   # -> kernel.bin, vmlinux.bin
cp ../firmware/stock/tlvupdate .
cp ~/.ssh/nuvo_p200_key.pub nuvo_ssh_key.pub
./build.sh
```

`build.sh` produces:

- `exploit/kernel.patched.bin` — the new `uImage`
- `exploit/tlvupdate.modified` — complete modified TLV (stock TLV with only the kernel chunk replaced)
- `exploit/kernel_attack.tlvupdate` — optional single-chunk kernel TLV

It uses `arm-none-eabi-gcc/as/ld/objcopy`, Python 3, `extract_stock.py`, `build_kernel_tlv.py`, `zimage_build.py`, and `patch_full_tlv.py`. Prebuilt copies of the stock and modified images are in [`firmware/`](firmware/README.md).

### Preparing and using the USB stick

Requirements:

- USB 2.0 stick, <= 8 GB
- **MBR partition table + FAT32** filesystem (verified with `diskutil`: `FDisk_partition_scheme`, `DOS_FAT_32`; `diskutil verifyVolume` exit 0)
- Put at the root:
  - `uImage` — the patched `kernel.patched.bin`
  - `dofwupdate` — any non-empty file (presence triggers legacy update), e.g. `nuvo recovery\n`

Procedure:

1. Power off the player completely (back switch off; unplug power 30–60 s).
2. Insert the USB stick into the player's USB port.
3. Power on.
4. LED sequence: white → ~6× green flash (U-Boot flashing kernel) → white blinking (boot) → solid green.
5. Once booted, find it with `scripts/connect_nuvo.sh` or test the emergency ports 2323/2324/2325/2222/2223.

**Do not leave `dofwupdate` on the stick indefinitely**: every boot will reflash the kernel. Remove `dofwupdate` (or fix the U-Boot env as below). The USB `uImage` can stay on the stick; it is ignored once `dofwupdate` is removed.

### Reboot-safety: U-Boot environment fix

Stock `tlv_boot` logic sets the PMIC fail flag on every boot and increments a boot counter. After enough boots it erases the `database` partition (factory reset) or halts with a red LED. We bypass that and keep USB recovery optional:

On the rooted device, back up the env partition first:

```sh
dd if=/dev/mtd2ro of=/home/root/mtd2-backup.bin bs=131072 count=1
```

Then run `exploit/fixenv.sh` (or these commands):

```sh
fw_setenv bootcmd 'run usbmount; if usb storage; then if fatfind usb 0 / dofwupdate; then echo "INFO: dofwupdate found on usb thumbdrive..."; run flashall; statusled white blink; fi; fi; run nandboot'
fw_setenv bootlimit 0
fw_setenv altbootcmd 'run nandboot'
fw_printenv bootcmd bootlimit altbootcmd
```

What this does:

- `bootcmd` checks for a USB `dofwupdate` recovery stick, otherwise calls `run nandboot` directly — skipping `tlv_boot`/`legacy_boot` boot-count checks.
- `bootlimit=0` means U-Boot's main loop never selects `altbootcmd` (the condition `bootcount > bootlimit` is never true; `bootcmd` is always used).
- `altbootcmd=run nandboot` is a belt-and-braces fallback.

After this, the USB stick is no longer needed for boot and can be removed.

### Fallback / recovery notes

- Keep a **stock kernel `uImage`** and the **known-good payload kernel** on your Mac as backups (`uImage.stock`, `uImage.payload2-good`) and a copy of the U-Boot env dump.
- If the kernel ever fails to boot and you have a USB stick with `dofwupdate` + a known-good `uImage`, U-Boot's `bootcmd` above will reflash and boot it on power-up (legacy `flashall` runs before `nandboot`).
- To restore the original env from Linux on the device (if still booted), use `flash_erase`/`nandwrite` from mtd-utils with `/home/root/mtd2-backup.bin`, or write it through U-Boot if recovery permits. Do not edit the env without preserving its CRC.

---

## Hardware / software specs collected over SSH

| Item | Value |
|---|---|
| Model | NuVo P200 / Tesla zone player (`tesla_p200` sound card, Tesla PM daughter board HWID 0x02 REV 0x00) |
| Hostname | `nu-0025ed1c12b9` (dynamic from MAC; `/etc/hostname` = `nuvo-tesla`) |
| SoC | TI OMAP3 platform (`OMAP3 Beagle Board`, `armv7l`) |
| CPU | ARM Cortex-A8 (ARM part `0xc08`, r3p2), 1 core, ~1 GHz, NEON/VFPv3/Thumb-2 |
| RAM | 124,156 kB (~121 MiB usable; `mem=127M`), no swap |
| NAND | 256 MiB total, 2048-byte pages, 128 KiB erase blocks |
| MTD layout | `x-loader` 128K, `u-boot` 1.5M, `u-boot-env` 512K, `constants` 512K, `database` 63M (UBI), `kernel` 5.5M, `rootfs` 90M (UBI), `download` 95M |
| Rootfs | UBIFS, 76.7M size / 62.6M used (82%) |
| Database | UBIFS, 53.0M size |
| Network | SMSC95xx USB Ethernet, 100 Mbps full duplex, MAC `00:25:ED:1C:12:B9`, MTU 1492 |
| Wi-Fi hardware | Ralink RT3572 USB adapter (`148f:3572`, no active wireless interface in default config) |
| Bluetooth | CSR Bluetooth USB (`0a12:9034`) |
| Audio | ALSA cards: `Loopback` (card 0), `tesla_p200` (card 1) |
| I²C | TPS65910 PMIC (`1-002d`), WM8737 ADC (`2-001a`), TAS5504 (`2-001b`), CAP1166 touchkey/LED (`2-002c`), PCA9554 GPIO (`2-0038`), LM75 temp (`2-0048`) |
| Kernel | Linux `2.6.37` `#2 PREEMPT` (built Oct 30 2025, GCC 4.7.2), Tesla version `00000001.00000000.000000a6.09c84647` |
| Userland | Poky 8.0 / Yocto 1.3, BusyBox 1.20.2, Dropbear 2012.55 (key-only `-s`) |
| Services | nSDK, systemMgmt, player, multiRoomClient/Server, services, nuvoUIMenu, webserver, nuvodatabase, nuvoApi, spotify, kernelLog, syncer, nsdk_streamer, memcached, sddpd, ptpd2, connmand, wpa_supplicant, avahi, dropbear |

---

## Security notes

- **Emergency shell listeners**: the helper kernel starts unauthenticated root shells on ports **2323, 2324, 2325, 2222, 2223** on every boot. They are useful as recovery access while on a direct Mac-to-player Ethernet link. **Do not connect this device to an untrusted LAN while those listeners are active.**
- To remove them, flash the stock kernel after your SSH key is persisted in the rootfs; the key continues to work through Dropbear on port 22. (Keep the USB recovery stick with `dofwupdate` + stock `uImage` accessible if needed.)
- Dropbear `-s` disables password auth; the patched `/etc/shadow` password (`nuvoaccess`) is a secondary fallback only if you later start Dropbear without `-s`.
- Never commit private keys or full NAND dumps. `.gitignore` excludes `nuvo_ssh_key*`, `exploit/` build outputs (`*.o`, `*.elf`, `*.bin`, `*.tlvupdate`, `kernel.patched*`, `exploit/tlvupdate.modified`, `exploit/kernel_attack*`), and helper build intermediates. The only firmware binaries tracked are the reviewed images under `firmware/`.

---

## License / disclaimer

No license is specified for this repository. Provided as-is for educational and authorized hardware research; flashing firmware and modifying bootloaders carries risk of bricking. Keep recovery images and U-Boot env backups available before making changes.
