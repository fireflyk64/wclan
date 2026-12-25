; WCLAN.COM: two-player Wing Commander over IPX, the part that runs in DOS.
;
; It finds the other player, stays in memory and runs WCLAN.BIN: the player's own WC.EXE with the hooks of web/games.js
; written into it by the patcher (web/patcher.js).  A hook is three bytes, CD 61 nn: int 61h and the hook's number,
; in place of instructions this file then does itself.
;
;   WCLAN [/S] [/Tn] [WC.EXE's arguments]
;     /S    alone, no IPX: the speed test.  Timed by the PC's battery clock as well: an emulator that cannot keep up
;           slows its timer with the game, but takes this clock from the machine it runs on.  Added to SPEED.TXT.
;     /Tn   leaves the flight by itself after n frames
;
;   nasm -f bin -o web/wclan.com dos/wclan.asm      (bin/build.sh)

        bits 16
        cpu 286
        org 100h

VERSION         equ 2
SOCKET          equ 5743h               ; "WC", in network order as stored below
HOOK_INT        equ 61h

; The hooks' numbers, as in web/games.js.
HOOK_FRAME      equ 1                   ; seg001:20E7, once a frame after the keys: cmp ax,-1 (-1: leave the game)
HOOK_FIRE       equ 2                   ; ovr143:2978, fireGunFromShip: push bp / mov bp,sp
HOOK_DAMAGE     equ 3                   ; ovr143:0A99, do_damage: push bp / mov bp,sp
HOOK_THINK      equ 4                   ; ovr163:13CF, the fighters' AI(ship), once a frame: not for the other player's
HOOK_FLIGHT     equ 5                   ; seg001:2049, the flight loop's entry: a flight begins

; WC.EXE's data segment.
DS_STATUS       equ 00AEh               ; 0 = flying
DS_POSITION     equ 0A9C2h              ; three longs a ship; ship 0 is the player's own
DS_RIGHT        equ 0AEB6h              ; a ship's heading, three vectors of three longs
DS_UP           equ 0B1B6h
DS_FRONT        equ 0B4B6h
DS_VELOCITY     equ 0CAE2h
DS_TYPE         equ 0BD1Ah              ; a word a ship: what is in the slot
TYPE_SHIP       equ 0Ch
OTHER           equ 1                   ; the other player's ship: the wingman's, the first the mission makes
QUIET_TICKS     equ 36                  ; two seconds unheard: the wingman's ship is the game's again

CHECK_FRAME     equ 200                 ; the frame whose position both machines report
RX_COUNT        equ 8
TX_COUNT        equ 4

T_HELLO         equ 0
T_STATE         equ 1
T_BYE           equ 2

struc ECB
.link:          resd 1
.esr:           resd 1
.inuse:         resb 1
.done:          resb 1
.socket:        resw 1
.work:          resb 16
.immediate:     resb 6
.frags:         resw 1
.frag:          resd 1
.fragsize:      resw 1
endstruc

struc PKT                               ; IPX's header, then ours
.checksum:      resw 1
.length:        resw 1
.control:       resb 1
.type:          resb 1
.dst:           resb 10
.dstsock:       resw 1
.src:           resb 10
.srcsock:       resw 1
.magic:         resd 1
.version:       resb 1
.kind:          resb 1
.to:            resb 6                  ; the node the sender has met (zero: nobody yet)
.seq:           resw 1
.frame:         resw 1
.status:        resw 1
.shots:         resw 1
.hits:          resw 1
.pos:           resd 3
.right:         resd 3
.up:            resd 3
.front:         resd 3
.vel:           resd 3
.seat:          resw 1                  ; 1: in its place for this flight (the guest starts in the wingman's)
endstruc

SLOT            equ ECB_size + PKT_size

%macro say 1
        mov dx, %1
        mov ah, 9
        int 21h
%endmacro

start:  cld
        mov sp, stack_top
        mov ah, 4Ah                     ; keep our own memory, give the rest back
        mov bx, (image_end - $$ + 100h + 15) >> 4
        int 21h
        mov di, bss_start
        mov cx, bss_end - bss_start
        xor al, al
        rep stosb
        call arguments
        cmp byte [solo], 0
        jne .play
        say m_title

        mov ax, 7A00h                   ; an IPX driver?
        int 2Fh
        cmp al, 0FFh
        je .ipx
        say m_noipx
        mov ax, 4C02h
        int 21h
.ipx:   mov [ipx_entry], di
        mov [ipx_entry + 2], es
        push cs
        pop es
        mov ax, 00FFh                   ; open our socket, until closed
        mov dx, (SOCKET >> 8) | ((SOCKET & 0FFh) << 8)
        xor bx, bx
        call far [ipx_entry]
        or al, al
        jz .open
        say m_nosocket
        mov ax, 4C03h
        int 21h
.open:  push cs
        pop es
        mov si, my_addr
        mov bx, 9
        call far [ipx_entry]
        push cs
        pop ds
        push cs
        pop es
        call init_slots

        say m_waiting
        call meet
        jc .cancel
        call compare_nodes              ; the lower address is the host's
        mov dx, m_host
        jb .role
        mov byte [guest], 1
        mov dx, m_guest
.role:  mov ah, 9
        int 21h

.play:  call install
        mov word [params + 2], tail
        mov [params + 4], cs
        mov word [params + 6], 5Ch
        mov [params + 8], cs
        mov word [params + 10], 6Ch
        mov [params + 12], cs
        mov [save_sp], sp
        mov dx, m_program
        mov bx, params
        mov ax, 4B00h
        int 21h
        cli                             ; (DOS 2 keeps nothing but CS:IP)
        mov cx, cs
        mov ss, cx
        mov sp, [cs:save_sp]
        sti
        mov ds, cx
        mov es, cx
        cld
        pushf
        push ax
        call uninstall
        pop ax
        popf
        jnc .ran
        say m_noprogram
        mov byte [exit_code], 4
.ran:   mov cx, 3
.bye:   push cx
        mov al, T_BYE
        call send
        mov ax, 2
        call wait_ticks
        pop cx
        loop .bye
        call report
        cmp byte [solo], 0
        jne .exit
        jmp short .close
.cancel:
        say m_cancel
        mov byte [exit_code], 1
.close: mov dx, (SOCKET >> 8) | ((SOCKET & 0FFh) << 8)
        mov bx, 1
        call far [cs:ipx_entry]
.exit:  push cs
        pop ds
        mov ah, 4Ch
        mov al, [exit_code]
        int 21h

; Our own switch off the front of the command line, the rest to the game.
arguments:
        mov si, 81h
.skip:  lodsb
        cmp al, ' '
        je .skip
        dec si
        cmp al, '/'
        jne .copy
        mov ax, [si + 1]
        and al, 0DFh
        cmp al, 'S'
        jne .test
        mov byte [solo], 1
        add si, 2
        jmp .skip
.test:  cmp al, 'T'
        jne .copy
        mov byte [testing], 1
        add si, 2
        xor bx, bx
.digit: mov al, [si]
        sub al, '0'
        cmp al, 9
        ja .length
        cbw
        imul bx, bx, 10
        add bx, ax
        inc si
        jmp .digit
.length:
        mov [test_frames], bx
        jmp .skip
.copy:  mov di, tail + 1
        mov al, ' '
        stosb
        mov cx, 124
.next:  lodsb
        cmp al, 13
        je .end
        stosb
        loop .next
.end:   mov byte [di], 13
        mov ax, di
        sub ax, tail + 1
        mov [tail], al
        ret

; Every slot is an ECB and its packet.  The receiving ones are given to IPX.
init_slots:
        mov word [rx_next], rx_slots
        mov si, tx_slots
        mov cx, TX_COUNT + RX_COUNT
.next:  mov word [si + ECB.socket], (SOCKET >> 8) | ((SOCKET & 0FFh) << 8)
        mov word [si + ECB.frags], 1
        lea ax, [si + ECB_size]
        mov [si + ECB.frag], ax
        mov [si + ECB.frag + 2], cs
        mov word [si + ECB.fragsize], PKT_size
        cmp si, rx_slots
        jb .sending
        call listen
.sending:
        add si, SLOT
        loop .next
        ret

; CS:SI: an ECB to receive with.  All registers kept.
listen: pusha
        push es
        push ds
        push cs
        pop es
        mov word [cs:si + ECB.fragsize], PKT_size
        mov bx, 4
        call far [cs:ipx_entry]
        pop ds
        pop es
        popa
        ret

; Wait for the other player: hellos to everybody until each has heard the other.  Carry: Esc.
meet:   mov ah, 1
        int 16h
        jz .nokey
        xor ah, ah
        int 16h
        cmp al, 27
        je .quit
.nokey: call receive
        cmp byte [linked], 0
        jne .met
        mov ax, 4
        call wait_ticks
        mov al, T_HELLO
        call send
        jmp meet
.met:   mov al, T_HELLO                 ; (the other's turn to hear; the timer goes on telling it in the game)
        call send
        clc
        ret
.quit:  stc
        ret

wait_ticks:                             ; AX ticks of 1/18 s
        push es
        push bx
        push 40h
        pop es
        mov bx, [es:6Ch]
.wait:  push ax
        mov ax, [es:6Ch]
        sub ax, bx
        mov cx, ax
        pop ax
        cmp cx, ax
        jb .wait
        pop bx
        pop es
        ret

compare_nodes:                          ; flags of mine - theirs, the first byte the highest
        mov si, my_addr + 4
        mov di, peer_node
        mov cx, 6
        repe cmpsb
        ret

; --- packets (DS = ES = CS) ---------------------------------------------------------------------------------------

send:   ; AL: the kind.  To the player we met, to everybody before that.
        cmp byte [solo], 0
        jne receive.out
        mov si, tx_slots
        mov cx, TX_COUNT
.find:  cmp byte [si + ECB.inuse], 0
        je .free
        add si, SLOT
        loop .find
        inc word [tx_full]
        ret
.free:  lea bx, [si + ECB_size]
        mov [bx + PKT.kind], al
        mov byte [bx + PKT.version], VERSION
        mov word [bx + PKT.magic], 'WC'
        mov word [bx + PKT.magic + 2], 'IP'
        mov word [bx + PKT.checksum], 0FFFFh
        mov byte [bx + PKT.control], 0
        mov byte [bx + PKT.type], 4
        mov word [bx + PKT.dstsock], (SOCKET >> 8) | ((SOCKET & 0FFh) << 8)
        push si
        mov si, my_addr                 ; the network: ours
        lea di, [bx + PKT.dst]
        movsw
        movsw
        mov ax, 0FFFFh
        mov cx, 3
        cmp byte [have_peer], 0
        jne .known
        rep stosw
        jmp short .addressed
.known: mov si, peer_node
        rep movsw
.addressed:
        mov si, peer_node
        lea di, [bx + PKT.to]
        movsw
        movsw
        movsw
        inc word [tx_seq]
        mov ax, [tx_seq]
        stosw                           ; seq
        mov si, own_state
        mov cx, STATE_WORDS
        rep movsw
        pop si
        lea di, [si + ECB.immediate]
        push si
        lea si, [bx + PKT.dst + 4]
        movsw
        movsw
        movsw
        pop si
        inc word [tx_count_n]
        mov bx, 3
        push ds
        call far [cs:ipx_entry]
        pop ds
        push ds
        pop es
        ret

; Everything that has come in, oldest first: IPX fills the listening ECBs in the order it was given them.
receive:
        cmp byte [solo], 0
        jne .out
        mov cx, RX_COUNT
.next:  mov si, [rx_next]
        cmp byte [si + ECB.inuse], 0
        jne .out
        add word [rx_next], SLOT
        cmp word [rx_next], rx_slots + SLOT * RX_COUNT
        jb .taken
        mov word [rx_next], rx_slots
.taken: cmp byte [si + ECB.done], 0
        jne .again
        push cx
        push si
        lea bx, [si + ECB_size]
        call packet
        pop si
        pop cx
.again: call listen
        loop .next
.out:   ret

packet: cmp word [bx + PKT.magic], 'WC'
        jne .no
        cmp word [bx + PKT.magic + 2], 'IP'
        jne .no
        cmp byte [bx + PKT.version], VERSION
        jne .no
        lea si, [bx + PKT.src + 4]      ; our own broadcast come round
        mov di, my_addr + 4
        mov cx, 3
        repe cmpsw
        je .no
        lea si, [bx + PKT.src + 4]
        mov di, peer_node
        cmp byte [have_peer], 0
        jne .same
        lea si, [bx + PKT.to]           ; one who already plays with somebody else is not for us
        mov ax, [si]
        or ax, [si + 2]
        or ax, [si + 4]
        jz .take
        push di
        mov di, my_addr + 4
        mov cx, 3
        repe cmpsw
        pop di
        jne .no
.take:  lea si, [bx + PKT.src + 4]
        movsw
        movsw
        movsw
        mov byte [have_peer], 1
        mov ax, [bx + PKT.seq]
        dec ax
        mov [rx_seq], ax
        jmp short .mine
.same:  mov cx, 3
        repe cmpsw
        jne .no
.mine:  lea si, [bx + PKT.to]           ; it has heard us as well?
        mov di, my_addr + 4
        mov cx, 3
        repe cmpsw
        jne .count
        mov byte [linked], 1
.count: inc word [rx_count_n]
        mov ax, [bx + PKT.seq]
        mov dx, ax
        sub ax, [rx_seq]
        jz .no                          ; (twice)
        js .late
        dec ax
        add [rx_lost], ax
        mov [rx_seq], dx
        mov word [quiet], 0
        lea si, [bx + PKT.frame]
        mov di, peer_state
        mov cx, STATE_WORDS
        rep movsw
        cmp byte [bx + PKT.kind], T_BYE
        jne .check
        mov byte [peer_left], 1
.check: cmp word [bx + PKT.frame], CHECK_FRAME
        jne .no
        lea si, [bx + PKT.pos]
        mov di, peer_check
        mov cx, 6
        rep movsw
.no:    ret
.late:  inc word [rx_late]              ; out of order: counted lost when it was passed
        dec word [rx_lost]
        ret

; A flight's first frames.  The two games begin the mission in the same place: the guest takes the wingman's, and
; says so (seat), since a ship shown before that would be inside the host's own.
seat:   cmp byte [need_seat], 0
        je .out
        push es
        mov es, [game_ds]
        cmp word [es:DS_TYPE + 2 * OTHER], TYPE_SHIP
        jne .wait
        cmp byte [guest], 0
        je .done
        mov si, DS_POSITION
        mov cx, 6
.swap:  mov ax, [es:si]
        xchg ax, [es:si + 12 * OTHER]
        mov [es:si], ax
        add si, 2
        loop .swap
.done:  mov byte [need_seat], 0
        mov word [own_state.seat], 1
.wait:  pop es
.out:   ret

; The other player's ship: where they say it is, as they say it is turned, each frame while they fly and are heard.
other:  mov byte [puppet], 0
        cmp byte [linked], 0
        je .out
        cmp byte [peer_left], 0
        jne .out
        cmp word [quiet], QUIET_TICKS
        ja .out
        cmp word [peer_state + (own_state.seat - own_state)], 1
        jne .out
        cmp word [peer_state + (own_state.status - own_state)], 0
        jne .out
        cmp word [own_state.seat], 1
        jne .out
        push es
        mov es, [game_ds]
        cmp word [es:DS_TYPE + 2 * OTHER], TYPE_SHIP
        jne .gone
        mov byte [puppet], 1
        inc word [puppets]
        mov si, peer_state + (own_state.pos - own_state)
        mov bx, vectors
.set:   mov di, [bx]
        add di, 12 * OTHER
        mov cx, 6
        rep movsw
        add bx, 2
        cmp bx, vectors_end
        jb .set
.gone:  pop es
.out:   ret

vectors         dw DS_POSITION, DS_RIGHT, DS_UP, DS_FRONT, DS_VELOCITY
vectors_end:

; --- resident -----------------------------------------------------------------------------------------------------

install:
        push es
        mov ax, 3500h + HOOK_INT
        int 21h
        mov [old_hook], bx
        mov [old_hook + 2], es
        mov ax, 351Ch
        int 21h
        mov [old_tick], bx
        mov [old_tick + 2], es
        mov dx, on_hook
        mov ax, 2500h + HOOK_INT
        int 21h
        mov dx, on_tick
        mov ax, 251Ch
        int 21h
        pop es
        ret

uninstall:
        push ds
        lds dx, [old_tick]
        mov ax, 251Ch
        int 21h
        lds dx, [cs:old_hook]
        mov ax, 2500h + HOOK_INT
        int 21h
        pop ds
        ret

; The timer, 18 times a second: packets are taken in whatever the game does, and it is told twice a second that we
; are here (a scene or the disk can hold its frames for many seconds).
on_tick:
        pushf
        call far [cs:old_tick]
        cmp byte [cs:busy], 0
        jne .out
        mov byte [cs:busy], 1
        call enter_ours
        inc word [quiet]
        call receive
        inc byte [tick_count]
        test byte [tick_count], 7
        jnz .done
        mov al, T_STATE
        call send
.done:  call leave_ours
        mov byte [cs:busy], 0
.out:   iret

; To our stack and data, everything saved.  Interrupts are off when the stack changes; one user at a time (busy).
enter_ours:
        cli
        pop word [cs:back]
        pusha
        push ds
        push es
        mov [cs:game_ds], ds
        mov [cs:game_sp], sp
        mov [cs:game_ss], ss
        mov sp, cs
        mov ss, sp
        mov sp, hook_stack_top
        push cs
        pop ds
        push cs
        pop es
        cld
        jmp word [cs:back]

leave_ours:
        cli
        pop word [cs:back]
        mov ss, [cs:game_ss]
        mov sp, [cs:game_sp]
        pop es
        pop ds
        popa
        jmp word [cs:back]

; int 61h, then the hook's number.
on_hook:
        push bp
        mov bp, sp
        push ds
        push si
        push ax
        lds si, [bp + 2]
        mov al, [si]
        inc word [bp + 2]
        cmp al, HOOK_FRAME
        je .frame
        cmp al, HOOK_THINK
        je .think
        cmp al, HOOK_FLIGHT
        je .flight
        cmp al, HOOK_FIRE
        jne .damage
        inc word [cs:own_state.shots]
        jmp short .entry
.flight:
        mov byte [cs:need_seat], 1
        mov word [cs:own_state.seat], 0
        jmp short .entry
.think: cmp byte [cs:puppet], 0         ; the other player flies that ship: back to the caller, nothing thought
        je .entry
        cmp word [bp + 12], OTHER
        jne .entry
        inc word [cs:thinks]
        pop ax
        pop si
        pop ds
        pop bp
        add sp, 4
        popf
        xor ax, ax
        retf
.damage:
        inc word [cs:own_state.hits]
.entry: pop ax                          ; a function's entry: its push bp / mov bp,sp, done here
        pop si
        pop ds
        pop bp
        pop word [cs:resume]
        pop word [cs:resume + 2]
        popf
        push bp
        mov bp, sp
        jmp far [cs:resume]
.frame: pop ax
        pop si
        pop ds
        mov byte [cs:busy], 1
        call enter_ours
        call frame
        call leave_ours
        mov byte [cs:busy], 0
        cmp byte [cs:end_flight], 0
        je .cmp
        mov ax, 0FFFFh
.cmp:   and byte [bp + 6], 0BFh         ; cmp ax,-1: only the zero flag is read after it
        cmp ax, 0FFFFh
        jne .back
        or byte [bp + 6], 40h
.back:  pop bp
        iret

; A frame of the flight.  DS = ES = CS, the game's data at [game_ds].
frame:  push es
        push 40h
        pop es
        mov ax, [es:6Ch]                ; the BIOS's clock, 18.2 a second
        pop es
        inc word [own_state.frame]
        cmp word [own_state.frame], 1
        jne .clock
        mov [first_tick], ax
.clock: sub ax, [first_tick]
        mov [ticks], ax
        cmp byte [solo], 0
        je .online
        call wall_clock
        cmp word [own_state.frame], 1
        jne .seconds
        mov [first_second], ax
.seconds:
        sub ax, [first_second]
        jns .hour
        add ax, 3600
.hour:  mov [seconds], ax
.online:
        call seat
        push ds
        mov ds, [game_ds]
        mov ax, [DS_STATUS]
        mov [es:own_state.status], ax
        mov di, own_state.pos
        mov bx, vectors
.own:   mov si, [cs:bx]
        mov cx, 6
        rep movsw
        add bx, 2
        cmp bx, vectors_end
        jb .own
        pop ds
        cmp word [own_state.frame], CHECK_FRAME
        jne .go
        mov si, own_state.pos
        mov di, own_check
        mov cx, 6
        rep movsw
.go:    call receive
        call other
        mov al, T_STATE
        call send
        cmp byte [testing], 0
        je .out
        mov ax, [own_state.frame]
        cmp ax, [test_frames]
        jb .out
        mov byte [end_flight], 1
.out:   ret

to_file:                                ; what is printed from here on goes to the end of SPEED.TXT
        mov dx, m_speedfile
        mov ax, 3D02h
        int 21h
        jnc .open
        xor cx, cx
        mov ah, 3Ch
        int 21h
        jc .out
.open:  mov bx, ax
        xor cx, cx
        xor dx, dx
        mov ax, 4202h
        int 21h
        mov cx, 1
        mov ah, 46h
        int 21h
.out:   ret

wall_clock:                             ; AX: the seconds of the hour, of the battery clock
        mov ah, 2
        int 1Ah
        mov al, cl
        call .binary
        imul bx, ax, 60
        mov al, dh
        call .binary
        add ax, bx
        ret
.binary:                                ; AL: two BCD digits -> AX
        mov ah, al
        shr ah, 4
        and al, 15
        aad
        ret

; --- the end ------------------------------------------------------------------------------------------------------

report: cmp byte [solo], 0
        je .online
        call to_file
        say m_speed
        mov ax, [own_state.frame]
        dec ax
        mov cx, [seconds]
        jcxz .none
        mov bx, 10                      ; in tenths
        mul bx
        div cx
        xor dx, dx
        div bx
        push dx
        call decimal
        mov dl, '.'
        mov ah, 2
        int 21h
        pop ax
        call decimal
.none:  say m_fps
        mov si, solo_lines
        jmp short .next
.online:
        mov si, report_lines
.next:  lodsw
        or ax, ax
        jz .positions
        cmp ax, 1
        je .newline
        mov dx, ax
        mov ah, 9
        int 21h
        lodsw
        mov bx, ax
        mov ax, [bx]
        call decimal
        jmp .next
.positions:
        say m_mycheck
        mov si, own_check
        call position
        say m_peercheck
        mov si, peer_check
        call position
.newline:
        say m_newline
        ret

position:
        mov cx, 3
.next:  mov ax, [si + 2]
        call hex
        mov ax, [si]
        call hex
        mov dl, ' '
        mov ah, 2
        int 21h
        add si, 4
        loop .next
        ret

hex:    push cx
        mov cx, 4
.next:  rol ax, 4
        push ax
        and al, 15
        cmp al, 10
        sbb al, 69h
        das
        mov dl, al
        mov ah, 2
        int 21h
        pop ax
        loop .next
        pop cx
        ret

decimal:
        push si
        mov bx, 10
        xor cx, cx
.div:   xor dx, dx
        div bx
        push dx
        inc cx
        or ax, ax
        jnz .div
.out:   pop dx
        add dl, '0'
        mov ah, 2
        int 21h
        loop .out
        pop si
        ret

m_title         db "Wing Commander over IPX", 13, 10, "$"
m_noipx         db "No IPX here. In DOSBox: ipx=true and IPXNET. In RetroArch: host or join a", 13, 10
                db "netplay game first.", 13, 10, "$"
m_nosocket      db "IPX would not open a socket.", 13, 10, "$"
m_waiting       db "Waiting for the other player (Esc: leave)...", 13, 10, "$"
m_host          db "Found: you are the host.", 13, 10, "$"
m_guest         db "Found: you are the guest.", 13, 10, "$"
m_cancel        db "Left.", 13, 10, "$"
m_noprogram     db "WCLAN.BIN would not start: it is made from your WC.EXE by the patcher.", 13, 10, "$"
m_program       db "WCLAN.BIN", 0
m_speedfile     db "SPEED.TXT", 0
m_speed         db "SPEED $"
m_fps           db " frames a second.  $"
m_frames        db "frames=$"
m_seconds       db " seconds=$"
m_clock         db " ticks=$"
m_ticks         db 13, 10, "ticks=$"
m_shots         db 13, 10, "shots=$"
m_hits          db 13, 10, "hits=$"
m_pframes       db 13, 10, "their_frames=$"
m_sent          db 13, 10, "sent=$"
m_received      db 13, 10, "received=$"
m_lost          db 13, 10, "lost=$"
m_late          db 13, 10, "late=$"
m_full          db 13, 10, "unsent=$"
m_puppets       db 13, 10, "puppet_frames=$"
m_thinks        db 13, 10, "thinks_held=$"
m_seat          db 13, 10, "seat=$"
m_mycheck       db 13, 10, "mine=$"
m_peercheck     db 13, 10, "theirs=$"
m_newline       db 13, 10, "$"

solo_lines      dw m_frames, own_state.frame, m_seconds, seconds, m_clock, ticks, 1
report_lines    dw m_frames, own_state.frame, m_ticks, ticks, m_shots, own_state.shots, m_hits, own_state.hits
                dw m_pframes, peer_state, m_sent, tx_count_n, m_received, rx_count_n
                dw m_lost, rx_lost, m_late, rx_late, m_full, tx_full, m_puppets, puppets, m_thinks, thinks
                dw m_seat, own_state.seat, 0

; Not in the file: zeroed at the start.
        absolute $
        alignb 2
bss_start:
ipx_entry:      resd 1
old_hook:       resd 1
old_tick:       resd 1
resume:         resd 1
back:           resw 1
game_ds:        resw 1
game_ss:        resw 1
game_sp:        resw 1
save_sp:        resw 1
my_addr:        resb 10                 ; network, node
peer_node:      resb 6
peer_check:     resd 3
own_check:      resd 3
own_state:                              ; PKT.frame and on
.frame:         resw 1
.status:        resw 1
.shots:         resw 1
.hits:          resw 1
.pos:           resd 3
.right:         resd 3
.up:            resd 3
.front:         resd 3
.vel:           resd 3
.seat:          resw 1
STATE_WORDS     equ ($ - own_state) / 2
peer_state:     resw STATE_WORDS
rx_next:        resw 1                  ; the slot to be filled next
test_frames:    resw 1
first_tick:     resw 1
first_second:   resw 1
seconds:        resw 1
ticks:          resw 1                  ; from the first frame to the last
tx_seq:         resw 1
rx_seq:         resw 1
tx_count_n:     resw 1
rx_count_n:     resw 1
rx_lost:        resw 1
rx_late:        resw 1
tx_full:        resw 1
quiet:          resw 1                  ; ticks since the other was heard
puppets:        resw 1                  ; frames the other's ship was put in its place
thinks:         resw 1                  ; calls of its AI sent back
guest:          resb 1
need_seat:      resb 1
puppet:         resb 1                  ; the other player flies ship OTHER now
have_peer:      resb 1
linked:         resb 1
peer_left:      resb 1
busy:           resb 1
testing:        resb 1
solo:           resb 1
end_flight:     resb 1
tick_count:     resb 1
exit_code:      resb 1
params:         resb 14
tail:           resb 130
        alignb 2
tx_slots:       resb SLOT * TX_COUNT
rx_slots:       resb SLOT * RX_COUNT
bss_end:
        alignb 2
                resb 512
hook_stack_top:
                resb 512
stack_top:
image_end:
