; ---------------------------------------------------------------------------
; synth.asm - 8-voice synth engine + key handling
; All integer math: 32-bit phase accumulators, 1024-entry sine table,
; Q24 envelopes. Output 48 kHz 16-bit stereo (mono duplicated).
; ---------------------------------------------------------------------------

synth_init:
        ; key -> (row, column) lookup
        lea     rdi, [key_pos]
        mov     ecx, 128
        mov     al, 0xFF
        rep     stosb
        lea     rsi, [row_keys]
        lea     rdi, [key_pos]
        xor     edx, edx                     ; row
.row:   xor     ecx, ecx                     ; col
.col:   movzx   eax, byte [rsi]
        inc     rsi
        test    eax, eax
        jz      .rowend
        mov     r8d, edx
        shl     r8d, 4
        or      r8d, ecx
        mov     [rdi+rax], r8b
        inc     ecx
        jmp     .col
.rowend:
        inc     edx
        cmp     edx, 3
        jb      .row
        ; Karplus-Strong buffers
        lea     rdi, [voices]
        lea     rax, [ks_buf]
        mov     ecx, NVOICES
.v:     mov     [rdi+V_KSBUF], rax
        add     rax, (KS_LEN_MAX+1)*2
        add     rdi, V_SIZE
        dec     ecx
        jnz     .v
        mov     dword [rng_state], 0x2545F491
        ret

; xorshift32 -> eax
rng_next:
        mov     eax, [rng_state]
        mov     ecx, eax
        shl     ecx, 13
        xor     eax, ecx
        mov     ecx, eax
        shr     ecx, 17
        xor     eax, ecx
        mov     ecx, eax
        shl     ecx, 5
        xor     eax, ecx
        mov     [rng_state], eax
        ret

; edi = key id ; eax = MIDI note, or -1
note_for_key:
        cmp     edi, 128
        jae     .none
        lea     rax, [key_pos]
        movzx   eax, byte [rax+rdi]
        cmp     eax, 0xFF
        je      .none
        mov     edx, eax
        shr     edx, 4                       ; row: 0 = Z row, 1 = A row, 2 = Q row
        and     eax, 15                      ; column
        mov     ecx, [layout]
        cmp     ecx, 1
        je      .scale
        cmp     ecx, 2
        je      .iso
        ; tracker / piano layout
        lea     rcx, [tracker_map]
        shl     edx, 4
        add     edx, eax
        movzx   eax, byte [rcx+rdx]
        cmp     eax, 0x80
        je      .none
        mov     ecx, [octave]
        inc     ecx
        imul    ecx, 12
        add     eax, ecx
        jmp     .clamp
.scale: ; row r, column c -> degree c of the scale, r octaves up
        mov     r8d, eax                     ; column
        imul    r9d, edx, 12                 ; row offset
        mov     ecx, [scale_idx]
        lea     r10, [scales]
        shl     ecx, 4
        add     r10, rcx                     ; scale record: len, then degrees
        movzx   ecx, byte [r10]
        mov     eax, r8d
        xor     edx, edx
        div     ecx                          ; eax = octaves, edx = degree
        imul    eax, 12
        movzx   edx, byte [r10+rdx+1]
        add     eax, edx
        add     eax, r9d
        mov     ecx, [octave]
        imul    ecx, 12
        add     eax, ecx
        jmp     .clamp
.iso:   ; isomorphic: right = +1 semitone, each row up = +4 (major third)
        shl     edx, 2
        add     eax, edx
        mov     ecx, [octave]
        inc     ecx
        imul    ecx, 12
        add     eax, ecx
.clamp: cmp     eax, 12
        jl      .none
        cmp     eax, 120
        jg      .none
        ret
.none:  mov     eax, -1
        ret

; edi = key id
note_on:
        push    rbx
        push    r12
        call    note_for_key
        test    eax, eax
        js      .ret
        mov     r12d, eax                    ; note
        ; pick a voice: free > oldest releasing > oldest
        lea     rbx, [voices]
        xor     r8, r8                       ; best releasing
        xor     r9, r9                       ; best any
        mov     r10d, -1                     ; stamps
        mov     r11d, -1
        mov     ecx, NVOICES
.find:  mov     eax, [rbx+V_STATE]
        test    eax, eax
        jz      .got
        mov     edx, [rbx+V_STAMP]
        cmp     edx, r11d
        jae     @f
        mov     r11d, edx
        mov     r9, rbx
@@:     cmp     eax, 3
        jne     @f
        cmp     edx, r10d
        jae     @f
        mov     r10d, edx
        mov     r8, rbx
@@:     add     rbx, V_SIZE
        dec     ecx
        jnz     .find
        mov     rbx, r9
        test    r8, r8
        jz      .got
        mov     rbx, r8
.got:   ; reset the voice (keep its KS buffer pointer)
        mov     rdx, [rbx+V_KSBUF]
        push    rdi
        mov     rdi, rbx
        xor     eax, eax
        mov     ecx, V_SIZE/8
        rep     stosq
        pop     rdi
        mov     [rbx+V_KSBUF], rdx
        mov     [rbx+V_KEY], edi
        mov     [rbx+V_NOTE], r12d
        inc     dword [note_serial]
        mov     eax, [note_serial]
        mov     [rbx+V_STAMP], eax
        mov     eax, [cur_instr]
        mov     [rbx+V_INSTR], eax
        shl     eax, 5
        lea     r8, [instruments]
        add     r8, rax
        mov     [rbx+V_IPTR], r8
        lea     rax, [note_inc]
        mov     eax, [rax+r12*4]
        mov     [rbx+V_INC1], eax
        mov     dword [rbx+V_ENV2], ENV_FULL
        mov     dword [rbx+V_ENV3], ENV_FULL
        mov     dword [rbx+V_LFSR], 1
        mov     ecx, [r8+I_ATK]
        cmp     ecx, ENV_FULL
        jb      @f
        mov     dword [rbx+V_ENV], ENV_FULL
        mov     dword [rbx+V_ATKDONE], 1
@@:     movzx   ecx, byte [r8+I_WAVE]
        mov     edx, eax
        shr     edx, 8                       ; inc/256 for detune
        cmp     ecx, WAVE_EPIANO
        jne     @f
        mov     [rbx+V_INC2], eax
        imul    ecx, eax, 14
        mov     [rbx+V_INC3], ecx
        jmp     .wset
@@:     cmp     ecx, WAVE_BELL
        jne     @f
        lea     ecx, [eax+eax*2]
        mov     r9d, eax
        shr     r9d, 1
        add     ecx, r9d                     ; 3.5x
        mov     [rbx+V_INC2], ecx
        jmp     .wset
@@:     cmp     ecx, WAVE_STRING
        jne     @f
        lea     ecx, [eax+edx]
        mov     [rbx+V_INC2], ecx
        mov     ecx, eax
        sub     ecx, edx
        mov     [rbx+V_INC3], ecx
        mov     dword [rbx+V_PH2], 0x55555555
        mov     dword [rbx+V_PH3], 0xAAAAAAAA
        jmp     .wset
@@:     cmp     ecx, WAVE_PLUCK
        jne     .wset
        ; delay length = one period = 2^32 / inc
        mov     ecx, eax
        xor     eax, eax
        mov     edx, 1
        div     ecx
        cmp     eax, KS_LEN_MAX
        jbe     @f
        mov     eax, KS_LEN_MAX
@@:     cmp     eax, 2
        jae     @f
        mov     eax, 2
@@:     mov     [rbx+V_KSLEN], eax
        mov     r12d, eax
        mov     r9, [rbx+V_KSBUF]
.fill:  call    rng_next
        sar     eax, 17
        mov     [r9], ax
        add     r9, 2
        dec     r12d
        jnz     .fill
.wset:  mov     dword [rbx+V_STATE], 1
.ret:   pop     r12
        pop     rbx
        ret

; edi = key id
note_off:
        lea     rdx, [voices]
        mov     ecx, NVOICES
.l:     cmp     dword [rdx+V_STATE], 1
        jne     .n
        cmp     [rdx+V_KEY], edi
        jne     .n
        mov     eax, 3
        cmp     byte [sustain], 0
        je      @f
        mov     eax, 2
@@:     mov     [rdx+V_STATE], eax
.n:     add     rdx, V_SIZE
        dec     ecx
        jnz     .l
        ret

sustain_release:
        lea     rdx, [voices]
        mov     ecx, NVOICES
.l:     cmp     dword [rdx+V_STATE], 2
        jne     @f
        mov     dword [rdx+V_STATE], 3
@@:     add     rdx, V_SIZE
        dec     ecx
        jnz     .l
        ret

; edi = destination (stereo int16), esi = frames
render_frames:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        mov     r12, rdi
        mov     r13d, esi
.frame: test    r13d, r13d
        jz      .done
        xor     r15d, r15d                   ; mix
        lea     rbx, [voices]
        mov     r14d, NVOICES
.voice: cmp     dword [rbx+V_STATE], 0
        je      @f
        call    voice_sample
        add     r15d, eax
@@:     add     rbx, V_SIZE
        dec     r14d
        jnz     .voice
        imul    r15d, [master_vol]
        sar     r15d, 9
        cmp     r15d, 32767
        jle     @f
        mov     r15d, 32767
@@:     cmp     r15d, -32767
        jge     @f
        mov     r15d, -32767
@@:     mov     [r12], r15w
        mov     [r12+2], r15w
        add     r12, 4
        ; scope / visualizer ring
        mov     eax, [scope_wp]
        lea     rcx, [scope_buf]
        mov     [rcx+rax*2], r15w
        inc     eax
        and     eax, SCOPE_LEN-1
        mov     [scope_wp], eax
        dec     r13d
        jmp     .frame
.done:  pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; sine of phase in eax -> eax (r9 = sin_tab)
macro SINE {
        shr     eax, 22
        movsx   eax, word [r9+rax*2]
}

; rbx = voice ; eax = enveloped sample
voice_sample:
        mov     r8, [rbx+V_IPTR]
        lea     r9, [sin_tab]
        ; ---- envelope ----
        mov     eax, [rbx+V_ENV]
        cmp     dword [rbx+V_STATE], 3
        jne     .held
        movzx   ecx, byte [r8+I_RELSH]
        mov     edx, eax
        shr     edx, cl
        inc     edx
        sub     eax, edx
        jmp     .envchk
.held:  cmp     dword [rbx+V_ATKDONE], 0
        jne     .decay
        add     eax, [r8+I_ATK]
        cmp     eax, ENV_FULL
        jb      .envst
        mov     eax, ENV_FULL
        mov     dword [rbx+V_ATKDONE], 1
        jmp     .envst
.decay: movzx   ecx, byte [r8+I_DECSH]
        test    ecx, ecx
        jz      .envst
        mov     edx, eax
        shr     edx, cl
        sub     eax, edx
.envchk:
        cmp     eax, 4096
        jg      .envst
        mov     dword [rbx+V_STATE], 0
        xor     eax, eax
        ret
.envst: mov     [rbx+V_ENV], eax

        ; ---- oscillator ----
        movzx   ecx, byte [r8+I_WAVE]
        cmp     ecx, WAVE_PULSE
        je      .pulse
        cmp     ecx, WAVE_TRI4
        je      .tri
        cmp     ecx, WAVE_NOISE
        je      .noise
        cmp     ecx, WAVE_EPIANO
        je      .epiano
        cmp     ecx, WAVE_ORGAN
        je      .organ
        cmp     ecx, WAVE_PLUCK
        je      .pluck
        cmp     ecx, WAVE_STRING
        je      .strings
        jmp     .bell

.pulse: mov     eax, [rbx+V_PH1]
        add     eax, [rbx+V_INC1]
        mov     [rbx+V_PH1], eax
        cmp     eax, [r8+I_PARAM]
        mov     eax, 24000
        jb      .post
        neg     eax
        jmp     .post

.tri:   mov     eax, [rbx+V_PH1]
        add     eax, [rbx+V_INC1]
        mov     [rbx+V_PH1], eax
        shr     eax, 27
        cmp     eax, 16
        jb      @f
        mov     ecx, 31
        sub     ecx, eax
        mov     eax, ecx
@@:     lea     eax, [eax*2-15]
        imul    eax, 2184
        jmp     .post

.noise: mov     eax, [rbx+V_INC1]
        shl     rax, 4                       ; clock the LFSR at 16x note frequency
        mov     ecx, [rbx+V_PH1]
        add     rax, rcx
        mov     [rbx+V_PH1], eax
        shr     rax, 32
        mov     ecx, eax                     ; number of LFSR clocks
        mov     eax, [rbx+V_LFSR]
        jrcxz   .nout
.nclk:  mov     edx, eax
        shr     edx, 1
        xor     edx, eax
        and     edx, 1
        shr     eax, 1
        shl     edx, 14
        or      eax, edx
        loop    .nclk
        mov     [rbx+V_LFSR], eax
.nout:  test    eax, 1
        mov     eax, 20000
        jnz     .post
        neg     eax
        jmp     .post

.epiano:
        ; 2-op FM, modulator 1:1 with a fast-decaying index, plus a 14:1 "tine"
        mov     ecx, [rbx+V_ENV2]
        mov     edx, ecx
        shr     edx, 13
        sub     ecx, edx
        mov     [rbx+V_ENV2], ecx
        mov     eax, [rbx+V_PH2]
        add     eax, [rbx+V_INC2]
        mov     [rbx+V_PH2], eax
        SINE
        shr     ecx, 9
        imul    eax, ecx                     ; +-2^30 = +-pi/2 deviation
        mov     edx, [rbx+V_PH1]
        add     edx, [rbx+V_INC1]
        mov     [rbx+V_PH1], edx
        add     eax, edx
        SINE
        mov     r10d, eax
        mov     ecx, [rbx+V_ENV3]
        mov     edx, ecx
        shr     edx, 10
        sub     ecx, edx
        mov     [rbx+V_ENV3], ecx
        mov     eax, [rbx+V_PH3]
        add     eax, [rbx+V_INC3]
        mov     [rbx+V_PH3], eax
        SINE
        shr     ecx, 9
        imul    eax, ecx
        sar     eax, 17
        add     eax, r10d
        jmp     .post

.organ: ; drawbars: harmonics 1,2,3,4,6,8
        mov     r10d, [rbx+V_PH1]
        add     r10d, [rbx+V_INC1]
        mov     [rbx+V_PH1], r10d
        xor     r11d, r11d
        lea     rsi, [organ_bars]
.bar:   movzx   ecx, byte [rsi]
        test    ecx, ecx
        jz      .bardone
        mov     eax, r10d
        imul    eax, ecx
        SINE
        movzx   ecx, byte [rsi+1]
        imul    eax, ecx
        add     r11d, eax
        add     rsi, 2
        jmp     .bar
.bardone:
        imul    eax, r11d, 21
        sar     eax, 10
        jmp     .post

.pluck: ; Karplus-Strong: delay line + averaging filter
        mov     rsi, [rbx+V_KSBUF]
        mov     ecx, [rbx+V_KSPOS]
        movsx   eax, word [rsi+rcx*2]
        lea     edx, [ecx+1]
        cmp     edx, [rbx+V_KSLEN]
        jb      @f
        xor     edx, edx
@@:     movsx   r10d, word [rsi+rdx*2]
        add     r10d, eax
        sar     r10d, 1
        mov     r11d, r10d
        sar     r11d, 9
        sub     r10d, r11d
        mov     [rsi+rcx*2], r10w
        mov     [rbx+V_KSPOS], edx
        jmp     .post

.strings:
        mov     eax, [rbx+V_PH1]
        add     eax, [rbx+V_INC1]
        mov     [rbx+V_PH1], eax
        sub     eax, 0x80000000
        sar     eax, 16
        mov     r10d, eax
        mov     eax, [rbx+V_PH2]
        add     eax, [rbx+V_INC2]
        mov     [rbx+V_PH2], eax
        sub     eax, 0x80000000
        sar     eax, 16
        add     r10d, eax
        mov     eax, [rbx+V_PH3]
        add     eax, [rbx+V_INC3]
        mov     [rbx+V_PH3], eax
        sub     eax, 0x80000000
        sar     eax, 16
        add     r10d, eax
        imul    r10d, 11
        sar     r10d, 5
        mov     eax, [rbx+V_LP]              ; one-pole low-pass
        sub     r10d, eax
        sar     r10d, 2
        add     eax, r10d
        mov     [rbx+V_LP], eax
        jmp     .post

.bell:  ; FM 3.5:1, slowly decaying index
        mov     ecx, [rbx+V_ENV2]
        mov     edx, ecx
        shr     edx, 15
        sub     ecx, edx
        mov     [rbx+V_ENV2], ecx
        mov     eax, [rbx+V_PH2]
        add     eax, [rbx+V_INC2]
        mov     [rbx+V_PH2], eax
        SINE
        shr     ecx, 9
        imul    eax, ecx
        add     eax, eax
        mov     edx, [rbx+V_PH1]
        add     edx, [rbx+V_INC1]
        mov     [rbx+V_PH1], edx
        add     eax, edx
        SINE

.post:  imul    eax, [r8+I_GAIN]
        sar     eax, 8
        mov     ecx, [rbx+V_ENV]
        cmp     byte [r8+I_8BIT], 0
        je      @f
        and     ecx, 0x1F00000               ; 16-step volume, like old sound chips
@@:     movsxd  rax, eax
        imul    rax, rcx
        sar     rax, 24
        cmp     byte [r8+I_8BIT], 0
        je      @f
        and     eax, 0xFFFFFF00              ; 8-bit sample resolution
@@:     ret

; ---------------------------------------------------------------------------
; on_key: edi = key id, esi = 1 pressed / 0 released
; ---------------------------------------------------------------------------
on_key:
        cmp     edi, 0x39                    ; space = sustain pedal
        jne     .notsp
        mov     [sustain], sil
        test    esi, esi
        jnz     .ret
        jmp     sustain_release
.notsp: test    esi, esi
        jz      .release
        cmp     edi, 0x01
        je      reboot
        cmp     edi, 0x3B
        je      .f1
        cmp     edi, 0x3C
        je      .f2
        cmp     edi, 0x3D
        je      .f3
        cmp     dword [ui_mode], 2
        jne     .nomd
        cmp     edi, 0x1C                    ; Enter: auto-cycle on / off
        jne     .nomd
        xor     byte [md_auto], 1
        ret
.nomd:
        cmp     edi, 0x0F
        je      .tab
        cmp     edi, 0x0C
        je      .voldn
        cmp     edi, 0x0D
        je      .volup
        cmp     edi, 0xCB
        je      .left
        cmp     edi, 0xCD
        je      .right
        cmp     edi, 0xC8
        je      .up
        cmp     edi, 0xD0
        je      .down
        cmp     edi, 0x02
        jb      .note
        cmp     edi, 0x0B
        ja      .note
        lea     eax, [edi-2]                 ; number row: 1..9,0 -> 0..9
        cmp     dword [ui_mode], 0
        jne     @f
        mov     [cur_instr], eax
        ret
@@:     cmp     dword [ui_mode], 2
        jne     @f
        jmp     md_select
@@:     mov     [vis_pattern], eax
        ret
.note:  jmp     note_on
.release:
        jmp     note_off
.f1:    mov     dword [ui_mode], 0
        ret
.f2:    mov     dword [ui_mode], 1
        ret
.f3:    mov     dword [ui_mode], 2
        ret
.tab:   cmp     dword [ui_mode], 0
        jne     @f
        mov     eax, [layout]
        inc     eax
        cmp     eax, 3
        jb      .settab
        xor     eax, eax
.settab:
        mov     [layout], eax
        ret
@@:     mov     eax, [vis_src]              ; MIX -> MIC -> SYNTH -> MIX
        inc     eax
        cmp     eax, 3
        jb      @f
        xor     eax, eax
@@:     mov     [vis_src], eax
        ret
.voldn: mov     eax, [master_vol]
        sub     eax, 16
        jns     @f
        xor     eax, eax
@@:     mov     [master_vol], eax
        ret
.volup: mov     eax, [master_vol]
        add     eax, 16
        cmp     eax, 1024
        jbe     @f
        mov     eax, 1024
@@:     mov     [master_vol], eax
        ret
.left:  cmp     dword [ui_mode], 0
        jne     .pprev
        cmp     dword [octave], 1
        jbe     .ret
        dec     dword [octave]
        ret
.pprev: cmp     dword [ui_mode], 2
        jne     @f
        mov     eax, [md_cur]
        dec     eax
        jns     md_select
        mov     eax, MD_NPRESETS-1
        jmp     md_select
@@:     mov     eax, [vis_pattern]
        dec     eax
        jns     @f
        mov     eax, VIS_COUNT-1
@@:     mov     [vis_pattern], eax
        ret
.right: cmp     dword [ui_mode], 0
        jne     .pnext
        cmp     dword [octave], 6
        jae     .ret
        inc     dword [octave]
        ret
.pnext: cmp     dword [ui_mode], 2
        jne     @f
        mov     eax, [md_cur]
        inc     eax
        cmp     eax, MD_NPRESETS
        jb      md_select
        xor     eax, eax
        jmp     md_select
@@:     mov     eax, [vis_pattern]
        inc     eax
        cmp     eax, VIS_COUNT
        jb      @f
        xor     eax, eax
@@:     mov     [vis_pattern], eax
        ret
.up:    cmp     dword [ui_mode], 0
        jne     .gup
        mov     eax, [scale_idx]
        inc     eax
        cmp     eax, NSCALES
        jb      @f
        xor     eax, eax
@@:     mov     [scale_idx], eax
        ret
.gup:   cmp     dword [vis_gain_sh], 0
        je      .ret
        dec     dword [vis_gain_sh]
        ret
.down:  cmp     dword [ui_mode], 0
        jne     .gdn
        mov     eax, [scale_idx]
        dec     eax
        jns     @f
        mov     eax, NSCALES-1
@@:     mov     [scale_idx], eax
        ret
.gdn:   cmp     dword [vis_gain_sh], 4
        jae     .ret
        inc     dword [vis_gain_sh]
        ret
.ret:   ret
