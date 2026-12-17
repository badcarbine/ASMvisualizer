; ---------------------------------------------------------------------------
; ui.asm - screen layout for both modes
; ---------------------------------------------------------------------------
VIS_TOP    = 56
VIS_BOTTOM = 40
KEY_SZ     = 62
KEY_STEP   = 70
KEYS_Y     = 150

; helper: draw text and continue at the returned x
macro TEXT x, y, str, scale, color {
        mov     edi, x
        mov     esi, y
        lea     rdx, [str]
        mov     ecx, scale
        mov     r8d, color
        call    draw_str
}
macro TEXTR y, scale, color {           ; rdx = string, continue at r12d
        mov     edi, r12d
        mov     esi, y
        mov     ecx, scale
        mov     r8d, color
        call    draw_str
        mov     r12d, eax
}

ui_draw:
        push    rbx
        push    r12
        push    r13
        push    r14
        mov     eax, [ui_mode]
        cmp     eax, [ui_last_mode]
        je      @f
        mov     [ui_last_mode], eax
        mov     dword [vis_last], -1
@@:     cmp     dword [ui_mode], 0
        jne     .vis
        call    draw_synth
        jmp     .done
.vis:   cmp     dword [ui_mode], 2
        je      .md
        call    draw_vis
        jmp     .done
.md:    call    draw_md
.done:  pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

draw_header:     ; rdx = title string
        push    rdx
        xor     edi, edi
        xor     esi, esi
        mov     edx, [scr_w]
        mov     ecx, 48
        mov     r8d, C_PANEL
        call    fill_rect
        pop     rdx
        mov     edi, 16
        mov     esi, 8
        mov     ecx, 2
        mov     r8d, C_ACCENT
        call    draw_str
        mov     edi, [scr_w]
        sub     edi, 8*36+16
        mov     esi, 16
        lea     rdx, [s_modes]
        mov     ecx, 1
        mov     r8d, C_DIM
        call    draw_str
        ret

draw_footer:     ; rdx = help string
        push    rdx
        xor     edi, edi
        mov     esi, [scr_h]
        sub     esi, VIS_BOTTOM
        mov     edx, [scr_w]
        mov     ecx, VIS_BOTTOM
        mov     r8d, C_PANEL
        call    fill_rect
        pop     rdx
        mov     edi, 16
        mov     esi, [scr_h]
        sub     esi, 37
        mov     ecx, 1
        mov     r8d, C_DIM
        call    draw_str
        ret

; ---------------------------------------------------------------------------
draw_synth:
        xor     edi, edi
        xor     esi, esi
        mov     edx, [scr_w]
        mov     ecx, [scr_h]
        mov     r8d, C_BG
        call    fill_rect
        lea     rdx, [s_title_synth]
        call    draw_header
        lea     rdx, [s_help_synth]
        call    draw_footer

        ; current instrument
        mov     r12d, 40
        lea     rdx, [s_instr]
        TEXTR   66, 2, C_DIM
        mov     edi, [cur_instr]
        inc     edi
        cmp     edi, 10
        jb      @f
        xor     edi, edi
@@:     call    fmt_dec
        TEXTR   66, 2, C_ACCENT
        add     r12d, 16
        mov     eax, [cur_instr]
        shl     eax, 5
        lea     rbx, [instruments]
        add     rbx, rax
        mov     rdx, [rbx+I_NAME]
        TEXTR   66, 2, C_TEXT
        add     r12d, 16
        lea     rdx, [s_16bit]
        cmp     byte [rbx+I_8BIT], 0
        je      @f
        lea     rdx, [s_8bit]
@@:     TEXTR   66, 2, C_GOOD

        ; layout / octave / scale / sustain / volume
        mov     r12d, 40
        lea     rdx, [s_layout]
        TEXTR   104, 1, C_DIM
        mov     eax, [layout]
        lea     rcx, [layout_names]
        mov     rdx, [rcx+rax*8]
        TEXTR   104, 1, C_TEXT
        lea     rdx, [s_octave]
        TEXTR   104, 1, C_DIM
        mov     edi, [octave]
        call    fmt_dec
        TEXTR   104, 1, C_TEXT
        lea     rdx, [s_scale]
        TEXTR   104, 1, C_DIM
        mov     eax, [scale_idx]
        lea     rcx, [scale_names]
        mov     rdx, [rcx+rax*8]
        mov     r8d, C_TEXT
        cmp     dword [layout], 1
        je      @f
        mov     r8d, C_DIM
@@:     mov     edi, r12d
        mov     esi, 104
        mov     ecx, 1
        call    draw_str
        mov     r12d, eax
        lea     rdx, [s_sustain]
        TEXTR   104, 1, C_DIM
        lea     rdx, [s_off]
        mov     r8d, C_DIM
        cmp     byte [sustain], 0
        je      @f
        lea     rdx, [s_on]
        mov     r8d, C_GOOD
@@:     mov     edi, r12d
        mov     esi, 104
        mov     ecx, 1
        call    draw_str
        mov     r12d, eax
        lea     rdx, [s_vol]
        TEXTR   104, 1, C_DIM
        mov     edi, [master_vol]
        call    fmt_dec
        TEXTR   104, 1, C_TEXT

        call    draw_keys
        call    draw_instr_list
        call    draw_small_scope
        call    draw_audio_status
        ret

; the three letter rows as keys, lit while held
draw_keys:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        lea     r15, [row_keys_ui]           ; Q row, A row, Z row (top to bottom)
        xor     r13d, r13d                   ; visual row
.row:   xor     r14d, r14d                   ; column
.key:   movzx   ebx, byte [r15]
        inc     r15
        test    ebx, ebx
        jz      .rowend
        ; x = 40 + row*24 + col*KEY_STEP ; y = KEYS_Y + row*KEY_STEP
        mov     r12d, r13d
        imul    r12d, 24
        add     r12d, 40
        mov     eax, r14d
        imul    eax, KEY_STEP
        add     r12d, eax
        mov     edi, ebx
        call    note_for_key
        mov     [tmp_note], eax
        mov     r8d, C_KEY
        test    eax, eax
        jns     @f
        mov     r8d, C_KEYOFF
@@:     lea     rcx, [key_down]
        cmp     byte [rcx+rbx], 0
        je      @f
        mov     r8d, C_KEYLIT
@@:     mov     edi, r12d
        mov     esi, r13d
        imul    esi, KEY_STEP
        add     esi, KEYS_Y
        mov     edx, KEY_SZ
        mov     ecx, KEY_SZ
        call    fill_rect
        ; letter
        lea     rcx, [scancode_letter]
        movzx   eax, byte [rcx+rbx]
        mov     word [tmp_str], ax
        mov     edi, r12d
        add     edi, 8
        mov     esi, r13d
        imul    esi, KEY_STEP
        add     esi, KEYS_Y+2
        lea     rdx, [tmp_str]
        mov     ecx, 2
        mov     r8d, C_TEXT
        call    draw_str
        ; note name
        mov     eax, [tmp_note]
        test    eax, eax
        js      .next
        call    note_name
        mov     edi, r12d
        add     edi, 8
        mov     esi, r13d
        imul    esi, KEY_STEP
        add     esi, KEYS_Y+40
        mov     ecx, 1
        mov     r8d, C_ACCENT
        call    draw_str
.next:  inc     r14d
        jmp     .key
.rowend:
        inc     r13d
        cmp     r13d, 3
        jb      .row
        pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; eax = MIDI note -> rdx = "C#4" style name
note_name:
        lea     rdx, [tmp_name]
        mov     ecx, 12
        push    rdx
        xor     edx, edx
        div     ecx                          ; eax = octave+1, edx = pitch class
        lea     rcx, [note_letters]
        mov     cx, [rcx+rdx*2]
        pop     rdx
        mov     [rdx], cx
        dec     eax
        add     al, '0'
        mov     [rdx+2], al
        mov     byte [rdx+3], 0
        cmp     byte [rdx+1], '-'            ; natural: "C4" instead of "C-4"
        jne     @f
        mov     [rdx+1], al
        mov     byte [rdx+2], 0
@@:     ret

draw_instr_list:
        push    rbx
        push    r12
        push    r13
        mov     r13d, [scr_w]
        sub     r13d, 400
        TEXT    r13d, KEYS_Y-26, s_instr_hdr, 1, C_DIM
        xor     ebx, ebx
.l:     mov     r12d, ebx
        imul    r12d, 20
        add     r12d, KEYS_Y
        cmp     ebx, [cur_instr]
        jne     @f
        mov     edi, r13d
        sub     edi, 6
        lea     esi, [r12d-2]
        mov     edx, 380
        mov     ecx, 20
        mov     r8d, C_PANEL
        call    fill_rect
@@:     lea     edi, [ebx+1]
        cmp     edi, 10
        jb      @f
        xor     edi, edi
@@:     call    fmt_dec
        mov     edi, r13d
        mov     esi, r12d
        mov     ecx, 1
        mov     r8d, C_ACCENT
        call    draw_str
        mov     eax, ebx
        shl     eax, 5
        lea     rcx, [instruments]
        add     rcx, rax
        push    rcx
        mov     rdx, [rcx+I_NAME]
        lea     edi, [r13d+32]
        mov     esi, r12d
        mov     ecx, 1
        mov     r8d, C_TEXT
        call    draw_str
        pop     rcx
        lea     rdx, [s_16bit]
        mov     r8d, C_DIM
        cmp     byte [rcx+I_8BIT], 0
        je      @f
        lea     rdx, [s_8bit]
@@:     lea     edi, [r13d+260]
        mov     esi, r12d
        mov     ecx, 1
        call    draw_str
        inc     ebx
        cmp     ebx, 10
        jb      .l
        pop     r13
        pop     r12
        pop     rbx
        ret

; synth output scope (no auto gain, so it shows the real level)
SC_Y = 380
SC_H = 200
draw_small_scope:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        mov     r14d, [scr_w]
        sub     r14d, 80                     ; width
        mov     edi, 40
        mov     esi, SC_Y
        mov     edx, r14d
        mov     ecx, SC_H
        mov     r8d, C_PANEL
        call    fill_rect
        mov     edi, 40
        mov     esi, SC_Y+SC_H/2
        mov     edx, r14d
        mov     ecx, 1
        mov     r8d, C_GRID
        call    fill_rect
        TEXT    48, SC_Y+4, s_scope, 1, C_DIM
        ; newest 2048 samples, trigger on a rising zero crossing
        mov     r15d, [scope_wp]
        sub     r15d, 2048
        and     r15d, SCOPE_LEN-1
        lea     r13, [scope_buf]
        mov     ecx, 1
.tr:    lea     eax, [r15d+ecx-1]
        and     eax, SCOPE_LEN-1
        cmp     word [r13+rax*2], 0
        jge     .trn
        lea     eax, [r15d+ecx]
        and     eax, SCOPE_LEN-1
        cmp     word [r13+rax*2], 0
        jge     .trok
.trn:   inc     ecx
        cmp     ecx, 1024
        jb      .tr
        xor     ecx, ecx
.trok:  add     r15d, ecx
        lea     r8, [pal]
        mov     eax, [r8+C_SCOPE*4]
        mov     [tmp_color], eax
        xor     ebx, ebx
        mov     r12d, SC_Y+SC_H/2
.l:     cmp     ebx, r14d
        jae     .done
        mov     eax, ebx
        shl     eax, 10
        xor     edx, edx
        div     r14d
        add     eax, r15d
        and     eax, SCOPE_LEN-1
        movsx   eax, word [r13+rax*2]
        imul    eax, SC_H/2-4
        sar     eax, 15
        mov     ecx, SC_Y+SC_H/2
        sub     ecx, eax
        push    rcx
        lea     edi, [ebx+39]
        mov     esi, r12d
        lea     edx, [ebx+40]
        mov     r8d, [tmp_color]
        call    line_any
        pop     r12
        inc     ebx
        jmp     .l
.done:  pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; line_any: like line, but clipped to the whole screen instead of the vis area
line_any:
        mov     byte [plot_noclip], 1
        call    line
        mov     byte [plot_noclip], 0
        ret

draw_audio_status:
        push    rbx
        push    r12
        push    r13
        mov     r12d, 40
        mov     r13d, [scr_h]
        sub     r13d, VIS_BOTTOM+52
        lea     rdx, [s_audio]
        TEXTR   r13d, 1, C_DIM
        mov     rdx, [hda_msg]
        mov     r8d, C_GOOD
        cmp     byte [hda_ok], 0
        jne     @f
        mov     r8d, C_WARN
@@:     mov     edi, r12d
        mov     esi, r13d
        mov     ecx, 1
        call    draw_str
        mov     r12d, eax
        cmp     dword [hda_pciid], 0
        je      .ret
        lea     rdx, [s_ctrl]
        TEXTR   r13d, 1, C_DIM
        mov     edi, [hda_pciid]
        mov     esi, 8
        call    fmt_hex
        TEXTR   r13d, 1, C_TEXT
        lea     rdx, [s_codec]
        TEXTR   r13d, 1, C_DIM
        mov     edi, [hda_codec_vid]
        mov     esi, 8
        call    fmt_hex
        TEXTR   r13d, 1, C_TEXT
        ; outputs: pin->dac pairs
        lea     rdx, [s_outs]
        TEXTR   r13d, 1, C_DIM
        xor     ebx, ebx
.o:     cmp     ebx, [n_outs]
        jae     .mic
        lea     rax, [out_pin]
        mov     edi, [rax+rbx*4]
        mov     esi, 2
        call    fmt_hex
        TEXTR   r13d, 1, C_TEXT
        lea     rdx, [s_arrow]
        TEXTR   r13d, 1, C_DIM
        lea     rax, [out_dac]
        mov     edi, [rax+rbx*4]
        mov     esi, 2
        call    fmt_hex
        TEXTR   r13d, 1, C_TEXT
        add     r12d, 8
        inc     ebx
        jmp     .o
.mic:   ; second line: mic path, stream positions, counters
        mov     r12d, 40
        add     r13d, 20
        lea     rdx, [s_mic]
        TEXTR   r13d, 1, C_DIM
        cmp     byte [mic_ok], 0
        jne     @f
        lea     rdx, [s_none]
        TEXTR   r13d, 1, C_WARN
        jmp     .pos
@@:     mov     edi, [mic_pin]
        mov     esi, 2
        call    fmt_hex
        TEXTR   r13d, 1, C_TEXT
        lea     rdx, [s_arrow]
        TEXTR   r13d, 1, C_DIM
        mov     edi, [mic_adc]
        mov     esi, 2
        call    fmt_hex
        TEXTR   r13d, 1, C_TEXT
        lea     rdx, [s_builtin]
        cmp     dword [mic_conn], 2
        jae     @f
        lea     rdx, [s_jack]
@@:     TEXTR   r13d, 1, C_DIM
.pos:   lea     rdx, [s_lpib]
        TEXTR   r13d, 1, C_DIM
        mov     edi, [aud_lpib]
        mov     esi, 4
        call    fmt_hex
        TEXTR   r13d, 1, C_TEXT
        lea     rdx, [s_slash]
        TEXTR   r13d, 1, C_DIM
        mov     edi, [mic_lpib]
        mov     esi, 4
        call    fmt_hex
        TEXTR   r13d, 1, C_TEXT
        lea     rdx, [s_underruns]
        TEXTR   r13d, 1, C_DIM
        mov     edi, [aud_underruns]
        call    fmt_dec
        TEXTR   r13d, 1, C_TEXT
        lea     rdx, [s_timeouts]
        TEXTR   r13d, 1, C_DIM
        mov     edi, [hda_timeouts]
        call    fmt_dec
        TEXTR   r13d, 1, C_TEXT
        lea     rdx, [s_fps]
        TEXTR   r13d, 1, C_DIM
        mov     edi, [fps]
        call    fmt_dec
        TEXTR   r13d, 1, C_TEXT
.ret:   pop     r13
        pop     r12
        pop     rbx
        ret

; ---------------------------------------------------------------------------
; source, sensitivity, mic level and volume in the footer (F2 and F3)
draw_vis_status:
        push    r12
        push    r13
        mov     r12d, 16                     ; second footer line
        mov     r13d, [scr_h]
        sub     r13d, 19
        lea     rdx, [s_src]
        TEXTR   r13d, 1, C_DIM
        lea     rdx, [s_src_synth]
        mov     r8d, C_TEXT
        cmp     byte [vis_from_mic], 0
        je      @f
        lea     rdx, [s_src_mic]
        mov     r8d, C_GOOD
        cmp     byte [vis_from_mic], 1
        je      @f
        lea     rdx, [s_src_mix]
@@:     cmp     dword [vis_src], 2
        je      @f
        cmp     byte [mic_running], 0
        jne     @f
        lea     rdx, [s_src_nomic]
        mov     r8d, C_WARN
@@:     mov     edi, r12d
        mov     esi, r13d
        mov     ecx, 1
        call    draw_str
        mov     r12d, eax
        lea     rdx, [s_sens]
        TEXTR   r13d, 1, C_DIM
        mov     edi, 4
        sub     edi, [vis_gain_sh]
        call    fmt_dec
        TEXTR   r13d, 1, C_TEXT
        ; raw mic peak (0-32767) since last frame: shows whether the
        ; microphone delivers anything at all
        lea     rdx, [s_miclvl]
        TEXTR   r13d, 1, C_DIM
        mov     edi, [mic_peak]
        mov     dword [mic_peak], 0
        call    fmt_dec
        TEXTR   r13d, 1, C_TEXT
        lea     rdx, [s_vol]
        TEXTR   r13d, 1, C_DIM
        mov     edi, [master_vol]
        call    fmt_dec
        TEXTR   r13d, 1, C_TEXT
        pop     r13
        pop     r12
        ret

draw_vis:
        push    rbx
        push    r12
        push    r13
        call    vis_analyze
        call    vis_render
        lea     rdx, [s_title_vis]
        call    draw_header
        lea     rdx, [s_help_vis]
        call    draw_footer
        ; pattern number + name, source, sensitivity
        mov     r12d, 260
        lea     rdx, [s_lbr]
        TEXTR   8, 2, C_DIM
        mov     edi, [vis_pattern]
        inc     edi
        cmp     edi, 10
        jb      @f
        xor     edi, edi
@@:     call    fmt_dec
        TEXTR   8, 2, C_ACCENT
        lea     rdx, [s_rbr]
        TEXTR   8, 2, C_DIM
        mov     eax, [vis_pattern]
        lea     rcx, [vis_names]
        mov     rdx, [rcx+rax*8]
        TEXTR   8, 2, C_TEXT
        call    draw_vis_status
        pop     r13
        pop     r12
        pop     rbx
        ret

; F3: MilkDrop-style feedback visualizer
draw_md:
        push    rbx
        push    r12
        push    r13
        call    vis_analyze
        call    md_frame
        lea     rdx, [s_title_md]
        call    draw_header
        lea     rdx, [s_help_md]
        call    draw_footer
        mov     r12d, 240
        lea     rdx, [s_lbr]
        TEXTR   8, 2, C_DIM
        mov     edi, [md_cur]
        inc     edi
        call    fmt_dec
        TEXTR   8, 2, C_ACCENT
        lea     rdx, [s_rbr]
        TEXTR   8, 2, C_DIM
        mov     eax, [md_cur]
        lea     rcx, [md_presets]
        mov     rcx, [rcx+rax*8]
        mov     rdx, [rcx]
        TEXTR   8, 2, C_TEXT
        lea     rdx, [s_md_auto]
        mov     r8d, C_GOOD
        cmp     byte [md_auto], 0
        jne     @f
        lea     rdx, [s_md_manual]
        mov     r8d, C_DIM
@@:     mov     edi, r12d
        add     edi, 24
        mov     esi, 16
        mov     ecx, 1
        call    draw_str
        call    draw_vis_status
        pop     r13
        pop     r12
        pop     rbx
        ret
