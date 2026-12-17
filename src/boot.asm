; ---------------------------------------------------------------------------
; boot.asm - 512-byte MBR boot sector
; The BIOS (SeaBIOS on the C720's legacy boot) loads this to 0x7C00 with the
; boot drive in DL. It reads the kernel from LBA 1 onwards to 0x8000 with
; INT 13h extended reads and jumps to it.
; ---------------------------------------------------------------------------
format binary as 'bin'
org 0x7C00
use16

virtual at 0
        file '../build/kernel.bin'
        KERNEL_BYTES = $
end virtual
KERNEL_SECTORS = (KERNEL_BYTES + 511) / 512
CHUNK = 32                                   ; sectors per read (16 KiB)
ESP_START   = 2048                           ; 1 MiB
ESP_SECTORS = 16384                          ; 8 MiB (build.sh makes it this size)
if KERNEL_SECTORS >= ESP_START - 1
  display 'kernel too big for the gap before the EFI partition'
  err
end if

        jmp     0:start                      ; normalize CS
start:
        cli
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7C00
        sti
        cld
        mov     [drive], dl
        mov     si, msg_boot
        call    print
        ; INT 13h extensions present?
        mov     ah, 0x41
        mov     bx, 0x55AA
        mov     dl, [drive]
        int     0x13
        jc      disk_error
        cmp     bx, 0xAA55
        jne     disk_error

        mov     word [dap_seg], 0x0800       ; 0x0800:0000 = 0x8000
        mov     dword [dap_lba], 1
        mov     cx, KERNEL_SECTORS
.read:  mov     ax, cx
        cmp     ax, CHUNK
        jbe     @f
        mov     ax, CHUNK
@@:     mov     [dap_count], ax
        push    cx
        push    ax
        mov     si, dap
        mov     ah, 0x42
        mov     dl, [drive]
        int     0x13
        pop     ax
        pop     cx
        jc      disk_error
        sub     cx, ax
        movzx   eax, ax
        add     dword [dap_lba], eax
        shl     ax, 5                        ; sectors * 512 / 16 = paragraphs
        add     [dap_seg], ax
        test    cx, cx
        jnz     .read
        mov     dl, [drive]
        jmp     0:0x8000

disk_error:
        mov     si, msg_disk
        call    print
.h:     hlt
        jmp     .h

print:  lodsb
        test    al, al
        jz      .d
        mov     ah, 0x0E
        mov     bx, 7
        int     0x10
        jmp     print
.d:     ret

msg_boot db 'C720 synth: loading kernel...', 13, 10, 0
msg_disk db 'Disk read error.', 0
drive    db 0
align 4
dap:     db 16, 0
dap_count dw 0
dap_off  dw 0
dap_seg  dw 0
dap_lba  dq 0

        rb 446 - ($ - $$)
        ; partition 1: the EFI system partition (FAT, holds \EFI\BOOT\BOOTX64.EFI)
        ; so UEFI firmware boots the same stick. The kernel itself sits in the
        ; raw sectors before it, where this boot sector reads it from.
        db 0x80, 0xFE, 0xFF, 0xFF            ; active, CHS start (LBA only)
        db 0xEF, 0xFE, 0xFF, 0xFF            ; type EFI system, CHS end
        dd ESP_START, ESP_SECTORS
        rb 48
        dw 0xAA55
