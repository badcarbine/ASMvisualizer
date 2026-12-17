; ---------------------------------------------------------------------------
; data.inc - initialized data
; ---------------------------------------------------------------------------
macro RGB r,g,b { dd (r shl 16) or (g shl 8) or b }
pal:
        RGB 12, 14, 20          ; C_BG
        RGB 28, 32, 44          ; C_PANEL
        RGB 230, 232, 238       ; C_TEXT
        RGB 120, 128, 146       ; C_DIM
        RGB 255, 176, 64        ; C_ACCENT
        RGB 52, 58, 76          ; C_KEY
        RGB 255, 140, 40        ; C_KEYLIT
        RGB 80, 230, 160        ; C_SCOPE
        RGB 255, 90, 80         ; C_WARN
        RGB 110, 220, 120       ; C_GOOD
        RGB 30, 33, 42          ; C_KEYOFF
        RGB 40, 48, 66          ; C_GRID
PAL_COUNT = ($ - pal) / 4

; --- instruments: wave, 8bit, decay shift, release shift, attack, param, gain, name
macro INSTR wave, bit8, decsh, relsh, atk, param, gain, name {
        db wave, bit8, decsh, relsh
        dd atk, param, gain
        dq name
        dq 0
}
ATK_NOW = ENV_FULL
instruments:
        INSTR WAVE_PULSE,  1, 0,  10, ATK_NOW, 0x20000000, 150, n_pulse12
        INSTR WAVE_PULSE,  1, 0,  10, ATK_NOW, 0x40000000, 150, n_pulse25
        INSTR WAVE_PULSE,  1, 0,  10, ATK_NOW, 0x80000000, 140, n_square
        INSTR WAVE_TRI4,   1, 0,  10, ATK_NOW, 0,          256, n_tri
        INSTR WAVE_NOISE,  1, 13, 10, ATK_NOW, 0,          170, n_noise
        INSTR WAVE_EPIANO, 0, 16, 12, ATK_NOW, 0,          256, n_epiano
        INSTR WAVE_ORGAN,  0, 0,  9,  ENV_FULL/240, 0,     230, n_organ
        INSTR WAVE_PLUCK,  0, 0,  12, ATK_NOW, 0,          256, n_pluck
        INSTR WAVE_STRING, 0, 0,  14, ENV_FULL/12000, 0,   230, n_strings
        INSTR WAVE_BELL,   0, 17, 14, ATK_NOW, 0,          230, n_bell
n_pulse12 db 'PULSE 12%',0
n_pulse25 db 'PULSE 25%',0
n_square  db 'SQUARE',0
n_tri     db 'TRIANGLE BASS',0
n_noise   db 'NOISE DRUM',0
n_epiano  db 'FM ELECTRIC PIANO',0
n_organ   db 'DRAWBAR ORGAN',0
n_pluck   db 'PLUCKED STRING',0
n_strings db 'STRING PAD',0
n_bell    db 'FM BELL',0

organ_bars db 1,16, 2,12, 3,8, 4,6, 6,4, 8,3, 0

; --- keyboard rows as scancodes (set 1), 0-terminated: Z row, A row, Q row
row_keys    db 0x2C,0x2D,0x2E,0x2F,0x30,0x31,0x32,0
            db 0x1E,0x1F,0x20,0x21,0x22,0x23,0x24,0x25,0x26,0
            db 0x10,0x11,0x12,0x13,0x14,0x15,0x16,0x17,0x18,0x19,0
row_keys_ui db 0x10,0x11,0x12,0x13,0x14,0x15,0x16,0x17,0x18,0x19,0
            db 0x1E,0x1F,0x20,0x21,0x22,0x23,0x24,0x25,0x26,0
            db 0x2C,0x2D,0x2E,0x2F,0x30,0x31,0x32,0

; tracker layout: semitones from C, 0x80 = unused. 16 entries per row.
tracker_map db 0,2,4,5,7,9,11,          0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80   ; Z X C V B N M
            db 0x80,1,3,0x80,6,8,10,0x80,13, 0x80,0x80,0x80,0x80,0x80,0x80,0x80     ; A S D F G H J K L
            db 12,14,16,17,19,21,23,24,26,28, 0x80,0x80,0x80,0x80,0x80,0x80         ; Q W E R T Y U I O P

; scales: length, degrees (16 bytes each)
NSCALES = 6
scales  db 7, 0,2,4,5,7,9,11,       0,0,0,0,0,0,0,0
        db 7, 0,2,3,5,7,8,10,       0,0,0,0,0,0,0,0
        db 5, 0,2,4,7,9,            0,0,0,0,0,0,0,0,0,0
        db 5, 0,3,5,7,10,           0,0,0,0,0,0,0,0,0,0
        db 6, 0,3,5,6,7,10,         0,0,0,0,0,0,0,0,0
        db 7, 0,2,3,5,7,9,10,       0,0,0,0,0,0,0,0
scale_names dq sc_major, sc_minor, sc_pmaj, sc_pmin, sc_blues, sc_dorian
sc_major  db 'MAJOR',0
sc_minor  db 'MINOR',0
sc_pmaj   db 'MAJOR PENTATONIC',0
sc_pmin   db 'MINOR PENTATONIC',0
sc_blues  db 'BLUES',0
sc_dorian db 'DORIAN',0
layout_names dq ly_tracker, ly_scale, ly_iso
ly_tracker db 'PIANO (Z-M + S D G H J, Q-P UPPER)',0
ly_scale   db 'SCALE ROWS (NO WRONG NOTES)',0
ly_iso     db 'ISOMORPHIC (+1 RIGHT, +4 UP)',0

vis_table dq pat_scope, pat_bars, pat_mirror, pat_waterfall, pat_radial
          dq pat_sunburst, pat_lissajous, pat_tuner, pat_fire, pat_rings
vis_names dq vn1, vn2, vn3, vn4, vn5, vn6, vn7, vn8, vn9, vn10
vn1  db 'OSCILLOSCOPE',0
vn2  db 'SPECTRUM BARS',0
vn3  db 'MIRROR BARS',0
vn4  db 'WATERFALL',0
vn5  db 'RADIAL SCOPE',0
vn6  db 'SUNBURST',0
vn7  db 'LISSAJOUS',0
vn8  db 'TUNER + VU',0
vn9  db 'FIRE',0
vn10 db 'SHOCKWAVE RINGS',0

; scancode -> letter (for key labels)
scancode_letter:
        db 16 dup 0
        db 'QWERTYUIOP',0,0,0,0
        db 'ASDFGHJKL',0,0,0,0,0
        db 'ZXCVBNM',0
        db 80 dup 0
note_letters db 'C-C#D-D#E-F-F#G-G#A-A#B-'
hexdigits    db '0123456789ABCDEF'

s_title_synth db 'C720 SYNTH',0
s_title_vis   db 'VISUALIZER',0
s_title_md    db 'MILKDROP',0
s_help_md     db '1-0 PRESET  LEFT/RIGHT ALL 12  ENTER AUTO-CYCLE  TAB SOURCE  UP/DOWN SENSITIVITY  LETTERS PLAY',0
s_md_auto     db 'AUTO-CYCLE',0
s_md_manual   db 'HOLD',0
s_modes       db 'F1 SYNTH  F2 VISUALIZER  F3 MILKDROP',0
s_help_synth  db 'LETTERS PLAY  1-0 INSTRUMENT  TAB LAYOUT  LEFT/RIGHT OCTAVE  UP/DOWN SCALE  SPACE SUSTAIN  - = VOLUME  ESC REBOOT',0
s_help_vis    db '1-0 PATTERN  LEFT/RIGHT NEXT  TAB SOURCE  UP/DOWN SENSITIVITY  LETTERS PLAY',0
s_instr       db 'INSTRUMENT ',0
s_instr_hdr   db 'INSTRUMENTS (NUMBER KEYS)',0
s_8bit        db '  8-BIT',0
s_16bit       db '  16-BIT',0
s_layout      db 'LAYOUT ',0
s_octave      db '   OCTAVE ',0
s_scale       db '   SCALE ',0
s_sustain     db '   SUSTAIN ',0
s_on          db 'ON',0
s_off         db 'OFF',0
s_vol         db '   VOLUME ',0
s_scope       db 'OUTPUT',0
s_audio       db 'AUDIO ',0
s_ctrl        db '   CONTROLLER ',0
s_codec       db '   CODEC ',0
s_outs        db '   PIN->DAC ',0
s_arrow       db '->',0
s_mic         db 'MIC PIN->ADC ',0
s_none        db 'NOT FOUND',0
s_builtin     db ' (BUILT-IN)',0
s_jack        db ' (JACK)',0
s_lpib        db '   DMA POS OUT/IN ',0
s_slash       db '/',0
s_underruns   db '   UNDERRUNS ',0
s_timeouts    db '   CMD TIMEOUTS ',0
s_fps         db '   FPS ',0
s_lbr         db '[',0
s_rbr         db '] ',0
s_src         db 'SOURCE ',0
s_src_mic     db 'MIC',0
s_src_mix     db 'MIC + SYNTH',0
s_src_synth   db 'SYNTH',0
s_src_nomic   db 'MIC (NONE FOUND) - SYNTH',0
s_sens        db '   SENS ',0
s_miclvl      db '   MIC LEVEL ',0
s_nonote      db '--',0
s_hda_none    db 'NO HDA CONTROLLER FOUND',0
s_hda_ok      db 'OK',0
s_hda_nobar   db 'HDA BAR NOT ASSIGNED',0
s_hda_reset   db 'HDA RESET FAILED',0
s_hda_nocodec db 'NO ANALOG CODEC FOUND',0
s_hda_nopath  db 'NO PIN->DAC PATH FOUND',0

; --- state with initial values ---
octave      dd 3
layout      dd 0
scale_idx   dd 0
cur_instr   dd 5
master_vol  dd 384
ui_mode     dd 0
ui_last_mode dd -1
vis_pattern dd 1
vis_last    dd -1
vis_src     dd 0
md_auto     db 1
vis_gain_sh dd 2
agc_peak    dd 1000
