# Firmware Images

This directory contains the stock firmware and the modified images built from it.

> **Provenance / redistribution note:** The stock image is proprietary firmware for the NuVo P200 (Legrand/NuVo). It is included here as a complete recovery/build package for owners of this hardware. Make sure you have the right to redistribute it before publishing this repository publicly. No private keys are included.

## Contents

```text
firmware/
├── stock/
│   ├── tlvupdate     # official complete stock TLV image
│   └── uImage        # stock kernel uImage (legacy USB dofwupdate path)
└── modified/
    ├── tlvupdate     # complete TLV image with only the kernel chunk replaced
    ├── uImage        # patched kernel uImage (payload5 + helper3)
    └── embedded_authorized_key.pub  # public key embedded in the prebuilt images
```

## Checksums

```text
f50db06b6f3fc6f0e2f2d578c4cc1b4dd096fea5b292049fa005ef017ad40490  stock/tlvupdate            (72,911,292 bytes)
f7110ef0cb157cf51e835c852af66ce7dcc41d72dd0220cc3a6e43ecb6a67ec6  stock/uImage               (2,326,060 bytes)
c566e4855cf841ab892c9f7c76de7ef0e778e4b7af755488dc2d26b297fb2ffe  modified/uImage            (2,327,128 bytes)
2ef768a5a287a7b994d2b9e462713a73680023c40882626541e614585dd0330b  modified/tlvupdate         (72,912,360 bytes)
075f7373e28d6cccc11a1a0be91539b5d5c3fd2d6f55765f8db296c1fea8f312  modified/embedded_authorized_key.pub
```

## What changed in the modified images

### `modified/uImage`

- Based on `stock/uImage` (Linux 2.6.37, OMAP3 / ARMv7).
- The compressed kernel (`vmlinux`) is patched at `init_post` (`0xc036ed24`) to jump to `payload5` at `0xc0091430` (overwriting unused `sys_init_module` code).
- `payload5` mounts a tmpfs, writes the static ARM `helper3` ELF into it, and sets `execute_command` (`0xc04a4ec4`) so the kernel executes it as init.
- `helper3` is embedded at `0xc0091c00`, tries to remount the rootfs rw, installs the SSH public key (`embedded_authorized_key.pub`) into multiple locations, patches `/etc/shadow` fallback password and root shell, starts emergency root shell listeners on TCP **2323, 2324, 2325, 2222, 2223**, then hands off to the stock `/sbin/init`.
- The zImage layout/relocation table is rebuilt for the changed compressed size; uImage header and data CRCs are recalculated.
- `modified/uImage` embeds `embedded_authorized_key.pub`. The matching private key is not published; rebuild with `exploit/build.sh` and your own `nuvo_ssh_key.pub` for your own device.

### `modified/tlvupdate`

- Same 5-chunk TLV layout as `stock/tlvupdate`: `x-loader`, `u-boot`, `u-boot-env`, `kernel`, `rootfs`.
- Only the plaintext `kernel` chunk is replaced with `modified/uImage`.
- Kernel chunk `vers` last byte bumped (`…c809` → `…c80a`), `size`, `md5_`, `sha2`, `cr32` recalculated with the new kernel.
- `rootfs` chunk `data` offset shifted by `+1068` bytes (kernel data size delta); container `total_len` and header CRC updated.
- All other chunk payloads (`x-loader`, `u-boot`, `u-boot-env`, encrypted `rootfs`) are byte-for-byte identical to stock.
- Validation is performed by `exploit/patch_full_tlv.py`: header/total/CRC, all chunk hashes, and per-chunk byte comparison against stock.

## Which file do I use?

| Goal | File | USB/update name |
|---|---|---|
| Stock recovery kernel via USB legacy path | `stock/uImage` | `uImage` on USB + `dofwupdate` |
| Rooted kernel via USB legacy path | `modified/uImage` | `uImage` on USB + `dofwupdate` |
| Full stock TLV for TLV update path | `stock/tlvupdate` | `tlvupdate` |
| Full modified TLV for TLV update path | `modified/tlvupdate` | `tlvupdate` |

USB stick requirements: **MBR + FAT32**, USB 2.0, ≤ 8 GB, files at root. For the USB legacy path U-Boot runs `flashall` → `flashuImage` whenever `dofwupdate` is present, then boots the newly flashed kernel.

Full build tutorial: [`../BUILDING.md`](../BUILDING.md).
Rooting, persistence, U-Boot env fix, LED controls, and recovery notes: [`../README.md`](../README.md).

## Quick hashes check

```sh
cd firmware
shasum -a 256 stock/* modified/*
```
