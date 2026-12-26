# linuxdirect: kernel image is not cleaned to PoC before the MMU and caches are turned off (random hang at "DBI dump table info not found")

## Summary

`grub_arm64_linux_jump` in `linuxdirect.mod` turns off the MMU, D-cache and I-cache and then branches to the kernel. Before that, the kernel image, the DTB and the initrd only go through `grub_arch_sync_caches()`, which cleans to the Point of Unification (`dc cvau`). Nothing cleans them to the Point of Coherency.

The arm64 boot protocol requires that clean when the kernel is entered with the MMU off. Documentation/arch/arm64/booting.rst: "The address range corresponding to the loaded kernel image must be cleaned to the PoC."

On my TB321FU this showed up as a random hang right after "DBI dump table info not found". I changed that one instruction to `dc civac` (clean and invalidate to PoC). Since then the tablet has booted 4 times without a hang. That is a small sample, but before the change 7 of 8 restarts hung.

## Setup

- Lenovo Legion Y700 Gen 3 TB321FU (SM8650), Android + Ubuntu 26.04 dual boot, installed from vitalo233-eng/tb321fu-linux at commit 7aaf3f5.
- Loader: `boot/EFI/BOOT/QCOMRAMP.EFI` from that repo, md5 `74debc1f18ff6c4529412e822a307cd6`. It is installed as both `EFI/BOOT/BOOTAA64.EFI` and `EFI/BOOT/QCOMRAMP.EFI`. The path embedded in the binary is `/home/guf296/tb321fu-current/grub2-ram-partition-ab/grub2`.
- Kernel `7.1.1-g5df8e852ea72`: `Image` is 47,393,280 bytes, `image_size` 46 MiB, no initramfs.
- ESP: FAT32 with 4096-byte sectors and 1 sector per cluster.

## Symptoms

- The boot stops for good on the UEFI screen that shows "DBI dump table info not found". The kernel shows nothing, because the display only switches over when msm DRM comes up, about 5 s into a good boot.
- It is worst after Restart from Linux: 7 of 8 restarts hung in one test series. Repeated forced restarts boot in the end.
- Failed boots never mount the root file system: the ext4 mount count equals the number of boots in the journal.
- Not caused by the GRUB timeout, the DSP state or `driver_async_probe=qcom-pcie`. Removing `console=ttyMSM0,115200n8` removed a 4.6 s stall (root mounted at 0.65 s instead of 7.8 s), but the hang stayed.

## Analysis

### 1. The jump

`grub_arm64_linux_jump` is at `.text+0x8f8` of `linuxdirect.mod`, taken from the memdisk in `QCOMRAMP.EFI` and disassembled with `llvm-objdump`. It takes x0 = FDT and x1 = entry.

```
8f8:  mov   x5, x0
8fc:  mov   x4, x1
900:  msr   DAIFSet, #0xf
904:  isb
908:  ic    ialluis
90c:  dsb   ish
910:  isb
914:  mrs   x6, SCTLR_EL1
918:  and   x6, x6, #0xfffffffffffffffe    // M = 0
91c:  and   x6, x6, #0xfffffffffffffffb    // C = 0
920:  and   x6, x6, #0xffffffffffffefff    // I = 0
924:  msr   SCTLR_EL1, x6
928:  isb
92c:  tlbi  vmalle1
930:  dsb   ish
934:  isb
938:  mov   x0, x5
93c:  mov   x1, xzr
940:  mov   x2, xzr
944:  mov   x3, xzr
948:  br    x4
```

### 2. The boot path

The boot path is at `.text+0x3a8`–`0x424` of `linuxdirect.mod`. It runs in this order:

1. `grub_arch_sync_caches(kernel, size)`
2. `grub_arch_sync_caches(fdt, fdt_totalsize)`
3. `grub_arch_sync_caches(initrd, size)`, if there is an initrd
4. `grub_efi_finish_boot_services()`
5. `grub_arm64_linux_jump(fdt, entry)`

### 3. The cache maintenance

`grub_arch_sync_caches` calls `grub_arch_clean_dcache_range` in the core image (file offset 0x2410 in `QCOMRAMP.EFI`), which is a loop of `dc cvau, x0`. The core image contains no `dc cvac` or `dc civac` anywhere.

### 4. Why it bites on this device

This part is reasoning from the code and the image layout. I could not capture a log from a failed boot, because there is no console that early.

- GRUB reads the FAT file through its disk cache and copies it into the kernel buffer with `memcpy`. With 4 KiB clusters every read is smaller than a disk-cache block, so the whole image is written by CPU stores. Much of it is still dirty in L2/L3 at the jump, and `dc cvau` only pushes it as far as the PoU.
- The code the kernel runs with the MMU off sits late in the image:
  - `.idmap.text` at 0x247c000–0x247cb70, including `primary_entry` at 0x247c0f0 (also the target of the branch in the Image header);
  - `__pi_create_init_idmap` at 0x24965cc in `.init.text`.

  Both are about 9 MB before the end of a 45 MB copy, which fits in the SM8650 L3. With the caches off, those fetches go straight to DRAM and can return stale data.
- `.init` is freed after boot ("Freeing unused kernel memory: 3520K"). After a Restart from Linux the DRAM at that address therefore holds unrelated data, and the kernel runs garbage before any console exists. Each forced restart moves more of the image into DRAM, which matches "it boots in the end".

## Fix I tested (binary)

The change is 1 byte at file offset 0x2411 of `QCOMRAMP.EFI` (the second byte of the instruction word at 0x2410, d50b7b20 -> d50b7e20): 0x7B becomes 0x7E, so `dc cvau, x0` becomes `dc civac, x0` in `grub_arch_clean_dcache_range`. Every `grub_arch_sync_caches()` call then cleans and invalidates to PoC, including the three calls in linuxdirect just before the jump.

```python
import struct
d = bytearray(open('QCOMRAMP.EFI', 'rb').read())
assert struct.unpack_from('<I', d, 0x2410)[0] == 0xD50B7B20   # dc cvau, x0
struct.pack_into('<I', d, 0x2410, 0xD50B7E20)                  # dc civac, x0
open('QCOMRAMP-pocfix.EFI', 'wb').write(d)
```

The patched file has md5 `14990e8bbe07de4adc516d85cb8d8dab`. The PE has no signature and its checksum is 0, so nothing else needs updating. Since the change the tablet has booted 4 times with no hang.

## Suggested source fix

Clean the kernel image (the whole allocated `image_size`, because GRUB `grub_memset`s it before reading the file), the FDT and the initrd to PoC in `linuxdirect`. Do it after the last write to the FDT and before `grub_arm64_linux_jump`, for example:

```c
static void
linuxdirect_clean_dcache_poc (grub_addr_t start, grub_size_t len)
{
  grub_uint64_t ctr, line;
  grub_addr_t end = start + len;

  asm volatile ("mrs %0, ctr_el0" : "=r" (ctr));
  line = 4UL << ((ctr >> 16) & 0xf);            /* CTR_EL0.DminLine */
  for (start &= ~(line - 1); start < end; start += line)
    asm volatile ("dc civac, %0" : : "r" (start) : "memory");
  asm volatile ("dsb sy" : : : "memory");
}
```

Changing `grub_arch_clean_dcache_range` for all callers, as my binary patch does, also works. It is slower for every caller, though, and it changes what GRUB means by "sync caches", so a dedicated helper in `linuxdirect` is cleaner.

Another option is to keep the MMU and caches on and enter the kernel through the 1:1 map. Linux copes with that since v6.2, but on a non-EFI boot it reports it as a firmware bug ("Booted with MMU enabled!").
