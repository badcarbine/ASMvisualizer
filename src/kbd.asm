; ---------------------------------------------------------------------------
; kbd.asm - i8042 keyboard, polled. On the C720 the ChromeOS EC emulates
; the i8042. We keep translation on, so bytes are scancode set 1:
; make = code, break = code | 0x80, 0xE0 prefixes extended keys (arrows).
; key ids: code (0..7F) for normal keys, code | 0x80 for E0-extended keys.
; ---------------------------------------------------------------------------

KBD_DATA   = 0x60
KBD_STATUS = 0x64

kbd_wait_write:                  ; wait until the input buffer is empty
        mov     ecx, 100000
.l:     in      al, KBD_STATUS
        test    al, 2
        jz      .ok
        pause
        dec     ecx
        jnz     .l
.ok:    ret

kbd_wait_read:                   ; ZF clear when a byte is ready
        mov     ecx, 100000
.l:     in      al, KBD_STATUS
        test    al, 1
        jnz     .ok
        pause
        dec     ecx
        jnz     .l
        xor     eax, eax         ; ZF set = timeout
.ok:    ret

kbd_init:
        ; flush anything pending
        mov     ecx, 64
.flush: in      al, KBD_STATUS
        test    al, 1
        jz      .flushed
        in      al, KBD_DATA
        dec     ecx
        jnz     .flush
.flushed:
        ; read controller config byte
        call    kbd_wait_write
        mov     al, 0x20
        out     KBD_STATUS, al
        call    kbd_wait_read
        jz      .enable
        in      al, KBD_DATA
        ; translation on (bit 6), keyboard clock on (bit 4 clear),
        ; IRQs off (bits 0,1) because we poll with interrupts disabled
        or      al, 0x40
        and     al, 0xEC
        mov     ah, al
        call    kbd_wait_write
        mov     al, 0x60
        out     KBD_STATUS, al
        call    kbd_wait_write
        mov     al, ah
        out     KBD_DATA, al
.enable:
        call    kbd_wait_write
        mov     al, 0xAE                 ; enable keyboard port
        out     KBD_STATUS, al
        ret

; drain the controller, dispatching key events to on_key(edi=id, esi=pressed)
kbd_poll:
        push    rbx
.l:     in      al, KBD_STATUS
        test    al, 1
        jz      .done
        mov     bl, al
        in      al, KBD_DATA
        test    bl, 0x20                 ; byte from the aux (mouse) port: ignore
        jnz     .l
        movzx   eax, al
        cmp     byte [kbd_skip], 0       ; inside a Pause sequence
        je      @f
        dec     byte [kbd_skip]
        jmp     .l
@@:     cmp     eax, 0xE1
        jne     @f
        mov     byte [kbd_skip], 5
        jmp     .l
@@:     cmp     eax, 0xE0
        jne     @f
        mov     byte [kbd_e0], 0x80
        jmp     .l
@@:     cmp     eax, 0xFA                ; ACK / resend / error bytes
        jae     .l
        test    eax, eax
        jz      .l
        mov     edi, eax
        and     edi, 0x7F
        movzx   ecx, byte [kbd_e0]
        or      edi, ecx
        mov     byte [kbd_e0], 0
        cmp     edi, 0xAA                ; fake shift (E0 2A / E0 AA) around arrows
        je      .l
        cmp     edi, 0xB6
        je      .l
        xor     esi, esi
        test    eax, 0x80
        jnz     .release
        mov     esi, 1
        lea     rcx, [key_down]
        cmp     byte [rcx+rdi], 0        ; typematic repeat: ignore
        jne     .l
        mov     byte [rcx+rdi], 1
        call    on_key
        jmp     .l
.release:
        lea     rcx, [key_down]
        mov     byte [rcx+rdi], 0
        call    on_key
        jmp     .l
.done:  pop     rbx
        ret
