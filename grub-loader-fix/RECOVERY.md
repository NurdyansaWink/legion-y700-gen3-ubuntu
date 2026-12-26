# Loader fix TB321FU (2026-12-24 19:44 WITA)

On the ESP (`/dev/sda17`, label/partlabel `Y700BOOT`), `EFI/BOOT/BOOTAA64.EFI` and `EFI/BOOT/QCOMRAMP.EFI` were replaced by
`QCOMRAMP-pocfix.EFI` (md5 14990e8bbe07de4adc516d85cb8d8dab). The original is md5 74debc1f18ff6c4529412e822a307cd6.

The difference is 1 byte at file offset 0x2411 (0x7B -> 0x7E; instruction word at 0x2410, d50b7b20 -> d50b7e20): in `grub_arch_clean_dcache_range`, `dc cvau, x0` becomes
`dc civac, x0`. GRUB `linuxdirect` turns the MMU and caches off before jumping to the kernel; without this change the kernel
image is only cleaned to PoU and part of it can still sit in the L2/L3 cache, so the kernel starts from stale RAM.

## Back to the original loader
- From Linux on the tablet: `sudo bash /root/tb321fu-backup-loader-20261224-194418/revert.sh`
- If Linux does not boot (fastboot from the laptop; this image is the ESP from before the change):
  ```
  zstd -d sda17-Y700BOOT.img.zst -o esp.img
  fastboot flash Y700BOOT esp.img
  ```
