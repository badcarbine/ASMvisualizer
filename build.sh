#!/bin/sh
# Build a USB disk image that boots both ways:
#   legacy BIOS : MBR (boot.asm) -> kernel in the raw sectors after it
#   UEFI        : EFI system partition -> \EFI\BOOT\BOOTX64.EFI -> same kernel
# Needs: fasm, dosfstools (mkfs.fat), mtools (mmd, mcopy)
set -e
cd "$(dirname "$0")"
mkdir -p build
fasm src/kernel.asm build/kernel.bin
fasm src/efiloader.asm build/BOOTX64.EFI
fasm src/boot.asm build/boot.bin

# 8 MiB FAT EFI system partition
rm -f build/esp.img
mkfs.fat -C -n C720OS build/esp.img 8192 >/dev/null
mmd -i build/esp.img ::/EFI ::/EFI/BOOT
mcopy -i build/esp.img build/BOOTX64.EFI ::/EFI/BOOT/BOOTX64.EFI

# disk: [MBR][kernel ...][pad to 1 MiB][ESP]
cat build/boot.bin build/kernel.bin > build/c720os.img
truncate -s 1M build/c720os.img
cat build/esp.img >> build/c720os.img
echo "built build/c720os.img ($(stat -c %s build/c720os.img) bytes; BIOS + UEFI)"
