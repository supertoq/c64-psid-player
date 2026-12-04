; =====================================================================
;  viz_sid_pegel.asm  -  visualization "levels at the pins" for the
;
;  Select in sidplayer.asm:  VIS_FILE = "viz_sid_pegel.asm"
;
;  Interface, services, sections and limits: see the header of
;  viz_sid_funken.asm.
;
;  LEVELS AT THE PINS (waterfall upward)
;  The SID chip matches viz_sid_funken.asm (characters and sprites,
;  same options).  Each of the 14 pins per side carries a horizontal bar
;  made of ROM character $40 (a line at pin height), up to LEVEL_LEN
;  characters long.  The newest level enters at the bottom pin and
;  moves up one pin per step (one step every LEVEL_SPEED/8 frames).
;  Colour depends on length: dark green up to 6, 7 light green, 8
;  yellow (LEVEL_COLS).  Without a level a dark stub remains at the pin
;  (COL_LEVEL_OFF).
;  Value: envelope of voice 3 ($D41C), the highest since the last step
;  (short hits are not lost).  Since 1.1 (LEVEL_VOICES) the loudest of
;  voices 1-3: the player derives voices 1 and 2 from the snooped
;  writes (sp_snoop.asm, elev).  LEVEL_MODE:
;    0  alternating: each new value enters left and right in turn, only
;       that side moves up
;    1  left SID 1, right the second SID if the tune has one (PSID v3+,
;       address from the header), otherwise same as left
;    2  both sides identical
;  Jitter (LEVEL_JITTER, since 0.2.15, visual only): each lit bar is
;  shown randomly 1 character longer, shorter or at its true length.
;  Per frame only every n-th bar is updated (round robin), so each bar
;  jitters every n frames.  Colour and movement follow the true length.
;  Empty pins do not jitter; no bar exceeds LEVEL_LEN or becomes empty.
;  The bars are fixed characters on screen; each step only changes the
;  colours of cells whose length changed.  The draw list (vput) is not
;  used.
;
;  Memory: tables at $0100-$016F (lower stack page).  The overlay
;  window (vz_win) is the step code padded up to OVNEED bytes, since
;  this visualization needs much less itself.
; =====================================================================

; =====================================================================
;  OPTIONS of this visualization
; =====================================================================
; Colours (0 black 1 white 2 red 3 cyan 4 purple 5 green 6 blue
; 7 yellow 8 orange 9 brown 10 light red 11 dark grey 12 grey
; 13 light green 14 light blue 15 light grey)
COL_CHIP_BODY   = 11    ; chip body
COL_CHIP_PINS_L = 15    ; left pins
COL_CHIP_PINS_R = 12    ; right pins, notch and dimples (same
                        ; sprites; darker: right side in shadow)
COL_CHIP_TEXT   = 1     ; label 6581 / 8580
CHIP_WIDE       = 1     ; body: 1 = 43 pixels wide, 0 = 37 (until 0.2.6)
LEVEL_PINCOL = 1        ; 1 = fixed colour per pin (PIN_COLS, since 1.13:
                        ; much less CPU time); 0 = colour by length
PIN_COLS .macro         ; colours of the pins from the bottom up (14)
        .byte 2, 10, 10, 7, 7, 5, 5, 3, 3, 14, 14, 6, 6, 4
        .endm                   ; red, light red, yellow, green, cyan,
                                ; light blue, blue, purple
LEVEL_COLS .macro       ; colour by bar length (1-8 characters):
        .byte 5, 5, 5, 5, 5, 5, 13, 7 ; 1-6 dark green, 7 light green,
        .endm                   ; 8 yellow (since 0.2.18)
COL_LEVEL_OFF   = 11    ; stub at a pin without level (COL_SCREEN = off)

; Behaviour
LEVEL_LEN   = 8         ; longest bar in characters (1-8; loud values
                        ; are clipped for smaller settings)
LEVEL_SPEED = 8         ; time per step in 1/8 frames (since 1.9;
                        ; 8 = one step per frame, smooth; values that
                        ; are not a multiple of 8 move unevenly;
                        ; 16 = half speed).  With
                        ; LEVEL_MODE 0 each side moves every
                        ; second step
LEVEL_FALL  = 8         ; new value falls at most this many characters
                        ; per step, rises at once (LEVEL_MODE 0; 8 = off,
                        ; default since 1.11: smaller values leave trails)
LEVEL_MODE  = 0         ; 0 = alternating left and right
                        ; 1 = right: second SID if present
                        ; 2 = both sides identical
        .cerror LEVEL_MODE > 2, "LEVEL_MODE: 0-2"
LEVEL_JITTER = 20       ; jitter at the tips: every n-th bar per
                        ; frame (16 = each bar every 16 frames, about 3
                        ; times per second; 1 = all, busier; 0 = off)
        .cerror LEVEL_JITTER > 28, "LEVEL_JITTER: 0-28"
LEVEL_VOICES = 1        ; 1 = level from the loudest of voices 1-3
                        ; (voices 1 and 2 derived by the player,
                        ; needs SID_SNOOP = 1 in sidplayer.asm);
                        ; 0 = voice 3 only (until 1.0)
        .cerror LEVEL_LEN < 1 || LEVEL_LEN > 8, "LEVEL_LEN: 1-8"
        .cerror LEVEL_SPEED < 2 || LEVEL_SPEED > 200, "LEVEL_SPEED: 2-200"

LN      = 14                    ; pins per side
JPULSE  = 3                     ; jitter pulse in frames (since 1.7)
LH      = $0100                 ; lengths: 0-13 left, 14-27 right,
                                ;   each from the bottom (row 20) up
LD      = LH+2*LN               ; lengths as currently shown
LC      = LD+2*LN               ; matching true lengths (colour on screen)
JO      = LC+2*LN               ; jitter per bar: -1, 0, +1
        .cerror JO+2*LN > $0180, "Level tables too large"
CHX0    = 17                    ; chip with pins: columns 17-22
CHX1    = 22
; Body width (option CHIP_WIDE): edge characters, x of the left and
; right pin sprites, bits of the right pins (sprite bytes 1 and 2)
        .if CHIP_WIDE
CEDGEL  = $e5                   ; left 6 pixels
CEDGER  = $f6                   ; right 5 pixels: 43 pixels in total
CXL     = 156                   ; left pins 2 pixels further out
                                ; (2 pixels inside the body since 0.2.8)
CXR     = 179                   ; right 3 pixels (1 + one sprite point)
CPIN1   = $07
CPIN2   = $06
        .else
CEDGEL  = $76                   ; left 3 pixels
CEDGER  = $74                   ; right 2 pixels: 37 pixels in total
CXL     = 158
CXR     = 178
CPIN1   = $0e
CPIN2   = $0c
        .endif
SPR_CHIP = $0340                ; three sprites: right pins, notch, dimples
SPR_LBL  = $0200                ; one sprite: chip type
SPR_LPIN = $02C0                ; one pattern: left pins

; ---------------------------------------------------------------------
;  Chip: as in viz_sid_funken.asm (state of 0.2.11)
; ---------------------------------------------------------------------
        .section vboot
; ---------------------------------------------------------------------
;  Detect the SID type (at startup, IRQ off).  Voice 3 runs triangle
;  and sawtooth together; the peak of $D41B is $80 or more on the
;  8580, below on the 6581.  With UltiSID this reflects the selected
;  "combined waveforms".  sidmodel: 0 = 6581, 1 = 8580
; ---------------------------------------------------------------------
siddet  lda $d011
        pha
        and #$ef                ; screen off: no badlines while measuring
        sta $d011
        lda #$20
        sta $d40e
        sta $d40f
        lda #$31                ; triangle + sawtooth, gate
        sta $d412
        ldx #0
        stx sidmodel
        stx vt3
-       lda $d41b
        cmp vt3
        bcc +
        sta vt3
+       dex
        bne -
        pla
        sta $d011
        jsr sidoff
        lda vt3
        bpl +
        inc sidmodel
+       rts

; ---------------------------------------------------------------------
;  Build the chip sprites (after siddet)
; ---------------------------------------------------------------------
chipspr lda #0                  ; clear four blocks
        ldx #191
-       sta SPR_CHIP,x
        dex
        cpx #$ff
        bne -
        ldx #63
-       sta SPR_LBL,x
        sta SPR_LPIN,x
        dex
        bpl -
        ldx #3                  ; left: 5 pins, rows 1, 5 ... 17
-       lda #$f0                ;   pin and base: 8 points
        sta SPR_LPIN,x
        lda #$70                ;   base only: 6 points
        sta SPR_LPIN+3,x
        txa
        clc
        adc #12
        tax
        cpx #61
        bcc -
        lda #1                  ; right 14 pins, sprite rows 1, 5 ...
        sta vk                  ; (middle byte, points 13-15)
cs_pin  lda vk                  ; upper row: pin and base, 6 points
        jsr sprrow
        lda SPR_CHIP+1,x
        ora #CPIN1
        sta SPR_CHIP+1,x
        ldx vk                  ; lower row: base only, 4 points
        inx
        txa
        jsr sprrow
        lda SPR_CHIP+1,x
        ora #CPIN2
        sta SPR_CHIP+1,x
        lda vk
        clc
        adc #4
        sta vk
        cmp #57
        bcc cs_pin
        ldy #0                  ; notch and dimples (first byte)
-       lda markt,y
        jsr sprrow
        lda markt+1,y
        ora SPR_CHIP,x
        sta SPR_CHIP,x
        iny
        iny
        cpy #NMARK*2
        bne -
        lda sidmodel            ; type: four rotated digits
        asl
        asl
        tay
        ldx #0
        lda #4
        sta vk
cs_dig  sty vt3
        lda ctypes,y
        tay
        lda fontr,y
        sta SPR_LBL,x
        lda fontr+1,y
        sta SPR_LBL+3,x
        lda fontr+2,y
        sta SPR_LBL+6,x
        txa
        clc
        adc #12                 ; three rows and a gap
        tax
        ldy vt3
        iny
        dec vk
        bne cs_dig
        rts

; Row A (0-62) of the three chip sprites: X = offset of the first byte
sprrow  ldx #0
-       cmp #21
        bcc +
        sbc #21
        pha
        txa
        clc
        adc #64
        tax
        pla
        jmp -
+       sta vt2
        asl
        adc vt2
        stx vt2
        clc
        adc vt2
        tax
        rts

; Notch (rows 0-2) and dimples (6-11, 44-49): row, bits
markt   .byte 0,$84, 1,$48, 2,$30
        .byte 6,$30, 7,$78, 8,$fc, 9,$fc, 10,$78, 11,$30
        .byte 44,$30, 45,$78, 46,$fc, 47,$fc, 48,$78, 49,$30
NMARK   = (* - markt) / 2
; Digits 0 1 5 6 8 (3x5 pixels), rotated by 90 degrees: three rows each
fontr   .byte $f8,$88,$f8, $90,$f8,$80, $b8,$a8,$e8, $f8,$a8,$e8, $f8,$a8,$f8
ctypes  .byte 9,6,12,3          ; 6581
        .byte 12,6,12,0         ; 8580


; Clear the lengths (startup)
lclear  lda #0
        ldx #8*LN-1
-       sta LH,x
        dex
        bpl -
        rts

; Interface: once at startup (IRQ off, screen still empty)
vz_boot jsr siddet              ; 6581 or 8580?
        jsr chipspr
        jmp lclear
        .send vboot

; Enable the sprites (main screen; clrscr turns them off)
sprset  ldx #13
-       lda sprregs,x
        sta $d000,x
        dex
        bpl -
        lda #0
        sta $d010
        sta $d01b
        sta $d01c
        lda #$7f                ; all double height
        sta $d017
        sta $d01d               ; all double width
        lda #COL_CHIP_PINS_L    ; left: pins
        sta $d027
        sta $d028
        sta $d029
        lda #COL_CHIP_PINS_R    ; right: pins, notch, dimples
        sta $d02b
        sta $d02c
        sta $d02d
        lda #COL_CHIP_TEXT
        sta $d02a
        ldx #6
-       lda sprptr,x
        sta SCREEN+$3f8,x
        dex
        bpl -
        lda #$7f
        sta $d015
        rts
; X/Y of sprites 0-6 (pixel x = X-24): left from x 132, type from 155,
; notch, dimples and right pins from 155; body from raster line 106
sprregs .byte CXL,106, CXL,146, CXL,178, 179,147, CXR,106, CXR,148, CXR,190
sprptr  .byte SPR_LPIN/64, SPR_LPIN/64, SPR_LPIN/64, SPR_LBL/64
        .byte SPR_CHIP/64, SPR_CHIP/64+1, SPR_CHIP/64+2

; Body from characters: columns 17-22, rows 7-20
; ($76 = right 3 pixels, $A0 = full, $74 = left 2 pixels)
chipdraw
        lda #7
        sta vk
-       lda vk
        ldy #17
        jsr k_goto
        lda #COL_CHIP_BODY
        sta pcol
        lda #CEDGEL
        jsr k_putsc
        ldx #4
cd_lp   lda #$a0
        jsr k_putsc
        dex
        bne cd_lp
        lda #CEDGER
        jsr k_putsc
        inc vk
        lda vk
        cmp #21
        bcc -
        rts

; Interface: build the main screen (chip, sprites, bars)
vz_show jsr chipdraw
        jsr sprset
        .if LEVEL_MODE == 1
        lda #<(SID+$1c)         ; right side: envelope of which SID?
        ldx #>(SID+$1c)
        ldy hastune
        beq +
        ldy nsid                ; second SID in the tune header
        beq +
        lda sids                ; $xy -> $Dxy0 + $1C
        lsr
        lsr
        lsr
        lsr
        ora #$d0
        tax
        lda sids
        asl
        asl
        asl
        asl
        clc
        adc #$1c
+
        sta lrsid+1
        stx lrsid+2
        .endif
        lda #7                  ; bars: character $40, invisible
        sta vk
ls_row  ldy vk
        jsr vrowp
        ldy #CHX0-LEVEL_LEN
-       cpy #CHX0
        bcc +
        cpy #CHX1+1
        bcc ++
+       lda #$40
        sta (sc),y
        lda #COL_SCREEN
        sta (cc),y
+       iny
        cpy #CHX1+LEVEL_LEN+1
        bne -
        inc vk
        lda vk
        cmp #21
        bcc ls_row
        ldx #2*LN-1             ; redraw all bars (the cells are
-       lda #0                  ; already off)
        sta LD,x
        lda #$ff                ; colour unknown: draw completely
        sta LC,x
        dex
        bpl -
        jmp ldraw

; Colour RAM per bar (part A, for lrow): row 20 - (X mod 14), column 9 or 23
lrlo
        .for j = 0, j < 2*LN, j += 1
        .byte <($d800 + (20 - j % LN) * 40 + (j < LN ? CHX0-8 : CHX1+1))
        .next
lrhi
        .for j = 0, j < 2*LN, j += 1
        .byte >($d800 + (20 - j % LN) * 40 + (j < LN ? CHX0-8 : CHX1+1))
        .next

; ---------------------------------------------------------------------
;  Overlay window (vz_win .. vz_winend): needed on the main screen only
; ---------------------------------------------------------------------
; Count steps (one frame per call), shift the
; lengths up one row, enter the new one at the bottom
lstep   lda #8                  ; one frame per main loop pass (since 1.12
        clc                     ; nfr is not used: its CIA 2 phase could
        adc ltick               ; alternate 0/2 and cause double steps)
        ldx #0
-       cmp #LEVEL_SPEED
        bcc +
        sbc #LEVEL_SPEED
        inx
        bne -
+       sta ltick
        txa
        bne +
        rts                     ; no step (A = 0, Z set)
+       cpx #3                  ; catch up at most 2 steps per frame
        bcc +                   ; (since 1.8; 1.7: 1 was too slow,
        ldx #2                  ; until 1.4: 3 looked hectic)
+       stx vk
        stx lnst                ; steps (return value, since 1.2)
        lda lmax
        jsr llen
        sta vt2
        .if LEVEL_MODE == 0
lst_lp  lda lside               ; alternating: switch side (0 / 14)
        eor #LN
        sta lside
        tax                     ; falls slowly (LEVEL_FALL, since 1.9):
        lda LH,x                ; at least the last bottom value of this
        sec                     ; side minus LEVEL_FALL
        sbc #LEVEL_FALL
        bcc +
        cmp vt2
        bcc +
        sta vt2
+       txa
        clc                     ; shift only this side up
        adc #LN-2
        tax
        ldy #LN-1
lst_sh  lda LH,x
        sta LH+1,x
        dex
        dey
        bne lst_sh
        ldx lside               ; new value at the bottom
        lda vt2
        sta LH,x

        .else
        .if LEVEL_MODE == 1
        lda rmax
        jsr llen
        .endif
        sta vt4                 ; (mode 2: A still holds the left value)
lst_lp  ldx #LN-2               ; shift both sides up
lst_sh  lda LH,x
        sta LH+1,x
        lda LH+LN,x
        sta LH+LN+1,x
        dex
        bpl lst_sh
        lda vt2
        sta LH
        lda vt4
        sta LH+LN
        .endif
        dec vk
        beq +
        jmp lst_lp
+
        lda #0
        sta lmax
        .if LEVEL_MODE == 1
        sta rmax
        .endif
        lda lnst                ; A = steps (Z: none)
lst_rt  rts

; Envelope A (0-255) -> length 0-8 (thresholds lthr), at most LEVEL_LEN
llen    ldx #0                  ; since 1.9 with thresholds (finer at the
-       cmp lthr,x              ; bottom, 8 only from 240)
        bcc +
        inx
        cpx #8
        bcc -
+       txa
        cmp #LEVEL_LEN+1
        bcc +
        lda #LEVEL_LEN
+       rts
lthr    .byte 1, 25, 55, 85, 120, 160, 200, 240
        .if LEVEL_JITTER
; (in the window since 1.1) Re-roll the jitter and draw it: every
; LEVEL_JITTER-th bar per frame, round robin
ljit    ldx jph
        inx
        cpx #LEVEL_JITTER
        bcc +
        ldx #0
+       stx jph
        .if LEVEL_JITTER > JPULSE
        jsr lj_new              ; this group: new random offset
        lda jph                 ; group of JPULSE frames ago: back to
        sec                     ; the true length (since 1.7: a short
        sbc #JPULSE             ; pulse, so no offset stays at a pin
        bcs +                   ; while values move up: no veils)
        adc #LEVEL_JITTER
+       tax
        lda #0
        beq lj_grp
lj_new
        .endif
        lda #1
lj_grp  sta jmode
lj_lp   lda #0
        ldy jmode
        beq +
        jsr vrand               ; (X and Y preserved)
        and #3
        tay
        lda jtab,y
+       sta JO,x
        lda LH,x                ; shown length (as ltgt, inlined);
        beq lj_nx               ; empty: no jitter
        clc
        adc JO,x
        bne +
        lda #1
+       cmp #LEVEL_LEN+1
        bcc +
        lda #LEVEL_LEN
+       cmp LD,x                ; tip does not move
        beq lj_nx
        tay
        sec
        sbc LD,x
        cmp #1
        beq lj_up
        cmp #$ff
        beq lj_dn
        tya                     ; 2 characters apart: draw completely
        jsr lrow
        jmp lj_nx
lj_up   lda LD,x                ; 1 longer: turn on the cell of the old length
        pha
        tya
        sta LD,x
        .if LEVEL_PINCOL
        lda pcols,x
        .else
        ldy LH,x
        lda lcols,y
        .endif
        sta vt5
        pla
        jmp lj_put
lj_dn   tya                     ; 1 shorter: turn off the cell of the new length
        sta LD,x                ; (never the pin: at least 1 long)
        ldy #COL_SCREEN
        sty vt5
lj_put  cpx #LN                 ; A = cell k: left Y = 7 - k, right k
        bcs +
        eor #7
+       tay
        lda lrlo,x
        sta cc
        lda lrhi,x
        sta cc+1
        lda vt5
        sta (cc),y
lj_nx   txa
        clc
        adc #LEVEL_JITTER
        tax
        cpx #2*LN
        bcc lj_lp
        rts
jtab    .byte $ff, 0, 1, 0      ; shorter, true, longer, true
        .endif

        .if LEVEL_PINCOL
pcols   #PIN_COLS               ; colour per bar (left, then right)
        #PIN_COLS
        .endif
vz_win  = lstep
        .fill (OVNEED > (* - vz_win)) ? OVNEED - (* - vz_win) : 0, 0
                                ; pad the window up to OVNEED (largest
                                ; overlay, sp_snoop.asm; currently 536,
                                ; 296 without PL_FILES)
vz_winend

; Per-frame code and drawing live in part C (section vpartc) to save
; space in part A
        .section vpartc
; Interface: once per frame.  Keep the highest envelope since the last
; step, then continue in the window (lstep)
vz_frame lda SID+$1c
        .if LEVEL_VOICES && SID_SNOOP
        cmp elev                ; loudest of voices 1-3 (1 and 2
        bcs +                   ; derived, sp_snoop.asm)
        lda elev
+       cmp elev+1
        bcs +
        lda elev+1
+
        .endif
        cmp lmax
        bcc +
        sta lmax
+
        .if LEVEL_MODE == 1
lrsid   lda SID+$1c             ; (address set by vz_show)
        cmp rmax
        bcc +
        sta rmax
+
        .endif
        .if LEVEL_JITTER
        jsr ljit
        .endif
        jsr lstep               ; in the window: step up
        beq lw_rt               ; no step: nothing new
        .if LEVEL_MODE == 0
        cmp #1                  ; one step: only this side moved
        bne ldraw               ; (since 1.2), otherwise both
        lda lside
        clc
        adc #LN-1
        tax
        ldy #LN
        bne lw_go
        .endif
; Redraw bars whose true length changed (jitter is drawn by ljit).
; ldraw: all; lw_go: Y bars from X downward
ldraw   ldx #2*LN-1
        ldy #2*LN
lw_go   sty lwn
lw_lp   lda LH,x
        cmp LC,x
        beq +
        jsr ltgt
        jsr lrow
+       dex
        dec lwn
        bne lw_lp
lw_rt   rts

; Shown length of bar X to A: true length plus jitter, not empty
; (unless empty anyway) and not longer than LEVEL_LEN
ltgt    lda LH,x
        .if LEVEL_JITTER
        beq +                   ; empty: no jitter
        clc
        adc JO,x                ; -1, 0, +1
        bne ++
        lda #1
+       rts
+       cmp #LEVEL_LEN+1
        bcc +
        lda #LEVEL_LEN
+
        .endif
        rts

; Draw bar X (0-27) with shown length A, colour from the true length
; LH,x; X preserved.  Only changing cells are drawn: with the same
; colour from the shorter of the two lengths (old, new), otherwise
; from the pin; up to the longer one (the rest is off)
lrow    stx vt3
        sta vt2                 ; new length
        ldy LD,x                ; old
        sta LD,x
        cpy vt2
        bcs +
        sty vt6                 ; old shorter: from old to new
        ldy vt2
        jmp ++
+       sta vt6                 ; new shorter (or equal): from new to old
+       tya                     ; end: at least 1 (stub)
        bne +
        iny
+       sty vt4
        .if LEVEL_PINCOL
        lda LH,x                ; fixed colour per pin (since 1.13): the
        sta LC,x                ; colour never changes, only the tip
        lda pcols,x             ; is redrawn
        .else
        ldy LC,x                ; colour changed: from the pin (since 1.2
        lda lcols,y             ; the colour is compared, not the length:
        ldy LH,x                ; same colour, only the tip changes)
        cmp lcols,y
        beq +
        lda #0
        sta vt6
+       lda LH,x
        sta LC,x
        tay
        lda lcols,y
        .endif
        sta vt5                 ; bar colour
        lda vt6                 ; start = end: nothing to draw (since
        cmp vt4                 ; 1.3; before, one cell beside the bar
        bcs lr_x                ; was written, bottom left into CIA 1)
        lda lrlo,x              ; colour RAM of the row from column 9
        sta cc                  ; (left) or 23 (right)
        lda lrhi,x
        sta cc+1
        cpx #LN
        bcs lr_r
        lda #7                  ; left: column 16 - k, Y = 7 - k
        sec
        sbc vt6
        tay
        ldx vt6
lr_ll   lda vt5
        cpx vt2
        bcc +                   ; inside the bar
        lda #COL_SCREEN
        cpx #0
        bne +
        lda #COL_LEVEL_OFF      ; stub at the pin
+       sta (cc),y
        dey
        inx
        cpx vt4
        bcc lr_ll
        ldx vt3
        rts
lr_r    ldy vt6                 ; right: column 23 + k, Y = k
lr_rl   lda vt5
        cpy vt2
        bcc +
        lda #COL_SCREEN
        cpy #0
        bne +
        lda #COL_LEVEL_OFF
+       sta (cc),y
        iny
        cpy vt4
        bcc lr_rl
lr_x    rts
        .if !LEVEL_PINCOL
lcols   .byte COL_SCREEN
        #LEVEL_COLS
        .endif
        .send vpartc

; ---------------------------------------------------------------------
;  Variables (part C, cleared at startup)
; ---------------------------------------------------------------------
        .section vvarc
sidmodel .byte ?                ; 0 = 6581, 1 = 8580
lmax    .byte ?                 ; highest envelope since the step: left
rmax    .byte ?                 ;   right (LEVEL_MODE 1)
lside   .byte ?                 ; side filled last (LEVEL_MODE 0)
ltick   .byte ?                 ; frames since the last step
vk      .byte ?
vt2     .byte ?
vt3     .byte ?
vt4     .byte ?
vt5     .byte ?
vt6     .byte ?
jph     .byte ?                 ; jitter: group of this frame
lnst    .byte ?                 ; steps in this frame (since 1.2)
lwn     .byte ?                 ; ldraw: bars left
jmode   .byte ?                 ; ljit: 1 = new offsets, 0 = reset (1.7)
        .send vvarc
