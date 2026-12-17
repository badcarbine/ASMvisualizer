; ---------------------------------------------------------------------------
; defs.inc - constants shared by all modules
; ---------------------------------------------------------------------------

; --- UEFI table offsets (x86-64) ---
ST_CONOUT          = 64
ST_BOOTSERVICES    = 96
BS_ALLOCATEPAGES   = 40
BS_GETMEMORYMAP    = 56
BS_EXITBOOTSERVICES= 232
BS_STALL           = 248
BS_SETWATCHDOG     = 256
BS_LOCATEPROTOCOL  = 320
CONOUT_OUTPUTSTRING= 8
GOP_MODE           = 24     ; GOP->Mode
GOPM_INFO          = 8      ; Mode->Info
GOPM_FBBASE        = 24     ; Mode->FrameBufferBase
GOPI_HRES          = 4
GOPI_VRES          = 8
GOPI_PIXFMT        = 12
GOPI_PPSL          = 32     ; PixelsPerScanLine

; --- audio ---
SAMPLE_RATE  = 48000
AUD_FRAMES   = 8192                 ; DMA ring size in stereo frames (~170 ms)
AUD_BYTES    = AUD_FRAMES*4
AUD_LEAD     = 2048                 ; how far ahead of the hardware we render (~43 ms)
NVOICES      = 8
KS_LEN_MAX   = 2047                 ; Karplus-Strong delay line (int16 samples)
SCOPE_LEN    = 4096                 ; scope ring (power of two)

; HDA DMA region layout (one 64 KiB block below 4 GiB)
DMA_PAGES    = 384                ; 64 KiB audio + MilkDrop frames
DMA_CORB     = 0x0000               ; 256 x 4 bytes
DMA_RIRB     = 0x0400               ; 256 x 8 bytes
DMA_BDL_OUT  = 0x0C00               ; 2 x 16 bytes, 128-byte aligned
DMA_BDL_IN   = 0x0D00
DMA_OUTBUF   = 0x1000               ; AUD_BYTES (32 KiB)
DMA_INBUF    = 0x9000               ; reserved for the mic step

; --- voice struct ---
V_STATE  = 0        ; 0 free, 1 held, 2 held by sustain pedal, 3 releasing
V_KEY    = 4        ; scancode that started it
V_NOTE   = 8
V_INSTR  = 12       ; pointer low dword not used; instrument index
V_PH1    = 16
V_INC1   = 20
V_PH2    = 24
V_INC2   = 28
V_PH3    = 32
V_INC3   = 36
V_ENV    = 40       ; amplitude envelope, Q24 (1<<24 = full)
V_ENV2   = 44       ; modulator envelope (FM)
V_ENV3   = 48
V_LP     = 52       ; filter state
V_LFSR   = 56
V_KSPOS  = 60
V_KSLEN  = 64
V_STAMP  = 68       ; note-on order, for voice stealing
V_ATKDONE= 72
V_IPTR   = 80       ; qword pointer to instrument record
V_KSBUF  = 88       ; qword pointer to this voice's Karplus-Strong buffer
V_SIZE   = 128

; --- instrument record ---
I_WAVE   = 0        ; byte, see WAVE_*
I_8BIT   = 1        ; byte, 1 = crunchy 8-bit output
I_DECSH  = 2        ; byte, decay shift while held (0 = sustain)
I_RELSH  = 3        ; byte, release shift
I_ATK    = 4        ; dword, envelope increment per sample (Q24)
I_PARAM  = 8        ; dword, wave specific (pulse duty)
I_GAIN   = 12       ; dword, 0..256
I_NAME   = 16       ; qword, pointer to zero-terminated name
I_SIZE   = 32

WAVE_PULSE = 0
WAVE_TRI4  = 1
WAVE_NOISE = 2
WAVE_EPIANO= 3
WAVE_ORGAN = 4
WAVE_PLUCK = 5
WAVE_STRING= 6
WAVE_BELL  = 7

ENV_FULL = 1 shl 24

; --- colors (0x00RRGGBB, converted at init if the panel is RGB order) ---
C_BG     = 0
C_PANEL  = 1
C_TEXT   = 2
C_DIM    = 3
C_ACCENT = 4
C_KEY    = 5
C_KEYLIT = 6
C_SCOPE  = 7
C_WARN   = 8
C_GOOD   = 9
C_KEYOFF = 10
C_GRID   = 11
