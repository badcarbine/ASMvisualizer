#!/bin/sh
# Boot the disk image in QEMU with an emulated Intel HDA card (speaker + mic).
#   ./run-qemu.sh                 UEFI firmware (OVMF)
#   FIRMWARE=bios ./run-qemu.sh   legacy BIOS (SeaBIOS, like the C720's Ctrl+L)
#   AUDIO=wav ...                 write the output to build/out.wav
#   HEADLESS=1 ...                no window; monitor socket at build/mon.sock
set -e
cd "$(dirname "$0")"
./build.sh
case "${AUDIO:-pa}" in
  wav) AUD="-audiodev wav,id=snd0,path=build/out.wav" ;;
  *)   AUD="-audiodev ${AUDIO:-pa},id=snd0" ;;
esac
FW=""
if [ "${FIRMWARE:-uefi}" = uefi ]; then
  OVMF_CODE=${OVMF_CODE:-/usr/share/OVMF/OVMF_CODE_4M.fd}
  OVMF_VARS=${OVMF_VARS:-/usr/share/OVMF/OVMF_VARS_4M.fd}
  [ -f build/vars.fd ] || cp "$OVMF_VARS" build/vars.fd
  FW="-drive if=pflash,format=raw,readonly=on,file=$OVMF_CODE -drive if=pflash,format=raw,file=build/vars.fd"
fi
DISP=""
[ -n "$HEADLESS" ] && DISP="-display none"
ACCEL=""
[ -w /dev/kvm ] && ACCEL="-enable-kvm -cpu host"
exec qemu-system-x86_64 -machine q35 -m 512 $ACCEL $FW \
  -drive format=raw,file=build/c720os.img \
  -device ich9-intel-hda -device hda-duplex,audiodev=snd0 $AUD \
  -vga std $DISP -monitor unix:build/mon.sock,server,nowait -net none
