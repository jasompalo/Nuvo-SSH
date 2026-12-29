# Building the Images from the Stock Firmware

This tutorial rebuilds everything from the included **stock** image in `firmware/stock/` — no external files or NuVo servers are needed.

## Included images

| File | Description | SHA-256 |
|---|---|---|
| `firmware/stock/tlvupdate` | Official complete stock firmware TLV (72,911,292 bytes) | `f50db06b6f3fc6f0e2f2d578c4cc1b4dd096fea5b292049fa005ef017ad40490` |
| `firmware/stock/uImage` | Stock kernel uImage extracted from the stock TLV | `f7110ef0cb157cf51e835c852af66ce7dcc41d72dd0220cc3a6e43ecb6a67ec6` |
| `firmware/modified/uImage` | Modified kernel uImage (payload5 + helper3) | `c566e4855cf841ab892c9f7c76de7ef0e778e4b7af755488dc2d26b297fb2ffe` |
| `firmware/modified/tlvupdate` | Complete modified TLV: stock TLV with only the kernel chunk replaced | `2ef768a5a287a7b994d2b9e462713a73680023c40882626541e614585dd0330b` |
| `firmware/modified/embedded_authorized_key.pub` | Public key embedded in the prebuilt modified images | `075f7373e28d6cccc11a1a0be91539b5d5c3fd2d6f55765f8db296c1fea8f312` |

The modified kernel (`firmware/modified/uImage`) contains a specific SSH public key (`embedded_authorized_key.pub`). Its private key is **not** in this repo. To use your own SSH key, rebuild with `build.sh` as shown below; the resulting hashes will differ.

## Prerequisites

- Python 3 (standard library only)
- ARM bare-metal toolchain: `arm-none-eabi-gcc`, `arm-none-eabi-as`, `arm-none-eabi-ld`, `arm-none-eabi-objcopy`
- macOS or Linux shell

## Step 1 — Extract the stock kernel and decompressed vmlinux

From the repository root:

```sh
cd exploit
python3 extract_stock.py ../firmware/stock/tlvupdate .
cp ../firmware/stock/tlvupdate .
ls -l kernel.bin vmlinux.bin tlvupdate
```

What this does:

- Validates `firmware/stock/tlvupdate`: magic, total length, header CRC, all 5 chunk hashes (`md5_`, `sha2`, `cr32`).
- Parses the TLV chunks: `x-loader`, `u-boot`, `u-boot-env`, `kernel`, `rootfs`.
- Writes `kernel.bin` (the stock kernel uImage, 2,326,060 bytes).
- Decompresses the gzip payload inside the uImage zImage and writes `vmlinux.bin` (4,837,056 bytes).

Expected SHA-256:

```text
f7110ef0cb157cf51e835c852af66ce7dcc41d72dd0220cc3a6e43ecb6a67ec6  kernel.bin
3fc8d4fa89d6770b1a1e31ff3ce6af751e583a46b105c6b291ecd80d3b0e66c0  vmlinux.bin
```

## Step 2 — Generate an SSH key and prepare `nuvo_ssh_key.pub`

```sh
ssh-keygen -t rsa -b 2048 -f ~/.ssh/nuvo_p200_key -N "" -C nuvo-p200-access
cp ~/.ssh/nuvo_p200_key.pub nuvo_ssh_key.pub
```

The key's public half is embedded in the helper ELF and written to the device rootfs by the payload.

## Step 3 — Build helper, payload, patched kernel, and full modified TLV

```sh
./build.sh
```

`build.sh` performs:

1. **helper3 ELF** (`helper3.c` + `data3.s` → `helper3.stripped.elf`):
   - static ARM EABI ELF, linked at `-Ttext=0x00010054 -N` so `p_offset=0x54` and `p_vaddr=0x10054` (page-congruent; required by the ELF loader and `do_mmap`).
   - When executed as init it attempts to remount rootfs rw, installs the SSH key in 5 locations, patches `/etc/shadow` (`nuvoaccess`) and root shell, starts root shell listeners on 2323/2324/2325/2222/2223, then execs the stock init.
2. **payload5** (`payload5.c` + `entry.s` + `data5.s` → `payload5.bin`):
   - linked at `0xc0091430` (overwriting the unused `sys_init_module` body).
   - mounted from `init_post` (`0xc036ed24`): writes keys, mounts a tmpfs on the first working candidate directory, writes `helper3` to `/tmp/.x`, sets `execute_command` (`0xc04a4ec4`) to it. If helper installation fails it leaves `execute_command` untouched and stock init runs.
3. **Kernel patch** (`build_kernel_tlv.py`):
   - writes payload5 at `0xc0091430` and helper3 at `0xc0091c00` (both inside unused `sys_init_module` space).
   - replaces `init_post`'s first instruction at `0xc036ed24` with `BL 0xc0091430`.
   - rebuilds a valid zImage using `zimage_build.py` (proper relocation/GOT table for the changed compressed size), wraps it in the stock uImage header with recalculated header/data CRCs → `kernel.patched.bin`.
4. **Full modified TLV** (`patch_full_tlv.py`):
   - validates the stock TLV and all chunk hashes.
   - replaces only the plaintext `kernel` chunk with `kernel.patched.bin`, bumps the kernel chunk version last byte (`…c809` → `…c80a`), recalculates its `size`, `md5_`, `sha2`, `cr32`.
   - shifts the `rootfs` chunk `data` offset by the kernel size delta (+1068 bytes).
   - updates container `total_len` and header CRC, then re-validates every chunk and confirms all non-kernel chunk payloads are byte-for-byte identical to stock.
   - writes `tlvupdate.modified`.

Expected output checksums when built with the repo's embedded public key (public key file `embedded_authorized_key.pub`):

```text
c566e4855cf841ab892c9f7c76de7ef0e778e4b7af755488dc2d26b297fb2ffe  kernel.patched.bin
2ef768a5a287a7b994d2b9e462713a73680023c40882626541e614585dd0330b  tlvupdate.modified
```

(With your own key the two hashes will differ; the stock `kernel.bin` and all non-kernel TLV chunks stay identical.)

## Step 4 — Independent verification

The build script validates hashes, but you can verify again:

```sh
# Kernel uImage header/data CRCs and extraction:
python3 extract_stock.py tlvupdate.modified /tmp/verify_tlv
# /tmp/verify_tlv/kernel.bin should equal your kernel.patched.bin,
# and its vmlinux.bin should contain the patched payload.

# Compare full modified TLV against stock: only kernel chunk data,
# rootfs offset, kernel metadata, total length and header CRC change.
```

For the prebuilt images in this repo:

```sh
shasum -a 256 \
  firmware/stock/tlvupdate firmware/stock/uImage \
  firmware/modified/tlvupdate firmware/modified/uImage
```

## Step 5 — Put the modified image on USB

Use a USB 2.0 stick ≤ 8 GB formatted **MBR + FAT32** (verify with `diskutil`: `FDisk_partition_scheme` + `DOS_FAT_32`, `diskutil verifyVolume` exit 0). At the stick's root:

```text
uImage        # copy of kernel.patched.bin
dofwupdate    # any non-empty file, e.g. echo "nuvo recovery" > dofwupdate
```

Then:

1. Power off the player completely (switch off, unplug power 30–60 s).
2. Insert the USB stick into the player's USB port.
3. Power on. U-Boot's `legacy_boot` sees `dofwupdate`, runs `flashall` → `flashuImage` (white → ~6× green flashes), then boots the new kernel (white blink → solid green).
4. Verify with `scripts/connect_nuvo.sh 'id; uname -a'` or emergency ports 2323/2324/2325/2222/2223.

After rooting, run `exploit/fixenv.sh` (after backing up mtd2) and remove `dofwupdate` from the USB stick so it does not reflash on every boot. See the main [README](../README.md) for full details and recovery notes.

## About the two modified images

- **`firmware/modified/uImage`** — what you copy to the USB stick as `uImage` for the legacy `dofwupdate` flash path. It is a complete bootable Linux kernel (uImage with zImage inside) and contains both payload5 and helper3.
- **`firmware/modified/tlvupdate`** — the complete TLV firmware container (same 5-part layout as stock) for TLV-based update/recovery workflows. Only the kernel chunk is modified; the encrypted rootfs, bootloader, env, and x-loader are stock and untouched. Rename it to `tlvupdate` when placing it where U-Boot/update logic expects that filename. Note that the `fixenv.sh` bootcmd bypasses `tlv_boot`, so use TLV update paths before applying that env change or restore the env if you need the stock TLV update flow.
