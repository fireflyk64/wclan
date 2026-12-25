; WCLAN.COM: two-player Wing Commander over IPX, the part that runs in DOS.
;
; It finds the other player, stays in memory and runs WCLAN.BIN: the player's own WC.EXE with the hooks of web/games.js
; written into it by the patcher (web/patcher.js).  A hook is three bytes, CD 61 nn: int 61h and the hook's number,
; in place of instructions this file then does itself.
;
;   WCLAN [/S] [/Tn] [WC.EXE's arguments]
;     /Kn   (test) from frame n the guest hits the first of the host's fighters every eighth frame
;     /S    alone, no IPX: the speed test.  Timed by the PC's battery clock as well: an emulator that cannot keep up
;           slows its timer with the game, but takes this clock from the machine it runs on.  Added to SPEED.TXT.
;     /Tn   leaves the flight by itself after n frames
;
;   nasm -f bin -o web/wclan.com dos/wclan.asm      (bin/build.sh)

        bits 16
        cpu 286
        org 100h

VERSION         equ 3
SOCKET          equ 5743h               ; "WC", in network order as stored below
HOOK_INT        equ 61h

; The hooks' numbers, as in web/games.js.
HOOK_FRAME      equ 1                   ; seg001:20E7, once a frame after the keys: cmp ax,-1 (-1: leave the game)
HOOK_FIRE       equ 2                   ; ovr143:2978, fireGunFromShip: push bp / mov bp,sp
HOOK_DAMAGE     equ 3                   ; ovr143:0A99, do_damage: push bp / mov bp,sp
HOOK_THINK      equ 4                   ; ovr163:13CF, the fighters' AI(ship), once a frame: not for the other player's
HOOK_FLIGHT     equ 5                   ; seg001:2049, the flight loop's entry: a flight begins
HOOK_CAPITAL    equ 6                   ; ovr163:160E, the capital ships' AI(ship)
HOOK_DESTROY    equ 7                   ; ovr143:1F15, delayedDespawn(by, ship): a ship is destroyed (or its pilot escapes)
SEG001          equ 03BEh               ; paragraphs from the program's start: the flight loop's segment,
STUB143         equ 1135h               ; and overlay 143's stub, through which its functions are called:
FN_FIRE         equ 012Eh               ;   fireGunFromShip(ship, gun)
FN_DAMAGE       equ 0084h               ;   do_damage(by, ship, how much, vector*)
FN_DESTROY      equ 008Eh               ;   delayedDespawn(by, ship)

; WC.EXE's data segment.
DS_CAMPAIGN     equ 0C255h              ; the mission, and after it the series: a byte each
DS_STATUS       equ 00AEh               ; 0 = flying
DS_POSITION     equ 0A9C2h              ; three longs a ship; ship 0 is the player's own
DS_RIGHT        equ 0AEB6h              ; a ship's heading, three vectors of three longs
DS_UP           equ 0B1B6h
DS_FRONT        equ 0B4B6h
DS_VELOCITY     equ 0CAE2h
DS_TYPE         equ 0BD1Ah              ; a word a ship: what is in the slot
TYPE_SHIP       equ 0Ch
TYPE_CAPITAL    equ 0Dh
DS_MISSION      equ 0C974h              ; a word a ship: which of the mission's ships it is, the same on both machines
DS_PARENT       equ 0C30Eh              ; a byte a slot: whose bolt, whose missile (FF: nobody's)
DS_LOCK         equ 0C284h              ; a byte a ship: what its missile will chase (FF: nothing)
FIRST_NPC       equ 2                   ; the mission's other ships
LAST_NPC        equ 9
TEMP_FIRST      equ 10                  ; bolts, explosions...
TEMP_LAST       equ 3Ch
OTHER           equ 1                   ; the other player's ship: the wingman's, the first the mission makes
QUIET_TICKS     equ 36                  ; two seconds unheard: the wingman's ship is the game's again

CHECK_FRAME     equ 200                 ; the frame whose position both machines report
RX_COUNT        equ 16
TX_COUNT        equ 8
BODY            equ 258                 ; of a packet, after our header: the largest kind's
KILLS           equ 24                  ; ships destroyed in a flight that the host tells of
SHIP_REC        equ 64                  ; a ship told: its slot, type, mission ship (a word), five vectors
SHIP_IN         equ SHIP_REC + 2        ;   and, kept: frames it is still good for
FRESH           equ 20
DRIVEN          equ 10                  ; frames a ship stays the host's after it was placed
PENDING         equ 300                 ; frames a ship has to be gone in, once delayedDespawn was called for it
EV_SIZE         equ 18                  ; an event: kind, two words, twelve bytes
EV_RING         equ 32
EV_SEND         equ 12                  ; in a packet
E_FIRE          equ 1                   ; who, gun; its missile's target
E_DAMAGE        equ 2                   ; whom, how much; the vector
E_KILL          equ 3                   ; (never sent: the guest's own, from the host's list) ship, by
ID_MINE         equ 0FFFFh              ; a ship on the wire: the sender's own,
ID_YOURS        equ 0FFFEh              ;   the receiver's own,
ID_NONE         equ 0FFFDh              ;   none; else the mission ship

T_HELLO         equ 0
T_STATE         equ 1
T_BYE           equ 2
T_SHIPS         equ 3                   ; the host's: a count, a spare byte, four ships
T_EVENTS        equ 4                   ; the first one's number, a count, the events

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
.body:          resb BODY               ; T_HELLO, T_STATE, T_BYE: the sender's state (own_state)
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
.test:  mov di, test_hit
        cmp al, 'K'
        je .number
        cmp al, 'T'
        jne .copy
        mov byte [testing], 1
        mov di, test_frames
.number:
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
        mov [di], bx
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
        mov word [body_src], own_state
        mov word [body_words], STATE_WORDS
send_body:                              ; (AL, and [body_src], [body_words]: what follows the header)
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
        mov si, [body_src]
        mov cx, [body_words]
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
        cmp byte [bx + PKT.kind], T_SHIPS
        je ships_in
        cmp byte [bx + PKT.kind], T_EVENTS
        je events_in
        lea si, [bx + PKT.body]
        mov di, peer_state
        mov cx, STATE_WORDS
        rep movsw
        cmp byte [bx + PKT.kind], T_BYE
        jne .check
        mov byte [peer_left], 1
.check: cmp word [bx + PKT.body], CHECK_FRAME
        jne .no
        lea si, [bx + PKT.body + (own_state.pos - own_state)]
        mov di, peer_check
        mov cx, 6
        rep movsw
.no:    ret
.late:  inc word [rx_late]              ; out of order: counted lost when it was passed
        dec word [rx_lost]
        ret

; A flight's first frames.  The two games begin the mission in the same place: the guest takes the wingman's, and
; says so (seat), since a ship shown before that would be inside the host's own.
seat:   mov byte [idle], 0
        push es
        mov es, [game_ds]
        mov si, DS_POSITION             ; moved further than a ship flies in a frame: the autopilot has put the two
        mov di, last_pos                ; games' players in the same place again
        mov cx, 3
.axis:  mov ax, [es:si]
        mov dx, [es:si + 2]
        sub ax, [di]
        sbb dx, [di + 2]
        mov bx, ax
        sar bx, 15
        cmp bx, dx
        je .near
        mov byte [need_seat], 1
.near:  add si, 4
        add di, 4
        loop .axis
        call .place
        mov si, DS_POSITION
        mov di, last_pos
        mov cx, 6
.keep:  mov ax, [es:si]
        mov [di], ax
        add si, 2
        add di, 2
        loop .keep
        pop es
        ret
.place: cmp byte [need_seat], 0
        je .in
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
        inc word [reseats]
.done:  mov byte [need_seat], 0
.in:    mov word [own_state.seat], 1    ; (each frame: the timer takes it away when the frames stop)
.wait:  ret

; The game moves its ships by the frame, not by the clock: of two machines the one with more frames a second flies
; faster.  So the one that is ahead, counted from when the two began to fly together, waits for the other: three
; frames at most ahead, a fifth of a second at most waited (then the count begins again: the other is held up).
pace:   cmp byte [puppet], 0
        jne .on
        mov byte [paced], 0
        ret
.on:    cmp byte [paced], 0
        je .begin
        push es
        push 40h
        pop es
        mov bx, [es:6Ch]
        sti                             ; (the clock must tick; our own tick does nothing while busy)
.wait:  mov ax, [own_state.frame]
        sub ax, [pace_mine]
        mov dx, [peer_state]
        sub dx, [pace_theirs]
        sub ax, dx
        cmp ax, 3
        jle .go
        mov ax, [es:6Ch]
        sub ax, bx
        cmp ax, 4
        jae .late
        push bx
        push es
        push cs
        pop es
        call receive
        pop es
        pop bx
        jmp .wait
.late:  cli
        pop es
        inc word [pace_late]
.begin: mov byte [paced], 1
        mov ax, [own_state.frame]
        mov [pace_mine], ax
        mov ax, [peer_state]
        mov [pace_theirs], ax
        ret
.go:    cli
        pop es
        ret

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
        cmp word [own_state.seat], 1
        jne .out
        mov ax, [peer_state + (own_state.mission - own_state)]
        cmp ax, [own_state.mission]
        jne .out                        ; another mission: each flies its own
        mov ax, [peer_state + (own_state.status - own_state)]
        or ax, ax
        jz .flies
        cmp ax, 4                       ; killed, or ejected (2): their ship is no wingman's to fly on
        je .dead
        cmp ax, 2
        jne .out
.dead:  cmp byte [kill_wait + OTHER], 0
        jne .out
        push es
        mov es, [game_ds]
        cmp word [es:DS_TYPE + 2 * OTHER], TYPE_SHIP
        pop es
        jne .out
        mov byte [kill_wait + OTHER], 250
        mov ax, OTHER
        mov dx, ax
        mov cl, E_KILL
        jmp local_event
.flies:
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
fn_fire         dw FN_FIRE, 0
fn_damage       dw FN_DAMAGE, 0
fn_destroy      dw FN_DESTROY, 0

; --- the mission's other ships ----------------------------------------------------------------------------------
; The host's game flies them.  The guest's has the same ships, made by the same mission: it is told where each is
; every frame, runs no AI for those, and has them fire and die as the host says.  A ship is named by which of the
; mission's ships it is, not by its slot: missiles take slots too, and not the same ones on both machines.

; A frame's part (DS = ES = CS), while the other player flies.
npcs:   cmp byte [puppet], 0
        je .age
        push es
        mov es, [game_ds]
        cmp byte [guest], 0
        jne .guest
        call host_kills
        pop es
        call host_ships
        jmp short .age
.guest: call guest_ships
        call guest_kills
        call test_hits
        pop es
.age:   mov bx, driven                  ; (and kill_wait after it)
        mov cx, 20
.byte:  cmp byte [bx], 0
        je .next
        dec byte [bx]
.next:  inc bx
        loop .byte
        mov bx, ships_table + SHIP_REC
        mov cx, LAST_NPC - FIRST_NPC + 1
.ship:  cmp word [bx], 0
        je .aged
        dec word [bx]
.aged:  add bx, SHIP_IN
        loop .ship
        ret

; (test, /Kn) From frame n the guest hits the first of the host's ships every eighth frame, as its guns would.
test_hits:
        mov ax, [test_hit]
        or ax, ax
        jz .out
        cmp [own_state.frame], ax
        jb .out
        test byte [own_state.frame], 7
        jnz .out
        mov bx, FIRST_NPC
.next:  cmp byte [driven + bx], 0
        je .no
        mov si, bx
        shl si, 1
        cmp word [es:DS_TYPE + si], TYPE_SHIP   ; (a fighter: the carrier's end is the mission's)
        je .hit
.no:    inc bx
        cmp bx, LAST_NPC
        jbe .next
.out:   ret
.hit:   shl bx, 1
        mov ax, [es:DS_MISSION + bx]
        mov dx, 300
        mov si, DS_FRONT
        mov cl, E_DAMAGE
        jmp add_event

; The host: its ships, four to a packet; four slots with no ship in them are not sent.
host_ships:
        mov dl, FIRST_NPC
.packet:
        push ds
        mov ds, [game_ds]
        mov di, shipbuf
        mov ax, 4
        stosw
        xor dh, dh
        mov cx, 4
.ship:  mov bl, dl
        xor bh, bh
        shl bx, 1
        mov al, dl
        mov ah, [bx + DS_TYPE]
        stosw
        cmp ah, TYPE_SHIP
        je .live
        cmp ah, TYPE_CAPITAL
        jne .none
.live:  inc dh
.none:  mov ax, [bx + DS_MISSION]
        stosw
        mov ax, bx                      ; 12 bytes a ship in each of the vectors' arrays
        shl ax, 1
        add ax, bx
        shl ax, 1
        push cx
        mov bx, vectors
.vector:
        mov si, [cs:bx]
        add si, ax
        mov cx, 6
        rep movsw
        add bx, 2
        cmp bx, vectors_end
        jb .vector
        pop cx
        inc dl
        loop .ship
        pop ds
        or dh, dh
        jz .empty
        push dx
        mov word [body_src], shipbuf
        mov word [body_words], (2 + 4 * SHIP_REC) / 2
        mov al, T_SHIPS
        call send_body
        pop dx
.empty: cmp dl, LAST_NPC
        jbe .packet
        ret

; The host (ES: the game's data): a ship delayedDespawn was called for and that is no more was destroyed.
host_kills:
        mov bx, FIRST_NPC
.next:  mov si, bx
        shl si, 1
        mov ax, [pend_m + si]
        or ax, ax
        jz .skip
        dec ax
        mov dl, [es:DS_TYPE + si]
        cmp dl, TYPE_SHIP
        je .there
        cmp dl, TYPE_CAPITAL
        jne .killed
.there: cmp ax, [es:DS_MISSION + si]
        jne .killed
        dec word [pend_ttl + si]
        jnz .skip
        jmp short .clear
.killed:
        mov di, [own_state.nkills]
        cmp di, KILLS
        jae .clear
        shl di, 1
        mov [own_state.kills + di], al
        mov dl, [pend_k + bx]
        mov [own_state.kills + di + 1], dl
        inc word [own_state.nkills]
.clear: mov word [pend_m + si], 0
.skip:  inc bx
        cmp bx, LAST_NPC
        jbe .next
        ret

; The guest (ES: the game's data): each ship the host told of lately, into the slot that holds that mission ship here.
guest_ships:
        mov si, ships_table
        mov cx, LAST_NPC - FIRST_NPC + 1
.next:  push cx
        push si
        cmp word [si + SHIP_REC], 0
        je .skip
        mov al, [si + 1]
        cmp al, TYPE_SHIP
        je .find
        cmp al, TYPE_CAPITAL
        jne .skip
.find:  mov ax, [si + 2]
        call local_slot
        jc .skip
        mov byte [driven + bx], DRIVEN
        inc word [driven_n]
        mov ax, bx
        shl ax, 2
        mov dx, ax
        shl ax, 1
        add ax, dx
        add si, 4
        mov bx, vectors
.vector:
        mov di, [bx]
        add di, ax
        mov cx, 6
        rep movsw
        add bx, 2
        cmp bx, vectors_end
        jb .vector
.skip:  pop si
        pop cx
        add si, SHIP_IN
        loop .next
        ret

; AX: a mission ship -> BX: the slot it is in (ES: the game's data); carry: in none.
local_slot:
        mov bx, FIRST_NPC
.next:  push bx
        shl bx, 1
        mov dl, [es:DS_TYPE + bx]
        cmp dl, TYPE_SHIP
        je .ship
        cmp dl, TYPE_CAPITAL
        jne .no
.ship:  cmp ax, [es:DS_MISSION + bx]
        jne .no
        pop bx
        clc
        ret
.no:    pop bx
        inc bx
        cmp bx, LAST_NPC
        jbe .next
        stc
        ret

; The guest (ES: the game's data): a ship here that the host's list has as destroyed is to be destroyed, whenever it
; is found: also one that this game makes after the host's was shot down.
guest_kills:
        mov bx, FIRST_NPC
.next:  mov si, bx
        shl si, 1
        mov al, [es:DS_TYPE + si]
        cmp al, TYPE_SHIP
        je .ship
        cmp al, TYPE_CAPITAL
        jne .skip
.ship:  cmp byte [kill_wait + bx], 0
        jne .skip
        mov al, [es:DS_MISSION + si]
        mov cx, [peer_state + (own_state.nkills - own_state)]
        jcxz .skip
        cmp cx, KILLS
        ja .skip
        mov di, peer_state + (own_state.kills - own_state)
.look:  cmp al, [di]
        je .found
        add di, 2
        loop .look
        jmp short .skip
.found: mov dl, [di + 1]
        mov ax, OTHER                   ; by the host's own ship,
        or dl, dl
        jz .queue
        xor ax, ax                      ;   by ours,
        cmp dl, 1
        je .queue
        mov ax, bx                      ;   by something else
.queue: mov byte [kill_wait + bx], 250
        push bx
        mov dx, ax
        mov ax, bx
        mov cl, E_KILL
        call local_event
        pop bx
.skip:  inc bx
        cmp bx, LAST_NPC
        jbe .next
        ret

; CL: a kind, AX, DX: its two words -> the queue that the game's side runs.
local_event:
        push bx
        push ax
        mov al, [call_tail]
        mov bl, al
        inc al
        and al, EV_RING - 1
        cmp al, [call_head]
        pop ax
        je .full
        push ax
        mov al, bl
        mov ah, EV_SIZE
        mul ah
        mov bx, ax
        pop ax
        mov [calls + bx], cl
        mov byte [calls + bx + 1], 0
        mov [calls + bx + 2], ax
        mov [calls + bx + 4], dx
        mov al, [call_tail]
        inc al
        and al, EV_RING - 1
        mov [call_tail], al
.full:  pop bx
        ret

; A packet of ships (BX), the guest's: kept, and placed in the frames (a tick is no time to move the game's ships).
ships_in:
        cmp byte [guest], 0
        je .out
        lea si, [bx + PKT.body]
        lodsw
        mov cl, al
        xor ch, ch
        jcxz .out
        cmp cx, 4
        ja .out
.next:  mov al, [si]
        sub al, FIRST_NPC
        cmp al, LAST_NPC - FIRST_NPC
        ja .skip
        mov ah, SHIP_IN
        mul ah
        mov di, ax
        add di, ships_table
        push cx
        push si
        mov cx, SHIP_REC / 2
        rep movsw
        mov word [di], FRESH
        pop si
        pop cx
.skip:  add si, SHIP_REC
        loop .next
.out:   ret

; --- events: shots, hits --------------------------------------------------------------------------------------------
; Numbered, kept until the other has them (its state says how many it took), sent again each frame until then, and
; taken in order: none is lost, none comes twice.

; A packet of events (BX): the next ones we wait for go to the queue the game's side runs.
events_in:
        lea si, [bx + PKT.body]
        lodsw
        mov dx, ax
        lodsw
        mov cx, ax
        jcxz .out
        cmp cx, EV_SEND
        ja .out
.next:  cmp dx, [own_state.ack]
        jne .skip
        mov al, [call_tail]
        inc al
        and al, EV_RING - 1
        cmp al, [call_head]
        je .out                         ; no room: it comes again
        push cx
        push si
        mov al, [call_tail]
        mov ah, EV_SIZE
        mul ah
        mov di, ax
        add di, calls
        mov cx, EV_SIZE / 2
        rep movsw
        pop si
        pop cx
        mov al, [call_tail]
        inc al
        and al, EV_RING - 1
        mov [call_tail], al
        inc word [own_state.ack]
.skip:  add si, EV_SIZE
        inc dx
        loop .next
.out:   ret

; A frame's part: the events the other has not got yet.
send_events:
        mov ax, [ev_head]
        mov dx, [peer_state + (own_state.ack - own_state)]
        sub ax, dx
        jz .out
        cmp ax, EV_RING
        ja .out
        cmp ax, EV_SEND
        jbe .count
        mov ax, EV_SEND
.count: mov di, evbuf
        mov cx, ax
        xchg ax, dx
        stosw
        mov ax, dx
        stosw
.next:  push cx
        mov ax, [evbuf]
        add ax, dx
        sub ax, cx
        and ax, EV_RING - 1
        mov ah, EV_SIZE
        mul ah
        mov si, ax
        add si, ev_out
        mov cx, EV_SIZE / 2
        rep movsw
        pop cx
        loop .next
        mov word [body_src], evbuf
        mov word [body_words], (4 + EV_SEND * EV_SIZE) / 2
        mov al, T_EVENTS
        jmp send_body
.out:   ret

; CL: a kind, AX, DX: its two words, BX: the first of its twelve bytes' words, or (E_DAMAGE) ES:SI: a vector for them.
; DS = CS.
add_event:
        push di
        push ax
        mov ax, [ev_head]
        sub ax, [peer_state + (own_state.ack - own_state)]
        cmp ax, EV_RING
        pop ax
        jae .full
        push ax
        mov ax, [ev_head]
        and ax, EV_RING - 1
        mov ah, EV_SIZE
        mul ah
        mov di, ax
        add di, ev_out
        pop ax
        mov [di], cl
        mov byte [di + 1], 0
        mov [di + 2], ax
        mov [di + 4], dx
        mov [di + 6], bx
        cmp cl, E_DAMAGE
        jne .done
        push cx
        push si
        add di, 6
        mov cx, 6
.vec:   mov ax, [es:si]
        mov [di], ax
        add si, 2
        add di, 2
        loop .vec
        pop si
        pop cx
.done:  inc word [ev_head]
        pop di
        ret
.full:  inc word [ev_dropped]
        pop di
        ret

; --- in the game: its functions' entries --------------------------------------------------------------------------
; AL: the hook, BP: on_hook's frame (the function's arguments from [bp + 12]).  Carry: the function is not to run.
; AX, SI and DS are on_hook's to restore; the rest is kept here.
decide: push es
        push bx
        push cx
        push dx
        push di
        push ss
        pop es                          ; the game's data: its stack is in it
        push cs
        pop ds
        mov word [skip_ax], 0
        mov bx, [bp + 12]
        cmp al, HOOK_FLIGHT
        je .flight
        cmp al, HOOK_THINK
        je .think
        cmp al, HOOK_CAPITAL
        je .think
        cmp al, HOOK_FIRE
        je .fire
        cmp al, HOOK_DAMAGE
        je .damage
        cmp al, HOOK_DESTROY
        je .destroy
.run:   clc
.out:   pop di
        pop dx
        pop cx
        pop bx
        pop es
        ret
.no:    stc
        jmp .out

.flight:
        mov byte [need_seat], 1
        mov word [own_state.seat], 0
        cmp byte [in_flight], 0
        jne .run
        mov byte [in_flight], 1         ; a new flight: nothing destroyed yet, no ship the host's yet
        mov word [own_state.nkills], 0
        push cs
        pop es
        xor ax, ax
        mov di, pend_m
        mov cx, 10
        rep stosw
        mov di, driven
        mov cx, 10
        rep stosw
        jmp .run

; The AI of a ship somebody else flies: the other player's, and on the guest the host's ships.
.think: cmp byte [puppet], 0
        je .run
        cmp bx, OTHER
        je .held
        cmp byte [guest], 0
        je .run
        cmp bx, LAST_NPC
        ja .run
        cmp byte [driven + bx], 0
        je .run
.held:  inc word [thinks]
        jmp .no

; fireGunFromShip(ship, gun).  Our own shots, and on the host its ships', are told; the other player's ship and the
; host's ships on the guest fire only when told (replaying).
.fire:  inc word [own_state.shots]
        cmp byte [replaying], 0
        jne .run
        cmp byte [puppet], 0
        je .run
        mov word [skip_ax], 0FFFFh      ; (no bolt)
        cmp bx, OTHER
        je .no
        cmp bx, LAST_NPC
        ja .run
        or bx, bx
        jz .tell
        cmp byte [guest], 0
        je .tell
        cmp byte [driven + bx], 0
        jne .no
        jmp .run
.tell:  mov ax, ID_MINE
        or bx, bx
        jz .who
        mov di, bx
        shl di, 1
        mov ax, [es:DS_MISSION + di]
.who:   mov dx, [bp + 14]
        mov bl, [es:DS_LOCK + bx]
        call target_id
        mov cl, E_FIRE
        call add_event
        jmp .run

; do_damage(by, ship, how much, vector*).  What hits a player's ship is that player's game's to say; what the guest
; hits of the host's ships is told to the host, and happens there.
.damage:
        inc word [own_state.hits]
        cmp byte [replaying], 0
        jne .run
        cmp byte [puppet], 0
        je .run
        mov di, [bp + 14]
        cmp di, OTHER
        je .no
        call top
        cmp bx, OTHER                   ; the other player's bolts as shown here do nothing: theirs tell what they hit,
        je .no                          ;   and they do not hit us
        cmp byte [guest], 0
        jne .ours
        jmp .run
.ours:  or di, di
        jz .run
        cmp di, LAST_NPC
        ja .run
        cmp byte [driven + di], 0
        je .run                         ; a ship the host does not fly: this game's own
        or bx, bx
        jnz .no
        shl di, 1
        mov ax, [es:DS_MISSION + di]
        mov dx, [bp + 16]
        mov si, [bp + 18]
        mov cl, E_DAMAGE
        call add_event
        jmp .no

; delayedDespawn(by, ship), the host's: remembered, the frames see whether the ship goes (host_kills).
.destroy:                               ; (also inside a hit of the guest's that is done here for it)
        cmp byte [puppet], 0
        je .run
        cmp byte [guest], 0
        jne .run
        mov di, [bp + 14]
        cmp di, FIRST_NPC
        jb .run
        cmp di, LAST_NPC
        ja .run
        call top
        mov al, 2
        cmp bx, OTHER
        ja .by
        mov al, bl
.by:    mov [pend_k + di], al
        shl di, 1
        mov ax, [es:DS_MISSION + di]
        inc ax
        mov [pend_m + di], ax
        mov word [pend_ttl + di], PENDING
        jmp .run

; BX: a slot -> the ship it belongs to (a bolt's, a missile's), ES: the game's data.
top:    mov cx, 10
.up:    cmp bx, 40h
        jae .out
        mov al, [es:DS_PARENT + bx]
        cmp al, 0FFh
        je .out
        cmp al, bl
        je .out
        mov bl, al
        xor bh, bh
        loop .up
.out:   ret

; BL: a slot (FF: none) -> BX: as it goes on the wire, ES: the game's data.
target_id:
        xor bh, bh
        or bl, bl
        jz .mine
        cmp bl, OTHER
        je .yours
        cmp bl, LAST_NPC
        ja .none
        shl bx, 1
        mov bx, [es:DS_MISSION + bx]
        ret
.mine:  mov bx, ID_MINE
        ret
.yours: mov bx, ID_YOURS
        ret
.none:  mov bx, ID_NONE
        ret

; --- in the game: what the other said, done with the game's own functions ------------------------------------------
; After a frame's exchange, on the game's stack.
run_calls:
        pusha
        push ds
        push es
        push ss
        pop ds
        push ss
        pop es
        sti
.next:  mov al, [cs:call_head]
        cmp al, [cs:call_tail]
        je .out
        mov ah, EV_SIZE
        mul ah
        mov si, ax
        add si, calls
        mov byte [cs:replaying], 1
        mov al, [cs:si]
        cmp al, E_FIRE
        je .fire
        cmp al, E_DAMAGE
        je .damage
        cmp al, E_KILL
        je .kill
.done:  mov byte [cs:replaying], 0
        mov al, [cs:call_head]
        inc al
        and al, EV_RING - 1
        mov [cs:call_head], al
        jmp .next
.out:   pop es
        pop ds
        popa
        ret

.fire:  mov ax, [cs:si + 2]
        call slot_of
        jc .done
        or bx, bx
        jz .done
        call room
        jc .done
        push bx
        mov ax, [cs:si + 6]
        call slot_of
        mov al, bl
        jnc .locked
        mov al, 0FFh
.locked:
        pop bx
        mov [DS_LOCK + bx], al
        inc word [cs:ran_fire]
        push word [cs:si + 4]
        push bx
        call far [cs:fn_fire]
        add sp, 4
        jmp .done

.damage:
        cmp byte [cs:guest], 0
        jne .done
        mov ax, [cs:si + 2]
        call slot_of
        jc .done
        cmp bx, FIRST_NPC
        jb .done
        inc word [cs:ran_damage]
        sub sp, 12
        mov di, sp
        push si
        add si, 6
        mov cx, 6
.vec:   mov ax, [cs:si]
        mov [di], ax
        add si, 2
        add di, 2
        loop .vec
        pop si
        mov ax, sp
        push ax
        push word [cs:si + 4]
        push bx
        mov ax, OTHER
        push ax
        call far [cs:fn_damage]
        add sp, 8 + 12
        jmp .done

.kill:  mov bx, [cs:si + 2]
        mov cx, 8                       ; a named pilot's ship goes by a roll of the dice: until it does
.again: push cx
        push bx
        mov di, bx
        shl di, 1
        mov al, [DS_TYPE + di]
        cmp al, TYPE_SHIP
        je .roll
        cmp al, TYPE_CAPITAL
        jne .gone
.roll:  push si
        push bx
        push word [cs:si + 4]
        call far [cs:fn_destroy]
        add sp, 4
        pop si
        pop bx
        pop cx
        or ax, ax
        jnz .killed
        loop .again
        jmp .done
.gone:  pop bx
        pop cx
.killed:
        inc word [cs:ran_kill]
        jmp .done

; AX: a ship off the wire -> BX: its slot here (DS: the game's data); carry: it is not here.
slot_of:
        cmp ax, ID_MINE
        je .other
        cmp ax, ID_YOURS
        je .self
        cmp ax, ID_NONE
        je .none
        mov bx, FIRST_NPC
.next:  mov di, bx
        shl di, 1
        mov dl, [DS_TYPE + di]
        cmp dl, TYPE_SHIP
        je .ship
        cmp dl, TYPE_CAPITAL
        jne .no
.ship:  cmp ax, [DS_MISSION + di]
        je .found
.no:    inc bx
        cmp bx, LAST_NPC
        jbe .next
.none:  stc
        ret
.other: mov bx, OTHER
        cmp word [DS_TYPE + 2 * OTHER], TYPE_SHIP
        jne .none
.found: clc
        ret
.self:  xor bx, bx
        clc
        ret

; Carry: fewer than five slots free for bolts (DS: the game's data).
room:   push bx
        mov bx, 2 * TEMP_FIRST
        xor cx, cx
.next:  cmp word [DS_TYPE + bx], 0
        jne .used
        inc cx
.used:  add bx, 2
        cmp bx, 2 * TEMP_LAST
        jbe .next
        pop bx
        cmp cx, 5
        ret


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
        cmp byte [idle], QUIET_TICKS    ; no frames for two seconds (a scene, the rooms): not in the seat
        jae .away
        inc byte [idle]
        jmp short .heard
.away:  mov word [own_state.seat], 0
.heard: call receive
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
        call decide                     ; carry: back to the caller, the function not run, AX = [skip_ax]
        jc .skip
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
.skip:  pop ax
        pop si
        pop ds
        pop bp
        add sp, 4
        popf
        mov ax, [cs:skip_ax]
        retf
.frame: mov ax, [bp + 4]
        mov [cs:hook_cs], ax
        pop ax
        pop si
        pop ds
        mov byte [cs:busy], 1
        call enter_ours
        call frame
        call leave_ours
        mov byte [cs:busy], 0
        call run_calls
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
frame:  mov ax, [hook_cs]                ; where the program is: its functions
        sub ax, SEG001
        add ax, STUB143
        mov [fn_fire + 2], ax
        mov [fn_damage + 2], ax
        mov [fn_destroy + 2], ax
        push es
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
        mov ax, [DS_CAMPAIGN]
        mov [es:own_state.mission], ax
        mov ax, [DS_STATUS]
        mov [es:own_state.status], ax
        or ax, ax
        jz .flying
        mov byte [es:in_flight], 0
.flying:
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
        call pace
        call npcs
        mov al, T_STATE
        call send
        call send_events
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
        say m_mynow
        mov si, own_state.pos
        call position
        say m_peernow
        mov si, peer_state + (own_state.pos - own_state)
        call position
        say m_reseats
        mov ax, [reseats]
        call decimal
        say m_gaveup
        mov ax, [pace_late]
        call decimal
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
m_placed        db 13, 10, "ships_placed=$"
m_told         db 13, 10, "events_told=$"
m_taken        db 13, 10, "events_taken=$"
m_dropped      db 13, 10, "events_dropped=$"
m_rfire        db 13, 10, "fire_replayed=$"
m_rdamage      db 13, 10, "damage_replayed=$"
m_rkill        db 13, 10, "kills_replayed=$"
m_kills        db 13, 10, "kills_told=$"
m_mycheck       db 13, 10, "mine=$"
m_peercheck     db 13, 10, "theirs=$"
m_mynow         db 13, 10, "now=$"
m_peernow       db 13, 10, "their_now=$"
m_reseats       db 13, 10, "seated=$"
m_gaveup        db 13, 10, "pace_gave_up=$"
m_newline       db 13, 10, "$"

solo_lines      dw m_frames, own_state.frame, m_seconds, seconds, m_clock, ticks, 1
report_lines    dw m_frames, own_state.frame, m_ticks, ticks, m_shots, own_state.shots, m_hits, own_state.hits
                dw m_pframes, peer_state, m_sent, tx_count_n, m_received, rx_count_n
                dw m_lost, rx_lost, m_late, rx_late, m_full, tx_full, m_puppets, puppets, m_thinks, thinks
                dw m_seat, own_state.seat, m_placed, driven_n, m_told, ev_head, m_taken, own_state.ack
                dw m_dropped, ev_dropped, m_rfire, ran_fire, m_rdamage, ran_damage, m_rkill, ran_kill
                dw m_kills, own_state.nkills, 0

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
.mission:       resw 1
.ack:           resw 1                  ; events of the other's taken so far
.nkills:        resw 1                  ; the host's: ships destroyed this flight,
.kills:         resb 2 * KILLS          ;   the mission ship and who did it (0 host, 1 guest, 2 another)
STATE_WORDS     equ ($ - own_state) / 2
peer_state:     resw STATE_WORDS
rx_next:        resw 1                  ; the slot to be filled next
test_frames:    resw 1
test_hit:       resw 1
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
hook_cs:        resw 1                  ; the flight loop's segment
body_src:       resw 1
body_words:     resw 1
skip_ax:        resw 1
ev_head:        resw 1                  ; events told so far
ev_dropped:     resw 1
ran_fire:       resw 1
ran_damage:     resw 1
ran_kill:       resw 1
driven_n:       resw 1
pace_mine:      resw 1                  ; our frame and theirs when the two began to fly together
pace_theirs:    resw 1
pace_late:      resw 1
paced:          resb 1
                resb 1
reseats:        resw 1                  ; times the guest took the wingman's place
pend_m:         resw 10                 ; a ship: the mission ship + 1 that delayedDespawn was called for,
pend_ttl:       resw 10                 ;   frames left to see it go,
pend_k:         resb 10                 ;   who did it
driven:         resb 10                 ; a ship: frames it is still the host's
kill_wait:      resb 10                 ;   frames until it may be destroyed again
call_head:      resb 1
call_tail:      resb 1
replaying:      resb 1                  ; the game's functions run for what the other said
in_flight:      resb 1
last_pos:       resd 3                  ; our ship, a frame ago
idle:           resb 1                  ; ticks since the last frame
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
shipbuf:        resb 2 + 4 * SHIP_REC
evbuf:          resb 4 + EV_SEND * EV_SIZE
ships_table:    resb SHIP_IN * (LAST_NPC - FIRST_NPC + 1)
ev_out:         resb EV_RING * EV_SIZE
calls:          resb EV_RING * EV_SIZE
tx_slots:       resb SLOT * TX_COUNT
rx_slots:       resb SLOT * RX_COUNT
bss_end:
        alignb 2
                resb 512
hook_stack_top:
                resb 512
stack_top:
image_end:
