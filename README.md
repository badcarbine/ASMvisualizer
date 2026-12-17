# C720 Synth OS

A tiny standalone 64-bit kernel written in assembly (fasm). It boots from a
USB stick through the machine's ordinary legacy BIOS boot, with no firmware
changes, and gives you:

- **Synth mode (F1):** the letter keys play notes. There are 10 instruments
  (5 crunchy 8-bit, 5 "16-bit era"), 3 keyboard layouts and 8 voices.
- **Visualizer mode (F2):** 10 audio-reactive patterns, fed by the built-in
  microphone or by the synth's own output.

The target is the **Acer C720 Chromebook** (Haswell, Intel HD Audio with a
Realtek ALC283 codec, i8042 keyboard via the ChromeOS EC). The drivers are
generic, though: VESA framebuffer, i8042 and Intel HDA with automatic codec
path discovery. Other BIOS-bootable HDA laptops may also work.

## How it boots

1. `boot.asm`: a 512-byte MBR. The BIOS loads it, and it reads the kernel from
   the stick to `0x8000`.
2. `kernel.asm`, 16-bit stub:
   - picks the largest 32-bit VESA linear-framebuffer mode (1024–1400 wide)
   - identity-maps 4 GiB with 2 MiB pages
   - turns on SSE, PAE and long mode
   - jumps to 64-bit code
3. The 64-bit kernel:
   - calibrates the TSC against the PIT
   - installs exception handlers that print the vector and address on screen
   - from then on runs everything polled with interrupts off: keyboard →
     audio top-up → screen frame (about 30 fps)

## Controls

| Key | Synth mode (F1) | Visualizer mode (F2) |
|---|---|---|
| Letters | play notes | play notes |
| `1`–`0` | choose instrument | choose pattern |
| Tab | cycle keyboard layout | mic / synth source |
| ← → | octave down / up | previous / next pattern |
| ↑ ↓ | change scale (scale layout) | sensitivity |
| Space | sustain pedal | sustain pedal |
| `-` `=` | master volume | master volume |
| Esc | reboot | reboot |

**Instruments:** 1 Pulse 12%, 2 Pulse 25%, 3 Square, 4 Triangle bass,
5 Noise drum (8-bit: 16-step volume, 8-bit samples), 6 FM electric piano,
7 Drawbar organ, 8 Plucked string (Karplus-Strong), 9 String pad (3 detuned
saws + low-pass), 0 FM bell.

**Layouts:**
- **Piano:** `Z X C V B N M` are the white keys and `S D G H J` the black keys
  (a full chromatic octave). `Q`–`P` give the next octave of white keys, plus
  `L` = C#.
- **Scale rows:** each row is the chosen scale, an octave apart (major, minor,
  major/minor pentatonic, blues, dorian). There are no wrong notes.
- **Isomorphic:** one key right is +1 semitone and one row up is +4. Every
  chord shape works in every key.

**Visualizer patterns:**
1. Oscilloscope
2. Spectrum bars with peak caps
3. Mirror bars
4. Spectrogram waterfall
5. Radial scope
6. Sunburst
7. Lissajous phase plot
8. Tuner + VU meter (autocorrelation pitch detection with note name, Hz and a
   cents needle)
9. Fire
10. Shockwave rings on bass hits

The display uses automatic gain, so quiet and loud input both fill the screen.

## Build

You need only `fasm` (Ubuntu: `apt install fasm`).

```bash
./build.sh
```

The output is `build/c720os.img`: a 1 MiB raw disk image (MBR plus a 30 KB
kernel).

## Try it in QEMU

```bash
sudo apt install qemu-system-x86
./run-qemu.sh
```

QEMU's default BIOS is SeaBIOS, the same legacy BIOS the C720 uses for
Ctrl+L boot. The script emulates an Intel HDA card with speaker and mic.
QEMU's mic is usually silent, so press F2 and then Tab to visualize the synth
instead. `tools/qemu_test.py OUTDIR` runs a headless smoke test: it boots,
presses keys, takes screenshots and records audio to `build/out.wav`.

## Run it on the C720 (no firmware flashing)

**1. Write the image to a USB stick.** This erases the stick. On Linux:

```bash
sudo dd if=build/c720os.img of=/dev/sdX bs=1M conv=fsync
```

Replace `/dev/sdX` with the stick's device. On Windows or macOS, balenaEtcher
or Rufus (DD mode) work.

**2. Turn on legacy boot (one time).**
- Put the Chromebook in developer mode: Esc + Refresh + Power, then Ctrl+D.
  This wipes the local data.
- In ChromeOS, open a shell (Ctrl+Alt+T, then type `shell`) and run:

  ```bash
  sudo crossystem dev_boot_legacy=1
  ```

**3. Boot it.**
- Plug in the stick and power on.
- At the white developer-mode screen, press **Ctrl+L** to start SeaBIOS.
- Press **Esc** for the boot menu and pick the USB stick.

**4. Check the status lines.** In synth mode, the bottom of the screen shows
the audio controller, codec ID, the speaker pin → DAC path, the mic pin → ADC
path, the DMA positions and error counters. If something doesn't work, a photo
of those two lines says exactly where it failed. A red bar at the top means a
CPU exception; it shows the vector and address.

**If something goes wrong:**
- If Ctrl+L only beeps, legacy boot isn't enabled.
- The C720 shipped with an old SeaBIOS. If it can't boot the stick, or shows
  "No 32-bit VESA linear framebuffer mode", say so: the next step would be a
  workaround in the kernel, not a firmware change.

## What has been tested

These were tested in QEMU (q35, SeaBIOS, ICH9 HDA):
- MBR boot, the long-mode switch and VESA mode setting
- framebuffer UI
- keyboard press and release
- the HDA reset, command rings and codec walk
- output path and DMA playback (pitch checked in the recorded wav)
- the mic path and input stream setup
- all 10 visualizer patterns, driven by the synth
- the tuner (C4 → 261.6 Hz, G#3 → 207.9 Hz)

**Not yet tested on a real C720:**
- the ALC283 speaker and mic paths
- the built-in digital mic
- keyboard ghosting/rollover on the C720's keyboard

The code applies the same ALC283 coefficient fixups Linux uses for this
Chromebook.

## Layout of the source

| File | Contents |
|---|---|
| `src/boot.asm` | MBR boot sector: loads the kernel with INT 13h extended reads |
| `src/kernel.asm` | 16-bit stub (VESA mode, page tables, long mode), 64-bit entry, PIT/TSC calibration, exception screen, main loop, reboot |
| `src/gfx.asm` | back buffer, text, rectangles, lines, fade/scroll; copies only changed rows to the screen |
| `src/kbd.asm` | polled i8042 driver (scancode set 1, press/release, E0 keys) |
| `src/hda.asm` | Intel HDA: PCI scan, reset, CORB/RIRB, widget-graph path search, output + input streams, Realtek fixups |
| `src/synth.asm` | voices, envelopes, the 8 oscillator types, key → note layouts, key handling |
| `src/vis.asm` | analysis (DC removal, auto gain, Goertzel spectrum, onset and pitch detection) + the 10 patterns |
| `src/ui.asm` | screen layouts for both modes, status lines |
| `src/*.inc` | constants, data, generated tables (sine, note frequencies, font, colors, window) |
| `tools/gentables.py` | regenerates the tables and the 8×16 font (DejaVu Sans Mono, Bitstream Vera license) |

The audio ring is 8192 frames and is kept 2048 frames (≈43 ms)
ahead of the hardware.
