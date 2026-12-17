; ---------------------------------------------------------------------------
; md.asm - MilkDrop-style feedback visualizer (F3)
;
; An adaptation of the rendering model of MilkDrop / MilkDrop3
; (https://github.com/milkdrop2077/MilkDrop3, BSD 3-Clause,
; Copyright (c) 2018 Maxim Volskiy and individual contributors; MilkDrop 2
; by Ryan Geiss). Each frame, like MilkDrop:
;
;   1. bass / mid / treb are measured relative to their long-term average
;   2. the current preset's parameters are evaluated (and blended with the
;      previous preset for two seconds after a switch)
;   3. a warp mesh is computed with MilkDrop's per-vertex motion equations:
;      zoom^(zoomexp^(rad*2-1)), stretch sx/sy about cx/cy, the four animated
;      warp terms, rotation, translation dx/dy, aspect correction
;   4. last frame is resampled through the mesh (bilinear) and dimmed by decay
;   5. the waveform is drawn on top (MilkDrop wave modes 0-8)
;   6. outer border, darken-center
;   7. composite: echo (zoomed / mirrored second copy), gamma
;   8. bilinear upscale to the screen
;
; The frame is kept at 400 x ~200 pixels in memory after the DMA buffers and
; becomes next frame's input, which gives the trails and tunnels. There is no
; preset-code compiler: presets are base values plus modulators, generated
; by tools/mdpresets.py into mdpresets.inc.
; ---------------------------------------------------------------------------

MD_W     = 400
MD_HMAX  = 304
MD_GX    = MD_W / 8                 ; mesh cells are 8 x 8 pixels
MD_BUFSZ = 0x77000                  ; >= MD_W * MD_HMAX * 4
MD_OFF   = 0x10000                  ; buffers start this far into the DMA area

; ---------------------------------------------------------------------------
; x87 helpers: xmm0 in, xmm0 out
; ---------------------------------------------------------------------------
f_sin:  movss   [md_ftmp], xmm0
        fld     dword [md_ftmp]
        fsin
        fstp    dword [md_ftmp]
        movss   xmm0, [md_ftmp]
        ret
f_cos:  movss   [md_ftmp], xmm0
        fld     dword [md_ftmp]
        fcos
        fstp    dword [md_ftmp]
        movss   xmm0, [md_ftmp]
        ret
; st0 = x  ->  st0 = 2^x
x87_exp2:
        fld     st0
        frndint
        fsub    st1, st0                     ; st1 = fraction
        fxch
        f2xm1
        fld1
        faddp
        fscale
        fstp    st1
        ret
f_exp2: movss   [md_ftmp], xmm0
        fld     dword [md_ftmp]
        call    x87_exp2
        fstp    dword [md_ftmp]
        movss   xmm0, [md_ftmp]
        ret
; xmm0 = a (> 0), xmm1 = b  ->  a^b
f_pow:  movss   [md_ftmp], xmm1
        movss   [md_ftmp+4], xmm0
        fld     dword [md_ftmp]
        fld     dword [md_ftmp+4]
        fyl2x
        call    x87_exp2
        fstp    dword [md_ftmp]
        movss   xmm0, [md_ftmp]
        ret

; call audio_pump from inside the renderer, keeping every register
md_pump:
        push    rax
        push    rcx
        push    rdx
        push    rbx
        push    rbp
        push    rsi
        push    rdi
        push    r8
        push    r9
        push    r10
        push    r11
        push    r12
        push    r13
        push    r14
        push    r15
        call    audio_pump
        pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     r11
        pop     r10
        pop     r9
        pop     r8
        pop     rdi
        pop     rsi
        pop     rbp
        pop     rbx
        pop     rdx
        pop     rcx
        pop     rax
        ret

; ---------------------------------------------------------------------------
md_init:
        fninit
        mov     eax, [vis_y1]
        sub     eax, VIS_TOP
        mov     [md_ah], eax
        imul    eax, MD_W
        xor     edx, edx
        div     dword [scr_w]
        and     eax, -8
        cmp     eax, 64
        jge     @f
        mov     eax, 64
@@:     cmp     eax, MD_HMAX
        jle     @f
        mov     eax, MD_HMAX
@@:     mov     [md_h], eax
        shr     eax, 3
        mov     [md_gy], eax
        cvtsi2ss xmm0, dword [md_h]
        divss   xmm0, [c_mdw]
        movss   [md_aspy], xmm0
        mov     eax, dword [dma_base]
        add     rax, MD_OFF
        mov     [md_src], rax
        add     rax, MD_BUFSZ
        mov     [md_dst], rax
        add     rax, MD_BUFSZ
        mov     [md_comp], rax
        ; horizontal upscale table: source pixel and weights per screen column
        xor     ebx, ebx
.x:     lea     eax, [rbx*2+1]
        imul    eax, MD_W*128
        xor     edx, edx
        div     dword [scr_w]
        sub     eax, 128
        jns     @f
        xor     eax, eax
@@:     mov     ecx, eax
        shr     ecx, 8                       ; x0
        and     eax, 255                     ; fx
        cmp     ecx, MD_W-2
        jbe     @f
        mov     ecx, MD_W-2
        mov     eax, 255
@@:     lea     rdx, [md_xi]
        mov     [rdx+rbx*4], ecx
        mov     edx, ebx
        shl     edx, 4
        lea     rdi, [md_xw]
        add     rdi, rdx
        mov     ecx, 256
        sub     ecx, eax
        mov     [rdi], cx
        mov     [rdi+2], cx
        mov     [rdi+4], cx
        mov     [rdi+6], cx
        mov     [rdi+8], ax
        mov     [rdi+10], ax
        mov     [rdi+12], ax
        mov     [rdi+14], ax
        inc     ebx
        cmp     ebx, [scr_w]
        jb      .x
        call    read_tsc
        mov     [md_t0], rax
        mov     eax, [c_one]
        mov     [md_blend], eax
        mov     byte [md_inited], 1
        ret

; ---------------------------------------------------------------------------
; one frame; vis_analyze has already run
; ---------------------------------------------------------------------------
md_frame:
        push    rbx
        push    rbp
        push    r12
        push    r13
        push    r14
        push    r15
        cmp     byte [md_inited], 0
        jne     @f
        call    md_init
@@:     ; time in seconds
        call    read_tsc
        sub     rax, [md_t0]
        cvtsi2sd xmm0, rax
        cvtsi2sd xmm1, qword [tsc_per_ms]
        mulsd   xmm1, [c_1000d]
        divsd   xmm0, xmm1
        cvtsd2ss xmm0, xmm0
        movss   [md_t], xmm0
        call    md_bands
        call    md_step
        call    md_mesh
        call    md_pump
        call    md_warp
        call    md_pump
        call    md_waves
        call    md_border
        call    md_composite
        call    md_upscale
        mov     rax, [md_src]
        mov     rcx, [md_dst]
        mov     [md_src], rcx
        mov     [md_dst], rax
        pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbp
        pop     rbx
        ret

; ---------------------------------------------------------------------------
; bass / mid / treb: band level (log units from the analyzer, 16 per 3 dB)
; against its long-term average -> amplitude ratio, ~1.0 on average
; ---------------------------------------------------------------------------
md_bands:
        push    rbx
        xor     ebx, ebx
.b:     lea     rax, [md_brange]
        mov     ecx, [rax+rbx*8]
        mov     r8d, [rax+rbx*8+4]
        mov     edx, r8d
        xor     eax, eax
        lea     rsi, [bins]
.s:     add     eax, [rsi+rcx*4]
        inc     ecx
        dec     edx
        jnz     .s
        cvtsi2ss xmm0, eax
        cvtsi2ss xmm1, r8d
        divss   xmm0, xmm1                   ; L
        lea     rax, [md_lavg]
        movss   xmm2, [rax+rbx*4]
        cmp     byte [md_bands_ok], 0
        jne     @f
        movss   xmm2, xmm0
@@:     movss   xmm3, xmm0
        subss   xmm3, xmm2
        mulss   xmm3, [c_avgrate]
        addss   xmm2, xmm3
        movss   [rax+rbx*4], xmm2
        subss   xmm0, xmm2
        mulss   xmm0, [c_inv32]
        call    f_exp2
        maxss   xmm0, [c_band_lo]
        minss   xmm0, [c_band_hi]
        lea     rax, [md_band]
        movss   xmm1, [rax+rbx*4]
        cmp     byte [md_bands_ok], 0
        jne     @f
        movss   xmm1, [c_one]
@@:     subss   xmm0, xmm1
        mulss   xmm0, [c_half]
        addss   xmm0, xmm1
        movss   [rax+rbx*4], xmm0
        inc     ebx
        cmp     ebx, 3
        jb      .b
        mov     byte [md_bands_ok], 1
        pop     rbx
        ret

; ---------------------------------------------------------------------------
; preset switching, blending and evaluation into md_P
; ---------------------------------------------------------------------------
; eax = preset to switch to
md_select:
        mov     ecx, [md_cur]
        cmp     eax, ecx
        je      .r
        mov     [md_old], ecx
        mov     [md_cur], eax
        mov     dword [md_blend], 0
        mov     ecx, [md_t]
        mov     [md_switch], ecx
.r:     ret

md_step:
        push    rbx
        cmp     byte [md_auto], 0
        je      .noauto
        movss   xmm0, [md_t]
        subss   xmm0, [md_switch]
        comiss  xmm0, [c_cycle]
        jb      .noauto
        mov     eax, [md_cur]
        inc     eax
        cmp     eax, MD_NPRESETS
        jb      @f
        xor     eax, eax
@@:     call    md_select
.noauto:
        movss   xmm0, [md_blend]
        addss   xmm0, [c_blendstep]
        minss   xmm0, [c_one]
        movss   [md_blend], xmm0
        mov     eax, [md_cur]
        lea     rdi, [md_Pa]
        call    md_eval
        movss   xmm0, [md_blend]
        comiss  xmm0, [c_one]
        jae     .copy
        mov     eax, [md_old]
        lea     rdi, [md_Pb]
        call    md_eval
        ; smoothstep weight w = b*b*(3-2b)
        movss   xmm0, [md_blend]
        movss   xmm1, xmm0
        addss   xmm1, xmm1
        movss   xmm2, [c_three]
        subss   xmm2, xmm1
        mulss   xmm2, xmm0
        mulss   xmm2, xmm0
        movss   [md_w], xmm2
        xor     ecx, ecx
.mix:   lea     rax, [md_Pa]
        movss   xmm0, [rax+rcx*4]
        lea     rax, [md_Pb]
        movss   xmm1, [rax+rcx*4]
        subss   xmm0, xmm1
        mulss   xmm0, xmm2
        addss   xmm0, xmm1
        lea     rax, [md_P]
        movss   [rax+rcx*4], xmm0
        inc     ecx
        cmp     ecx, NPARAMS
        jb      .mix
        jmp     .clamp
.copy:  lea     rsi, [md_Pa]
        lea     rdi, [md_P]
        mov     ecx, NPARAMS
        rep     movsd
        mov     eax, [c_one]
        mov     [md_w], eax
.clamp: lea     rbx, [md_P]
        movss   xmm1, [c_min]
        movss   xmm0, [rbx+P_ZOOM*4]
        maxss   xmm0, xmm1
        movss   [rbx+P_ZOOM*4], xmm0
        movss   xmm0, [rbx+P_ZOOMEXP*4]
        maxss   xmm0, xmm1
        movss   [rbx+P_ZOOMEXP*4], xmm0
        movss   xmm0, [rbx+P_SX*4]
        maxss   xmm0, xmm1
        movss   [rbx+P_SX*4], xmm0
        movss   xmm0, [rbx+P_SY*4]
        maxss   xmm0, xmm1
        movss   [rbx+P_SY*4], xmm0
        movss   xmm0, [rbx+P_ECHO_ZOOM*4]
        maxss   xmm0, xmm1
        movss   [rbx+P_ECHO_ZOOM*4], xmm0
        movss   xmm0, [rbx+P_WARP_SCALE*4]
        maxss   xmm0, xmm1
        movss   [rbx+P_WARP_SCALE*4], xmm0
        pop     rbx
        ret

; eax = preset, rdi = 32 floats out
md_eval:
        push    rbx
        push    r12
        lea     rcx, [md_presets]
        mov     rbx, [rcx+rax*8]
        mov     r12, rdi
        lea     rsi, [rbx+16]
        mov     ecx, NPARAMS
        rep     movsd
        add     rbx, 16 + NPARAMS*4
.m:     movzx   eax, byte [rbx]
        cmp     eax, 255
        je      .done
        movzx   ecx, byte [rbx+1]
        test    ecx, ecx
        jz      .sin
        cmp     ecx, 4
        je      .sin
        lea     rax, [md_band]
        movss   xmm0, [rax+rcx*4-4]
        subss   xmm0, [c_one]
        jmp     .amt
.sin:   movss   xmm0, [md_t]
        mulss   xmm0, [rbx+8]
        addss   xmm0, [rbx+12]
        call    f_sin
        cmp     byte [rbx+1], 4
        jne     .amt
        mulss   xmm0, [md_band]
.amt:   mulss   xmm0, [rbx+4]
        movzx   eax, byte [rbx]
        addss   xmm0, [r12+rax*4]
        movss   [r12+rax*4], xmm0
        add     rbx, 16
        jmp     .m
.done:  pop     r12
        pop     rbx
        ret

; ---------------------------------------------------------------------------
; warp mesh: (MD_GX+1) x (md_gy+1) vertices, each a 16.16 source pixel
; position, from MilkDrop's per-vertex equations
; ---------------------------------------------------------------------------
md_mesh:
        push    rbx
        push    r12
        push    r13
        lea     rbx, [md_P]
        ; warp time and the four animated warp frequencies
        movss   xmm0, [md_t]
        mulss   xmm0, [rbx+P_WARP_SPEED*4]
        movss   [md_wt], xmm0
        xor     r12d, r12d
.f:     lea     rax, [c_wf]
        movss   xmm0, [md_wt]
        mulss   xmm0, [rax+r12*4]            ; rate
        addss   xmm0, [rax+r12*4+16]         ; phase
        call    f_cos
        lea     rax, [c_wf]
        mulss   xmm0, [rax+r12*4+32]         ; amplitude
        addss   xmm0, [rax+r12*4+48]         ; base
        lea     rax, [md_f]
        movss   [rax+r12*4], xmm0
        inc     r12d
        cmp     r12d, 4
        jb      .f
        movss   xmm0, [c_one]
        divss   xmm0, [rbx+P_WARP_SCALE*4]
        movss   [md_wsi], xmm0
        movss   xmm0, [rbx+P_WARP*4]
        mulss   xmm0, [c_0035]
        movss   [md_wa], xmm0
        lea     r13, [md_mesh_uv]
        xor     r12d, r12d                   ; j (row)
.row:   cvtsi2ss xmm0, r12d
        addss   xmm0, xmm0
        cvtsi2ss xmm1, dword [md_gy]
        divss   xmm0, xmm1
        movss   xmm1, [c_one]
        subss   xmm1, xmm0
        movss   [md_vy], xmm1                ; y = 1 - 2j/gy
        xor     ecx, ecx                     ; i (column)
.col:   mov     [md_i], ecx
        cvtsi2ss xmm0, ecx
        mulss   xmm0, [c_2_gx]
        subss   xmm0, [c_one]
        movss   [md_vx], xmm0                ; x = -1 + 2i/gx
        ; rad = sqrt(x^2 + (y*aspy)^2)
        movss   xmm1, [md_vy]
        mulss   xmm1, [md_aspy]
        mulss   xmm1, xmm1
        mulss   xmm0, xmm0
        addss   xmm0, xmm1
        sqrtss  xmm0, xmm0
        movss   [md_rad], xmm0
        ; zoom_v = zoom + ripple_amp * sin(rad*ripple_freq - t*ripple_speed)
        mulss   xmm0, [rbx+P_RIPPLE_FREQ*4]
        movss   xmm1, [md_t]
        mulss   xmm1, [rbx+P_RIPPLE_SPEED*4]
        subss   xmm0, xmm1
        call    f_sin
        mulss   xmm0, [rbx+P_RIPPLE_AMP*4]
        addss   xmm0, [rbx+P_ZOOM*4]
        maxss   xmm0, [c_min]
        movss   [md_zv], xmm0
        ; zoom2 = zoom_v ^ (zoomexp ^ (rad*2 - 1))
        movss   xmm1, [md_rad]
        addss   xmm1, xmm1
        subss   xmm1, [c_one]
        movss   xmm0, [rbx+P_ZOOMEXP*4]
        call    f_pow
        movss   xmm1, xmm0
        movss   xmm0, [md_zv]
        call    f_pow
        movss   xmm2, [c_half]
        divss   xmm2, xmm0                   ; 0.5 / zoom2
        ; u = x*0.5/zoom2 + 0.5 ; v = -y*aspy*0.5/zoom2 + 0.5
        movss   xmm0, [md_vx]
        mulss   xmm0, xmm2
        addss   xmm0, [c_half]
        movss   xmm1, [md_vy]
        mulss   xmm1, [md_aspy]
        mulss   xmm1, xmm2
        movss   xmm3, [c_half]
        subss   xmm3, xmm1
        ; stretch about (cx, cy)
        subss   xmm0, [rbx+P_CX*4]
        divss   xmm0, [rbx+P_SX*4]
        addss   xmm0, [rbx+P_CX*4]
        subss   xmm3, [rbx+P_CY*4]
        divss   xmm3, [rbx+P_SY*4]
        addss   xmm3, [rbx+P_CY*4]
        movss   [md_u], xmm0
        movss   [md_v], xmm3
        ; the four warp terms
        lea     rax, [md_f]
        ; u += wa*sin(wt*0.333 + wsi*(x*f0 - y*f3))
        movss   xmm0, [md_vx]
        mulss   xmm0, [rax]
        movss   xmm1, [md_vy]
        mulss   xmm1, [rax+12]
        subss   xmm0, xmm1
        mulss   xmm0, [md_wsi]
        movss   xmm1, [md_wt]
        mulss   xmm1, [c_w0]
        addss   xmm0, xmm1
        call    f_sin
        mulss   xmm0, [md_wa]
        addss   xmm0, [md_u]
        movss   [md_u], xmm0
        ; v += wa*cos(wt*0.375 - wsi*(x*f2 + y*f1))
        lea     rax, [md_f]
        movss   xmm0, [md_vx]
        mulss   xmm0, [rax+8]
        movss   xmm1, [md_vy]
        mulss   xmm1, [rax+4]
        addss   xmm0, xmm1
        mulss   xmm0, [md_wsi]
        movss   xmm1, [md_wt]
        mulss   xmm1, [c_w1]
        subss   xmm1, xmm0
        movss   xmm0, xmm1
        call    f_cos
        mulss   xmm0, [md_wa]
        addss   xmm0, [md_v]
        movss   [md_v], xmm0
        ; u += wa*cos(wt*0.753 - wsi*(x*f1 - y*f2))
        lea     rax, [md_f]
        movss   xmm0, [md_vx]
        mulss   xmm0, [rax+4]
        movss   xmm1, [md_vy]
        mulss   xmm1, [rax+8]
        subss   xmm0, xmm1
        mulss   xmm0, [md_wsi]
        movss   xmm1, [md_wt]
        mulss   xmm1, [c_w2]
        subss   xmm1, xmm0
        movss   xmm0, xmm1
        call    f_cos
        mulss   xmm0, [md_wa]
        addss   xmm0, [md_u]
        movss   [md_u], xmm0
        ; v += wa*sin(wt*0.825 + wsi*(x*f0 + y*f3))
        lea     rax, [md_f]
        movss   xmm0, [md_vx]
        mulss   xmm0, [rax]
        movss   xmm1, [md_vy]
        mulss   xmm1, [rax+12]
        addss   xmm0, xmm1
        mulss   xmm0, [md_wsi]
        movss   xmm1, [md_wt]
        mulss   xmm1, [c_w3]
        addss   xmm0, xmm1
        call    f_sin
        mulss   xmm0, [md_wa]
        addss   xmm0, [md_v]
        movss   [md_v], xmm0
        ; rotation about (cx, cy); vortex adds more turn near the center
        movss   xmm0, [c_one]
        subss   xmm0, [md_rad]
        xorps   xmm1, xmm1
        maxss   xmm0, xmm1
        mulss   xmm0, [rbx+P_VORTEX*4]
        addss   xmm0, [rbx+P_ROT*4]
        movss   [md_ftmp+8], xmm0
        fld     dword [md_ftmp+8]
        fsincos                              ; st0 = cos, st1 = sin
        fstp    dword [md_cs]
        fstp    dword [md_sn]
        movss   xmm0, [md_u]
        subss   xmm0, [rbx+P_CX*4]           ; u2
        movss   xmm1, [md_v]
        subss   xmm1, [rbx+P_CY*4]           ; v2
        movss   xmm2, xmm0
        mulss   xmm2, [md_cs]
        movss   xmm3, xmm1
        mulss   xmm3, [md_sn]
        subss   xmm2, xmm3
        addss   xmm2, [rbx+P_CX*4]           ; u
        mulss   xmm0, [md_sn]
        mulss   xmm1, [md_cs]
        addss   xmm0, xmm1
        addss   xmm0, [rbx+P_CY*4]           ; v
        ; translation, then undo the aspect fix on v
        subss   xmm2, [rbx+P_DX*4]
        subss   xmm0, [rbx+P_DY*4]
        subss   xmm0, [c_half]
        divss   xmm0, [md_aspy]
        addss   xmm0, [c_half]
        ; to 16.16 source pixels, clamped to [-size, 2*size)
        mulss   xmm2, [c_mdw]
        subss   xmm2, [c_half]
        maxss   xmm2, [c_mdw_neg]
        minss   xmm2, [c_mdw_2]
        mulss   xmm2, [c_65536]
        cvttss2si eax, xmm2
        mov     [r13], eax
        cvtsi2ss xmm1, dword [md_h]
        mulss   xmm0, xmm1
        subss   xmm0, [c_half]
        movss   xmm2, xmm1
        xorps   xmm3, xmm3
        subss   xmm3, xmm1
        maxss   xmm0, xmm3
        addss   xmm2, xmm1
        subss   xmm2, [c_one]
        minss   xmm0, xmm2
        mulss   xmm0, [c_65536]
        cvttss2si eax, xmm0
        mov     [r13+4], eax
        add     r13, 8
        mov     ecx, [md_i]
        inc     ecx
        cmp     ecx, MD_GX
        jbe     .col
        inc     r12d
        cmp     r12d, [md_gy]
        jbe     .row
        pop     r13
        pop     r12
        pop     rbx
        ret

; ---------------------------------------------------------------------------
; warp: dst = bilinear(src, mesh) * decay
; ---------------------------------------------------------------------------
macro MD_WEIGHTS reg, freg {              ; reg = [256-f x4 | f x4]
        movd    xmm2, freg
        pshuflw xmm2, xmm2, 0
        movdqa  reg, xmm5
        psubw   reg, xmm2
        punpcklqdq reg, xmm2
}

macro MD_SAMPLE {
        mov     eax, r8d
        sar     eax, 16                      ; x0
        mov     ecx, r8d
        shr     ecx, 8
        and     ecx, 255                     ; fx
        test    eax, eax
        jns     @f
        add     eax, MD_W
@@:     cmp     eax, MD_W
        jl      @f
        sub     eax, MD_W
@@:     lea     edx, [eax+1]                 ; x1
        cmp     edx, MD_W
        jl      @f
        xor     edx, edx
@@:     MD_WEIGHTS xmm3, ecx
        mov     ebx, r9d
        sar     ebx, 16                      ; y0
        mov     ecx, r9d
        shr     ecx, 8
        and     ecx, 255                     ; fy
        test    ebx, ebx
        jns     @f
        add     ebx, r15d
@@:     cmp     ebx, r15d
        jl      @f
        sub     ebx, r15d
@@:     lea     ebp, [ebx+1]                 ; y1
        cmp     ebp, r15d
        jl      @f
        xor     ebp, ebp
@@:     MD_WEIGHTS xmm4, ecx
        imul    ebx, MD_W*4
        imul    ebp, MD_W*4
        add     rbx, rsi
        add     rbp, rsi
        movd    xmm0, [rbx+rax*4]
        movd    xmm1, [rbx+rdx*4]
        punpckldq xmm0, xmm1
        movd    xmm1, [rbp+rax*4]
        movd    xmm2, [rbp+rdx*4]
        punpckldq xmm1, xmm2
        punpcklbw xmm0, xmm7
        punpcklbw xmm1, xmm7
        pmullw  xmm0, xmm3
        pmullw  xmm1, xmm3
        pshufd  xmm2, xmm0, 0xEE
        paddw   xmm0, xmm2
        psrlw   xmm0, 8
        pshufd  xmm2, xmm1, 0xEE
        paddw   xmm1, xmm2
        psrlw   xmm1, 8
        punpcklqdq xmm0, xmm1
        pmullw  xmm0, xmm4
        pshufd  xmm2, xmm0, 0xEE
        paddw   xmm0, xmm2
        pmulhuw xmm0, xmm6                   ; * decay
        packuswb xmm0, xmm0
        movd    [rdi], xmm0
        add     rdi, 4
        add     r8d, r10d
        add     r9d, r11d
}

md_warp:
        pxor    xmm7, xmm7
        movss   xmm0, [md_P+P_DECAY*4]
        mulss   xmm0, [c_256]
        cvttss2si eax, xmm0
        test    eax, eax
        jns     @f
        xor     eax, eax
@@:     cmp     eax, 256
        jbe     @f
        mov     eax, 256
@@:     movd    xmm6, eax
        pshuflw xmm6, xmm6, 0
        punpcklqdq xmm6, xmm6
        mov     eax, 256
        movd    xmm5, eax
        pshuflw xmm5, xmm5, 0
        mov     r15d, [md_h]
        mov     rsi, [md_src]
        mov     rdi, [md_dst]
        xor     r12d, r12d                   ; cell row
.cy:    xor     r13d, r13d                   ; pixel row inside the cell
.j:     xor     r14d, r14d                   ; cell column
.cx:    mov     eax, r12d
        imul    eax, MD_GX+1
        add     eax, r14d
        lea     rcx, [md_mesh_uv]
        lea     rcx, [rcx+rax*8]             ; V00
        ; left edge: V00 + (V10-V00)*j/8
        mov     r8d, [rcx]
        mov     eax, [rcx+(MD_GX+1)*8]
        sub     eax, r8d
        imul    eax, r13d
        sar     eax, 3
        add     r8d, eax
        mov     r9d, [rcx+4]
        mov     eax, [rcx+(MD_GX+1)*8+4]
        sub     eax, r9d
        imul    eax, r13d
        sar     eax, 3
        add     r9d, eax
        ; right edge from V01 / V11
        mov     r10d, [rcx+8]
        mov     eax, [rcx+(MD_GX+1)*8+8]
        sub     eax, r10d
        imul    eax, r13d
        sar     eax, 3
        add     r10d, eax
        mov     r11d, [rcx+12]
        mov     eax, [rcx+(MD_GX+1)*8+12]
        sub     eax, r11d
        imul    eax, r13d
        sar     eax, 3
        add     r11d, eax
        sub     r10d, r8d
        sar     r10d, 3                      ; du per pixel
        sub     r11d, r9d
        sar     r11d, 3                      ; dv per pixel
        rept 8 { MD_SAMPLE }
        inc     r14d
        cmp     r14d, MD_GX
        jb      .cx
        inc     r13d
        cmp     r13d, 8
        jb      .j
        inc     r12d
        cmp     r12d, [md_gy]
        jb      .cy
        ret

; ---------------------------------------------------------------------------
; waveforms (MilkDrop wave modes 0-8), drawn with a "max" blend
; ---------------------------------------------------------------------------
md_waves:
        push    rbx
        push    r12
        ; samples: newest 576 of the analyzer's window, scaled
        lea     rsi, [va+(2048-576)*4]
        lea     rdi, [md_wave]
        movss   xmm1, [md_P+P_WAVE_SCALE*4]
        mulss   xmm1, [c_inv32768]
        xor     ecx, ecx
.s:     cvtsi2ss xmm0, dword [rsi+rcx*4]
        mulss   xmm0, xmm1
        movss   [rdi+rcx*4], xmm0
        inc     ecx
        cmp     ecx, 576
        jb      .s
        ; current preset at weight w, previous at 1-w
        mov     eax, [md_cur]
        movss   xmm0, [md_w]
        call    md_wave_draw
        movss   xmm0, [c_one]
        subss   xmm0, [md_w]
        comiss  xmm0, [c_small]
        jb      @f
        mov     eax, [md_old]
        call    md_wave_draw
@@:     pop     r12
        pop     rbx
        ret

; xmm0 = channel value 0..1 * xmm1 -> eax byte
md_chan:
        xorps   xmm2, xmm2
        maxss   xmm0, xmm2
        minss   xmm0, [c_one]
        mulss   xmm0, xmm1
        cvttss2si eax, xmm0
        ret

; eax = preset, xmm0 = weight
md_wave_draw:
        push    rbx
        push    r12
        push    r13
        lea     rcx, [md_presets]
        mov     rcx, [rcx+rax*8]
        movzx   r12d, byte [rcx+8]           ; mode
        movzx   r13d, byte [rcx+9]           ; flags
        mov     [md_wflags], r13d
        ; color = rgb * wave_alpha * weight * 255
        mulss   xmm0, [md_P+P_WAVE_ALPHA*4]
        mulss   xmm0, [c_255]
        movss   xmm1, xmm0
        movss   xmm0, [md_P+P_WAVE_R*4]
        call    md_chan
        mov     ebx, eax
        shl     ebx, 16
        movss   xmm0, [md_P+P_WAVE_G*4]
        call    md_chan
        shl     eax, 8
        or      ebx, eax
        movss   xmm0, [md_P+P_WAVE_B*4]
        call    md_chan
        or      ebx, eax
        cmp     ebx, 0x040404
        jb      .out
        cmp     dword [pix_fmt], 0           ; RGBx framebuffer: swap red / blue
        jne     @f
        mov     eax, ebx
        bswap   eax
        shr     eax, 8
        mov     ebx, eax
@@:     mov     [md_col], ebx
        mov     byte [md_first], 1
        ; wave center in clip space
        movss   xmm0, [md_P+P_WAVE_X*4]
        addss   xmm0, xmm0
        subss   xmm0, [c_one]
        movss   [md_wcx], xmm0
        movss   xmm0, [c_one]
        movss   xmm1, [md_P+P_WAVE_Y*4]
        addss   xmm1, xmm1
        subss   xmm0, xmm1
        movss   [md_wcy], xmm0
        cmp     r12d, 8
        ja      .out
        lea     rax, [md_wave_modes]
        call    qword [rax+r12*8]
.out:   pop     r13
        pop     r12
        pop     rbx
        ret

; ---- per-mode point generators: call md_pt with xmm0 = X, xmm1 = Y ----
; 0: circle, radius follows the wave
wm_circle:
        push    rbx
        xor     ebx, ebx
.l:     mov     eax, ebx
        and     eax, 255
        lea     rcx, [md_wave]
        movss   xmm0, [rcx+rax*4]
        mulss   xmm0, [c_04]
        addss   xmm0, [c_half]
        addss   xmm0, [md_P+P_WAVE_MYSTERY*4]
        movss   [md_r], xmm0
        cvtsi2ss xmm0, ebx
        mulss   xmm0, [c_2pi_256]
        movss   xmm1, [md_t]
        mulss   xmm1, [c_02]
        addss   xmm0, xmm1
        call    md_polar
        call    md_pt_c
        inc     ebx
        cmp     ebx, 256
        jbe     .l
        pop     rbx
        ret

; 1: x-y spiral: radius from s[i], angle from s[i+32]
wm_spiral:
        push    rbx
        xor     ebx, ebx
.l:     lea     rcx, [md_wave]
        movss   xmm0, [rcx+rbx*4]
        mulss   xmm0, [c_043]
        addss   xmm0, [c_053]
        addss   xmm0, [md_P+P_WAVE_MYSTERY*4]
        movss   [md_r], xmm0
        movss   xmm0, [rcx+rbx*4+128]
        mulss   xmm0, [c_157]
        movss   xmm1, [md_t]
        mulss   xmm1, [c_23]
        addss   xmm0, xmm1
        call    md_polar
        call    md_pt_c
        inc     ebx
        cmp     ebx, 256
        jb      .l
        pop     rbx
        ret

; 2 / 3: x-y scatter of s[i] against s[i+32] (2 = dots, 3 = lines)
wm_dots:
        or      dword [md_wflags], MDF_DOTS
wm_xy:  push    rbx
        xor     ebx, ebx
.l:     lea     rcx, [md_wave]
        movss   xmm0, [rcx+rbx*4]
        mulss   xmm0, [md_aspy]
        movss   xmm1, [rcx+rbx*4+128]
        call    md_pt_c
        inc     ebx
        cmp     ebx, 256
        jb      .l
        pop     rbx
        ret

; 4: horizontal line, bent sideways by the slope of the wave
wm_deriv:
        push    rbx
        xor     ebx, ebx
.l:     cvtsi2ss xmm0, ebx
        mulss   xmm0, [c_2_288]
        subss   xmm0, [c_one]
        lea     rcx, [md_wave]
        movss   xmm2, [rcx+rbx*4+4]
        subss   xmm2, [rcx+rbx*4]
        mulss   xmm2, [c_half]
        addss   xmm0, xmm2
        movss   xmm1, [rcx+rbx*4+4]
        mulss   xmm1, [c_half]
        addss   xmm1, [md_wcy]
        call    md_pt
        inc     ebx
        cmp     ebx, 287
        jb      .l
        pop     rbx
        ret

; 5: "explosive" hash: products of s[i], s[i+32], rotating
wm_explode:
        push    rbx
        movss   xmm0, [md_t]
        mulss   xmm0, [c_03]
        movss   [md_ftmp+8], xmm0
        fld     dword [md_ftmp+8]
        fsincos
        fstp    dword [md_cs]
        fstp    dword [md_sn]
        xor     ebx, ebx
.l:     lea     rcx, [md_wave]
        movss   xmm2, [rcx+rbx*4]            ; a
        movss   xmm3, [rcx+rbx*4+128]        ; b
        movss   xmm0, xmm2
        mulss   xmm0, xmm3
        addss   xmm0, xmm0
        addss   xmm0, xmm0                   ; x0 = 4ab
        mulss   xmm2, xmm2
        mulss   xmm3, xmm3
        subss   xmm2, xmm3
        addss   xmm2, xmm2                   ; y0 = 2(a^2 - b^2)
        movss   xmm1, xmm0
        mulss   xmm0, [md_cs]
        movss   xmm3, xmm2
        mulss   xmm3, [md_sn]
        subss   xmm0, xmm3
        mulss   xmm0, [md_aspy]
        mulss   xmm1, [md_sn]
        mulss   xmm2, [md_cs]
        addss   xmm1, xmm2
        call    md_pt_c
        inc     ebx
        cmp     ebx, 256
        jb      .l
        pop     rbx
        ret

; 6 / 7 / 8: a line through the wave center at an angle set by
; wave_mystery, displaced across by the wave (7: two lines, 8: spectrum)
wm_line:
        mov     dword [md_lsrc], 0
        movss   xmm0, [c_0]
        jmp     md_line_wave
wm_double:
        mov     dword [md_lsrc], 0
        movss   xmm0, [c_022]
        call    md_line_wave
        mov     byte [md_first], 1
        mov     dword [md_lsrc], 32
        movss   xmm0, [c_m022]
        jmp     md_line_wave
wm_spec:
        mov     dword [md_lsrc], -1
        movss   xmm0, [c_0]
; xmm0 = offset across the line
md_line_wave:
        push    rbx
        movss   [md_loff], xmm0
        movss   xmm0, [md_P+P_WAVE_MYSTERY*4]
        mulss   xmm0, [c_157]
        movss   [md_ftmp+8], xmm0
        fld     dword [md_ftmp+8]
        fsincos
        fstp    dword [md_cs]
        fstp    dword [md_sn]
        xor     ebx, ebx
.l:     ; along = -1.3 + 2.6*i/n ; across = offset + sample
        mov     ecx, 288
        cmp     dword [md_lsrc], -1
        jne     @f
        mov     ecx, NBINS
@@:     cvtsi2ss xmm0, ebx
        cvtsi2ss xmm1, ecx
        divss   xmm0, xmm1
        subss   xmm0, [c_half]
        mulss   xmm0, [c_26]                 ; along
        cmp     dword [md_lsrc], -1
        jne     .wave
        lea     rax, [bins]
        cvtsi2ss xmm2, dword [rax+rbx*4]
        mulss   xmm2, [c_spec]
        jmp     .have
.wave:  mov     eax, ebx
        add     eax, [md_lsrc]
        lea     rcx, [md_wave]
        movss   xmm2, [rcx+rax*4]
        mulss   xmm2, [c_035]
.have:  addss   xmm2, [md_loff]              ; across
        ; X = cx + along*cos - across*sin ; Y = cy + along*sin + across*cos
        movss   xmm1, xmm0
        mulss   xmm0, [md_cs]
        movss   xmm3, xmm2
        mulss   xmm3, [md_sn]
        subss   xmm0, xmm3
        mulss   xmm1, [md_sn]
        mulss   xmm2, [md_cs]
        addss   xmm1, xmm2
        call    md_pt_c
        inc     ebx
        mov     ecx, 288
        cmp     dword [md_lsrc], -1
        jne     @f
        mov     ecx, NBINS
@@:     cmp     ebx, ecx
        jb      .l
        pop     rbx
        ret

; xmm0 = angle, [md_r] = radius -> xmm0 = r*cos*aspy, xmm1 = r*sin
md_polar:
        movss   [md_ftmp+8], xmm0
        fld     dword [md_ftmp+8]
        fsincos
        fstp    dword [md_ftmp+8]            ; cos
        fstp    dword [md_ftmp+12]           ; sin
        movss   xmm0, [md_ftmp+8]
        mulss   xmm0, [md_r]
        mulss   xmm0, [md_aspy]
        movss   xmm1, [md_ftmp+12]
        mulss   xmm1, [md_r]
        ret

; point relative to the wave center
md_pt_c:
        addss   xmm0, [md_wcx]
        addss   xmm1, [md_wcy]
; clip-space point (xmm0, xmm1): draw a segment from the previous one
md_pt:
        push    rbx
        addss   xmm0, [c_one]
        mulss   xmm0, [c_mdw_half]
        maxss   xmm0, [c_mdw_neg]
        minss   xmm0, [c_mdw_2]
        cvttss2si edx, xmm0
        movss   xmm2, [c_one]
        subss   xmm2, xmm1
        cvtsi2ss xmm3, dword [md_h]
        mulss   xmm2, xmm3
        mulss   xmm2, [c_half]
        maxss   xmm2, [c_mdw_neg]
        minss   xmm2, [c_mdw_2]
        cvttss2si ecx, xmm2
        test    dword [md_wflags], MDF_DOTS
        jnz     .dot
        cmp     byte [md_first], 0
        jne     .dot
        mov     edi, [md_px]
        mov     esi, [md_py]
        mov     [md_px], edx
        mov     [md_py], ecx
        call    md_line
        pop     rbx
        ret
.dot:   mov     byte [md_first], 0
        mov     [md_px], edx
        mov     [md_py], ecx
        mov     edi, edx
        mov     esi, ecx
        call    md_dot
        pop     rbx
        ret

; edi = x, esi = y : max-blend md_col into the buffer (2x2 when thick)
md_dot:
        call    md_dot1
        test    dword [md_wflags], MDF_THICK
        jz      .r
        inc     edi
        call    md_dot1
        inc     esi
        call    md_dot1
        dec     edi
        call    md_dot1
        dec     esi
.r:     ret
md_dot1:
        cmp     edi, MD_W
        jae     .r
        cmp     esi, [md_h]
        jae     .r
        mov     eax, esi
        imul    eax, MD_W
        add     eax, edi
        mov     r8, [md_dst]
        movd    xmm0, [r8+rax*4]
        movd    xmm1, [md_col]
        pmaxub  xmm0, xmm1
        movd    [r8+rax*4], xmm0
.r:     ret

; Bresenham from (edi, esi) to (edx, ecx)
md_line:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        mov     r12d, edx
        sub     r12d, edi
        mov     r14d, 1
        jns     @f
        neg     r12d
        neg     r14d                         ; sx
@@:     mov     r13d, ecx
        sub     r13d, esi
        mov     r15d, 1
        jns     @f
        neg     r13d
        neg     r15d                         ; sy
@@:     neg     r13d                         ; -dy
        mov     ebx, r12d
        add     ebx, r13d                    ; err
        mov     r9d, edx
        mov     r10d, ecx
.l:     push    r9
        push    r10
        call    md_dot
        pop     r10
        pop     r9
        cmp     edi, r9d
        jne     @f
        cmp     esi, r10d
        je      .d
@@:     lea     eax, [ebx+ebx]
        cmp     eax, r13d
        jl      @f
        add     ebx, r13d
        add     edi, r14d
@@:     cmp     eax, r12d
        jg      .l
        add     ebx, r12d
        add     esi, r15d
        jmp     .l
.d:     pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; ---------------------------------------------------------------------------
; outer border (blended toward half the wave color) and darken-center
; ---------------------------------------------------------------------------
md_border:
        push    rbx
        push    r12
        push    r13
        movss   xmm0, [md_P+P_BORDER*4]
        cvtsi2ss xmm1, dword [md_h]
        mulss   xmm0, xmm1
        cvttss2si r12d, xmm0                 ; thickness in pixels
        test    r12d, r12d
        jle     .dark
        mov     eax, [md_col]
        shr     eax, 1
        and     eax, 0x7F7F7F
        movd    xmm1, eax
        mov     rdi, [md_dst]
        xor     ecx, ecx                     ; y
.by:    xor     edx, edx                     ; x
.bx:    cmp     ecx, r12d
        jb      .bp
        mov     eax, [md_h]
        sub     eax, r12d
        cmp     ecx, eax
        jae     .bp
        cmp     edx, r12d
        jb      .bp
        cmp     edx, MD_W
        jae     .bn
        mov     eax, MD_W
        sub     eax, r12d
        cmp     edx, eax
        jb      .bn
.bp:    movd    xmm0, [rdi]
        pavgb   xmm0, xmm1
        movd    [rdi], xmm0
.bn:    add     rdi, 4
        inc     edx
        cmp     edx, MD_W
        jb      .bx
        inc     ecx
        cmp     ecx, [md_h]
        jb      .by
.dark:  movss   xmm0, [md_P+P_DARKEN_CENTER*4]
        comiss  xmm0, [c_half]
        jb      .out
        ; diamond of "radius" h/10 around the center, scaled by 3/4
        mov     r12d, [md_h]
        mov     eax, r12d
        xor     edx, edx
        mov     ecx, 10
        div     ecx
        mov     r13d, eax                    ; R
        mov     ebx, eax
        neg     ebx                          ; dy
.dy:    mov     eax, ebx
        cdq
        xor     eax, edx
        sub     eax, edx                     ; |dy|
        mov     ecx, r13d
        sub     ecx, eax                     ; half width
        mov     esi, r12d
        shr     esi, 1
        add     esi, ebx                     ; row
        imul    esi, MD_W
        add     esi, MD_W/2
        mov     edx, ecx
        neg     edx
.dx:    lea     eax, [esi+edx]
        mov     rdi, [md_dst]
        lea     rdi, [rdi+rax*4]
        mov     eax, [rdi]
        mov     r8d, eax
        shr     r8d, 2
        and     r8d, 0x3F3F3F3F
        sub     eax, r8d
        mov     [rdi], eax
        inc     edx
        cmp     edx, ecx
        jle     .dx
        inc     ebx
        cmp     ebx, r13d
        jle     .dy
.out:   pop     r13
        pop     r12
        pop     rbx
        ret

; ---------------------------------------------------------------------------
; composite: comp = gamma(dst mixed with its echo)
; ---------------------------------------------------------------------------
md_composite:
        push    rbx
        push    r12
        push    r13
        push    r14
        ; gamma table
        movss   xmm1, [md_P+P_GAMMA*4]
        xor     ecx, ecx
.g:     cvtsi2ss xmm0, ecx
        mulss   xmm0, xmm1
        cvttss2si eax, xmm0
        cmp     eax, 255
        jbe     @f
        mov     eax, 255
@@:     mov     [md_lut+rcx], al
        inc     ecx
        cmp     ecx, 256
        jb      .g
        ; echo maps: column / row of the zoomed (and flipped) copy
        mov     eax, [md_cur]
        lea     rcx, [md_presets]
        mov     rcx, [rcx+rax*8]
        movzx   r14d, byte [rcx+9]           ; flags
        movss   xmm2, [c_one]
        divss   xmm2, [md_P+P_ECHO_ZOOM*4]   ; 1/zoom
        xor     ecx, ecx
.ex:    cvtsi2ss xmm0, ecx
        subss   xmm0, [c_mdw_half]
        mulss   xmm0, xmm2
        addss   xmm0, [c_mdw_half]
        cvttss2si eax, xmm0
        test    r14d, MDF_FLIPX
        jz      @f
        neg     eax
        add     eax, MD_W-1
@@:     test    eax, eax
        jns     @f
        xor     eax, eax
@@:     cmp     eax, MD_W-1
        jle     @f
        mov     eax, MD_W-1
@@:     lea     rdx, [md_exm]
        mov     [rdx+rcx*4], eax
        inc     ecx
        cmp     ecx, MD_W
        jb      .ex
        cvtsi2ss xmm3, dword [md_h]
        mulss   xmm3, [c_half]
        mov     r8d, [md_h]
        dec     r8d
        xor     ecx, ecx
.ey:    cvtsi2ss xmm0, ecx
        subss   xmm0, xmm3
        mulss   xmm0, xmm2
        addss   xmm0, xmm3
        cvttss2si eax, xmm0
        test    r14d, MDF_FLIPY
        jz      @f
        neg     eax
        add     eax, r8d
@@:     test    eax, eax
        jns     @f
        xor     eax, eax
@@:     cmp     eax, r8d
        jle     @f
        mov     eax, r8d
@@:     imul    eax, MD_W*4
        lea     rdx, [md_eym]
        mov     [rdx+rcx*4], eax
        inc     ecx
        cmp     ecx, [md_h]
        jb      .ey
        ; echo weight 0..128
        movss   xmm0, [md_P+P_ECHO_ALPHA*4]
        xorps   xmm1, xmm1
        maxss   xmm0, xmm1
        minss   xmm0, [c_one]
        mulss   xmm0, [c_128]
        cvttss2si eax, xmm0
        movd    xmm6, eax
        pshuflw xmm6, xmm6, 0
        pxor    xmm7, xmm7
        mov     r12d, eax
        mov     rsi, [md_dst]
        mov     r11, rsi
        mov     rdi, [md_comp]
        lea     r13, [md_lut]
        xor     ecx, ecx                     ; y
.y:     lea     rdx, [md_eym]
        mov     r9d, [rdx+rcx*4]
        add     r9, r11                      ; echo row
        xor     edx, edx                     ; x
.x:     mov     eax, [rsi]
        test    r12d, r12d
        jz      .lut
        lea     r10, [md_exm]
        mov     r10d, [r10+rdx*4]
        movd    xmm0, eax
        movd    xmm1, [r9+r10*4]
        punpcklbw xmm0, xmm7
        punpcklbw xmm1, xmm7
        psubw   xmm1, xmm0
        pmullw  xmm1, xmm6
        psraw   xmm1, 7
        paddw   xmm0, xmm1
        packuswb xmm0, xmm0
        movd    eax, xmm0
.lut:   movzx   r8d, al
        movzx   r10d, byte [r13+r8]
        mov     r8d, eax
        shr     r8d, 8
        movzx   r8d, r8b
        movzx   r8d, byte [r13+r8]
        shl     r8d, 8
        or      r10d, r8d
        shr     eax, 16
        movzx   eax, al
        movzx   eax, byte [r13+rax]
        shl     eax, 16
        or      eax, r10d
        mov     [rdi], eax
        add     rsi, 4
        add     rdi, 4
        inc     edx
        cmp     edx, MD_W
        jb      .x
        inc     ecx
        cmp     ecx, [md_h]
        jb      .y
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; ---------------------------------------------------------------------------
; bilinear upscale of md_comp into the visualizer area of the back buffer
; ---------------------------------------------------------------------------
md_upscale:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        xor     r12d, r12d                   ; screen row in the area
.row:   ; source row: sy = ((2y+1)*h*128)/ah - 128
        lea     eax, [r12*2+1]
        imul    eax, [md_h]
        shl     eax, 7
        xor     edx, edx
        div     dword [md_ah]
        sub     eax, 128
        jns     @f
        xor     eax, eax
@@:     mov     ecx, eax
        shr     ecx, 8                       ; y0
        and     eax, 255                     ; fy
        mov     edx, [md_h]
        sub     edx, 2
        cmp     ecx, edx
        jbe     @f
        mov     ecx, edx
        mov     eax, 255
@@:     ; vertical blend of rows y0, y0+1 into md_row
        movd    xmm5, eax
        pshuflw xmm5, xmm5, 0
        punpcklqdq xmm5, xmm5                ; fy x8
        mov     edx, 256
        sub     edx, eax
        movd    xmm4, edx
        pshuflw xmm4, xmm4, 0
        punpcklqdq xmm4, xmm4                ; 256-fy x8
        pxor    xmm7, xmm7
        imul    ecx, MD_W*4
        mov     rsi, [md_comp]
        add     rsi, rcx
        lea     rdi, [md_row]
        mov     ecx, MD_W/2
.v:     movq    xmm0, [rsi]
        movq    xmm1, [rsi+MD_W*4]
        punpcklbw xmm0, xmm7
        punpcklbw xmm1, xmm7
        pmullw  xmm0, xmm4
        pmullw  xmm1, xmm5
        paddw   xmm0, xmm1
        psrlw   xmm0, 8
        packuswb xmm0, xmm0
        movq    [rdi], xmm0
        add     rsi, 8
        add     rdi, 8
        dec     ecx
        jnz     .v
        ; horizontal blend into the screen row
        lea     eax, [r12d+VIS_TOP]
        imul    eax, [scr_w]
        mov     rdi, [backbuf]
        lea     rdi, [rdi+rax*4]
        lea     rsi, [md_row]
        lea     r8, [md_xi]
        lea     r9, [md_xw]
        mov     ecx, [scr_w]
.h:     mov     eax, [r8]
        movq    xmm0, [rsi+rax*4]
        punpcklbw xmm0, xmm7
        pmullw  xmm0, [r9]
        pshufd  xmm1, xmm0, 0xEE
        paddw   xmm0, xmm1
        psrlw   xmm0, 8
        packuswb xmm0, xmm0
        movd    [rdi], xmm0
        add     rdi, 4
        add     r8, 4
        add     r9, 16
        dec     ecx
        jnz     .h
        inc     r12d
        test    r12d, 63
        jnz     @f
        call    md_pump
@@:     cmp     r12d, [md_ah]
        jb      .row
        pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; ---------------------------------------------------------------------------
align 8
md_wave_modes:
        dq      wm_circle, wm_spiral, wm_dots, wm_xy, wm_deriv
        dq      wm_explode, wm_line, wm_double, wm_spec
md_brange:                                   ; first bin, bin count
        dd      0, 24, 24, 36, 60, 36        ; bass <250 Hz, mid, treb >2 kHz
align 8
c_1000d     dq 1000.0
align 4
; warp frequency table (MilkDrop): rate, phase, amplitude, base for f[0..3]
c_wf        dd 1.413, 1.113, 1.233, 0.933
            dd 10.0, 7.0, 3.0, 5.0
            dd 4.0, 3.0, 3.0, 4.0
            dd 11.68, 8.77, 10.54, 11.49
c_w0        dd 0.333
c_w1        dd 0.375
c_w2        dd 0.753
c_w3        dd 0.825
c_0035      dd 0.0035
c_0         dd 0.0
c_one       dd 1.0
c_half      dd 0.5
c_three     dd 3.0
c_min       dd 0.05
c_small     dd 0.01
c_256       dd 256.0
c_128       dd 128.0
c_255       dd 255.0
c_65536     dd 65536.0
c_mdw       dd 400.0
c_mdw_half  dd 200.0
c_mdw_neg   dd -400.0
c_mdw_2     dd 799.0
c_2_gx      dd 0.04                      ; 2 / MD_GX
c_2_288     dd 0.006944444
c_2pi_256   dd 0.024543693
c_inv32     dd 0.03125
c_inv32768  dd 0.000030517578
c_avgrate   dd 0.01
c_band_lo   dd 0.2
c_band_hi   dd 3.0
c_cycle     dd 20.0                      ; auto-cycle period, seconds
c_blendstep dd 0.0166667                 ; ~2 s blend at 30 fps
c_02        dd 0.2
c_03        dd 0.3
c_04        dd 0.4
c_043       dd 0.43
c_053       dd 0.53
c_157       dd 1.5708
c_23        dd 2.3
c_26        dd 2.6
c_022       dd 0.22
c_m022      dd -0.22
c_035       dd 0.35
c_spec      dd 0.0025

include 'mdpresets.inc'
