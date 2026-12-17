#!/bin/sh
# Run the disk image in QEMU (legacy BIOS = SeaBIOS, like the C720's Ctrl+L
# boot) with an emulated Intel HDA card (speaker + mic).
#   ./run-qemu.sh            window + your sound card (PulseAudio/PipeWire)
#   AUDIO=wav ./run-qemu.sh  write the output to build/out.wav instead
#   HEADLESS=1 ...           no window; monitor socket at build/mon.sock
set -e
cd "$(dirname "$0")"
./build.sh
case "${AUDIO:-pa}" in
  wav) AUD="-audiodev wav,id=snd0,path=build/out.wav" ;;
  *)   AUD="-audiodev ${AUDIO:-pa},id=snd0" ;;
esac
DISP=""
[ -n "$HEADLESS" ] && DISP="-display none"
ACCEL=""
[ -w /dev/kvm ] && ACCEL="-enable-kvm -cpu host"
exec qemu-system-x86_64 -machine q35 -m 256 $ACCEL \
  -drive format=raw,file=build/c720os.img \
  -device ich9-intel-hda -device hda-duplex,audiodev=snd0 $AUD \
  -vga std $DISP -monitor unix:build/mon.sock,server,nowait -net none
