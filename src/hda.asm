; ---------------------------------------------------------------------------
; hda.asm - Intel High Definition Audio, output only (mic comes next)
;
; 1. scan PCI bus 0 for class 04/03 controllers (the C720 has two: the PCH
;    one at 00:1b.0 with the Realtek ALC283, and a display-audio one at
;    00:03.0 that only has the HDMI codec)
; 2. reset the controller, set up CORB/RIRB command rings
; 3. pick the first non-Intel codec (Intel codecs are HDMI), find its audio
;    function group, walk the widget graph from every analog output pin
;    (speaker / headphone / line out) back to a DAC and unmute the path
; 4. audio_start runs output stream 1 over a 2-entry BDL ring buffer
; ---------------------------------------------------------------------------

; controller registers
GCAP     = 0x00
GCTL     = 0x08
STATESTS = 0x0E
INTCTL   = 0x20
CORBLBASE= 0x40
CORBUBASE= 0x44
CORBWP   = 0x48
CORBRP   = 0x4A
CORBCTL  = 0x4C
CORBSIZE = 0x4E
RIRBLBASE= 0x50
RIRBUBASE= 0x54
RIRBWP   = 0x58
RINTCNT  = 0x5A
RIRBCTL  = 0x5C
RIRBSIZE = 0x5E
RIRBSTS  = 0x5D
; stream descriptor registers (relative to the stream's base)
SD_CTL   = 0x00
SD_STS   = 0x03
SD_LPIB  = 0x04
SD_CBL   = 0x08
SD_LVI   = 0x0C
SD_FMT   = 0x12
SD_BDPL  = 0x18
SD_BDPU  = 0x1C

FMT_48K_16_STEREO = 0x0011
OUT_STREAM_TAG    = 1

; ---- PCI config space via ports 0xCF8/0xCFC ----
; edi = bus/dev/fn/reg address (without the enable bit)
pci_read:
        mov     eax, edi
        or      eax, 0x80000000
        mov     dx, 0xCF8
        out     dx, eax
        mov     dx, 0xCFC
        in      eax, dx
        ret
; edi = address, esi = value
pci_write:
        mov     eax, edi
        or      eax, 0x80000000
        mov     dx, 0xCF8
        out     dx, eax
        mov     dx, 0xCFC
        mov     eax, esi
        out     dx, eax
        ret

hda_init:
        push    rbx
        push    r12
        lea     rax, [s_hda_none]
        mov     [hda_msg], rax
        ; scan bus 0
        xor     ebx, ebx                     ; dev<<11 | fn<<8
.scan:  mov     edi, ebx
        call    pci_read
        cmp     ax, 0xFFFF
        je      .nextfn
        lea     edi, [ebx+8]
        call    pci_read
        shr     eax, 16
        cmp     eax, 0x0403                  ; multimedia / HD audio
        jne     .nextfn
        mov     ecx, [hda_nctl]
        cmp     ecx, 4
        jae     .nextfn
        lea     rdx, [hda_ctl_list]
        mov     [rdx+rcx*4], ebx
        inc     dword [hda_nctl]
.nextfn:
        add     ebx, 0x100
        cmp     ebx, 0x10000                 ; 32 devices * 8 functions
        jb      .scan

        xor     r12d, r12d
.try:   cmp     r12d, [hda_nctl]
        jae     .out
        lea     rdx, [hda_ctl_list]
        mov     edi, [rdx+r12*4]
        call    hda_try
        test    eax, eax
        jnz     .out
        inc     r12d
        jmp     .try
.out:   pop     r12
        pop     rbx
        ret

; edi = pci bdf ; eax = 1 if a usable codec with an output path was set up
hda_try:
        push    rbx
        push    r12
        push    r13
        mov     ebx, edi
        mov     [hda_bdf], ebx
        call    pci_read
        mov     [hda_pciid], eax
        ; memory space + bus master, legacy INTx off
        lea     edi, [ebx+4]
        call    pci_read
        or      eax, 0x406
        mov     esi, eax
        lea     edi, [ebx+4]
        call    pci_write
        ; Intel: traffic class select TC0 (what Linux does)
        cmp     word [hda_pciid], 0x8086
        jne     .bar
        lea     edi, [ebx+0x44]
        call    pci_read
        and     eax, not 7
        mov     esi, eax
        lea     edi, [ebx+0x44]
        call    pci_write
        ; Intel PCH: force snooped DMA (DEVC bit 11 "no snoop" off), as Linux
        ; does. Without it the controller reads RAM behind the CPU cache:
        ; silent speakers and a mic that seems to deliver nothing.
        lea     edi, [ebx+0x78]
        call    pci_read
        and     eax, not 0x800
        mov     esi, eax
        lea     edi, [ebx+0x78]
        call    pci_write
.bar:   lea     edi, [ebx+0x10]
        call    pci_read
        mov     r12d, eax
        and     r12d, 0xFFFFFFF0
        xor     r13d, r13d
        and     eax, 6
        cmp     eax, 4                       ; 64-bit BAR
        jne     @f
        lea     edi, [ebx+0x14]
        call    pci_read
        mov     r13d, eax
@@:     shl     r13, 32
        or      r12, r13
        jz      .fail_nobar
        mov     [hda_bar], r12
        mov     rbx, r12

        ; --- stop DMA engines, reset the link ---
        mov     byte [rbx+CORBCTL], 0
        mov     byte [rbx+RIRBCTL], 0
        mov     edi, 1000
        call    delay_us
        mov     dword [rbx+INTCTL], 0
        mov     word [rbx+STATESTS], 0x7FFF
        and     dword [rbx+GCTL], not 1
        mov     r12d, 100
.rst0:  test    dword [rbx+GCTL], 1
        jz      .rst0ok
        mov     edi, 1000
        call    delay_us
        dec     r12d
        jnz     .rst0
.rst0ok:
        mov     edi, 1000
        call    delay_us
        or      dword [rbx+GCTL], 1
        mov     r12d, 100
.rst1:  test    dword [rbx+GCTL], 1
        jnz     .rst1ok
        mov     edi, 1000
        call    delay_us
        dec     r12d
        jnz     .rst1
        jmp     .fail_reset
.rst1ok:
        ; codecs announce themselves within ~521 us; give them up to 100 ms
        mov     r12d, 100
.wcod:  mov     edi, 1000
        call    delay_us
        movzx   eax, word [rbx+STATESTS]
        and     eax, 0x7FFF
        jnz     .gotcod
        dec     r12d
        jnz     .wcod
        jmp     .fail_nocodec
.gotcod:
        mov     edi, 2000                    ; let the others finish too
        call    delay_us
        movzx   eax, word [rbx+STATESTS]
        and     eax, 0x7FFF
        mov     [hda_codecmask], eax
        movzx   eax, word [rbx+GCAP]
        mov     [hda_gcap], eax
        call    hda_rings_init

        ; --- choose a codec: first one that is not an Intel HDMI codec ---
        xor     r12d, r12d
.cod:   cmp     r12d, 15
        jae     .fail_nocodec
        bt      dword [hda_codecmask], r12d
        jnc     .codnext
        mov     [hda_cad], r12d
        xor     edi, edi
        xor     esi, esi
        call    hda_param                    ; vendor id
        mov     [hda_codec_vid], eax
        cmp     eax, 0xFFFFFFFF
        je      .codnext
        shr     eax, 16
        cmp     eax, 0x8086
        je      .codnext
        call    hda_codec_setup
        test    eax, eax
        jnz     .ok
.codnext:
        inc     r12d
        jmp     .cod

.ok:    lea     rax, [s_hda_ok]
        mov     [hda_msg], rax
        mov     byte [hda_ok], 1
        mov     eax, 1
        jmp     .ret
.fail_nobar:
        lea     rax, [s_hda_nobar]
        jmp     .fail
.fail_reset:
        lea     rax, [s_hda_reset]
        jmp     .fail
.fail_nocodec:
        lea     rax, [s_hda_nocodec]
        cmp     byte [hda_nopath], 0
        je      .fail
        lea     rax, [s_hda_nopath]
.fail:  mov     [hda_msg], rax
        ; leave this controller quiet: its rings share our DMA buffers
        mov     rbx, [hda_bar]
        test    rbx, rbx
        jz      @f
        mov     byte [rbx+CORBCTL], 0
        mov     byte [rbx+RIRBCTL], 0
        mov     edi, 1000
        call    delay_us
@@:     mov     qword [hda_bar], 0
        mov     dword [n_outs], 0
        xor     eax, eax
.ret:   pop     r13
        pop     r12
        pop     rbx
        ret

; CORB (commands out) and RIRB (responses in) ring buffers
hda_rings_init:
        mov     rbx, [hda_bar]
        ; ring sizes: prefer 256 entries, else 16, else 2
        mov     al, [rbx+CORBSIZE]
        call    .pick
        mov     [rbx+CORBSIZE], al
        mov     [corb_mask], ecx
        mov     al, [rbx+RIRBSIZE]
        call    .pick
        mov     [rbx+RIRBSIZE], al
        mov     [rirb_mask], ecx

        mov     eax, dword [dma_base]
        add     eax, DMA_CORB
        mov     [rbx+CORBLBASE], eax
        mov     dword [rbx+CORBUBASE], 0
        mov     word [rbx+CORBRP], 0x8000    ; reset read pointer
        mov     r12d, 50
.rp1:   test    word [rbx+CORBRP], 0x8000
        jnz     .rp1ok
        mov     edi, 100
        call    delay_us
        dec     r12d
        jnz     .rp1
.rp1ok: mov     word [rbx+CORBRP], 0
        mov     r12d, 50
.rp0:   test    word [rbx+CORBRP], 0x8000
        jz      .rp0ok
        mov     edi, 100
        call    delay_us
        dec     r12d
        jnz     .rp0
.rp0ok: mov     word [rbx+CORBWP], 0
        mov     dword [corb_wp], 0

        mov     eax, dword [dma_base]
        add     eax, DMA_RIRB
        mov     [rbx+RIRBLBASE], eax
        mov     dword [rbx+RIRBUBASE], 0
        mov     word [rbx+RIRBWP], 0x8000    ; reset write pointer
        mov     word [rbx+RINTCNT], 1
        mov     dword [rirb_rp], 0
        ; DMA on + response-interrupt status (needed so the RINTCNT counter
        ; re-arms when we ack; the CPU never sees an interrupt: INTCTL is 0)
        mov     byte [rbx+RIRBCTL], 3
        wbinvd                               ; rings start out clean in RAM
        mov     byte [rbx+CORBCTL], 2
        mov     edi, 1000
        call    delay_us
        ret
.pick:  ; al = SIZE register (caps in bits 6:4) -> al = select value, ecx = mask
        test    al, 0x40
        jz      @f
        mov     al, 2
        mov     ecx, 255
        ret
@@:     test    al, 0x20
        jz      @f
        mov     al, 1
        mov     ecx, 15
        ret
@@:     xor     eax, eax
        mov     ecx, 1
        ret

; edi = full 32-bit verb ; eax = response (0xFFFFFFFF on timeout)
hda_cmd:
        push    rbx
        push    r12
        mov     rbx, [hda_bar]
        mov     eax, [corb_wp]
        inc     eax
        and     eax, [corb_mask]
        mov     [corb_wp], eax
        mov     edx, dword [dma_base]
        mov     [rdx+DMA_CORB+rax*4], edi
        clflush [rdx+DMA_CORB+rax*4]         ; make it visible to the controller
        mfence
        mov     [rbx+CORBWP], ax
        ; wait for the response (20 ms timeout)
        call    read_tsc
        mov     r12, [tsc_per_ms]
        imul    r12, 20
        add     r12, rax
.w:     movzx   eax, word [rbx+RIRBWP]
        and     eax, [rirb_mask]
        cmp     eax, [rirb_rp]
        jne     .got
        pause
        call    read_tsc
        cmp     rax, r12
        jb      .w
        inc     dword [hda_timeouts]
        mov     eax, 0xFFFFFFFF
        jmp     .ret
.got:   mov     eax, [rirb_rp]
        inc     eax
        and     eax, [rirb_mask]
        mov     [rirb_rp], eax
        mov     edx, dword [dma_base]
        clflush [rdx+DMA_RIRB+rax*8]         ; drop any stale cached copy
        mfence
        mov     eax, [rdx+DMA_RIRB+rax*8]
        ; acknowledge: controllers stop fetching commands once RINTCNT
        ; responses arrived until the status bit is cleared
        mov     byte [rbx+RIRBSTS], 5
.ret:   pop     r12
        pop     rbx
        ret

; edi = nid, esi = verb+payload (20 bits: 12-bit verb<<8 | 8-bit payload,
; or 4-bit verb<<16 | 16-bit payload) ; eax = response
hda_verb:
        mov     eax, [hda_cad]
        shl     eax, 28
        and     edi, 0xFF
        shl     edi, 20
        or      edi, eax
        and     esi, 0xFFFFF
        or      edi, esi
        jmp     hda_cmd

; edi = nid, esi = parameter id
hda_param:
        or      esi, 0xF0000
        jmp     hda_verb

; edi = nid, esi = 16-bit amp payload
hda_amp:
        or      esi, 0x30000
        jmp     hda_verb

; edi = nid, esi = 1 for output amp, 0 for input amp ; eax = 0 dB gain step
amp_zero_db:
        push    rbx
        mov     ebx, edi
        mov     eax, 0x0D
        test    esi, esi
        jz      @f
        mov     eax, 0x12
@@:     push    rax
        mov     esi, eax
        call    hda_param
        pop     rsi
        test    eax, eax
        jnz     @f
        cmp     eax, 0xFFFFFFFF
        mov     edi, [hda_afg]               ; widget defers to AFG defaults
        call    hda_param
@@:     cmp     eax, 0xFFFFFFFF
        jne     @f
        xor     eax, eax
@@:     and     eax, 0x7F                    ; offset field = 0 dB step
        pop     rbx
        ret

; returns eax = 1 if at least one output path was configured
hda_codec_setup:
        push    rbx
        push    r12
        push    r13
        push    r14
        ; find the audio function group under the root node
        xor     edi, edi
        mov     esi, 4
        call    hda_param
        mov     r12d, eax
        shr     r12d, 16
        and     r12d, 0xFF                   ; first fg nid
        mov     r13d, eax
        and     r13d, 0xFF                   ; count
        jz      .none
.fg:    mov     edi, r12d
        mov     esi, 5
        call    hda_param
        and     eax, 0xFF
        cmp     eax, 1
        je      .afg
        inc     r12d
        dec     r13d
        jnz     .fg
        jmp     .none
.afg:   mov     [hda_afg], r12d
        mov     edi, r12d
        mov     esi, 0x70500                 ; power state D0
        call    hda_verb
        mov     edi, 10000
        call    delay_us
        mov     edi, [hda_afg]
        mov     esi, 4
        call    hda_param
        mov     r12d, eax
        shr     r12d, 16
        and     r12d, 0xFF
        mov     [w_first], r12d
        and     eax, 0xFF
        add     eax, r12d
        mov     [w_end], eax
        ; cache widget capabilities
        mov     ebx, r12d
.caps:  cmp     ebx, [w_end]
        jae     .capsdone
        mov     edi, ebx
        mov     esi, 9
        call    hda_param
        lea     rdx, [wcaps]
        mov     [rdx+rbx*4], eax
        inc     ebx
        jmp     .caps
.capsdone:
        ; every output-capable, physically connected analog pin
        mov     ebx, [w_first]
.pins:  cmp     ebx, [w_end]
        jae     .pinsdone
        lea     rdx, [wcaps]
        mov     eax, [rdx+rbx*4]
        shr     eax, 20
        and     eax, 15
        cmp     eax, 4
        jne     .pnext
        mov     edi, ebx
        mov     esi, 0x0C                    ; pin caps
        call    hda_param
        test    eax, 0x10
        jz      .pnext
        mov     r14d, eax
        mov     edi, ebx
        mov     esi, 0xF1C00                 ; config default
        call    hda_verb
        mov     ecx, eax
        shr     ecx, 30
        cmp     ecx, 1                       ; "no physical connection"
        je      .pnext
        shr     eax, 20
        and     eax, 15
        cmp     eax, 2                       ; 0 line out, 1 speaker, 2 headphone
        ja      .pnext
        mov     r13d, eax
        mov     edi, ebx
        xor     esi, esi
        call    find_dac
        test    eax, eax
        jz      .pnopath
        mov     edi, eax                     ; dac
        mov     esi, r13d                    ; device type
        mov     edx, r14d                    ; pin caps
        call    configure_path
        jmp     .pnext
.pnopath:
        mov     byte [hda_nopath], 1
.pnext: inc     ebx
        jmp     .pins
.pinsdone:
        call    hda_codec_quirks
        call    hda_mic_setup
        xor     eax, eax
        cmp     dword [n_outs], 0
        setne   al
        jmp     .ret
.none:  xor     eax, eax
.ret:   pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; edi = nid, esi = index ; eax = connected nid (0 if none)
conn_entry:
        push    rbx
        push    r12
        mov     ebx, edi
        mov     r12d, esi
        mov     esi, 0x0E
        call    hda_param
        test    eax, 0x80
        jnz     .long
        mov     esi, r12d
        and     esi, not 3
        or      esi, 0xF0200
        mov     edi, ebx
        call    hda_verb
        mov     ecx, r12d
        and     ecx, 3
        shl     ecx, 3
        shr     eax, cl
        and     eax, 0x7F
        jmp     .ret
.long:  mov     esi, r12d
        and     esi, not 1
        or      esi, 0xF0200
        mov     edi, ebx
        call    hda_verb
        mov     ecx, r12d
        and     ecx, 1
        shl     ecx, 4
        shr     eax, cl
        and     eax, 0x7FFF
.ret:   pop     r12
        pop     rbx
        ret

; edi = nid, esi = depth ; eax = DAC nid reachable from nid (0 if none)
; fills path_nid/path_idx[0..depth-1] and path_len
find_dac:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        mov     ebx, edi
        mov     r12d, esi
        cmp     ebx, 255
        ja      .no
        lea     rdx, [wcaps]
        mov     eax, [rdx+rbx*4]
        mov     ecx, eax
        shr     ecx, 20
        and     ecx, 15
        test    ecx, ecx                     ; audio output converter
        jnz     .notdac
        test    eax, 0x200                   ; digital (S/PDIF) converter: skip
        jnz     .no
        mov     [path_len], r12d
        mov     eax, ebx
        jmp     .ret
.notdac:
        cmp     r12d, 5
        jae     .no
        cmp     ecx, 4
        jne     @f
        test    r12d, r12d                   ; pins only at the start
        jnz     .no
        jmp     .walk
@@:     cmp     ecx, 2                       ; mixer
        je      .walk
        cmp     ecx, 3                       ; selector
        jne     .no
.walk:  mov     edi, ebx
        mov     esi, 0x0E
        call    hda_param
        and     eax, 0x7F
        mov     r13d, eax                    ; connection count
        xor     r14d, r14d
.conn:  cmp     r14d, r13d
        jae     .no
        mov     edi, ebx
        mov     esi, r14d
        call    conn_entry
        test    eax, eax
        jz      .cnext
        mov     r15d, eax
        lea     rdx, [path_nid]
        mov     [rdx+r12*4], ebx
        lea     rdx, [path_idx]
        mov     [rdx+r12*4], r14d
        mov     edi, r15d
        lea     esi, [r12d+1]
        call    find_dac
        test    eax, eax
        jnz     .ret
.cnext: inc     r14d
        jmp     .conn
.no:    xor     eax, eax
.ret:   pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; edi = dac nid, esi = pin device type, edx = pin caps
; powers up and unmutes path_nid[0..path_len-1] -> dac, starts the DAC on our stream
configure_path:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        push    rbp
        mov     r13d, edi                    ; dac
        mov     r14d, esi                    ; device type
        mov     r15d, edx                    ; pin caps
        ; record for the status line
        mov     ecx, [n_outs]
        cmp     ecx, 4
        jae     @f
        lea     rax, [out_pin]
        lea     rdx, [path_nid]
        mov     edx, [rdx]
        mov     [rax+rcx*4], edx
        lea     rax, [out_dac]
        mov     [rax+rcx*4], r13d
        lea     rax, [out_dev]
        mov     [rax+rcx*4], r14d
        inc     dword [n_outs]
@@:
        xor     r12d, r12d                   ; k
.node:  cmp     r12d, [path_len]
        jae     .dac
        lea     rdx, [path_nid]
        mov     ebx, [rdx+r12*4]
        lea     rdx, [path_idx]
        mov     ebp, [rdx+r12*4]
        mov     edi, ebx
        mov     esi, 0x70500                 ; D0
        call    hda_verb
        lea     rdx, [wcaps]
        mov     eax, [rdx+rbx*4]
        shr     eax, 20
        and     eax, 15
        cmp     eax, 2
        jne     .notmix
        ; mixer: mute every input, then open the one on our path
        lea     rdx, [wcaps]
        test    dword [rdx+rbx*4], 2
        jz      .amps
        mov     edi, ebx
        mov     esi, 0x0E
        call    hda_param
        and     eax, 0x7F
        mov     [tmp_n], eax
        xor     ecx, ecx
.mute:  cmp     ecx, [tmp_n]
        jae     .open
        push    rcx
        mov     esi, ecx
        shl     esi, 8
        or      esi, 0x7080                  ; input amp, L+R, mute
        mov     edi, ebx
        call    hda_amp
        pop     rcx
        inc     ecx
        jmp     .mute
.notmix:
        ; pin / selector: choose the connection
        mov     edi, ebx
        mov     esi, 0x0E
        call    hda_param
        and     eax, 0x7F
        cmp     eax, 1
        jbe     .inamp
        mov     esi, ebp
        or      esi, 0x70100
        mov     edi, ebx
        call    hda_verb
.inamp: lea     rdx, [wcaps]
        test    dword [rdx+rbx*4], 2
        jz      .amps
.open:  mov     edi, ebx
        xor     esi, esi
        call    amp_zero_db
        mov     esi, ebp
        shl     esi, 8
        or      esi, eax
        or      esi, 0x7000                  ; input amp, L+R, unmuted, 0 dB
        mov     edi, ebx
        call    hda_amp
.amps:  lea     rdx, [wcaps]
        test    dword [rdx+rbx*4], 4
        jz      .pinctl
        mov     edi, ebx
        mov     esi, 1
        call    amp_zero_db
        mov     esi, eax
        or      esi, 0xB000                  ; output amp, L+R, unmuted, 0 dB
        mov     edi, ebx
        call    hda_amp
.pinctl:
        test    r12d, r12d
        jnz     .nnext
        mov     esi, 0x40                    ; output enable
        cmp     r14d, 2
        jne     @f
        or      esi, 0x80                    ; headphone amp
@@:     or      esi, 0x70700
        mov     edi, ebx
        call    hda_verb
        test    r15d, 0x10000                ; EAPD capable: switch the external amp on
        jz      .nnext
        mov     edi, ebx
        mov     esi, 0x70C02
        call    hda_verb
.nnext: inc     r12d
        jmp     .node

.dac:   mov     edi, r13d
        mov     esi, 0x70500
        call    hda_verb
        mov     edi, r13d
        mov     esi, 0x20000 or FMT_48K_16_STEREO
        call    hda_verb
        mov     edi, r13d
        mov     esi, 0x70600 or (OUT_STREAM_TAG shl 4)   ; stream 1, channel 0
        call    hda_verb
        lea     rdx, [wcaps]
        test    dword [rdx+r13*4], 4
        jz      .done
        mov     edi, r13d
        mov     esi, 1
        call    amp_zero_db
        mov     esi, eax
        or      esi, 0xB000
        mov     edi, r13d
        call    hda_amp
.done:  pop     rbp
        pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; ---------------------------------------------------------------------------
; output stream
; ---------------------------------------------------------------------------
audio_start:
        call    read_tsc
        mov     [aud_tsc], rax
        cmp     byte [hda_ok], 0
        je      .ret
        push    rbx
        push    r12
        mov     rbx, [hda_bar]
        mov     eax, [hda_gcap]
        shr     eax, 8
        and     eax, 15                      ; number of input streams
        shl     eax, 5
        lea     rbx, [rbx+rax+0x80]          ; first output stream descriptor
        mov     [hda_sd], rbx
        mov     byte [rbx+SD_CTL], 0
        mov     edi, 1000
        call    delay_us
        mov     byte [rbx+SD_CTL], 1         ; stream reset
        mov     r12d, 100
.r1:    test    byte [rbx+SD_CTL], 1
        jnz     .r1ok
        mov     edi, 100
        call    delay_us
        dec     r12d
        jnz     .r1
.r1ok:  mov     byte [rbx+SD_CTL], 0
        mov     r12d, 100
.r0:    test    byte [rbx+SD_CTL], 1
        jz      .r0ok
        mov     edi, 100
        call    delay_us
        dec     r12d
        jnz     .r0
.r0ok:
        ; 2-entry buffer descriptor list covering the ring
        mov     edx, dword [dma_base]
        lea     rdi, [rdx+DMA_BDL_OUT]
        lea     eax, [edx+DMA_OUTBUF]
        mov     [rdi], rax
        mov     dword [rdi+8], AUD_BYTES/2
        mov     dword [rdi+12], 0
        add     eax, AUD_BYTES/2
        mov     [rdi+16], rax
        mov     dword [rdi+24], AUD_BYTES/2
        mov     dword [rdi+28], 0
        mov     dword [rbx+SD_CBL], AUD_BYTES
        mov     word [rbx+SD_LVI], 1
        mov     word [rbx+SD_FMT], FMT_48K_16_STEREO
        lea     eax, [edx+DMA_BDL_OUT]
        mov     [rbx+SD_BDPL], eax
        mov     dword [rbx+SD_BDPU], 0
        mov     byte [rbx+SD_CTL+2], OUT_STREAM_TAG shl 4
        mov     byte [rbx+SD_STS], 0x1C
        mov     dword [aud_wpos], 0
        wbinvd                               ; BDL + silent buffer reach RAM
        mov     byte [rbx+SD_CTL], 2         ; RUN
        pop     r12
        pop     rbx
        call    mic_start
.ret:   ret

; keep the ring AUD_LEAD frames ahead of the hardware read position
audio_pump:
        push    rbx
        push    r12
        cmp     byte [hda_ok], 0
        je      .notimer
        call    mic_pump
        mov     rbx, [hda_sd]
        mov     eax, [rbx+SD_LPIB]
        cmp     eax, AUD_BYTES
        jae     .ret
        and     eax, not 3
        mov     [aud_lpib], eax
        mov     ecx, [aud_wpos]
        sub     ecx, eax
        and     ecx, AUD_BYTES-1             ; bytes already queued ahead
        cmp     ecx, AUD_BYTES/2
        jb      @f
        mov     [aud_wpos], eax              ; underrun: jump ahead of the hardware
        inc     dword [aud_underruns]
        xor     ecx, ecx
@@:     mov     r12d, AUD_LEAD*4
        sub     r12d, ecx
        jle     .ret
.chunk: mov     eax, AUD_BYTES
        sub     eax, [aud_wpos]
        cmp     eax, r12d
        jbe     @f
        mov     eax, r12d
@@:     mov     ebx, eax                     ; bytes this chunk
        mov     edi, dword [dma_base]
        add     edi, DMA_OUTBUF
        add     edi, [aud_wpos]
        mov     esi, ebx
        shr     esi, 2
        push    rdi
        call    render_frames
        pop     rdi
        mov     esi, ebx
        call    flush_range                  ; push the samples out to RAM
        mov     eax, [aud_wpos]
        add     eax, ebx
        and     eax, AUD_BYTES-1
        mov     [aud_wpos], eax
        sub     r12d, ebx
        jg      .chunk
        jmp     .ret
.notimer:
        ; no audio hardware: still run the synth in real time so the scope works
        call    read_tsc
        mov     rbx, rax
        sub     rax, [aud_tsc]
        imul    rax, 48
        xor     edx, edx
        div     qword [tsc_per_ms]
        test    eax, eax
        jz      .ret
        cmp     eax, 4096
        jbe     @f
        mov     eax, 4096
        mov     [aud_tsc], rbx
        jmp     .render
@@:     mov     r12d, eax
        imul    rax, [tsc_per_ms]
        xor     edx, edx
        mov     ecx, 48
        div     rcx
        add     [aud_tsc], rax
        mov     eax, r12d
.render:
        mov     edi, dword [dma_base]
        add     edi, DMA_OUTBUF
        mov     esi, eax
        call    render_frames
.ret:   pop     r12
        pop     rbx
        ret

; ---------------------------------------------------------------------------
; codec specific fixes
; ---------------------------------------------------------------------------
; edi = coef index, esi = and-mask, edx = or-bits  (Realtek vendor widget 0x20)
rt_coef_update:
        push    rbx
        push    r12
        push    r13
        mov     ebx, edi
        mov     r12d, esi
        mov     r13d, edx
        mov     esi, ebx
        or      esi, 0x50000                 ; set coef index
        mov     edi, 0x20
        call    hda_verb
        mov     edi, 0x20
        mov     esi, 0xC0000                 ; get coef
        call    hda_verb
        and     eax, r12d
        or      eax, r13d
        and     eax, 0xFFFF
        push    rax
        mov     esi, ebx
        or      esi, 0x50000
        mov     edi, 0x20
        call    hda_verb
        pop     rsi
        or      esi, 0x40000                 ; set coef
        mov     edi, 0x20
        call    hda_verb
        pop     r13
        pop     r12
        pop     rbx
        ret

hda_codec_quirks:
        cmp     dword [hda_codec_vid], 0x10EC0283
        jne     .ret
        ; same as Linux ALC283_FIXUP_CHROME_BOOK: mic2 vref manual mode,
        ; line1 input controlled by verbs
        mov     edi, 0x06
        mov     esi, not 0x000C
        xor     edx, edx
        call    rt_coef_update
        mov     edi, 0x1A
        mov     esi, 0xFFFF
        mov     edx, 0x10
        call    rt_coef_update
.ret:   ret

; ---------------------------------------------------------------------------
; microphone: ADC <- (mixer/selector)* <- mic pin
; prefers a built-in mic (fixed connectivity), falls back to the jack
; ---------------------------------------------------------------------------
hda_mic_setup:
        push    rbx
        push    r12
        mov     dword [want_internal], 1
.pass:  mov     ebx, [w_first]
.adc:   cmp     ebx, [w_end]
        jae     .nextpass
        lea     rdx, [wcaps]
        mov     eax, [rdx+rbx*4]
        mov     ecx, eax
        shr     ecx, 20
        and     ecx, 15
        cmp     ecx, 1                       ; audio input converter
        jne     .nadc
        test    eax, 0x200                   ; digital
        jnz     .nadc
        mov     edi, ebx
        xor     esi, esi
        call    find_mic
        test    eax, eax
        jnz     .found
.nadc:  inc     ebx
        jmp     .adc
.nextpass:
        cmp     dword [want_internal], 0
        je      .none
        mov     dword [want_internal], 0
        jmp     .pass
.found: mov     [mic_pin], eax
        mov     [mic_adc], ebx
        call    configure_in_path
        mov     byte [mic_ok], 1
.none:  pop     r12
        pop     rbx
        ret

; edi = nid, esi = depth ; eax = mic pin nid (0 if none) ; fills in_nid/in_idx
find_mic:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        mov     ebx, edi
        mov     r12d, esi
        cmp     ebx, 255
        ja      .no
        lea     rdx, [wcaps]
        mov     eax, [rdx+rbx*4]
        shr     eax, 20
        and     eax, 15
        cmp     eax, 4
        jne     .notpin
        test    r12d, r12d
        jz      .no
        mov     edi, ebx
        mov     esi, 0x0C
        call    hda_param
        test    eax, 0x20                    ; input capable
        jz      .no
        mov     [mic_pincaps], eax
        mov     edi, ebx
        mov     esi, 0xF1C00
        call    hda_verb
        mov     ecx, eax
        shr     ecx, 30                      ; 0 jack, 1 none, 2 fixed, 3 both
        cmp     ecx, 1
        je      .no
        mov     edx, ecx
        shr     edx, 1                       ; 1 = built in
        cmp     dword [want_internal], 0
        je      @f
        test    edx, edx
        jz      .no
@@:     mov     [mic_conn], ecx
        shr     eax, 20
        and     eax, 15
        cmp     eax, 0x0A                    ; mic in
        je      .yes
        cmp     eax, 0x08                    ; line in
        jne     .no
.yes:   mov     [in_len], r12d
        mov     eax, ebx
        jmp     .ret
.notpin:
        cmp     r12d, 5
        jae     .no
        cmp     eax, 1
        jne     @f
        test    r12d, r12d                   ; ADC only at the start
        jnz     .no
        jmp     .walk
@@:     cmp     eax, 2
        je      .walk
        cmp     eax, 3
        jne     .no
.walk:  mov     edi, ebx
        mov     esi, 0x0E
        call    hda_param
        and     eax, 0x7F
        mov     r13d, eax
        xor     r14d, r14d
.conn:  cmp     r14d, r13d
        jae     .no
        mov     edi, ebx
        mov     esi, r14d
        call    conn_entry
        test    eax, eax
        jz      .cnext
        mov     r15d, eax
        lea     rdx, [in_nid]
        mov     [rdx+r12*4], ebx
        lea     rdx, [in_idx]
        mov     [rdx+r12*4], r14d
        mov     edi, r15d
        lea     esi, [r12d+1]
        call    find_mic
        test    eax, eax
        jnz     .ret
.cnext: inc     r14d
        jmp     .conn
.no:    xor     eax, eax
.ret:   pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; edi = nid, esi = 1 output / 0 input ; eax = gain step halfway above 0 dB
amp_boost:
        push    rbx
        push    r12
        mov     ebx, edi
        mov     r12d, 0x0D
        test    esi, esi
        jz      @f
        mov     r12d, 0x12
@@:     mov     esi, r12d
        call    hda_param
        test    eax, eax
        jnz     @f
        mov     edi, [hda_afg]
        mov     esi, r12d
        call    hda_param
@@:     cmp     eax, 0xFFFFFFFF
        jne     @f
        xor     eax, eax
@@:     mov     ecx, eax
        shr     ecx, 8
        and     ecx, 0x7F                    ; number of steps
        and     eax, 0x7F                    ; 0 dB step
        mov     edx, ecx
        sub     edx, eax
        jle     .ret
        shr     edx, 1
        add     eax, edx
.ret:   pop     r12
        pop     rbx
        ret

configure_in_path:
        push    rbx
        push    r12
        push    r13
        push    rbp
        xor     r12d, r12d
.node:  cmp     r12d, [in_len]
        jae     .pin
        lea     rdx, [in_nid]
        mov     ebx, [rdx+r12*4]
        lea     rdx, [in_idx]
        mov     ebp, [rdx+r12*4]
        mov     edi, ebx
        mov     esi, 0x70500
        call    hda_verb
        mov     edi, ebx
        mov     esi, 0x0E
        call    hda_param
        and     eax, 0x7F
        mov     r13d, eax
        lea     rdx, [wcaps]
        mov     eax, [rdx+rbx*4]
        shr     eax, 20
        and     eax, 15
        cmp     eax, 2
        je      .mixer
        cmp     r13d, 1                      ; selector / ADC: pick the input
        jbe     .amp
        mov     esi, ebp
        or      esi, 0x70100
        mov     edi, ebx
        call    hda_verb
        jmp     .amp
.mixer: lea     rdx, [wcaps]
        test    dword [rdx+rbx*4], 2
        jz      .amp
        xor     ecx, ecx
.mute:  cmp     ecx, r13d
        jae     .amp
        push    rcx
        mov     esi, ecx
        shl     esi, 8
        or      esi, 0x7080
        mov     edi, ebx
        call    hda_amp
        pop     rcx
        inc     ecx
        jmp     .mute
.amp:   lea     rdx, [wcaps]
        test    dword [rdx+rbx*4], 2         ; input amp on our connection
        jz      .oamp
        mov     edi, ebx
        xor     esi, esi
        call    amp_boost
        mov     esi, ebp
        shl     esi, 8
        or      esi, eax
        or      esi, 0x7000
        mov     edi, ebx
        call    hda_amp
.oamp:  lea     rdx, [wcaps]
        test    dword [rdx+rbx*4], 4
        jz      .next
        mov     edi, ebx
        mov     esi, 1
        call    amp_zero_db
        mov     esi, eax
        or      esi, 0xB000
        mov     edi, ebx
        call    hda_amp
.next:  test    r12d, r12d                   ; node 0 is the ADC: format + stream
        jnz     .nn
        mov     edi, ebx
        mov     esi, 0x20000 or FMT_48K_16_STEREO
        call    hda_verb
        mov     edi, ebx
        mov     esi, 0x70600 or (IN_STREAM_TAG shl 4)
        call    hda_verb
.nn:    inc     r12d
        jmp     .node
.pin:   mov     ebx, [mic_pin]
        mov     edi, ebx
        mov     esi, 0x70500
        call    hda_verb
        mov     esi, 0x20                    ; input enable
        cmp     dword [mic_conn], 0          ; jack: needs mic bias
        jne     @f
        test    dword [mic_pincaps], 0x400   ; VREF 80% supported
        jz      @f
        or      esi, 4
@@:     or      esi, 0x70700
        mov     edi, ebx
        call    hda_verb
        lea     rdx, [wcaps]
        test    dword [rdx+rbx*4], 2         ; pin boost amp
        jz      .ret
        mov     edi, ebx
        xor     esi, esi
        call    amp_boost
        mov     esi, eax
        or      esi, 0x7000
        mov     edi, ebx
        call    hda_amp
.ret:   pop     rbp
        pop     r13
        pop     r12
        pop     rbx
        ret

IN_STREAM_TAG = 2
IN_BYTES      = 16384                        ; 4096 stereo frames

mic_start:
        cmp     byte [mic_ok], 0
        je      .ret
        push    rbx
        push    r12
        mov     rbx, [hda_bar]
        add     rbx, 0x80                    ; input stream 0
        mov     [mic_sd], rbx
        mov     byte [rbx+SD_CTL], 0
        mov     edi, 1000
        call    delay_us
        mov     byte [rbx+SD_CTL], 1
        mov     r12d, 100
.r1:    test    byte [rbx+SD_CTL], 1
        jnz     .r1ok
        mov     edi, 100
        call    delay_us
        dec     r12d
        jnz     .r1
.r1ok:  mov     byte [rbx+SD_CTL], 0
        mov     r12d, 100
.r0:    test    byte [rbx+SD_CTL], 1
        jz      .r0ok
        mov     edi, 100
        call    delay_us
        dec     r12d
        jnz     .r0
.r0ok:  mov     edx, dword [dma_base]
        lea     rdi, [rdx+DMA_BDL_IN]
        lea     eax, [edx+DMA_INBUF]
        mov     [rdi], rax
        mov     dword [rdi+8], IN_BYTES/2
        mov     dword [rdi+12], 0
        add     eax, IN_BYTES/2
        mov     [rdi+16], rax
        mov     dword [rdi+24], IN_BYTES/2
        mov     dword [rdi+28], 0
        mov     dword [rbx+SD_CBL], IN_BYTES
        mov     word [rbx+SD_LVI], 1
        mov     word [rbx+SD_FMT], FMT_48K_16_STEREO
        lea     eax, [edx+DMA_BDL_IN]
        mov     [rbx+SD_BDPL], eax
        mov     dword [rbx+SD_BDPU], 0
        mov     byte [rbx+SD_CTL+2], IN_STREAM_TAG shl 4
        mov     byte [rbx+SD_STS], 0x1C
        mov     dword [mic_rpos], 0
        wbinvd
        mov     byte [rbx+SD_CTL], 2
        mov     byte [mic_running], 1
        pop     r12
        pop     rbx
.ret:   ret

; copy newly captured frames into mic_buf (mono ring, same size as the scope ring)
mic_pump:
        cmp     byte [mic_running], 0
        je      .ret
        mov     rdx, [mic_sd]
        mov     eax, [rdx+SD_LPIB]
        cmp     eax, IN_BYTES
        jae     .ret
        and     eax, not 3
        mov     [mic_lpib], eax
        ; invalidate cached copies of the capture buffer before reading it
        push    rax
        mov     edi, dword [dma_base]
        add     edi, DMA_INBUF
        mov     esi, IN_BYTES
        call    flush_range
        pop     rax
        mov     ecx, [mic_rpos]
        mov     r8d, dword [dma_base]
        add     r8d, DMA_INBUF
        lea     r9, [mic_buf]
        mov     r10d, [mic_wp]
.l:     cmp     ecx, eax
        je      .done
        movsx   r11d, word [r8+rcx]
        movsx   edx, word [r8+rcx+2]
        add     r11d, edx
        sar     r11d, 1
        mov     [r9+r10*2], r11w
        mov     edx, r11d                    ; raw mic peak, for the level meter
        neg     edx
        cmovl   edx, r11d
        cmp     edx, [mic_peak]
        jbe     @f
        mov     [mic_peak], edx
@@:
        inc     r10d
        and     r10d, SCOPE_LEN-1
        add     ecx, 4
        and     ecx, IN_BYTES-1
        jmp     .l
.done:  mov     [mic_rpos], ecx
        mov     [mic_wp], r10d
.ret:   ret

; rdi = address, esi = bytes : write back + invalidate those cache lines
flush_range:
        mov     rax, rdi
        and     rax, -64
        lea     rdx, [rdi+rsi]
.l:     cmp     rax, rdx
        jae     .d
        clflush [rax]
        add     rax, 64
        jmp     .l
.d:     mfence
        ret
