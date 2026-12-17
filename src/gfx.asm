; ---------------------------------------------------------------------------
; gfx.asm - back buffer drawing + present
; Everything draws into backbuf (scr_w * scr_h, 32 bpp, packed rows).
; gfx_present copies only rows that changed since the last frame, because
; the real framebuffer may be uncached and slow to write.
; ---------------------------------------------------------------------------

gfx_init:
        mov     eax, [scr_h]
        sub     eax, VIS_BOTTOM
        mov     [vis_y1], eax
        cmp     dword [pix_fmt], 0           ; 0 = RGBx: swap red/blue in color tables
        jne     .done
        lea     rsi, [pal]
        mov     ecx, PAL_COUNT
        call    .swap
        lea     rsi, [heat_tab]
        mov     ecx, 256
        call    .swap
        lea     rsi, [hue_tab]
        mov     ecx, 256
.swap:
.l:     mov     eax, [rsi]
        bswap   eax                          ; 00RRGGBB -> BBGGRR00
        shr     eax, 8                       ; -> 00BBGGRR
        mov     [rsi], eax
        add     rsi, 4
        dec     ecx
        jnz     .l
.done:  ret

; r8d = palette index -> r8d = pixel value
pal_lookup:
        lea     rax, [pal]
        mov     r8d, [rax+r8*4]
        ret

; edi=x esi=y edx=w ecx=h r8d=color index  (clipped)
fill_rect:
        call    pal_lookup
; same, r8d = raw pixel value
fill_rect_raw:
        mov     eax, edi
        add     eax, edx
        cmp     eax, [scr_w]
        jbe     @f
        mov     eax, [scr_w]
@@:     sub     eax, edi                     ; clipped width
        jle     .out
        mov     edx, eax
        mov     eax, esi
        add     eax, ecx
        cmp     eax, [scr_h]
        jbe     @f
        mov     eax, [scr_h]
@@:     sub     eax, esi                     ; clipped height
        jle     .out
        mov     r9d, eax
        mov     eax, esi
        imul    eax, [scr_w]
        add     eax, edi
        mov     r10, [backbuf]
        lea     r10, [r10+rax*4]             ; row start
        mov     r11d, [scr_w]
        shl     r11, 2
.row:   mov     rdi, r10
        mov     ecx, edx
        mov     eax, r8d
        rep     stosd
        add     r10, r11
        dec     r9d
        jnz     .row
.out:   ret

; edi=x esi=y0 edx=y1 r8d=color index : vertical line between y0 and y1 inclusive
vline:
        cmp     esi, edx
        jle     @f
        xchg    esi, edx
@@:     sub     edx, esi
        inc     edx
        mov     ecx, edx
        mov     edx, 1
        jmp     fill_rect

; edi=x esi=y edx=char ecx=scale r8d=color index
draw_char:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        sub     edx, 32
        cmp     edx, 94
        ja      .done
        call    pal_lookup
        lea     rbx, [font8x16]
        shl     edx, 4
        add     rbx, rdx                     ; glyph rows
        mov     r12d, edi                    ; x
        mov     r13d, esi                    ; y
        mov     r14d, ecx                    ; scale
        xor     r15d, r15d                   ; row 0..15
.row:   movzx   eax, byte [rbx+r15]
        test    eax, eax
        jz      .next
        xor     r9d, r9d                     ; column 0..7
.col:   mov     edx, 0x80
        mov     ecx, r9d
        shr     edx, cl
        test    eax, edx
        jz      .skip
        ; pixel block (scale x scale) at x+col*s, y+row*s
        push    rax
        push    r9
        mov     edi, r9d
        imul    edi, r14d
        add     edi, r12d
        mov     esi, r15d
        imul    esi, r14d
        add     esi, r13d
        mov     r10d, r14d                   ; rows left in block
.blk:   cmp     esi, [scr_h]
        jae     .blkdone
        mov     eax, esi
        imul    eax, [scr_w]
        add     eax, edi
        mov     r11, [backbuf]
        lea     r11, [r11+rax*4]
        mov     ecx, r14d
        mov     edx, edi
.px:    cmp     edx, [scr_w]
        jae     .pxdone
        mov     [r11], r8d
        add     r11, 4
        inc     edx
        dec     ecx
        jnz     .px
.pxdone:
        inc     esi
        dec     r10d
        jnz     .blk
.blkdone:
        pop     r9
        pop     rax
.skip:  inc     r9d
        cmp     r9d, 8
        jb      .col
.next:  inc     r15d
        cmp     r15d, 16
        jb      .row
.done:  pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; edi=x esi=y rdx=zero-terminated string ecx=scale r8d=color index
; returns eax = x after the last character
draw_str:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        mov     r12d, edi
        mov     r13d, esi
        mov     rbx, rdx
        mov     r14d, ecx
        mov     r15d, r8d
.l:     movzx   edx, byte [rbx]
        test    edx, edx
        jz      .done
        mov     edi, r12d
        mov     esi, r13d
        mov     ecx, r14d
        mov     r8d, r15d
        call    draw_char
        mov     eax, r14d
        shl     eax, 3
        add     r12d, eax
        inc     rbx
        jmp     .l
.done:  mov     eax, r12d
        pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; edi = value, esi = digits  -> numbuf (zero-terminated hex), returns rdx = numbuf
fmt_hex:
        lea     rdx, [numbuf]
        mov     ecx, esi
        mov     byte [rdx+rcx], 0
.l:     dec     ecx
        js      .done
        mov     eax, edi
        and     eax, 15
        lea     r8, [hexdigits]
        mov     al, [r8+rax]
        mov     [rdx+rcx], al
        shr     edi, 4
        jmp     .l
.done:  ret

; edi = unsigned value -> numbuf (decimal), returns rdx = numbuf
fmt_dec:
        lea     r8, [numbuf+15]
        mov     byte [r8], 0
        mov     eax, edi
        mov     ecx, 10
.l:     xor     edx, edx
        div     ecx
        add     dl, '0'
        dec     r8
        mov     [r8], dl
        test    eax, eax
        jnz     .l
        mov     rdx, r8
        ret

; copy changed rows from backbuf to the real framebuffer (keeps audio fed)
gfx_present:
        push    rbx
        push    r12
        push    r13
        push    r14
        xor     ebx, ebx                     ; y
        mov     r12d, [scr_w]                ; dwords per row
.row:   cmp     ebx, [scr_h]
        jae     .done
        test    ebx, 31
        jnz     @f
        call    audio_pump
@@:     mov     eax, ebx
        imul    eax, r12d
        mov     r13, [backbuf]
        lea     r13, [r13+rax*4]
        mov     r14, [mirror]
        lea     r14, [r14+rax*4]
        mov     rsi, r13
        mov     rdi, r14
        mov     ecx, r12d
        repe    cmpsd
        je      .next
        ; row differs: copy to mirror and framebuffer
        mov     rsi, r13
        mov     rdi, r14
        mov     ecx, r12d
        rep     movsd
        mov     eax, ebx
        imul    eax, [fb_pitch]
        mov     rdi, [fb_base]
        lea     rdi, [rdi+rax*4]
        mov     rsi, r13
        mov     ecx, r12d
        rep     movsd
.next:  inc     ebx
        jmp     .row
.done:  pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; ---- raw-color primitives used by the visualizer (clipped to the vis area) ----

; edi=x esi=y r8d=pixel
plot:
        cmp     edi, [scr_w]
        jae     .out
        cmp     byte [plot_noclip], 0
        je      .vis
        cmp     esi, [scr_h]
        jae     .out
        jmp     .draw
.vis:   cmp     esi, VIS_TOP
        jl      .out
        cmp     esi, [vis_y1]
        jge     .out
.draw:  mov     eax, esi
        imul    eax, [scr_w]
        add     eax, edi
        mov     r9, [backbuf]
        mov     [r9+rax*4], r8d
.out:   ret

; edi=x0 esi=y0 edx=x1 ecx=y1 r8d=pixel  (Bresenham)
line:
        push    rbx
        push    r12
        push    r13
        push    r14
        push    r15
        mov     r12d, edx                    ; x1
        mov     r13d, ecx                    ; y1
        mov     eax, edx
        sub     eax, edi
        mov     r10d, 1                      ; sx
        jge     @f
        neg     eax
        neg     r10d
@@:     mov     r14d, eax                    ; dx = |x1-x0|
        mov     eax, ecx
        sub     eax, esi
        mov     r11d, 1                      ; sy
        jge     @f
        neg     eax
        neg     r11d
@@:     neg     eax
        mov     r15d, eax                    ; dy = -|y1-y0|
        mov     ebx, r14d
        add     ebx, r15d                    ; err
        mov     ecx, 4096                    ; safety limit
.l:     push    rcx
        call    plot
        pop     rcx
        cmp     edi, r12d
        jne     @f
        cmp     esi, r13d
        je      .done
@@:     lea     eax, [ebx+ebx]
        cmp     eax, r15d
        jl      @f
        add     ebx, r15d
        add     edi, r10d
@@:     cmp     eax, r14d
        jg      @f
        add     ebx, r14d
        add     esi, r11d
@@:     dec     ecx
        jnz     .l
.done:  pop     r15
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        ret

; darken the vis area to 75% (trails / persistence)
fade_area:
        mov     eax, VIS_TOP
        imul    eax, [scr_w]
        mov     rdi, [backbuf]
        lea     rdi, [rdi+rax*4]
        mov     ecx, [vis_y1]
        sub     ecx, VIS_TOP
        imul    ecx, [scr_w]
        shr     ecx, 2                       ; 4 pixels per step
        mov     eax, 0x7F7F7F7F
        movd    xmm6, eax
        pshufd  xmm6, xmm6, 0
        mov     eax, 0x3F3F3F3F
        movd    xmm7, eax
        pshufd  xmm7, xmm7, 0
.l:     movdqu  xmm0, [rdi]
        movdqa  xmm1, xmm0
        psrld   xmm0, 1
        pand    xmm0, xmm6
        psrld   xmm1, 2
        pand    xmm1, xmm7
        paddb   xmm0, xmm1
        movdqu  [rdi], xmm0
        add     rdi, 16
        dec     ecx
        jnz     .l
        ret

; scroll the vis area down by edi rows (top rows keep their old content)
scroll_down:
        push    rbx
        push    r12
        mov     r12d, edi
        mov     ebx, [vis_y1]
        dec     ebx                          ; destination row
.l:     mov     eax, ebx
        sub     eax, r12d                    ; source row
        cmp     eax, VIS_TOP
        jl      .done
        imul    eax, [scr_w]
        mov     rsi, [backbuf]
        lea     rsi, [rsi+rax*4]
        mov     eax, ebx
        imul    eax, [scr_w]
        mov     rdi, [backbuf]
        lea     rdi, [rdi+rax*4]
        mov     ecx, [scr_w]
        rep     movsd
        dec     ebx
        jmp     .l
.done:  pop     r12
        pop     rbx
        ret

; clear the vis area to black
clear_area:
        xor     edi, edi
        mov     esi, VIS_TOP
        mov     edx, [scr_w]
        mov     ecx, [vis_y1]
        sub     ecx, VIS_TOP
        xor     r8d, r8d
        jmp     fill_rect_raw
