#!/bin/sh
# Build the kernel and the MBR, and join them into a bootable disk image.
set -e
cd "$(dirname "$0")"
mkdir -p build
fasm src/kernel.asm build/kernel.bin
fasm src/boot.asm build/boot.bin
cat build/boot.bin build/kernel.bin > build/c720os.img
# pad to 1 MiB: BIOSes refuse disks smaller than a track or so
truncate -s 1M build/c720os.img
echo "built build/c720os.img ($(stat -c %s build/c720os.img) bytes)"
