; =====================================================================
;  viz_sid_funken.asm  -  visualization "spark flight" for the PSID Player
;
;  Select in sidplayer.asm:  VIS_FILE = "viz_sid_funken.asm"
;
;  INTERFACE (every viz_*.asm must provide it)
;    vz_boot    once at startup, IRQ off.  Lives in the startup area
;               (section vboot), overwritten by the tune afterwards.
;    vz_show    build the picture when the main screen is drawn.  The
;               area (rows 6-21) is empty then, sprites are off.
;    vz_frame   once per frame on the main screen (not in the browser
;               or playlist).  May be empty (rts).
;    vz_win, vz_winend   window for the overlays (SID snooping after
;               loading, playlist save/load): an area in part A needed
;               only on the main screen (code or data, not vz_show).  At
;               least OVNEED bytes (sp_snoop.asm; currently 536 with
;               PL_FILES, 296 without), checked by the assembler.  It is
;               swapped out meanwhile and restored afterwards.
;  SERVICES of the main program
;    vrowp      row Y -> sc (screen), cc (colour RAM)
;    vrand      random number in A (X and Y preserved)
;    vput       character vch in colour A, row sc, column Y into the draw
;               list; the main program draws it right after the frame
;               ends (vizdraw) and clears the cells of the previous
;               frame: flicker-free.  At most DLMAX characters.
;    nfr        frames since the last pass (to catch up)
;    k_goto, k_putsc, pcol, sidoff, zero page p q r sc cc (free to use,
;    but not across calls into the main program)
;  SECTIONS for code and data of the file
;    (no section)  part A, where the file is included
;    vboot      startup area (vz_boot only)
;    vpartc     part C, vpartd  part D
;    vvarc      variables (part C, cleared at startup)
;  LIMITS (checked by the assembler since player 0.2.20, VIZ_MAX_... at
;  the end of sidplayer.asm): no visualization uses more than this file
;  in version 1.0: part A 866 bytes (incl. window), part C 265 bytes of
;  code and 15 bytes of variables, part D none.  Rules: ROM character
;  graphics only (no custom charset, no bitmap), up to 8 sprites, sprite
;  data below $0800 only in 5 blocks ($0200, $02C0, $0340, $0380, $03C0;
;  sprites may share a block), $0100-$017F (lower stack page) is free.
;
;  SPARK FLIGHT
;  A SID chip stands upright in the middle of the main screen.  Sparks
;  fly from its pins, driven by the two voice 3 values the SID can read
;  back:
;    envelope ($D41C)    how many sparks appear
;    oscillator ($D41B)  which pin a spark leaves and whether it starts
;                        hot (upper half) or cool
;  Plus invented effects (option VIS_FANTASY): glow without sound, sparks
;  sink and fade on the floor, arcs on loud hits, twinkling stars.
;
;  Chip (after the template SID.png): body from characters, columns
;  17-22, rows 7-20; full characters inside, ROM block characters at the
;  edges (CHIP_WIDE = 1: left 6, right 5 pixels, 43 pixels wide;
;  CHIP_WIDE = 0: left 3, right 2, 37 wide).  On the left the body
;  extends 1 pixel further between the pins than on the right: a slight
;  offset as in an oblique top view.
;  Sprites (2x2 pixels each), one colour per side since 0.0.11:
;    0-2  left pins (COL_CHIP_PINS_L), all three with the same pattern
;         ($02C0-$02FF), 40 and 32 pixels apart: 5+5+4 pins (the tenth
;         overlaps)
;    3    type 6581/8580, vertical ($0200-$023F)
;    4-6  right pins, notch and dimples (COL_CHIP_PINS_R, $0340-$03FF),
;         from x 154.  Right pins 6 points, base 4 (left 8 and 6):
;         perspective, the right side appears shaded.
;  All of them lie below the tune area.
;  The type is detected at startup (siddet).
;
;  Sparks: 14, tables in the lower stack page ($0100-$016F), embers at
;  $0170-$017F.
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
SPARK_HOT .macro        ; hot sparks: 5 stages from birth to
        .byte 1, 7, 8, 2, 9, 9  ; burn-out, the 6th for the trail only
        .endm
SPARK_COOL .macro       ; cool sparks, also 6 values
        .byte 1, 3, 14, 6, 11, 11
        .endm
EMBER_COLS .macro       ; embers on the floor: 6 stages
        .byte 7, 8, 8, 2, 9, 9
        .endm
COL_ARC1        = 1     ; arc: first
COL_ARC2        = 7     ;   then
COL_STAR1       = 11    ; stars: dim
COL_STAR2       = 12    ;   bright
COL_FLASH       = 1     ; sparks: flash at the pin

; Behaviour
VIS_FANTASY = 1         ; 1 = invented effects: glow without
                        ; sound, embers, arcs, stars
SPARK_RATE  = 50        ; envelope/2 per spark (smaller = more sparks)
SPARK_VMIN  = 96        ; minimum spark speed (columns per frame
                        ; x 128: 64 = half a column, 0 = off)
SPARK_VMAX  = 112       ; maximum start speed, same unit (128 = one
                        ; column per frame); start speeds are spread
                        ; evenly below it down to SPARK_VMIN (with
                        ; SPARK_VMIN = 0: down to SPARK_VMAX/2)
SPARK_VOICES = 1        ; 1 = sparks from the loudest of voices 1-3
                        ; (voices 1 and 2 derived by the player,
                        ; needs SID_SNOOP = 1 in sidplayer.asm);
                        ; 0 = voice 3 only (until 1.2)



VN      = 14                    ; sparks
SLOW    = SPARK_VMIN > 0 ? SPARK_VMIN : SPARK_VMAX / 2
SRANGE  = SPARK_VMAX - SLOW     ; start speeds: SPARK_VMAX - (0..SMASK)
SMASK   = SRANGE >= 127 ? 127 : SRANGE >= 63 ? 63 : SRANGE >= 31 ? 31 : SRANGE >= 15 ? 15 : SRANGE >= 7 ? 7 : SRANGE >= 3 ? 3 : SRANGE >= 1 ? 1 : 0
        .cerror SPARK_VMIN > SPARK_VMAX, "SPARK_VMIN > SPARK_VMAX"
SXL     = $0100                 ; x (8.8): fraction
SXH     = SXL+VN                ;   column
SYL     = SXH+VN                ; y (8.8): fraction
SYH     = SYL+VN                ;   row
SV      = SYH+VN                ; speed (1/128 column per frame)
SDY     = SV+VN                 ; vertical (1/256 row per frame, +/-)
SA      = SDY+VN                ; age ($FF = free)
SF      = SA+VN                 ; bit 7 hot, bit 0 to the left
VEN     = 8                     ; embers
EX      = SF+VN                 ;   column
EA      = EX+VEN                ;   age ($FF = free)
        .cerror EA+VEN > $0180, "Spark tables too large"

VY0     = 6                     ; spark area: rows 6-21
VY1     = 21
CHX0    = 17                    ; chip with pins: columns 17-22
CHX1    = 22
; Body width (option CHIP_WIDE): edge characters, x of the left and
; right pin sprites, bits of the right pins (sprite byte 1)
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
NSTAR   = 12

; ---------------------------------------------------------------------
;  Startup routines: live in the startup area from $0801 (section
;  vboot) and run once, before a tune is loaded there.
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

; Clear sparks and embers, seed the random generator
vinit   lda #$ff
        ldx #VN-1
-       sta SA,x
        dex
        bpl -
        ldx #VEN-1
-       sta EA,x
        dex
        bpl -
        rts

; Interface: once at startup (IRQ off, screen still empty)
vz_boot jsr siddet              ; 6581 or 8580?
        jsr chipspr
        jmp vinit
        .send vboot

; Interface: build the main screen (chip from characters, sprites on)
vz_show jsr chipdraw
        jmp sprset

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
; X/Y of sprites 0-6 (pixel x = X-24): left from x 134, type from 155,
; notch, dimples and right pins from 154; body from raster line 106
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


; ---------------------------------------------------------------------
;  Once per frame on the main screen
; ---------------------------------------------------------------------
;  Since 0.2.0 viz does not write to the screen directly but puts each
;  character into a list (vput).  vizdraw (part D) shows it right
;  after the frame ends: it clears only the cells of the previous
;  frame and draws the new ones.  Everything is done before the beam
;  reaches the top; before, the whole area was cleared and redrawn
;  mid-frame (flicker).
viz     lda SID+$1c             ; envelope: voice 3, with SPARK_VOICES
        .if SPARK_VOICES && SID_SNOOP   ; the loudest of voices 1-3
        cmp elev
        bcs +
        lda elev
+       cmp elev+1
        bcs +
        lda elev+1
+
        .endif
        sta venv
        lda SID+$1b
        sta vosc
        inc vcnt
        lda nfr                 ; frames missed (heavy tune): no new
        cmp #2                  ; sparks this time, so the main loop
        bcs vz_nosp             ; catches up instead of slowing down
        lda venv                ; envelope: number of sparks
        lsr
        clc
        adc vacc
-       cmp #SPARK_RATE
        bcc +
        sbc #SPARK_RATE
        pha
        lda #0
        jsr vspawn
        pla
        jmp -
+       sta vacc
vz_nosp
        .if VIS_FANTASY
        jsr vrand               ; glow: now and then even without sound
        cmp #20
        bcs +
        lda #1
        jsr vspawn
+       lda arct                ; arc still running?
        beq +
        dec arct
        jmp vz_arcd
+       lda venv                ; loud hit: envelope jumps up
        cmp #150
        bcc vz_arcd
        sec
        sbc vlast
        bcc vz_arcd
        cmp #64
        bcc vz_arcd
        lda #6
        sta arct
        jsr vrand
        and #1
        sta arcd
        jsr vrand
        and #15
        cmp #14
        bcc +
        sbc #14
+       clc
        adc #7
        sta arcy
vz_arcd lda venv
        sta vlast
        jsr vstars
        jsr vembers
        .endif
        ldx nfr                 ; catch up missed frames (since 0.2.6):
        bne +                   ; move as often as frames have passed,
        inx                     ; at most 3
+       cpx #4
        bcc +
        ldx #3
+       stx vk
-       jsr vmove
        dec vk
        bne -
        jsr vdraw
        .if VIS_FANTASY
        jmp varc
        .else
        rts
        .endif

; New spark.  A = 0: from the oscillator, 1: glow
vspawn  sta vt4
        ldx #VN-1
-       lda SA,x
        cmp #$ff
        beq vs_got
        dex
        bpl -
        rts
vs_got  jsr vrand
        eor vcnt                ; (since 0.2.6 mixed with the frame counter,
        and #1                  ; otherwise glow always went right)
        sta vt3                 ; direction: 1 = left
        lda vt4
        bne vs_glim
        lda vsoff               ; start pin from the oscillator,
        clc                     ; slightly offset per spark
        adc #37
        sta vsoff
        clc
        adc vosc
        sta vt5
        lsr
        lsr
        lsr
        lsr
        jsr vrow14
        sta SYH,x
        lda vt5                 ; upper half: hot
        and #$80
        sta SF,x
        lda #0
        sta SA,x
        jsr vrand               ; even spread: SPARK_VMAX - (0..SMASK)
        and #SMASK
        eor #$ff
        clc
        adc #SPARK_VMAX+1
        sta SV,x
        jmp vs_com
vs_glim jsr vrand
        and #15
        jsr vrow14
        sta SYH,x
        jsr vrand
        and #$80
        sta SF,x
        lda #12                 ; starts slightly burnt out
        sta SA,x
        jsr vrand
        and #31
        clc
        adc #64
        sta SV,x
vs_com  lda #$80
        sta SXL,x
        sta SYL,x
        jsr vrand
        and #31
        sec
        sbc #16
        sta SDY,x
        lda vt3
        beq +
        lda SF,x
        ora #1
        sta SF,x
        lda #CHX0-1
        sta SXH,x
        rts
+       lda #CHX1+1
        sta SXH,x
        rts

; Map A (0-15) to a chip row 7-20
vrow14  cmp #14
        bcc +
        sbc #14
+       clc
        adc #7
        rts

; Move the sparks
vmove   ldx #VN-1
vm_lp   lda SA,x
        cmp #$ff
        bne +
        jmp vm_nx
+       lda SV,x                ; distance = v * 2 / 256 columns
        asl
        sta vt3
        lda #0
        rol
        sta vt4
        lda SF,x
        lsr
        bcs vm_left
        lda SXL,x
        clc
        adc vt3
        sta SXL,x
        lda SXH,x
        adc vt4
        sta SXH,x
        jmp vm_v
vm_left lda SXL,x
        sec
        sbc vt3
        sta SXL,x
        lda SXH,x
        sbc vt4
        sta SXH,x
vm_v    lda SV,x                ; slow down: v - v/32
        lsr
        lsr
        lsr
        lsr
        lsr
        sta vt3
        lda SV,x
        sec
        sbc vt3
        cmp #SPARK_VMIN         ; not slower than SPARK_VMIN
        bcs +
        lda #SPARK_VMIN
+       sta SV,x
        .if VIS_FANTASY
        lda SDY,x               ; sinks slowly
        bmi +
        cmp #120
        bcs ++
+       clc
        adc #3
        sta SDY,x
+
        .endif
        lda SDY,x               ; y + dy (signed)
        bmi vm_up
        clc
        adc SYL,x
        sta SYL,x
        bcc vm_age
        inc SYH,x
        jmp vm_age
vm_up   clc
        adc SYL,x
        sta SYL,x
        bcs vm_age
        dec SYH,x
vm_age  inc SA,x
        lda SA,x
        cmp #37
        bcs vm_die
        lda SXH,x
        cmp #40
        bcs vm_die
        lda SYH,x
        cmp #VY0
        bcc vm_die
        cmp #VY1
        bcc vm_nx
        .if VIS_FANTASY
        lda SXH,x               ; reached the floor: ember
        cmp #CHX0
        bcc +
        cmp #CHX1+1
        bcc vm_die
+       jsr vember
        .else
        beq vm_nx
        .endif
vm_die  lda #$ff
        sta SA,x
vm_nx   dex
        bmi +
        jmp vm_lp
+       rts

; Draw the sparks (character and colour by age, trail behind).
; Faster since 1.1: colours and character computed once per spark, the
; "at the chip / outside" test inline instead of a subroutine
vdraw   ldx #VN-1
vd_lp   lda SA,x
        cmp #$ff
        bne +
        jmp vd_nx
+       lsr
        lsr
        lsr
        tay                     ; stage 0-4
        lda vchar,y
        sta vt3                 ; spark character
        lda SF,x
        bmi +
        tya                     ; cool: second half of the colours
        clc
        adc #6
        tay
+       lda vpal,y
        sta vt2                 ; spark colour
        lda vpal+1,y
        sta vt4                 ; trail colour
        ldy SYH,x
        jsr vrowp
        ldy SXH,x               ; trail: one column toward the origin
        lda SF,x
        lsr
        bcc +
        iny
        iny
+       dey
        cpy #40                 ; outside or at the chip: do not draw
        bcs vd_sp
        cpy #CHX0
        bcc +
        cpy #CHX1+1
        bcc vd_sp
+       lda #$2e                ; .
        sta vch
        lda vt4
        jsr vput
vd_sp   ldy SXH,x
        cpy #40
        bcs vd_fl
        cpy #CHX0
        bcc +
        cpy #CHX1+1
        bcc vd_fl
+       lda vt3
        sta vch
        lda vt2
        jsr vput
vd_fl   lda SA,x                ; first frames: * flashes at the pin
        cmp #VFLASH             ; (stays there, does not fly along)
        bcs vd_nx
        ldy #CHX1+1
        lda SF,x
        lsr
        bcc +
        ldy #CHX0-1
+       lda #$2a
        sta vch
        lda #COL_FLASH
        jsr vput
vd_nx   dex
        bmi +
        jmp vd_lp
+       rts
VFLASH  = 3                     ; number of frames the * flashes
vchar   .byte $6c, $6c, $6c, $2e, $2e   ; square (quarter block) . .
                                        ; (squares only since 0.2.9)
vpal    #SPARK_HOT
        #SPARK_COOL
vizend                          ; end of the overlay window (overlays)
vz_win  = viz                   ; interface: window and per-frame code
vz_winend = vizend
vz_frame = viz

; Invented effects: placed in part C for space (section vpartc)
        .section vpartc
        .if VIS_FANTASY
; Add an ember at the column of spark X (X preserved)
vember  stx vt5
        lda SXH,x
        ldx #VEN-1
-       ldy EA,x
        cpy #$ff
        beq +
        dex
        bpl -
        ldx vt5
        rts
+       sta EX,x
        lda #0
        sta EA,x
        ldx vt5
        rts

; Embers on the floor (row VY1): age and draw
vembers ldx #VEN-1
ve_lp   lda EA,x
        cmp #$ff
        beq ve_nx
        clc
        adc #1
        cmp #41
        bcc +
        lda #$ff
        sta EA,x
        bne ve_nx
+       sta EA,x
        lsr
        lsr
        lsr
        tay
        lda vemb,y
        sta vt3
        lda EA,x
        cmp #12
        lda #$6c                ; quarter block, later .
        bcc +
        lda #$2e
+       sta vch
        lda #<(SCREEN+VY1*40)
        sta sc
        lda #>(SCREEN+VY1*40)
        sta sc+1
        ldy EX,x
        lda vt3
        jsr vput
ve_nx   dex
        bpl ve_lp
        rts
vemb    #EMBER_COLS

; Stars: each star blinks briefly, staggered
vstars  ldx #NSTAR-1
vt_lp   lda vcnt
        clc
        adc starp,x
        and #127
        cmp #12
        bcs vt_nx
        ldy #COL_STAR1
        cmp #4
        bcc +
        cmp #9
        bcs +
        ldy #COL_STAR2
+       sty vt3
        ldy stary,x
        jsr vrowp
        ldy starx,x
        lda #$2e
        sta vch
        lda vt3
        jsr vput
vt_nx   dex
        bpl vt_lp
        rts
starx   .byte 2, 9, 13, 5, 11, 1, 27, 34, 38, 30, 25, 36
stary   .byte 7, 11, 16, 19, 8, 14, 9, 6, 13, 17, 20, 18
starp   .byte 0, 37, 74, 101, 19, 56, 88, 120, 9, 46, 63, 110

; Arc: short line from a pin
varc    lda arct            ; since 0.2.9: straight line *+* from the pin
        beq va_rt
        ldy arcy
        jsr vrowp
        ldx #0
va_lp   lda arcd
        beq +
        stx vt3                 ; left: column 16 - k
        lda #CHX0-1
        sec
        sbc vt3
        jmp ++
+       txa                     ; right: column 23 + k
        clc
        adc #CHX1+1
+       tay
        lda archar,x
        sta vch
        lda arct                ; last frames: second colour
        cmp #4
        lda #COL_ARC1
        bcs +
        lda #COL_ARC2
+       jsr vput
        inx
        cpx #3
        bne va_lp
va_rt   rts
archar  .byte $2a, $2b, $2a     ; * + *
        .endif
        .send vpartc

; ---------------------------------------------------------------------
;  Variables (part C, cleared at startup)
; ---------------------------------------------------------------------
        .section vvarc
sidmodel .byte ?                ; 0 = 6581, 1 = 8580
venv    .byte ?                 ; envelope of voice 3 in this frame
vosc    .byte ?                 ; oscillator of voice 3 in this frame
vlast   .byte ?                 ; envelope in the previous frame
vacc    .byte ?                 ; counter for new sparks
vsoff   .byte ?                 ; offset of the start pins
vcnt    .byte ?                 ; frame counter (stars)
arct    .byte ?                 ; arc: frames left
arcd    .byte ?                 ;   1 = left
arcy    .byte ?                 ;   row
vk      .byte ?
vt2     .byte ?
vt3     .byte ?
vt4     .byte ?
vt5     .byte ?
        .send vvarc
