; =====================================================================
;  sp_snoop.asm  -  snoop the tune's writes to the SID
;  (since 0.2.19, replaces fpatch)
;
;  The SID only reads back voice 3.  So that silence detection and the
;  visualization also know voices 1 and 2, snscan scans the tune after
;  loading for SID write instructions:
;    STA/STX/STY $D418         -> redirected to d418s (fade-out; only
;                                 with FADE_OUT and not for tunes with
;                                 their own IRQ)
;    STA/STX/STY $D404-$D406,  -> JSR to a small stub that writes the
;                $D40B-$D40D      register and stores a copy in SH
;    STA $D400-$D40D,X or ,Y      (option SID_SNOOP)
;  A stub is 7 bytes:  <op> <register>  <op> <SH+register>  RTS.
;  Identical instructions share a stub, at most SNMAX.
;  Stubs live in part D (always RAM, even if the tune changes $01) and
;  are rebuilt on every load.  Since 0.2.22 the copy SH lives in RAM
;  under the KERNAL (writes always reach RAM there), followed by SHZONE
;  bytes of slack: many tunes clear the SID with a large index
;  (SID-Wizard: LDY #$68 / STA $D400,Y / DEY / BPL, others up to $D4FF);
;  up to 0.2.21 this overwrote the stubs (crash to BASIC).  Any index
;  now lands in the slack only.  vsim reads the copy with the KERNAL
;  banked out.  JSR and RTS keep the flags; each write costs 12 cycles
;  and 2 bytes of stack.
;  Limits: tunes that unpack themselves in init, writes via (zp),Y and
;  self-modifying code are not detected; then only voice 3 is known.
;  If the 3 bytes happen to appear in data or inside another operand,
;  they are patched as well (as with $D418): then set SID_SNOOP = 0.
;
;  Once per frame vsim derives an envelope for voices 1 and 2 from the
;  gate bit and ADSR in the copy (elev, 0-255, linear approximation).
;
;  snscan runs once after loading.  It is overlay 0 under the KERNAL
;  (part O) and is swapped into the visualization window like playlist
;  save/load (so the window needs at least OVNEED bytes: the largest
;  overlay, currently 536 with PL_FILES, 296 without).  Overlay calls
;  and swapping live here since 0.2.19 (before: sp_plfile.asm).
; =====================================================================

SNMAX   = 10                    ; stubs
SHN     = 14                    ; copy of registers $D400-$D40D
SH      = OVBASE - SHZONE       ; in RAM under the KERNAL since 0.2.22,
                                ; right below the overlays, with room
                                ; for any index (up to $D40D+$FF)

; ---------------------------------------------------------------------
;  Resident (part A)
; ---------------------------------------------------------------------
; after loading: scan and patch the tune
OVL     = vz_win                ; visualization window (viz_*.asm)
OVLMAX  = vz_winend - vz_win
; minimum window size: the largest overlay rounded up to 8 bytes
; (a visualization with little code pads up to OVNEED)
OVN0    = (ovp_end - ovp_src + 7) / 8 * 8
        .if PL_FILES
OVN1    = (ovs_end - ovs_src + 7) / 8 * 8
OVN2    = (ovl_end - ovl_src + 7) / 8 * 8
OVN12   = OVN1 > OVN2 ? OVN1 : OVN2
OVNEED  = OVN0 > OVN12 ? OVN0 : OVN12
        .else
OVNEED  = OVN0
        .endif
        .cerror OVNEED > OVLMAX, "Visualization window too small: vz_win..vz_winend needs at least ", OVNEED, " bytes (has ", OVLMAX, ")"

; Call an overlay: 0 SID snooping (after loading), 1 save playlist,
; 2 load playlist (sp_plfile.asm; until 0.2.18 there as 0 and 1)
snpatch ldx #0
        .if PL_FILES
        .byte $2c
plsave  ldx #1
        .byte $2c
plload  ldx #2
        .endif
        stx ovn
        jsr ovswap              ; overlay into the window
        jsr OVL
        pha
        jsr ovswap              ; visualization back
        pla
        rts

; Swap window and overlay ovn (8-byte chunks, IRQ in between)
ovswap  ldx ovn
        lda ovlo,x
        sta ms
        lda ovhi,x
        sta ms+1
        lda ovn8,x
        sta mvn
        lda #<OVL
        sta md
        lda #>OVL
        sta md+1
os_lp   sei
        lda #$35                ; KERNAL off: RAM below visible
        sta $01
        ldy #7
-       lda (ms),y
        tax
        lda (md),y
        sta (ms),y
        txa
        sta (md),y
        dey
        bpl -
        lda #$36
        sta $01
        cli
        ldx #ms
        jsr os_add8
        ldx #md
        jsr os_add8
        dec mvn
        bne os_lp
        rts
        .section snpd           ; (in part D since 0.2.22: space in part A)
os_add8 lda 0,x                 ; zero page pointer (X) + 8
        clc
        adc #8
        sta 0,x
        bcc +
        inc 1,x
+       rts

OVP_AT  = OVBASE + (ovp_src - blko_src)   ; where the overlays are stored
        .if PL_FILES
OVS_AT  = OVBASE + (ovs_src - blko_src)
OVL_AT  = OVBASE + (ovl_src - blko_src)
ovlo    .byte <OVP_AT, <OVS_AT, <OVL_AT
ovhi    .byte >OVP_AT, >OVS_AT, >OVL_AT
ovn8    .byte (ovp_end - ovp_src + 7) / 8, (ovs_end - ovs_src + 7) / 8
        .byte (ovl_end - ovl_src + 7) / 8
        .else
ovlo    .byte <OVP_AT
ovhi    .byte >OVP_AT
ovn8    .byte (ovp_end - ovp_src + 7) / 8
        .endif
        .send snpd

        .if SID_SNOOP
; Derive envelopes of voices 1 and 2 (once per frame, from frame)
vsim    sei                     ; the copy lives under the KERNAL
        lda #$35
        sta $01
        ldx #1                  ; (nothing redirected: copy stays 0)
vq_lp   ldy vsofs,x
        lda SH+4,y              ; gate?
        lsr
        bcs vq_gate
        lda SH+6,y              ; gate off: release
        and #$0f
        tay
        lda elev,x
        sec
        sbc vdtab,y
        bcs +
        lda #0
+       sta elev,x
        lda #2
        sta eph,x
        bne vq_nx
vq_gate lda eph,x
        beq vq_att
        cmp #2                  ; gate newly on: attack (from the current value)
        bcc vq_dec
        lda #0
        sta eph,x
vq_att  lda SH+5,y              ; attack
        lsr
        lsr
        lsr
        lsr
        tay
        lda elev,x
        clc
        adc vatab,y
        bcc +
        lda #255                ; top: continue with decay
        inc eph,x
+       sta elev,x
        jmp vq_nx
vq_dec  lda SH+6,y              ; decay to sustain (S * 17)
        and #$f0
        sta vstmp
        lsr
        lsr
        lsr
        lsr
        ora vstmp
        sta vstmp
        lda SH+5,y
        and #$0f
        tay
        lda elev,x
        cmp vstmp               ; already at (or below) sustain
        bcc vq_nx
        beq vq_nx
        sec
        sbc vdtab,y
        bcc +
        cmp vstmp
        bcs ++
+       lda vstmp
+       sta elev,x
vq_nx   dex
        bmi +
        jmp vq_lp
+       lda #$36
        sta $01
        cli
        rts
        .section snpd           ; tables in part D (space)
vsofs   .byte 0, 7
; steps per frame (50 Hz): attack 2 ms ... 8 s, decay/release 6 ms ... 24 s
vatab   .byte 255, 255, 255, 213, 135, 92, 75, 64, 51, 21, 11, 7, 6, 2, 2, 1
vdtab   .byte 255, 213, 107, 71, 45, 31, 25, 22, 17, 7, 4, 3, 2, 1, 1, 1
        .send snpd
        .endif

; ---------------------------------------------------------------------
;  Scan and patch (overlay 0)
; ---------------------------------------------------------------------
; Body as a macro (expanded in part O below)
SNSCAN  .macro
        lda #0
        sta fpat
        .if SID_SNOOP
        sta spn
        ldx #SHN-1              ; clear the copy
-       sta SH,x
        dex
        bpl -
        .endif
        lda #15
        sta fvol
        lda #$0f
        sta d418s
        lda lplay               ; own IRQ: do not redirect $D418
        ora lplay+1
        sta snown
        lda #0                  ; p = page, Y = offset
        sta p
        clc                     ; scan from load address + 2: $D4 is
        lda lload               ; the third byte of the instruction
        adc #2
        tay
        lda lload+1
        adc #0
        sta p+1
; Fast scan (since 0.2.21): look for $D4 only, about 14 cycles per byte
; instead of 30; the instruction is checked only on a hit
sn_lp   lda (p),y
        cmp #$d4
        beq sn_hit
sn_nx   iny
        bne sn_lp
        inc p+1                 ; next page, up to the page of the end
        lda lend+1              ; (a hit beyond the end stops the scan)
        cmp p+1
        bcs sn_lp
sn_rt   rts
sn_hit  lda p+1                 ; past the tune: done
        cmp lend+1
        bcc +
        bne sn_rt
        cpy lend
        bcs sn_rt
+       sty sny                 ; q = start of the instruction (2 bytes before)
        tya
        sec
        sbc #2
        sta q
        lda p+1
        sbc #0
        sta q+1
        ldy #0
        lda (q),y               ; opcode
        sta snop
        ldx #4
-       cmp snops,x
        beq +
        dex
        bpl -
        bmi sn_back             ; not a store instruction
+       iny
        lda (q),y               ; register (Y = 1)
        cpx #3
        bcs sn_idx              ; STA abs,X / abs,Y
        cmp #$18                ; STA/STX/STY abs
        bne sn_v
        .if FADE_OUT
        ldx snown
        beq sn_back
        lda #<d418s             ; redirect $D418
        sta (q),y
        iny
        lda #>d418s
        sta (q),y
        lda #1
        sta fpat
        .endif
sn_back ldy sny                 ; continue after the hit
        jmp sn_nx
sn_v
        .if SID_SNOOP
        ldx #5                  ; register of voice 1 or 2?
-       cmp snregs,x
        beq sn_stub
        dex
        bpl -
        .endif
        jmp sn_back
sn_idx
        .if !SID_SNOOP
        jmp sn_back             ; (without SID_SNOOP nothing is redirected)
        .else
        cmp #$0e                ; indexed: base up to $D40D (any index
        bcs sn_back             ; fits the slack, since 0.2.22)
sn_stub sta snlo
        ldx #0                  ; stub already present?
        ldy spn
-       cpy #0
        beq sn_new
        lda SPOOL,x
        cmp snop
        bne +
        lda SPOOL+1,x
        cmp snlo
        beq sn_got
+       txa
        clc
        adc #7
        tax
        dey
        jmp -
sn_new  lda spn                 ; new stub (pool full: leave as is)
        cmp #SNMAX
        bcs sn_back
        inc spn
        lda #$d4
        sta SPOOL+2,x
        lda #$60
        sta SPOOL+6,x
        lda snop
        sta SPOOL,x
        sta SPOOL+3,x
        lda snlo
        sta SPOOL+1,x
        clc
        adc #<SH
        sta SPOOL+4,x
        lda #>SH
        adc #0
        sta SPOOL+5,x
sn_got  txa                     ; in the tune: JSR stub
        clc
        adc #<SPOOL
        ldy #1
        sta (q),y
        lda #>SPOOL
        adc #0
        iny
        sta (q),y
        lda #$20
        ldy #0
        sta (q),y
        jmp sn_back
        .endif
snregs  .byte $04, $05, $06, $0b, $0c, $0d
snops   .byte $8d, $8e, $8c, $9d, $99   ; STA STX STY abs, STA abs,X abs,Y
sny     .byte 0                 ; (variable inside the overlay)
        .endm

; =====================================================================
;  Part O: overlays in RAM under the KERNAL (copied to OVBASE at
;  startup).  Overlay 0 is always present (since 0.2.19), PL_FILES adds
;  saving and loading the playlist.
; =====================================================================
        .section ovsn           ; (part O in sidplayer.asm)
ovp_src
        .logical OVL
snscan  #SNSCAN
        .here
ovp_end
        .send ovsn
