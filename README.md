# C720 Synth OS

A tiny standalone 64-bit kernel written in assembly (fasm). One USB image
boots it two ways: through **UEFI**, or through **legacy BIOS** (which the C720
supports without firmware changes). It gives you:

- **Synth mode (F1):** the letter keys play notes. There are 10 instruments
  (5 crunchy 8-bit, 5 "16-bit era"), 3 keyboard layouts and 8 voices.
- **Visualizer mode (F2):** 10 audio-reactive patterns, fed by the built-in
  microphone, the synth's own output, or both mixed (the default).
- **MilkDrop mode (F3):** a MilkDrop-style feedback visualizer: MilkDrop's
  per-vertex warp equations, decay feedback, its 9 waveform modes, echo,
  borders and darken-center, with 12 presets that cross-fade into each other.

![MilkDrop mode presets](docs/milkdrop.jpg)

The target is the **Acer C720 Chromebook** (Haswell, Intel HD Audio with a
Realtek ALC283 codec, i8042 keyboard via the ChromeOS EC). The drivers are
generic, though: framebuffer, i8042 and Intel HDA with automatic codec path
discovery. Other HDA laptops may also work.

## How it boots

The same kernel (`src/kernel.asm`, loaded at physical `0x8000`) runs either
way. Only the code that gets it there differs.

**UEFI:**
1. The firmware runs `\EFI\BOOT\BOOTX64.EFI` (`src/efiloader.asm`) from the
   stick's FAT partition.
2. The loader:
   - picks a GOP graphics mode 1024–1920 wide
   - measures the TSC with `Stall()`
   - claims `0x8000` for the kernel and allocates the frame buffers, the audio
     DMA block and a stack
   - exits boot services
   - copies the kernel (embedded in the loader) to `0x8000` and jumps to its
     64-bit entry
3. The kernel loads its own page tables (identity map of 64 GiB), GDT and IDT.

**Legacy BIOS:**
1. The MBR (`src/boot.asm`) loads the kernel from the raw sectors after it.
2. The kernel's 16-bit stub:
   - picks a 32-bit VESA linear-framebuffer mode
   - identity-maps 4 GiB
   - turns on SSE, PAE and long mode

**Then, either way:** the kernel installs exception handlers that print the
vector and address on screen, and runs everything polled with interrupts off:
keyboard → audio top-up → screen frame (about 30 fps).

**Disk image layout:** `[MBR][kernel][padding to 1 MiB][8 MiB FAT EFI system
partition]`. The MBR's partition table lists the EFI partition (type `0xEF`),
so UEFI firmware finds it.

## Controls

| Key | Synth mode (F1) | Visualizer (F2) | MilkDrop (F3) |
|---|---|---|---|
| Letters | play notes | play notes | play notes |
| `1`–`0` | choose instrument | choose pattern | choose preset 1–10 |
| Tab | cycle keyboard layout | source: mic + synth → mic → synth | same as F2 |
| ← → | octave down / up | previous / next pattern | previous / next preset (all 12) |
| ↑ ↓ | change scale (scale layout) | sensitivity | sensitivity |
| Enter | – | – | auto-cycle on / off (every 20 s) |
| Space | sustain pedal | sustain pedal | sustain pedal |
| `-` `=` | master volume (0–1024, default 384) | same | same |
| Esc | reboot | reboot | reboot |

**MilkDrop presets:** 1 Tunnel Flux, 2 Liquid Spiral, 3 Rising Embers,
4 Kaleido Echo, 5 Ripple Pond, 6 Hyperspace, 7 Smoke Drift, 8 Spectrum Wall,
9 Vortex Drain, 10 Plasma Bloom, 11 Shatter Grid, 12 Solar Flare.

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

You need `fasm`, `dosfstools` and `mtools` (Ubuntu:
`apt install fasm dosfstools mtools`).

```bash
./build.sh
```

The output is `build/c720os.img` (9 MiB; boots via BIOS and UEFI).
`build/BOOTX64.EFI` is also left on its own, if you'd rather copy it onto an
existing FAT stick as `\EFI\BOOT\BOOTX64.EFI`.

## Try it in QEMU

```bash
sudo apt install qemu-system-x86 ovmf
./run-qemu.sh
```

That boots through UEFI (OVMF). For the legacy-BIOS path (SeaBIOS, like the
C720's Ctrl+L), run:

```bash
FIRMWARE=bios ./run-qemu.sh
```

Both emulate an Intel HDA card with speaker and mic. QEMU's mic is usually
silent; the default visualizer source mixes in the synth, so play some notes.
`tools/qemu_test.py OUTDIR` runs a headless smoke test (`FIRMWARE=bios` works
there too): it boots, presses keys, takes screenshots and records audio to
`build/out.wav`. `tools/qemu_md_test.py OUTDIR` screenshots every MilkDrop
preset.

## Write the USB stick

This erases the stick. On Linux:

```bash
sudo dd if=build/c720os.img of=/dev/sdX bs=1M conv=fsync
```

Replace `/dev/sdX` with the stick's device. On Windows or macOS, balenaEtcher
or Rufus (DD mode) work.

## Boot on a UEFI machine (ThinkPad T420s/T560, Acer Nitro, …)

1. In the firmware setup, turn off **Secure Boot**: the loader isn't signed.
   - On Acer machines you must set a supervisor password before that option
     unlocks.
   - On the T420s, set the boot mode to "UEFI Only" or "Both".
2. Plug in the stick and open the boot menu (F12 on most of these) and pick the
   USB stick.

## Boot on the C720

The C720's stock firmware has **no UEFI**, so on the stock firmware use legacy
boot. Getting UEFI on the C720 would mean replacing its firmware (MrChromebox
UEFI Full ROM); the same stick works there too.

**Legacy boot (no firmware changes):**
1. Put the Chromebook in developer mode: Esc + Refresh + Power, then Ctrl+D.
   This wipes the local data.
2. In ChromeOS, open a shell (Ctrl+Alt+T, then type `shell`) and run:

   ```bash
   sudo crossystem dev_boot_legacy=1
   ```

3. At the white developer-mode screen, press **Ctrl+L**, then **Esc**, and pick
   the USB stick.

If Ctrl+L only beeps, legacy boot isn't enabled.

## If something doesn't work

- **Status lines:** in synth mode, the bottom of the screen shows the audio
  controller, codec ID, the speaker pin → DAC path, the mic pin → ADC path,
  the DMA positions and error counters. A photo of those two lines says
  exactly where audio setup stopped.
- **No sound:** press `=` a few times (the volume is shown in every mode).
  If the status line says AUDIO OK and the DMA OUT position changes but you
  hear nothing, try headphones: that tells a speaker-routing problem apart
  from a DMA problem.
- **Visualizer stays black:** look at MIC LEVEL in the footer of F2/F3. It is
  the loudest raw mic sample in the last frame (0–32767). 0 while you talk
  means no data arrives from the mic; the synth still feeds the
  visualizer as long as the source is MIC + SYNTH or SYNTH (Tab).
- **Red bar at the top:** a CPU exception; it shows the vector and address.
- **Loader messages:** under UEFI, the loader prints a one-line reason if it
  can't continue, for example no usable graphics mode or memory at `0x8000`
  held by the firmware.

## What has been tested

These were tested in QEMU (q35, ICH9 HDA), booting the same image both through
UEFI (OVMF) and through legacy BIOS (SeaBIOS):
- the UEFI loader (GOP mode, memory, ExitBootServices, kernel hand-off)
- MBR boot, the long-mode switch and VESA mode setting
- framebuffer UI
- keyboard press and release
- the HDA reset, command rings and codec walk
- output path and DMA playback (pitch checked in the recorded wav)
- the mic path and input stream setup
- all 10 visualizer patterns, driven by the synth
- all 12 MilkDrop presets, under both UEFI and BIOS
- the tuner (C4 → 261.6 Hz, G#3 → 207.9 Hz)

**Not yet tested on real hardware:**
- booting on real UEFI or BIOS firmware
- the ALC283 speaker and mic paths
- the built-in digital mic
- keyboard ghosting/rollover on the C720's keyboard

The code applies the same ALC283 coefficient fixups Linux uses for this
Chromebook.

## Layout of the source

| File | Contents |
|---|---|
| `src/boot.asm` | MBR boot sector: loads the kernel with INT 13h extended reads; partition table points at the EFI partition |
| `src/efiloader.asm` | UEFI loader (`BOOTX64.EFI`): GOP mode, TSC, memory, ExitBootServices, kernel hand-off |
| `src/kernel.asm` | header, 16-bit BIOS stub (VESA, page tables, long mode), UEFI entry (own page tables/GDT), PIT/TSC calibration, exception screen, main loop, reboot |
| `src/gfx.asm` | back buffer, text, rectangles, lines, fade/scroll; copies only changed rows to the screen |
| `src/kbd.asm` | polled i8042 driver (scancode set 1, press/release, E0 keys) |
| `src/hda.asm` | Intel HDA: PCI scan, reset, CORB/RIRB, widget-graph path search, output + input streams, Realtek fixups |
| `src/synth.asm` | voices, envelopes, the 8 oscillator types, key → note layouts, key handling |
| `src/vis.asm` | analysis (DC removal, auto gain, Goertzel spectrum, onset and pitch detection) + the 10 patterns |
| `src/md.asm` | MilkDrop-style engine: band levels, preset evaluation and blending, warp mesh, bilinear feedback warp, wave modes 0–8, border, darken-center, echo, gamma, upscale |
| `src/mdpresets.inc` | the 12 presets, generated by `tools/mdpresets.py` (edit the Python, not the .inc) |
| `src/ui.asm` | screen layouts for the three modes, status lines |
| `src/*.inc` | constants, data, generated tables (sine, note frequencies, font, colors, window) |
| `tools/gentables.py` | regenerates the tables and the 8×16 font (DejaVu Sans Mono, Bitstream Vera license) |

The HDA driver turns on snooped (cache-coherent) DMA on Intel controllers, as
Linux does, and also flushes the CPU cache around every buffer it shares with
the controller.

The audio ring is 8192 frames and is kept 2048 frames (≈43 ms)
ahead of the hardware.

## Credits

The F3 mode adapts the rendering model of **MilkDrop** to assembly: the
per-vertex warp equations, the warp-animation constants, the wave modes,
echo, decay feedback and preset blending follow MilkDrop 2 by Ryan Geiss and
MilkDrop3 (https://github.com/milkdrop2077/MilkDrop3). The presets are
original. MilkDrop3 is distributed under the BSD 3-Clause license,
Copyright (c) 2018 Maxim Volskiy and individual contributors; its full
text is in [docs/MILKDROP-LICENSE.txt](docs/MILKDROP-LICENSE.txt).
