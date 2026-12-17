; ---------------------------------------------------------------------------
; vis.asm - audio visualizer
;
; Every frame vis_analyze takes the newest 2048 samples from the mic ring
; (or the synth output ring), removes DC, applies auto-gain, then computes:
;   va[2048]      normalized waveform
;   bins[NBINS]   log-spaced spectrum (Goertzel, Hann window), 0..255 levels
;   peaks[NBINS]  falling peak markers
;   vu            input level (dB scale, 0..255, before auto-gain)
;   onset         1 on the frame a bass hit is detected
; The pattern routines draw into the vis area of the back buffer; some
; patterns fade the previous frame instead of clearing it (trails).
; ---------------------------------------------------------------------------

VIS_COUNT = 10
FIRE_W    = 128
FIRE_H    = 80
NRINGS    = 16

vis_analyze:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        ; ---- pick the source ring ----
        ; vis_src: 0 = mic + synth mixed, 1 = mic only, 2 = synth only.
        ; vis_from_mic reports what was used: 0 synth, 1 mic, 2 mix.
        ; The synth always feeds the mix, so a silent mic never blanks the
        ; screen while you play.
        lea     rsi, [scope_buf]
        mov     eax, [scope_wp]
        lea     r11, [mic_buf]
        mov     r13d, [mic_wp]
        xor     r14d, r14d                   ; r14b: use synth, bit1: use mic
        mov     byte [vis_from_mic], 0
        cmp     dword [vis_src], 2
        je      .synth
        cmp     byte [mic_running], 0
        je      .synth
        or      r14d, 2
        mov     byte [vis_from_mic], 1
        cmp     dword [vis_src], 1
        je      .srcok
        mov     byte [vis_from_mic], 2
.synth: or      r14d, 1
.srcok: sub     eax, 2048
        and     eax, SCOPE_LEN-1
        sub     r13d, 2048
        and     r13d, SCOPE_LEN-1
        lea     rdi, [va]
        xor     ecx, ecx
        xor     r8d, r8d                     ; sum for DC
.copy:  xor     edx, edx
        test    r14d, 1
        jz      @f
        movsx   edx, word [rsi+rax*2]
@@:     test    r14d, 2
        jz      @f
        movsx   r15d, word [r11+r13*2]
        add     edx, r15d
@@:     mov     [rdi+rcx*4], edx
        add     r8d, edx
        inc     eax
        and     eax, SCOPE_LEN-1
        inc     r13d
        and     r13d, SCOPE_LEN-1
        inc     ecx
        cmp     ecx, 2048
        jb      .copy
        sar     r8d, 11                      ; mean
        ; ---- remove DC, find peak and power ----
        xor     ecx, ecx
        xor     r9d, r9d                     ; peak
        xor     r10, r10                     ; sum of squares
.dc:    mov     eax, [rdi+rcx*4]
        sub     eax, r8d
        mov     [rdi+rcx*4], eax
        mov     edx, eax
        neg     edx
        cmovl   edx, eax                     ; |x|
        cmp     edx, r9d
        cmova   r9d, edx
        movsxd  rax, eax
        imul    rax, rax
        add     r10, rax
        inc     ecx
        cmp     ecx, 2048
        jb      .dc
        mov     [vis_peak], r9d
        ; VU: power in 1/16 log2 units (float exponent trick)
        shr     r10, 11
        cvtsi2ss xmm0, r10
        movd    eax, xmm0
        shr     eax, 19
        sub     eax, (127+29-16)*16
        call    clamp255
        mov     [vu], eax
        ; ---- auto gain: follow the peak, decay ~3% per frame ----
        mov     eax, [agc_peak]
        mov     edx, eax
        shr     edx, 5
        sub     eax, edx
        cmp     r9d, eax
        cmova   eax, r9d
        cmp     eax, 300                     ; don't blow up silence
        jae     @f
        mov     eax, 300
@@:     mov     [agc_peak], eax
        mov     ecx, eax
        mov     eax, 24000 shl 8
        xor     edx, edx
        div     ecx                          ; gain, Q8
        shl     eax, 2
        mov     ecx, [vis_gain_sh]
        shr     eax, cl                      ; sensitivity (up/down arrows)
        mov     r11d, eax
        xor     ecx, ecx
.agc:   mov     eax, [rdi+rcx*4]
        imul    eax, r11d
        sar     eax, 8
        cmp     eax, 32767
        jle     @f
        mov     eax, 32767
@@:     cmp     eax, -32767
        jge     @f
        mov     eax, -32767
@@:     mov     [rdi+rcx*4], eax
        inc     ecx
        cmp     ecx, 2048
        jb      .agc

        ; ---- windowed copy of the newest 1024 samples ----
        lea     rsi, [va+1024*4]
        lea     rdx, [hann_win]
        lea     rdi, [xw]
        xor     ecx, ecx
.win:   cvtsi2ss xmm0, dword [rsi+rcx*4]
        mulss   xmm0, [rdx+rcx*4]
        movss   [rdi+rcx*4], xmm0
        inc     ecx
        cmp     ecx, 1024
        jb      .win

        ; ---- Goertzel per bin ----
        xor     ebx, ebx
.bin:   lea     rax, [goertzel_coef]
        movss   xmm2, [rax+rbx*4]            ; c = 2cos(w)
        xorps   xmm0, xmm0                   ; s1
        xorps   xmm1, xmm1                   ; s2
        lea     rsi, [xw]
        mov     ecx, 1024
.g:     movss   xmm3, xmm2
        mulss   xmm3, xmm0
        addss   xmm3, [rsi]
        subss   xmm3, xmm1
        movss   xmm1, xmm0
        movss   xmm0, xmm3
        add     rsi, 4
        dec     ecx
        jnz     .g
        ; |X|^2 = s1^2 + s2^2 - c*s1*s2
        movss   xmm3, xmm0
        mulss   xmm3, xmm3
        movss   xmm4, xmm1
        mulss   xmm4, xmm4
        addss   xmm3, xmm4
        mulss   xmm2, xmm0
        mulss   xmm2, xmm1
        subss   xmm3, xmm2
        movd    eax, xmm3
        test    eax, eax
        jg      @f
        xor     eax, eax
        jmp     .lev
@@:     shr     eax, 19
        sub     eax, (127+30)*16
        call    clamp255
.lev:   ; smooth: jump up, fall slowly
        lea     rdx, [bins]
        mov     ecx, [rdx+rbx*4]
        sub     ecx, 10
        cmp     eax, ecx
        cmovl   eax, ecx
        test    eax, eax
        jns     @f
        xor     eax, eax
@@:     mov     [rdx+rbx*4], eax
        ; peaks with hold
        lea     rdx, [peaks]
        lea     r8, [peak_hold]
        cmp     eax, [rdx+rbx*4]
        jl      @f
        mov     [rdx+rbx*4], eax
        mov     dword [r8+rbx*4], 15
        jmp     .pdone
@@:     cmp     dword [r8+rbx*4], 0
        je      @f
        dec     dword [r8+rbx*4]
        jmp     .pdone
@@:     sub     dword [rdx+rbx*4], 3
        jns     .pdone
        mov     dword [rdx+rbx*4], 0
.pdone: inc     ebx
        cmp     ebx, NBINS
        jb      .bin

        ; ---- onset: bass energy jumps above its running average ----
        mov     byte [onset], 0
        xor     eax, eax
        xor     ecx, ecx
        lea     rdx, [bins]
.bass:  add     eax, [rdx+rcx*4]
        inc     ecx
        cmp     ecx, 16
        jb      .bass
        shr     eax, 4
        mov     [bass], eax
        mov     ecx, [bass_avg]
        cmp     dword [onset_cool], 0
        je      @f
        dec     dword [onset_cool]
        jmp     .avg
@@:     lea     edx, [ecx+28]
        cmp     eax, edx
        jl      .avg
        cmp     dword [vu], 40
        jl      .avg
        mov     byte [onset], 1
        mov     dword [onset_cool], 6
.avg:   ; avg = avg*7/8 + bass/8
        mov     edx, ecx
        shr     edx, 3
        sub     ecx, edx
        mov     edx, eax
        shr     edx, 3
        add     ecx, edx
        mov     [bass_avg], ecx
        inc     dword [vis_t]
        pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

clamp255:
        test    eax, eax
        jns     @f
        xor     eax, eax
@@:     cmp     eax, 255
        jbe     @f
        mov     eax, 255
@@:     ret

; edi = angle (0..1023 = full turn), esi = radius ; eax = x offset, edx = y offset
polar:
        lea     r9, [sin_tab]
        mov     eax, edi
        add     eax, 256
        and     eax, 1023
        movsx   eax, word [r9+rax*2]         ; cos
        imul    eax, esi
        sar     eax, 15
        and     edi, 1023
        movsx   edx, word [r9+rdi*2]         ; sin
        imul    edx, esi
        sar     edx, 15
        ret

; hue color (0..255 index, wraps) -> r8d
hue:
        and     eax, 255
        lea     r8, [hue_tab]
        mov     r8d, [r8+rax*4]
        ret

; geometry of the vis area
vis_geom:
        mov     eax, [scr_w]
        mov     [vw], eax
        shr     eax, 1
        mov     [vcx], eax
        mov     eax, [vis_y1]
        sub     eax, VIS_TOP
        mov     [vh], eax
        shr     eax, 1
        add     eax, VIS_TOP
        mov     [vcy], eax
        ret

; ---------------------------------------------------------------------------
vis_render:
        call    vis_geom
        mov     eax, [vis_pattern]
        cmp     eax, [vis_last]
        je      @f
        mov     [vis_last], eax
        call    clear_area
        lea     rdi, [fire]
        mov     ecx, (FIRE_H+2)*FIRE_W
        xor     eax, eax
        rep     stosb
        lea     rdi, [rings]
        mov     ecx, NRINGS*4
        rep     stosd
@@:     mov     eax, [vis_pattern]
        lea     rdx, [vis_table]
        jmp     qword [rdx+rax*8]

; ---- 1: triggered oscilloscope -------------------------------------------
pat_scope:
        push    rbx
        push    r12
        push    r13
        push    r14
        call    clear_area
        xor     edi, edi
        mov     esi, [vcy]
        mov     edx, [vw]
        mov     ecx, 1
        mov     r8d, C_GRID
        call    fill_rect
        ; trigger: first rising zero crossing in the older half
        lea     rsi, [va]
        mov     ecx, 1
.tr:    cmp     dword [rsi+rcx*4-4], 0
        jge     .trn
        cmp     dword [rsi+rcx*4], 0
        jge     .trok
.trn:   inc     ecx
        cmp     ecx, 1024
        jb      .tr
        xor     ecx, ecx
.trok:  mov     [trig], ecx
        xor     ebx, ebx                     ; x
        mov     r12d, [vcy]                  ; previous y
.l:     cmp     ebx, [vw]
        jae     .done
        mov     eax, ebx
        shl     eax, 10
        xor     edx, edx
        div     dword [vw]
        add     eax, [trig]
        lea     rsi, [va]
        mov     eax, [rsi+rax*4]
        mov     ecx, [vh]
        shr     ecx, 1
        sub     ecx, 8
        imul    eax, ecx
        sar     eax, 15
        mov     r13d, [vcy]
        sub     r13d, eax                    ; y
        mov     eax, ebx
        shr     eax, 2
        add     eax, [vis_t]
        call    hue
        mov     r14d, r8d
        lea     edi, [ebx-1]
        test    ebx, ebx
        jnz     @f
        xor     edi, edi
@@:     mov     esi, r12d
        mov     edx, ebx
        mov     ecx, r13d
        call    line
        lea     edi, [ebx-1]
        test    ebx, ebx
        jnz     @f
        xor     edi, edi
@@:     lea     esi, [r12d+1]
        mov     edx, ebx
        lea     ecx, [r13d+1]
        mov     r8d, r14d
        call    line
        mov     r12d, r13d
        inc     ebx
        jmp     .l
.done:  pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; ---- 2: spectrum bars with peak caps ---------------------------------------
pat_bars:
        push    rbx
        push    r12
        push    r13
        call    clear_area
        mov     eax, [vw]
        xor     edx, edx
        mov     ecx, NBINS
        div     ecx
        mov     r12d, eax                    ; bar width
        xor     ebx, ebx
.l:     lea     rdx, [bins]
        mov     eax, [rdx+rbx*4]
        mov     ecx, [vh]
        sub     ecx, 12
        imul    eax, ecx
        shr     eax, 8
        mov     r13d, eax                    ; height
        mov     eax, ebx
        imul    eax, 256/NBINS*2
        call    hue
        mov     edi, ebx
        imul    edi, r12d
        inc     edi
        mov     esi, [vis_y1]
        sub     esi, r13d
        mov     edx, r12d
        sub     edx, 2
        mov     ecx, r13d
        call    fill_rect_raw
        ; peak cap
        lea     rdx, [peaks]
        mov     eax, [rdx+rbx*4]
        mov     ecx, [vh]
        sub     ecx, 12
        imul    eax, ecx
        shr     eax, 8
        mov     esi, [vis_y1]
        sub     esi, eax
        sub     esi, 4
        mov     edi, ebx
        imul    edi, r12d
        inc     edi
        mov     edx, r12d
        sub     edx, 2
        mov     ecx, 3
        mov     r8d, C_TEXT
        call    fill_rect
        inc     ebx
        cmp     ebx, NBINS
        jb      .l
        pop     r13
        pop     r12
        pop     rbx
        ret

; ---- 3: mirrored bars from the center, bass in the middle ----------------
pat_mirror:
        push    rbx
        push    r12
        push    r13
        push    r14
        call    clear_area
        mov     eax, [vw]
        xor     edx, edx
        mov     ecx, NBINS*2
        div     ecx
        mov     r12d, eax                    ; bar width
        xor     ebx, ebx
.l:     lea     rdx, [bins]
        mov     eax, [rdx+rbx*4]
        lea     rdx, [heat_tab]
        mov     r14d, [rdx+rax*4]
        mov     ecx, [vh]
        shr     ecx, 1
        sub     ecx, 4
        imul    eax, ecx
        shr     eax, 8
        inc     eax
        mov     r13d, eax                    ; half height
        ; right side
        mov     edi, ebx
        imul    edi, r12d
        add     edi, [vcx]
        mov     esi, [vcy]
        sub     esi, r13d
        mov     edx, r12d
        dec     edx
        lea     ecx, [r13d*2]
        mov     r8d, r14d
        call    fill_rect_raw
        ; left side
        lea     edi, [ebx+1]
        imul    edi, r12d
        neg     edi
        add     edi, [vcx]
        mov     esi, [vcy]
        sub     esi, r13d
        mov     edx, r12d
        dec     edx
        lea     ecx, [r13d*2]
        mov     r8d, r14d
        call    fill_rect_raw
        inc     ebx
        cmp     ebx, NBINS
        jb      .l
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; ---- 4: spectrogram waterfall ----------------------------------------------
pat_waterfall:
        push    rbx
        push    r12
        mov     edi, 3
        call    scroll_down
        mov     r12d, VIS_TOP
.row:   xor     ebx, ebx
        mov     eax, r12d
        imul    eax, [scr_w]
        mov     rdi, [backbuf]
        lea     rdi, [rdi+rax*4]
.px:    cmp     ebx, [vw]
        jae     .rowdone
        mov     eax, ebx
        imul    eax, NBINS
        xor     edx, edx
        div     dword [vw]
        lea     rdx, [bins]
        mov     eax, [rdx+rax*4]
        lea     rdx, [heat_tab]
        mov     eax, [rdx+rax*4]
        mov     [rdi+rbx*4], eax
        inc     ebx
        jmp     .px
.rowdone:
        inc     r12d
        cmp     r12d, VIS_TOP+3
        jb      .row
        pop     r12
        pop     rbx
        ret

; ---- 5: radial scope (waveform wrapped around a circle) ------------------
pat_radial:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        call    fade_area
        mov     eax, [vis_t]
        shl     eax, 1
        call    hue
        mov     r15d, r8d
        xor     ebx, ebx                     ; point 0..256
.l:     mov     eax, ebx
        and     eax, 255
        lea     rsi, [va+1024*4]
        mov     eax, [rsi+rax*4]
        mov     ecx, [vh]
        shr     ecx, 2
        imul    eax, ecx
        sar     eax, 15
        add     eax, ecx                     ; r = R0 + s*R1
        mov     esi, eax
        mov     edi, ebx
        shl     edi, 2
        add     edi, [vis_t]                 ; slow spin
        call    polar
        add     eax, [vcx]
        add     edx, [vcy]
        mov     r12d, eax
        mov     r13d, edx
        test    ebx, ebx
        jz      .next
        mov     edi, [prev_x]
        mov     esi, [prev_y]
        mov     edx, r12d
        mov     ecx, r13d
        mov     r8d, r15d
        call    line
.next:  mov     [prev_x], r12d
        mov     [prev_y], r13d
        inc     ebx
        cmp     ebx, 256
        jbe     .l
        ; inner ring pulses with the level
        mov     eax, [vis_t]
        add     eax, 128
        call    hue
        mov     esi, [vu]
        mov     eax, [vh]
        shr     eax, 3
        imul    esi, eax
        shr     esi, 8
        add     esi, 4
        mov     edi, [vcx]
        mov     edx, [vcy]
        call    circle
        pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; edi = cx, edx = cy, esi = radius, r8d = color : 64-segment circle
circle:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        mov     r12d, edi
        mov     r13d, edx
        mov     r14d, esi
        mov     r15d, r8d
        xor     ebx, ebx
.l:     mov     edi, ebx
        shl     edi, 4
        mov     esi, r14d
        call    polar
        add     eax, r12d
        add     edx, r13d
        test    ebx, ebx
        jz      .n
        push    rax
        push    rdx
        mov     edi, [cprev_x]
        mov     esi, [cprev_y]
        mov     ecx, edx
        mov     edx, eax
        mov     r8d, r15d
        call    line
        pop     rdx
        pop     rax
.n:     mov     [cprev_x], eax
        mov     [cprev_y], edx
        inc     ebx
        cmp     ebx, 64
        jbe     .l
        pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; ---- 6: sunburst - spectrum as rays, mirrored left/right ------------------
pat_sunburst:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        call    fade_area
        xor     ebx, ebx
.l:     mov     eax, ebx
        imul    eax, 256/NBINS*2
        add     eax, [vis_t]
        call    hue
        mov     r15d, r8d
        lea     rdx, [bins]
        mov     eax, [rdx+rbx*4]
        mov     ecx, [vh]
        shr     ecx, 1
        sub     ecx, 30
        imul    eax, ecx
        shr     eax, 8
        mov     r14d, [vh]
        shr     r14d, 4
        add     eax, r14d
        mov     r13d, eax                    ; outer radius
        ; angle offset from straight up
        mov     r12d, ebx
        imul    r12d, 512
        mov     eax, r12d
        xor     edx, edx
        mov     ecx, NBINS
        div     ecx
        mov     r12d, eax
        ; ray on the right
        lea     edi, [r12d+768]
        call    .ray
        ; ray on the left
        mov     edi, 768
        sub     edi, r12d
        call    .ray
        inc     ebx
        cmp     ebx, NBINS
        jb      .l
        pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret
.ray:   ; edi = angle ; uses r13 (outer), r14 (inner), r15 (color)
        push    rdi
        mov     esi, r14d
        call    polar
        add     eax, [vcx]
        add     edx, [vcy]
        mov     [prev_x], eax
        mov     [prev_y], edx
        pop     rdi
        mov     esi, r13d
        call    polar
        add     eax, [vcx]
        add     edx, [vcy]
        mov     ecx, edx
        mov     edx, eax
        mov     edi, [prev_x]
        mov     esi, [prev_y]
        mov     r8d, r15d
        jmp     line

; ---- 7: Lissajous / phase plot with trails -------------------------------
pat_lissajous:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        call    fade_area
        mov     eax, [vis_t]
        imul    eax, 3
        call    hue
        mov     r15d, r8d
        mov     r14d, [vh]
        shr     r14d, 1
        sub     r14d, 10                     ; scale
        mov     ebx, 1024
.l:     lea     rsi, [va]
        mov     eax, [rsi+rbx*4]
        imul    eax, r14d
        sar     eax, 15
        add     eax, [vcx]
        mov     r12d, eax
        lea     ecx, [ebx-12]                ; 12-sample lag = 90 deg at 1 kHz
        mov     eax, [rsi+rcx*4]
        imul    eax, r14d
        sar     eax, 15
        mov     r13d, [vcy]
        sub     r13d, eax
        cmp     ebx, 1024
        je      .n
        mov     edi, [prev_x]
        mov     esi, [prev_y]
        mov     edx, r12d
        mov     ecx, r13d
        mov     r8d, r15d
        call    line
.n:     mov     [prev_x], r12d
        mov     [prev_y], r13d
        add     ebx, 2
        cmp     ebx, 2048
        jb      .l
        pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; ---- 8: tuner + VU meter + level history ---------------------------------
pat_tuner:
        push    rbx
        push    r12
        push    r13
        call    clear_area
        call    pitch_detect
        ; level history (scrolls left)
        lea     rdi, [vu_hist]
        lea     rsi, [vu_hist+4]
        mov     ecx, 255
        rep     movsd
        mov     eax, [vu]
        mov     [vu_hist+255*4], eax
        ; note name, huge
        cmp     dword [pitch_note], 0
        jl      .nonote
        mov     eax, [pitch_note]
        call    note_name                    ; rdx = name string
        mov     edi, [vcx]
        sub     edi, 120
        mov     esi, VIS_TOP+20
        mov     ecx, 10
        mov     r8d, C_TEXT
        call    draw_str
        ; frequency
        mov     edi, [pitch_f10]
        call    fmt_dec10
        mov     edi, [vcx]
        sub     edi, 100
        mov     esi, VIS_TOP+190
        mov     ecx, 3
        mov     r8d, C_ACCENT
        call    draw_str
        ; cents needle
        mov     eax, [vw]
        imul    eax, 3
        shr     eax, 3                       ; half width of the meter
        mov     r12d, eax
        mov     edi, [vcx]
        sub     edi, r12d
        mov     esi, VIS_TOP+250
        lea     edx, [r12d*2]
        mov     ecx, 6
        mov     r8d, C_GRID
        call    fill_rect
        mov     edi, [vcx]
        dec     edi
        mov     esi, VIS_TOP+236
        mov     edx, 3
        mov     ecx, 34
        mov     r8d, C_DIM
        call    fill_rect
        mov     eax, [pitch_cents]
        imul    eax, r12d
        cdq
        mov     ecx, 50
        idiv    ecx
        mov     edi, [vcx]
        add     edi, eax
        sub     edi, 4
        mov     r8d, C_GOOD                  ; green when within 5 cents
        mov     eax, [pitch_cents]
        cdq
        xor     eax, edx
        sub     eax, edx
        cmp     eax, 6
        jl      @f
        mov     r8d, C_WARN
@@:     mov     esi, VIS_TOP+230
        mov     edx, 9
        mov     ecx, 46
        call    fill_rect
        jmp     .vu
.nonote:
        mov     edi, [vcx]
        sub     edi, 80
        mov     esi, VIS_TOP+20
        lea     rdx, [s_nonote]
        mov     ecx, 10
        mov     r8d, C_DIM
        call    draw_str
.vu:    ; VU bar
        mov     r13d, [vis_y1]
        sub     r13d, 150
        mov     eax, [vu]
        imul    eax, [vw]
        shr     eax, 8
        mov     r12d, eax
        xor     ebx, ebx
.seg:   cmp     ebx, r12d
        jae     .hist
        mov     eax, ebx
        shl     eax, 8
        xor     edx, edx
        div     dword [vw]
        lea     rdx, [heat_tab]
        mov     r8d, [rdx+rax*4]
        mov     edi, ebx
        mov     esi, r13d
        mov     edx, 6
        mov     ecx, 30
        call    fill_rect_raw
        add     ebx, 8
        jmp     .seg
.hist:  ; history graph under it
        xor     ebx, ebx
.h:     lea     rdx, [vu_hist]
        mov     eax, [rdx+rbx*4]
        mov     r12d, eax
        shr     eax, 1
        call    hue
        mov     eax, r12d
        imul    eax, 100
        shr     eax, 8
        mov     edi, ebx
        imul    edi, [vw]
        shr     edi, 8
        mov     esi, [vis_y1]
        sub     esi, eax
        sub     esi, 4
        mov     edx, [vw]
        shr     edx, 8
        mov     ecx, eax
        inc     ecx
        call    fill_rect_raw
        inc     ebx
        cmp     ebx, 256
        jb      .h
        pop     r13
        pop     r12
        pop     rbx
        ret

; autocorrelation pitch detector on va[] -> pitch_note (-1 if none),
; pitch_f10 (Hz x 10), pitch_cents
PMIN = 24          ; 2000 Hz
PMAX = 800         ; 60 Hz
pitch_detect:
        push    rbx
        push    r12
        push    r13
        mov     dword [pitch_note], -1
        cmp     dword [vis_peak], 400
        jb      .ret
        lea     rsi, [va]
        lea     r8, [acorr]
        mov     ebx, PMIN-1
.lag:   xor     r9, r9
        xor     ecx, ecx
        lea     rdi, [rsi+rbx*4]
.dot:   movsxd  rax, dword [rsi+rcx*4]
        movsxd  rdx, dword [rdi+rcx*4]
        imul    rax, rdx
        add     r9, rax
        inc     ecx
        cmp     ecx, 1024
        jb      .dot
        mov     [r8+rbx*8], r9
        inc     ebx
        cmp     ebx, PMAX+1
        jbe     .lag
        ; max over the range
        mov     r10, 0x8000000000000000
        mov     ebx, PMIN
.mx:    mov     rax, [r8+rbx*8]
        cmp     rax, r10
        cmovg   r10, rax
        inc     ebx
        cmp     ebx, PMAX
        jbe     .mx
        test    r10, r10
        jle     .ret
        ; first local maximum within 85% of the best (avoids octave errors)
        mov     r11, r10
        sar     r11, 3
        imul    r11, 7                       ; 87.5%
        mov     ebx, PMIN
.fm:    mov     rax, [r8+rbx*8]
        cmp     rax, r11
        jl      .fn
        cmp     rax, [r8+rbx*8-8]
        jl      .fn
        cmp     rax, [r8+rbx*8+8]
        jge     .found
.fn:    inc     ebx
        cmp     ebx, PMAX
        jb      .fm
        jmp     .ret
.found: ; parabolic interpolation: lag = L + (a - c) / (2 (a - 2b + c))
        cvtsi2sd xmm0, qword [r8+rbx*8-8]    ; a
        cvtsi2sd xmm1, qword [r8+rbx*8]      ; b
        cvtsi2sd xmm2, qword [r8+rbx*8+8]    ; c
        movsd   xmm3, xmm0
        subsd   xmm3, xmm2                   ; a - c
        movsd   xmm4, xmm0
        addsd   xmm4, xmm2
        subsd   xmm4, xmm1
        subsd   xmm4, xmm1
        addsd   xmm4, xmm4                   ; 2(a - 2b + c)
        xorpd   xmm5, xmm5
        ucomisd xmm4, xmm5
        je      @f
        divsd   xmm3, xmm4
        jmp     .lagf
@@:     xorpd   xmm3, xmm3
.lagf:  cvtsi2sd xmm0, ebx
        addsd   xmm0, xmm3                   ; fractional lag
        ; f x 10 = 480000 / lag
        mov     eax, 480000
        cvtsi2sd xmm1, eax
        divsd   xmm1, xmm0
        cvtsd2si eax, xmm1
        mov     [pitch_f10], eax
        ; phase increment = 2^32 / lag, compared against the note table
        mov     rax, 0x41F0000000000000      ; 2^32 as double
        movq    xmm1, rax
        divsd   xmm1, xmm0
        cvtsd2si rax, xmm1
        mov     r12, rax                     ; inc of the detected pitch
        lea     r13, [note_inc]
        mov     ecx, 1
.nt:    mov     eax, [r13+rcx*4]
        cmp     rax, r12
        ja      .ntf
        inc     ecx
        cmp     ecx, 127
        jb      .nt
        jmp     .ret
.ntf:   ; between note ecx-1 and ecx: pick the nearer (geometric midpoint)
        mov     eax, [r13+rcx*4-4]
        mov     edx, [r13+rcx*4]
        imul    rax, rdx
        mov     rdx, r12
        imul    rdx, r12
        cmp     rdx, rax
        jae     @f
        dec     ecx
@@:     mov     [pitch_note], ecx
        ; cents ~ (inc - ref) / ref * 1731
        mov     eax, [r13+rcx*4]
        mov     rdx, r12
        sub     rdx, rax
        imul    rdx, 1731
        mov     rcx, rax
        mov     rax, rdx
        cqo
        idiv    rcx
        cmp     eax, 50
        jle     @f
        mov     eax, 50
@@:     cmp     eax, -50
        jge     @f
        mov     eax, -50
@@:     mov     [pitch_cents], eax
.ret:   pop     r13
        pop     r12
        pop     rbx
        ret

; edi = value x 10 -> rdx = "123.4 HZ"
fmt_dec10:
        lea     r8, [numbuf+15]
        mov     byte [r8], 0
        mov     dword [r8-3], ' HZ'
        sub     r8, 3
        mov     eax, edi
        xor     edx, edx
        mov     ecx, 10
        div     ecx
        add     dl, '0'
        dec     r8
        mov     [r8], dl
        dec     r8
        mov     byte [r8], '.'
.l:     xor     edx, edx
        div     ecx
        add     dl, '0'
        dec     r8
        mov     [r8], dl
        test    eax, eax
        jnz     .l
        mov     rdx, r8
        ret

; ---- 9: fire, fed by the spectrum ------------------------------------------
pat_fire:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        ; seed the two bottom rows from the spectrum
        lea     r12, [fire]
        xor     ebx, ebx
.seed:  mov     eax, ebx
        imul    eax, NBINS
        shr     eax, 7                       ; / FIRE_W
        lea     rdx, [bins]
        mov     r13d, [rdx+rax*4]
        call    rng_next
        and     eax, 127
        add     eax, 128
        imul    eax, r13d
        shr     eax, 7
        call    clamp255
        mov     [r12+FIRE_H*FIRE_W+rbx], al
        mov     [r12+(FIRE_H+1)*FIRE_W+rbx], al
        inc     ebx
        cmp     ebx, FIRE_W
        jb      .seed
        ; propagate upwards: average of the 3 cells below + 1 two below, cooled
        xor     r13d, r13d                   ; y
.py:    xor     ebx, ebx
.px:    mov     eax, r13d
        inc     eax
        imul    eax, FIRE_W
        lea     r14, [r12+rax]               ; row y+1
        lea     ecx, [ebx-1]
        and     ecx, FIRE_W-1
        movzx   eax, byte [r14+rcx]
        movzx   edx, byte [r14+rbx]
        add     eax, edx
        lea     ecx, [ebx+1]
        and     ecx, FIRE_W-1
        movzx   edx, byte [r14+rcx]
        add     eax, edx
        movzx   edx, byte [r14+rbx+FIRE_W]
        add     eax, edx
        shr     eax, 2
        sub     eax, 2
        call    clamp255
        mov     ecx, r13d
        imul    ecx, FIRE_W
        add     ecx, ebx
        mov     [r12+rcx], al
        inc     ebx
        cmp     ebx, FIRE_W
        jb      .px
        inc     r13d
        cmp     r13d, FIRE_H
        jb      .py
        ; draw scaled up
        mov     eax, [vw]
        shr     eax, 7
        mov     r14d, eax                    ; cell width
        mov     eax, [vh]
        xor     edx, edx
        mov     ecx, FIRE_H
        div     ecx
        mov     r15d, eax                    ; cell height
        xor     r13d, r13d
.dy:    xor     ebx, ebx
.dx:    mov     eax, r13d
        imul    eax, FIRE_W
        add     eax, ebx
        movzx   eax, byte [r12+rax]
        lea     rdx, [heat_tab]
        mov     r8d, [rdx+rax*4]
        mov     edi, ebx
        imul    edi, r14d
        mov     esi, r13d
        imul    esi, r15d
        add     esi, VIS_TOP
        mov     edx, r14d
        mov     ecx, r15d
        call    fill_rect_raw
        inc     ebx
        cmp     ebx, FIRE_W
        jb      .dx
        inc     r13d
        cmp     r13d, FIRE_H
        jb      .dy
        pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; ---- 10: shockwave rings on every bass hit ----------------------------------
; ring record: radius, speed, hue, alive
pat_rings:
        push    rbx
        push    r12
        push    r13
        call    fade_area
        cmp     byte [onset], 0
        je      .upd
        ; spawn a ring
        lea     rbx, [rings]
        mov     ecx, NRINGS
.find:  cmp     dword [rbx+12], 0
        je      .spawn
        add     rbx, 16
        dec     ecx
        jnz     .find
        jmp     .upd
.spawn: mov     dword [rbx], 8
        mov     eax, [bass]
        shr     eax, 4
        add     eax, 6
        mov     [rbx+4], eax
        mov     eax, [vis_t]
        imul    eax, 37
        mov     [rbx+8], eax
        mov     dword [rbx+12], 1
.upd:   mov     r13d, [vw]
        shr     r13d, 1
        add     r13d, 40                     ; max radius
        lea     rbx, [rings]
        mov     r12d, NRINGS
.r:     cmp     dword [rbx+12], 0
        je      .rn
        mov     eax, [rbx+4]
        add     [rbx], eax
        mov     eax, [rbx]
        cmp     eax, r13d
        jb      @f
        mov     dword [rbx+12], 0
        jmp     .rn
@@:     mov     eax, [rbx+8]
        call    hue
        mov     edi, [vcx]
        mov     edx, [vcy]
        mov     esi, [rbx]
        call    circle
        mov     edi, [vcx]
        mov     edx, [vcy]
        mov     esi, [rbx]
        add     esi, 2
        mov     eax, [rbx+8]
        call    hue
        call    circle
.rn:    add     rbx, 16
        dec     r12d
        jnz     .r
        ; core glows with the current level
        mov     eax, [vis_t]
        call    hue
        mov     esi, [vu]
        shr     esi, 2
        add     esi, 2
        mov     edi, [vcx]
        mov     edx, [vcy]
        call    circle
        mov     esi, [bass]
        shr     esi, 3
        add     esi, 2
        mov     edi, [vcx]
        mov     edx, [vcy]
        mov     eax, [vis_t]
        add     eax, 128
        call    hue
        call    circle
        pop     r13
        pop     r12
        pop     rbx
        ret
