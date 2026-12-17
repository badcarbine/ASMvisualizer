; ---------------------------------------------------------------------------
; efiloader.asm - UEFI boot loader for the C720 synth kernel (BOOTX64.EFI)
;
; UEFI firmware runs this from \EFI\BOOT\BOOTX64.EFI on the USB stick. It:
;   1. picks a graphics mode (GOP) between 1024 and 1920 pixels wide
;   2. measures the TSC with the firmware's Stall()
;   3. claims 0x8000.. for the kernel and allocates the frame buffers,
;      HDA DMA block and a stack below 4 GiB
;   4. exits boot services, copies the embedded kernel to 0x8000 and jumps
;      to its 64-bit entry with rdi = boot info. From then on it is the same
;      kernel as the legacy-BIOS boot.
; ---------------------------------------------------------------------------
format pe64 efi
entry start

ST_CONOUT          = 64
ST_BOOTSERVICES    = 96
BS_ALLOCATEPAGES   = 40
BS_GETMEMORYMAP    = 56
BS_EXITBOOTSERVICES= 232
BS_STALL           = 248
BS_SETWATCHDOG     = 256
BS_LOCATEPROTOCOL  = 320
CONOUT_OUTPUTSTRING= 8
GOP_QUERYMODE      = 0
GOP_SETMODE        = 8
GOP_MODE           = 24
GOPM_MAXMODE       = 0
GOPM_MODE          = 4
GOPM_INFO          = 8
GOPM_FBBASE        = 24
GOPI_HRES          = 4
GOPI_VRES          = 8
GOPI_PIXFMT        = 12
GOPI_PPSL          = 32

ALLOC_ANY     = 0
ALLOC_MAXADDR = 1
ALLOC_ADDR    = 2
LOADER_DATA   = 2
KERNEL_BASE   = 0x8000
STACK_PAGES   = 16
DMA_PAGES     = 384
MMAP_BYTES    = 32768

section '.text' code executable readable

start:
        push    rbp
        mov     rbp, rsp
        and     rsp, -16
        sub     rsp, 96
        mov     [image_handle], rcx
        mov     rax, [rdx+ST_BOOTSERVICES]
        mov     [bootsvc], rax
        mov     rax, [rdx+ST_CONOUT]
        mov     [conout], rax

        mov     rax, [bootsvc]               ; no watchdog reset
        xor     ecx, ecx
        xor     edx, edx
        xor     r8d, r8d
        xor     r9d, r9d
        call    qword [rax+BS_SETWATCHDOG]
        lea     rdx, [msg_boot]
        call    print

        ; ---- sanity: the embedded kernel ----
        cmp     dword [kernel_image+24], 'C720'
        jne     .bad_kernel

        ; ---- graphics ----
        mov     rax, [bootsvc]
        lea     rcx, [gop_guid]
        xor     edx, edx
        lea     r8, [gop]
        call    qword [rax+BS_LOCATEPROTOCOL]
        test    rax, rax
        jnz     .no_gop
        call    pick_mode
        mov     rcx, [gop]
        mov     rcx, [rcx+GOP_MODE]
        mov     rax, [rcx+GOPM_FBBASE]
        mov     [bi_fb], rax
        mov     rdx, [rcx+GOPM_INFO]
        mov     eax, [rdx+GOPI_PPSL]
        mov     [bi_pitch], eax
        mov     eax, [rdx+GOPI_HRES]
        mov     [bi_w], eax
        mov     eax, [rdx+GOPI_VRES]
        mov     [bi_h], eax
        mov     eax, [rdx+GOPI_PIXFMT]
        mov     [bi_fmt], eax
        cmp     eax, 2                       ; 0 RGBx, 1 BGRx; bitmask/blt-only unsupported
        jae     .no_gop

        ; ---- TSC ticks per ms (Stall 20 ms) ----
        rdtsc
        shl     rdx, 32
        or      rax, rdx
        mov     [tmp], rax
        mov     rax, [bootsvc]
        mov     ecx, 20000
        call    qword [rax+BS_STALL]
        rdtsc
        shl     rdx, 32
        or      rax, rdx
        sub     rax, [tmp]
        xor     edx, edx
        mov     ecx, 20
        div     rcx
        mov     [bi_tsc], rax

        ; ---- memory ----
        ; the kernel's own range first, at its fixed address
        mov     rax, [kernel_image+16]       ; end of image incl. bss
        sub     rax, KERNEL_BASE
        add     rax, 4095
        shr     rax, 12
        mov     [kpages], rax
        mov     qword [addr], KERNEL_BASE
        mov     ecx, ALLOC_ADDR
        mov     r8, rax
        call    alloc
        mov     [kernel_claimed], al         ; 1 = got it from the firmware
        ; stack, back buffer, mirror, DMA: anywhere below 4 GiB
        mov     r8d, STACK_PAGES
        call    alloc_low
        jz      .no_mem
        add     rax, STACK_PAGES*4096
        mov     [stack_top], rax
        mov     eax, [bi_w]
        imul    eax, [bi_h]
        shl     rax, 2
        add     rax, 4095
        shr     rax, 12
        mov     [bbpages], rax
        mov     r8, rax
        call    alloc_low
        jz      .no_mem
        mov     [bi_backbuf], rax
        mov     r8, [bbpages]
        call    alloc_low
        jz      .no_mem
        mov     [bi_mirror], rax
        mov     r8d, DMA_PAGES
        call    alloc_low
        jz      .no_mem
        mov     [bi_dma], rax

        ; ---- exit boot services (retry: the map key can go stale) ----
        mov     dword [tries], 8
.ebs:   call    get_map
        test    rax, rax
        jnz     .ebs_fail
        cmp     byte [kernel_claimed], 0
        jne     @f
        ; firmware wouldn't hand the range over: fine only if it is memory
        ; that becomes free after ExitBootServices
        call    check_kernel_range
        test    eax, eax
        jz      .no_kmem
@@:     mov     rax, [bootsvc]
        mov     rcx, [image_handle]
        mov     rdx, [map_key]
        call    qword [rax+BS_EXITBOOTSERVICES]
        test    rax, rax
        jz      .owned
.ebs_fail:
        dec     dword [tries]
        jnz     .ebs
        lea     rdx, [msg_ebs]
        call    print
        jmp     .hang

.owned: ; ===== no firmware from here on =====
        cli
        cld
        mov     rsp, [stack_top]
        lea     rsi, [kernel_image]
        mov     edi, KERNEL_BASE
        mov     ecx, kernel_image_end - kernel_image
        rep     movsb
        lea     rdi, [bootinfo]
        mov     eax, KERNEL_BASE
        mov     rax, [rax+8]                 ; kernel header: 64-bit entry
        jmp     rax

.bad_kernel:
        lea     rdx, [msg_badk]
        jmp     .err
.no_gop:
        lea     rdx, [msg_gop]
        jmp     .err
.no_mem:
        lea     rdx, [msg_mem]
        jmp     .err
.no_kmem:
        lea     rdx, [msg_kmem]
.err:   call    print
.hang:  mov     rax, [bootsvc]
        mov     ecx, 1000000
        call    qword [rax+BS_STALL]
        jmp     .hang

; rdx = UTF-16 string
print:
        push    rbp
        mov     rbp, rsp
        and     rsp, -16
        sub     rsp, 32
        mov     rcx, [conout]
        call    qword [rcx+CONOUT_OUTPUTSTRING]
        mov     rsp, rbp
        pop     rbp
        ret

; ecx = allocate type, r8 = pages, [addr] = in/out address
; al = 1 on success, rax(high bits) cleared ; ZF set on failure
alloc:
        push    rbp
        mov     rbp, rsp
        and     rsp, -16
        sub     rsp, 32
        mov     rax, [bootsvc]
        mov     edx, LOADER_DATA
        lea     r9, [addr]
        call    qword [rax+BS_ALLOCATEPAGES]
        mov     rsp, rbp
        pop     rbp
        test    rax, rax
        setz    al
        movzx   eax, al
        test    eax, eax
        ret

; r8 = pages ; rax = address below 4 GiB ; ZF set on failure
alloc_low:
        mov     eax, 0xFFFFFFFF
        mov     [addr], rax
        mov     ecx, ALLOC_MAXADDR
        call    alloc
        jz      .f
        mov     rax, [addr]
        test    rax, rax                     ; never 0 here, so ZF clear
.f:     ret

get_map:
        push    rbp
        mov     rbp, rsp
        and     rsp, -16
        sub     rsp, 48
        mov     qword [mmap_size], MMAP_BYTES
        mov     rax, [bootsvc]
        lea     rcx, [mmap_size]
        lea     rdx, [mmap_buf]
        lea     r8, [map_key]
        lea     r9, [desc_size]
        lea     r10, [desc_ver]
        mov     [rsp+32], r10
        call    qword [rax+BS_GETMEMORYMAP]
        mov     rsp, rbp
        pop     rbp
        ret

; eax = 1 if every map entry overlapping the kernel range is boot-services
; code/data or free memory (all reusable once boot services are gone)
check_kernel_range:
        mov     r8, [kpages]
        shl     r8, 12
        add     r8, KERNEL_BASE              ; end
        lea     rsi, [mmap_buf]
        mov     rcx, [mmap_size]
        add     rcx, rsi                     ; end of map
        mov     eax, 1
.l:     cmp     rsi, rcx
        jae     .done
        mov     rdx, [rsi+8]                 ; physical start
        mov     r9, [rsi+24]                 ; pages
        shl     r9, 12
        add     r9, rdx                      ; end
        cmp     r9, KERNEL_BASE
        jbe     .next
        cmp     rdx, r8
        jae     .next
        mov     edx, [rsi]                   ; type
        cmp     edx, 3                       ; boot services code
        je      .next
        cmp     edx, 4                       ; boot services data
        je      .next
        cmp     edx, 7                       ; conventional
        je      .next
        xor     eax, eax
        ret
.next:  add     rsi, [desc_size]
        jmp     .l
.done:  ret

; keep the current mode if it is 1024..1920 wide; otherwise switch to the
; largest such mode, if there is one
pick_mode:
        push    rbp
        mov     rbp, rsp
        push    rbx
        push    r12
        push    r13
        push    r14
        and     rsp, -16
        sub     rsp, 48
        mov     rcx, [gop]
        mov     rcx, [rcx+GOP_MODE]
        mov     rdx, [rcx+GOPM_INFO]
        mov     eax, [rdx+GOPI_HRES]
        cmp     eax, 1024
        jb      .search
        cmp     eax, 1920
        jbe     .ret
.search:
        xor     ebx, ebx                     ; mode number
        mov     r12d, -1                     ; best mode
        xor     r13d, r13d                   ; best area
.l:     mov     rcx, [gop]
        mov     rax, [rcx+GOP_MODE]
        cmp     ebx, [rax+GOPM_MAXMODE]
        jae     .chosen
        mov     edx, ebx
        lea     r8, [tmp]                    ; size of info
        lea     r9, [info_ptr]
        call    qword [rcx+GOP_QUERYMODE]
        test    rax, rax
        jnz     .n
        mov     rdx, [info_ptr]
        cmp     dword [rdx+GOPI_PIXFMT], 2
        jae     .n
        mov     eax, [rdx+GOPI_HRES]
        cmp     eax, 1024
        jb      .n
        cmp     eax, 1920
        ja      .n
        imul    eax, [rdx+GOPI_VRES]
        cmp     eax, r13d
        jbe     .n
        mov     r13d, eax
        mov     r12d, ebx
.n:     inc     ebx
        jmp     .l
.chosen:
        cmp     r12d, -1
        je      .ret
        mov     rcx, [gop]
        mov     edx, r12d
        call    qword [rcx+GOP_SETMODE]
.ret:   lea     rsp, [rbp-32]
        pop     r14
        pop     r13
        pop     r12
        pop     rbx
        pop     rbp
        ret

section '.data' data readable writeable

gop_guid  dd 0x9042a9de
          dw 0x23dc, 0x4a38
          db 0x96, 0xfb, 0x7a, 0xde, 0xd0, 0x80, 0x51, 0x6a
msg_boot  du 'C720 synth: UEFI loader starting the kernel...', 13, 10, 0
msg_gop   du 'No usable linear framebuffer (GOP).', 13, 10, 0
msg_mem   du 'Memory allocation failed.', 13, 10, 0
msg_kmem  du 'Memory at 0x8000 (needed by the kernel) is in use by the firmware.', 13, 10, 0
msg_ebs   du 'ExitBootServices failed.', 13, 10, 0
msg_badk  du 'Embedded kernel image is damaged.', 13, 10, 0

align 16
bootinfo:                                    ; layout read by kernel.asm efi_entry
bi_fb      dq 0
bi_pitch   dd 0
bi_w       dd 0
bi_h       dd 0
bi_fmt     dd 0
bi_backbuf dq 0
bi_mirror  dq 0
bi_dma     dq 0
bi_tsc     dq 0

align 16
kernel_image:
        file '../build/kernel.bin'
kernel_image_end:

image_handle dq 0
bootsvc     dq 0
conout      dq 0
gop         dq 0
info_ptr    dq 0
tmp         dq 0
addr        dq 0
kpages      dq 0
bbpages     dq 0
stack_top   dq 0
mmap_size   dq 0
map_key     dq 0
desc_size   dq 0
desc_ver    dq 0
tries       dd 0
kernel_claimed db 0
align 16
mmap_buf    rb MMAP_BYTES

section '.reloc' fixups data readable discardable
