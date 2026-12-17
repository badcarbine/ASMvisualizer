; ---------------------------------------------------------------------------
; kernel.asm - C720 synth OS, a minimal 64-bit kernel (fasm)
;
; Loaded by boot.asm (MBR) to 0x8000 in real mode. The 16-bit stub:
;   1. picks a 32-bit VESA (VBE) linear framebuffer mode and switches to it
;   2. identity-maps the first 4 GiB with 2 MiB pages
;   3. enables SSE, PAE and long mode and jumps straight into 64-bit code
; The 64-bit kernel then runs everything polled with interrupts off:
; keyboard -> audio top-up -> screen frame, forever.
;
; Physical memory map (fixed, no allocator):
;   0x00600  boot info from the 16-bit stub (VBE results)
;   0x01000  page tables (PML4, PDPT, 4 page directories) .. 0x06FFF
;   0x07000  VBE scratch buffers
;   0x08000  this kernel (code, data, then bss)
;   0x90000  stack top (grows down)
;   0x200000 back buffer      0x800000 screen mirror      0x1000000 HDA DMA
;
; Internal calling convention:
;   args in edi, esi, edx, ecx, r8d, r9d ; return in eax/rax
;   clobbered: rax rcx rdx rsi rdi r8-r11 ; preserved: rbx rbp r12-r15
; ---------------------------------------------------------------------------
format binary as 'bin'
org 0x8000

include 'defs.inc'

BOOTINFO   = 0x0600
BI_FB      = BOOTINFO+0      ; dword framebuffer physical address
BI_PITCH   = BOOTINFO+4      ; dword bytes per scanline
BI_W       = BOOTINFO+8
BI_H       = BOOTINFO+12
BI_REDPOS  = BOOTINFO+16
BI_MODE    = BOOTINFO+20     ; scratch while searching
BI_AREA    = BOOTINFO+24
VBE_INFO   = 0x7000
VBE_MODE   = 0x7200
PT_BASE    = 0x1000
STACK_TOP  = 0x90000
BACKBUF    = 0x200000
MIRROR     = 0x800000
DMA_BASE   = 0x1000000

; ============================ header =======================================
; The MBR jumps to 0x8000 in real mode; the UEFI loader reads this header,
; copies the whole file to 0x8000 and calls the 64-bit entry at +8.
use16
        jmp     near kstart
        times 8 - ($ - $$) db 0
        dq      efi_entry                    ; +8   64-bit entry (rdi = boot info)
        dq      bss_end                      ; +16  end of the memory image
        dd      'C720'                       ; +24  magic

; ============================ 16-bit stub ==================================
kstart:
        cli
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7C00
        sti
        cld
        ; ---- VBE: find the largest 32 bpp linear mode up to 1400x1000 ----
        mov     di, VBE_INFO
        mov     dword [di], 'VBE2'
        mov     ax, 0x4F00
        int     0x10
        cmp     ax, 0x004F
        jne     vbe_fail
        mov     si, [VBE_INFO+14]            ; far pointer to the mode list
        mov     ax, [VBE_INFO+16]
        mov     fs, ax
        mov     word [BI_MODE], 0xFFFF
        mov     dword [BI_AREA], 0
.next:  mov     cx, [fs:si]
        add     si, 2
        cmp     cx, 0xFFFF
        je      .chosen
        push    si
        push    fs
        mov     ax, 0x4F01
        mov     di, VBE_MODE
        int     0x10
        pop     fs
        pop     si
        cmp     ax, 0x004F
        jne     .next
        mov     ax, [VBE_MODE]               ; attributes: supported, graphics, LFB
        and     ax, 0x0091
        cmp     ax, 0x0091
        jne     .next
        cmp     byte [VBE_MODE+0x19], 32     ; bits per pixel
        jne     .next
        movzx   eax, word [VBE_MODE+0x12]    ; width
        movzx   ebx, word [VBE_MODE+0x14]    ; height
        cmp     eax, 1024
        jb      .next
        cmp     eax, 1400
        ja      .next
        cmp     ebx, 1000
        ja      .next
        imul    eax, ebx
        cmp     eax, [BI_AREA]
        jbe     .next
        mov     [BI_AREA], eax
        mov     [BI_MODE], cx
        jmp     .next
.chosen:
        mov     cx, [BI_MODE]
        cmp     cx, 0xFFFF
        je      vbe_fail
        mov     ax, 0x4F01
        mov     di, VBE_MODE
        int     0x10
        mov     bx, [BI_MODE]
        or      bx, 0x4000                   ; linear framebuffer
        mov     ax, 0x4F02
        int     0x10
        cmp     ax, 0x004F
        jne     vbe_fail
        mov     eax, [VBE_MODE+0x28]
        mov     [BI_FB], eax
        movzx   eax, word [VBE_MODE+0x10]
        mov     [BI_PITCH], eax
        movzx   eax, word [VBE_MODE+0x12]
        mov     [BI_W], eax
        movzx   eax, word [VBE_MODE+0x14]
        mov     [BI_H], eax
        movzx   eax, byte [VBE_MODE+0x20]    ; red field position
        mov     [BI_REDPOS], eax

        ; ---- page tables: identity map 0..4 GiB with 2 MiB pages ----
        cli
        in      al, 0x92                     ; fast A20
        or      al, 2
        and     al, 0xFE
        out     0x92, al
        mov     di, PT_BASE
        mov     cx, 0x3000                   ; 0x6000 bytes
        xor     ax, ax
        rep     stosw
        mov     dword [PT_BASE], PT_BASE+0x1003          ; PML4[0] -> PDPT
        mov     dword [PT_BASE+0x1000], PT_BASE+0x2003   ; PDPT[0..3] -> PDs
        mov     dword [PT_BASE+0x1008], PT_BASE+0x3003
        mov     dword [PT_BASE+0x1010], PT_BASE+0x4003
        mov     dword [PT_BASE+0x1018], PT_BASE+0x5003
        mov     di, PT_BASE+0x2000
        mov     eax, 0x83                    ; present, writable, 2 MiB page
        mov     cx, 2048
.pd:    mov     [di], eax
        add     eax, 0x200000
        add     di, 8
        loop    .pd

        ; ---- long mode ----
        lgdt    [gdt_desc]
        mov     eax, PT_BASE
        mov     cr3, eax
        mov     eax, cr4
        or      eax, (1 shl 5) or (1 shl 9) or (1 shl 10)   ; PAE, OSFXSR, OSXMMEXCPT
        mov     cr4, eax
        mov     ecx, 0xC0000080              ; EFER
        rdmsr
        or      eax, 1 shl 8                 ; LME
        wrmsr
        mov     eax, cr0
        and     eax, not (1 shl 2)           ; no x87 emulation
        or      eax, 0x80000003              ; PG, MP, PE
        mov     cr0, eax
        jmp     0x08:long_entry

vbe_fail:
        mov     si, msg_vbe
.p:     lodsb
        test    al, al
        jz      .h
        mov     ah, 0x0E
        mov     bx, 7
        int     0x10
        jmp     .p
.h:     hlt
        jmp     .h

msg_vbe db 'No 32-bit VESA linear framebuffer mode (1024..1400 wide) found.', 0
align 8
gdt:    dq 0
        dq 0x00AF9A000000FFFF                ; 0x08: 64-bit code
        dq 0x00CF92000000FFFF                ; 0x10: data
gdt_desc:
        dw gdt_desc - gdt - 1
        dd gdt
gdt_desc64:                                  ; lgdt form for 64-bit code
        dw 23
        dq gdt

; ============================ 64-bit kernel ================================
use64
long_entry:
        mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     fs, ax
        mov     gs, ax
        mov     rsp, STACK_TOP
        cld
        ; zero bss
        lea     rdi, [bss_start]
        lea     rcx, [bss_end]
        sub     rcx, rdi
        xor     eax, eax
        rep     stosb
        call    idt_init
        ; boot info -> kernel variables
        mov     eax, [BI_FB]
        mov     [fb_base], rax
        mov     eax, [BI_PITCH]
        shr     eax, 2
        mov     [fb_pitch], eax
        mov     eax, [BI_W]
        mov     [scr_w], eax
        mov     eax, [BI_H]
        mov     [scr_h], eax
        mov     dword [pix_fmt], 1           ; BGRx (red in bits 16..23)
        cmp     dword [BI_REDPOS], 16
        je      @f
        mov     dword [pix_fmt], 0           ; RGBx
@@:     mov     qword [backbuf], BACKBUF
        mov     qword [mirror], MIRROR
        mov     qword [dma_base], DMA_BASE
common_init:
        mov     eax, [scr_w]
        imul    eax, [scr_h]
        shl     rax, 2
        add     rax, 4095
        shr     rax, 12
        mov     [bb_pages], rax
        cmp     qword [tsc_per_ms], 0        ; the UEFI loader measures it already
        jne     @f
        call    calibrate_tsc
@@:     call    zero_memory
        call    gfx_init
        call    kbd_init
        call    synth_init
        call    hda_init
        call    audio_start
        jmp     main_loop

; ---------------------------------------------------------------------------
; UEFI entry: the loader has exited boot services, copied us to 0x8000,
; switched to a stack it allocated and disabled interrupts.
; rdi = boot info:
;   +0 framebuffer  +8 pitch (pixels)  +12 width  +16 height  +20 pixel format
;   +24 back buffer +32 mirror  +40 HDA DMA block (<4 GiB)  +48 TSC ticks/ms
; ---------------------------------------------------------------------------
UEFI_MAP_GB = 64                             ; identity-mapped range (MMIO can be high)
efi_entry:
        cli
        cld
        mov     rbx, rdi
        lea     rdi, [bss_start]
        lea     rcx, [bss_end]
        sub     rcx, rdi
        xor     eax, eax
        rep     stosb
        ; our own page tables (the firmware's live in memory we may reuse)
        lea     rax, [pt_pdpt]
        or      rax, 3
        mov     qword [pt_pml4], rax
        lea     rdx, [pt_pd]
        lea     r8, [pt_pdpt]
        xor     ecx, ecx
.pdpt:  mov     rax, rcx
        shl     rax, 12
        add     rax, rdx
        or      rax, 3
        mov     [r8+rcx*8], rax
        inc     ecx
        cmp     ecx, UEFI_MAP_GB
        jb      .pdpt
        lea     rdi, [pt_pd]
        mov     eax, 0x83                    ; present, writable, 2 MiB page
        mov     ecx, UEFI_MAP_GB*512
.pd:    mov     [rdi], rax
        add     rax, 0x200000
        add     rdi, 8
        dec     ecx
        jnz     .pd
        lea     rax, [pt_pml4]
        mov     cr3, rax
        ; our GDT, then reload every segment register
        lea     rax, [gdt_desc64]
        lgdt    [rax]
        push    0x08
        lea     rax, [.cs]
        push    rax
        retfq
.cs:    mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     fs, ax
        mov     gs, ax
        call    idt_init
        mov     rax, [rbx]
        mov     [fb_base], rax
        mov     eax, [rbx+8]
        mov     [fb_pitch], eax
        mov     eax, [rbx+12]
        mov     [scr_w], eax
        mov     eax, [rbx+16]
        mov     [scr_h], eax
        mov     eax, [rbx+20]
        mov     [pix_fmt], eax
        mov     rax, [rbx+24]
        mov     [backbuf], rax
        mov     rax, [rbx+32]
        mov     [mirror], rax
        mov     rax, [rbx+40]
        mov     [dma_base], rax
        mov     rax, [rbx+48]
        mov     [tsc_per_ms], rax
        jmp     common_init

; TSC ticks per millisecond, measured against PIT channel 2 (10 ms one-shot).
; Some newer chipsets gate the PIT off; then fall back to CPUID's base clock.
calibrate_tsc:
        in      al, 0x61
        and     al, 0xFD                     ; speaker off
        or      al, 1                        ; gate on
        out     0x61, al
        mov     al, 0xB0                     ; ch2, lo/hi byte, mode 0
        out     0x43, al
        mov     al, 11932 and 0xFF           ; 1193182 Hz * 10 ms
        out     0x42, al
        mov     al, 11932 shr 8
        out     0x42, al
        call    read_tsc
        mov     rcx, rax
        mov     r8d, 50000000                ; ~50 ms of port reads at most
.w:     in      al, 0x61
        test    al, 0x20                     ; OUT2 goes high at terminal count
        jnz     .done
        dec     r8d
        jnz     .w
        ; no PIT: CPUID leaf 0x16 base frequency in MHz, else assume 2 GHz
        xor     eax, eax
        cpuid
        mov     ecx, 2000
        cmp     eax, 0x16
        jb      .guess
        mov     eax, 0x16
        cpuid
        and     eax, 0xFFFF
        jz      .guess
        mov     ecx, eax
.guess: imul    rcx, rcx, 1000
        mov     [tsc_per_ms], rcx
        ret
.done:  call    read_tsc
        sub     rax, rcx
        xor     edx, edx
        mov     ecx, 10
        div     rcx
        mov     [tsc_per_ms], rax
        ret

; ---- exceptions: show which one on screen instead of silently rebooting ----
idt_init:
        lea     rdi, [idt]
        xor     ecx, ecx
.l:     lea     rax, [exc_stubs]
        imul    edx, ecx, EXC_STUB_SIZE
        add     rax, rdx
        cmp     ecx, 2                       ; NMI: just return
        jne     @f
        lea     rax, [nmi_stub]
@@:     mov     [rdi], ax                    ; offset 15..0
        mov     word [rdi+2], 0x08           ; code selector
        mov     word [rdi+4], 0x8E00         ; present, interrupt gate
        shr     rax, 16
        mov     [rdi+6], ax                  ; offset 31..16
        shr     rax, 16
        mov     [rdi+8], eax                 ; offset 63..32
        mov     dword [rdi+12], 0
        add     rdi, 16
        inc     ecx
        cmp     ecx, 32
        jb      .l
        lea     rax, [idt_desc]
        lidt    [rax]
        ret

nmi_stub:
        iretq

EXC_STUB_SIZE = 10                           ; mov edi, imm32 (5) + jmp rel32 (5)
exc_stubs:
rept 32 n:0 {
        mov     edi, n
        jmp     near exc_common
}

exc_common:
        mov     rbx, [rsp]                   ; RIP, or the error code
        mov     r12, [rsp+8]
        mov     r13d, edi
        mov     rsp, STACK_TOP
        xor     edi, edi
        xor     esi, esi
        mov     edx, [scr_w]
        mov     ecx, 40
        mov     r8d, C_WARN
        call    fill_rect
        mov     edi, 16
        mov     esi, 12
        lea     rdx, [s_exc]
        mov     ecx, 1
        mov     r8d, C_TEXT
        call    draw_str
        mov     r14d, eax
        mov     edi, r13d
        mov     esi, 2
        call    fmt_hex
        mov     edi, r14d
        mov     esi, 12
        mov     ecx, 1
        mov     r8d, C_TEXT
        call    draw_str
        add     eax, 16
        mov     r14d, eax
        mov     edi, ebx
        mov     esi, 8
        call    fmt_hex
        mov     edi, r14d
        mov     esi, 12
        mov     ecx, 1
        mov     r8d, C_TEXT
        call    draw_str
        add     eax, 16
        mov     r14d, eax
        mov     edi, r12d
        mov     esi, 8
        call    fmt_hex
        mov     edi, r14d
        mov     esi, 12
        mov     ecx, 1
        mov     r8d, C_TEXT
        call    draw_str
        call    gfx_present
.h:     cli
        hlt
        jmp     .h

zero_memory:
        mov     rdi, [backbuf]
        mov     rcx, [bb_pages]
        shl     rcx, 9
        xor     eax, eax
        rep     stosq
        mov     rdi, [mirror]
        mov     rcx, [bb_pages]
        shl     rcx, 9
        rep     stosq
        mov     rdi, [dma_base]
        mov     ecx, DMA_PAGES*512
        rep     stosq
        ; clear the real screen once so the mirror matches it
        mov     rdi, [fb_base]
        mov     ecx, [fb_pitch]
        imul    ecx, [scr_h]
        rep     stosd
        ret

; ---------------------------------------------------------------------------
; time helpers (TSC based)
; ---------------------------------------------------------------------------
read_tsc:
        rdtsc
        shl     rdx, 32
        or      rax, rdx
        ret

; edi = microseconds
delay_us:
        push    rbx
        mov     ebx, edi
        call    read_tsc
        mov     rcx, rax
        mov     rax, [tsc_per_ms]
        imul    rax, rbx
        xor     edx, edx
        mov     ebx, 1000
        div     rbx
        add     rcx, rax
.w:     pause
        call    read_tsc
        cmp     rax, rcx
        jb      .w
        pop     rbx
        ret

; ---------------------------------------------------------------------------
; main loop: keyboard -> audio -> screen (~30 fps), forever
; ---------------------------------------------------------------------------
main_loop:
        call    kbd_poll
        call    audio_pump
        call    read_tsc
        mov     rcx, rax
        sub     rcx, [last_frame]
        mov     rdx, [tsc_per_ms]
        imul    rdx, 33
        cmp     rcx, rdx
        jb      main_loop
        mov     [last_frame], rax
        ; frames per second, counted over one-second windows
        inc     dword [fps_count]
        mov     rcx, rax
        sub     rcx, [fps_tsc]
        mov     rdx, [tsc_per_ms]
        imul    rdx, 1000
        cmp     rcx, rdx
        jb      @f
        mov     [fps_tsc], rax
        mov     ecx, [fps_count]
        mov     [fps], ecx
        mov     dword [fps_count], 0
@@:     call    ui_draw
        call    gfx_present
        jmp     main_loop

; Esc: PCH reset register, then keyboard-controller reset, then triple fault
reboot:
        mov     dx, 0xCF9
        mov     al, 0x02
        out     dx, al
        mov     al, 0x06
        out     dx, al
        mov     edi, 50000
        call    delay_us
        mov     al, 0xFE
        out     0x64, al
        mov     edi, 50000
        call    delay_us
        lea     rax, [null_idt]
        lidt    [rax]
        int3
        jmp     $

include 'gfx.asm'
include 'vis.asm'
include 'kbd.asm'
include 'hda.asm'
include 'synth.asm'
include 'md.asm'
include 'ui.asm'

; ================================ data =====================================
align 16
idt_desc dw 32*16-1
         dq idt
s_exc    db 'CPU EXCEPTION (vector, [rsp], [rsp+8]):  ',0
null_idt dw 0
         dq 0
include 'data.inc'
include 'tables.inc'
include 'vistables.inc'
include 'font.inc'

; ================================ bss ======================================
align 16
bss_start:
align 4096
pt_pml4     rb 4096
pt_pdpt     rb 4096
pt_pd       rb UEFI_MAP_GB*4096
idt         rb 32*16
fb_base     dq ?
backbuf     dq ?
mirror      dq ?
bb_pages    dq ?
dma_base    dq ?
tsc_per_ms  dq ?
last_frame  dq ?
fps_tsc     dq ?
fps         dd ?
fps_count   dd ?
scr_w       dd ?
scr_h       dd ?
fb_pitch    dd ?
pix_fmt     dd ?
include 'bss.inc'
align 16
bss_end:
