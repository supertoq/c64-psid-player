; =====================================================================
;  PSID PLAYER for Ultimate 64 / C64 Ultimate / 1541 Ultimate-II(+)
;  Copyright (c) 2026 supertoq
;  LICENSE: BSD 3-Clause "Modified BSD License"
;
;  Plays PSID files (.sid) directly from a USB stick or SD card via the
;  Ultimate Command Interface (UCI).  
;  ["Command Interface" must be enabled in the Ultimate menu]
;
;  Assemble:  64tass -C sidplayer.asm -o sidplayer.prg
;                 (sp_browser.asm, sp_playlist.asm, sp_pledit.asm,
;                 sp_plfile.asm, sp_snoop.asm, sp_uci.asm and the
;                 visualization (VIS_FILE, e.g. viz_sid_pegel.asm) in the
;                 same folder)
;
;  Keys (as in the other programs: F3 load, F1 save):
;    F3            file browser: RETURN plays the file at once,
;                  + appends it to the playlist (on a folder: all SID
;                  files in it), RETURN on .que loads a playlist
;    F1            playlist: play, move, remove, clear,
;                  S save
;    CRSR > / <    next / previous tune of the playlist
;    + / -         next / previous subtune
;    SPACE         pause / resume
;    F7            quit (confirm with Y)
;
;  Memory:
;    $0100-$017F   visualization: sparks and embers or levels (lower
;                  stack page)
;    $0200-$023F   sprite: label 6581 / 8580
;    $02C0-$02FF   sprite: left chip pins
;    $0340-$03FF   sprites: right pins, notch, dimples of the chip
;    $0400-$07FF   screen
;    $0800-$9BFF   the loaded tune (at startup briefly the startup
;                  routines: chip detection, sprite setup)
;    $9C00-$9FFF   program, part D: key caps, fade-out, draw list,
;                  snooping stubs (since 0.2.0)
;    $A000-$BFFF   program (RAM under the BASIC ROM, BASIC is off)
;    $C000-$CFFF   IRQ, tune calls, UCI, playlist editing, effects,
;                  followed by variables and buffers
;    $D000-$DFFF   playlist: entries and folders (RAM under the I/O)
;    $E000-$F4DF   browser folder list (167 entries, RAM under the
;                  KERNAL; without PL_FILES up to $F7DF, 191 entries)
;    $F4F3-$F5FF   SID register copy with room for any index
;                  (SID_SNOOP, sp_snoop.asm, since 0.2.22; without
;                  PL_FILES $F7F3-$F8FF)
;    $F600-$FAFF   overlays: scan after loading, playlist save/load
;                  (PL_FILES; without: $F900-$FAFF)
;    $FB00-$FFF9   texts (RAM under the KERNAL, read via tfix)
;  The KERNAL stays enabled (keyboard, IRQ entry).
;  Everything that calls the tune lives from $C000 on: if a tune
;  switches the BASIC ROM on, this code stays visible.
; =====================================================================
        .cpu "6502"
        .enc "ascii"            ; characters as ASCII
        .cdef $00, $ff, $00
        .edef "~", 1            ; ~ in texts: key cap on/off (reversed)

; =====================================================================
;  OPTIONS  -  change as needed before assembling
; =====================================================================
VERSION .macro
        .text "0.9.4"
        .endm

; ---------------- Colours ----------------
;  0 black     1 white     2 red        3 cyan
;  4 purple    5 green     6 blue       7 yellow
;  8 orange    9 brown    10 light red  11 dark grey
; 12 grey     13 light green 14 light blue 15 light grey
; General
COL_BORDER      = 0     ; border
COL_SCREEN      = 0     ; background
COL_TOPBAR      = 10    ; top bar (title line)
COL_STATUS      = 12     ; bottom bar: status line
COL_PROG_DONE   = 7     ; status line as progress bar: played
COL_PROG_REST   = 12    ;   remaining
COL_KEYCAP      = 15    ; key help: keys as reversed caps
COL_INFO        = 15    ; bottom bar: key help
COL_LABEL       = 12    ; labels (Title, Author, Song ...)
COL_VALUE       = 1     ; their values
COL_HINT        = 15    ; hints
; File browser
COL_BR_BORDER   = 0     ; border while the browser is open
COL_BR_PATH     = 10    ; top bar with the path
COL_BR_FOLDER   = 12    ; folders and ..
COL_BR_FILE     = 15    ; files
COL_BR_SELECT   = 1     ; row under the cursor
; Playlist
COL_PL_BORDER   = 0     ; border while the playlist is open
COL_PL_TITLE    = 13    ; top bar
COL_PL_ENTRY    = 15    ; entries
COL_PL_PLAYING  = 7     ; the playing entry
COL_PL_SELECT   = 1     ; row under the cursor
COL_PL_MOVE     = 8     ; entry being moved (M)
COL_PL_KEYS     = 15    ; key help above the status line

; ---------------- Playlist ----------------
DEFAULT_MIN = 3         ; play time per tune, then the next one
DEFAULT_SEC = 20        ; starts: minutes, seconds
AUTO_NEXT   = 1         ; 1 = advance automatically after the play time
PL_REPEAT   = 1         ; 1 = restart after the last tune
PL_STEP     = 1         ; 1 = cursor moves down after + in the browser
PL_FILES    = 1         ; 1 = save (S) and load (.que) playlists.
                        ; Costs 24 browser entries (167 instead of 191)
PROGRESS_BAR = 1        ; 1 = status line shows the progress of the
                        ; playlist tune (play time)
SILENCE_SKIP = 1        ; 1 = advance to the next tune on silence
                        ; (default 1)
SILENCE_SEC  = 12       ; silence in seconds (1-255)
FADE_OUT     = 1        ; 1 = fade out at the end of the play time
FADE_SEC     = 5        ; fade-out duration in seconds (1-60)
GAP_SEC      = 2        ; then silence in seconds (0-4)
        .cerror FADE_SEC < 1 || FADE_SEC > 60, "FADE_SEC: 1-60"
        .cerror GAP_SEC > 4, "GAP_SEC: 0-4"
SID_SNOOP    = 1        ; 1 = snoop the tune's writes to voices 1 and 2
                        ; (sp_snoop.asm, since 0.2.19): silence only
                        ; when all voices are silent; visualization
                        ; levels without voice 3.  0 = voice 3 only
                        ; (if a tune misbehaves)
        .cerror SILENCE_SEC < 1 || SILENCE_SEC > 255, "SILENCE_SEC: 1-255"

; ---------------- Visualization ----------------
; The animation file uses rows 6-21
;
; VIS_FILE = "viz_sid_funken.asm"        ; SID chip with spark animation
VIS_FILE = "viz_sid_pegel.asm"        ; SID chip with level animation

; ---------------- Miscellaneous ----------------
LOAD_FLASH  = 1         ; 1 = border flashes while loading
START_FOLDER .macro     ; start folder of the browser
        .text "/"
        .endm

; =====================================================================
;  End of options
; =====================================================================

; ---------------- Memory ----------------
SCREEN  = $0400                 ; screen memory
STAT    = SCREEN+23*40          ; status line
INFO    = SCREEN+24*40          ; info line
BROWS   = 22                    ; list rows in the browser
BLIST   = $e000                 ; list under the KERNAL
        .if SID_SNOOP
SHZONE  = $0d + 256             ; SID register copy with room for
        .else                   ; any index (sp_snoop.asm, since 0.2.22)
SHZONE  = 0
        .endif
BMAX    = (OVBASE - SHZONE - BLIST) / BRECL ; entries up to the copy or the
                                ; overlays
        .cerror BMAX > 255, "BMAX too large"
TBUFL   = 57                    ; texts: 40 characters plus ~ characters
BRECL   = 32                    ; bytes per list entry
BNAME   = 28                    ; name characters in the list
NMAX    = 63                    ; longest file or folder name
PMAX    = 79                    ; longest path for display
BSTK    = 16                    ; saved cursors (folder depth)
TUNEMIN = $0800                 ; tune: lowest load address
TUNEMAX = $9c00                 ; tune: must end below (part D)

; Program zero page.  Before each tune call this area is swapped with
; the tune's copy and back afterwards.  Since 0.2.6 only 14 bytes:
; pointers never used at the same time share cells (saves time with
; fast tunes).
ZPB     = $40
ZPN     = 14
p       = ZPB
q       = ZPB+2
r       = ZPB+4
sc      = ZPB+6                 ; pointer into the screen
cc      = ZPB+8                 ; pointer into the colour RAM
ms      = ZPB+10                ; playlist move, overlays: from
md      = ZPB+12                ;   and to
ur      = ms                    ; UCI: read the response (never at the
ux      = md                    ;   same time as moving, overlay swap, tfix)
tq      = ms                    ; tfix: read text under the KERNAL
; Progress bar and pb_s60 (main loop only; calls nothing that uses
; these cells)
pbl     = ZPB                   ; limit in seconds (2)
pb2     = ZPB+2                 ; twice the limit (2)
pbe     = ZPB+4                 ; play time * 40 (3)
pbt     = ZPB+7                 ; temporary (3)

; Substitute characters (screen codes) for unprintable characters
ALT_LBRACE      = 168
ALT_RBRACE      = 169
ALT_TILDE       = 173
ALT_BACKTICK    = 167
ALT_PIPE        = 93
ALT_UNDERSCORE  = 100
ALT_BACKSLASH   = 28
ALT_CARET       = 30
ALT_OTHER       = 174

; ---------------- Constants ----------------
UCI_CTRL = $df1c                ; write: control, read: state
UCI_CMD  = $df1d                ; write: command, read: ID ($C9)
UCI_DATA = $df1e                ; read: response data
UCI_STAT = $df1f                ; read: status text
GETIN   = $ffe4
SCNKEY  = $ff9f
UDTIM   = $ffea
KSTOP   = $ffe1
KIRQ    = $ea31                 ; KERNAL IRQ (with keyboard)
KIRQEND = $ea81                 ; end of IRQ (restore registers, RTI)
SID     = $d400

; Screen rows
R_TITLE = 2
R_AUTH  = 3
R_REL   = 4
R_SONG  = 5                     ; Song, Time and List in one row
C_TIME  = 12
C_LIST  = 28
VCOL    = 8                     ; column of the values

at      .macro                  ; write position and colour
        lda #\1
        ldy #\2
        jsr k_goto
        lda #\3
        sta pcol
        .endm
puts    .macro
        ldx #<\1
        ldy #>\1
        jsr k_puts
        .endm

; ---------------- BASIC start line ----------------
        * = $0801
        .word (+), 2026
        .null $9e, format("%d", boot)
+       .word 0

; Copy the program to its place ($A000, $C000, ...), then start
boot    sei
        lda #$36                ; BASIC ROM off
        sta $01
        lda #<blka_src
        sta $fb
        lda #>blka_src
        sta $fc
        lda #<$a000
        sta $fd
        lda #>$a000
        sta $fe
        ldx #BLKA_PAGES
        jsr bcopy
        lda #<blkc_src
        sta $fb
        lda #>blkc_src
        sta $fc
        lda #<$c000
        sta $fd
        lda #>$c000
        sta $fe
        ldx #BLKC_PAGES
        jsr bcopy
        lda #<blkt_src          ; texts to RAM under the KERNAL
        sta $fb
        lda #>blkt_src
        sta $fc
        lda #<TXTBASE
        sta $fd
        lda #>TXTBASE
        sta $fe
        ldx #BLKT_PAGES
        jsr bcopy
        lda #<blko_src          ; overlays to RAM under the KERNAL
        sta $fb
        lda #>blko_src
        sta $fc
        lda #<OVBASE
        sta $fd
        lda #>OVBASE
        sta $fe
        ldx #BLKO_PAGES
        jsr bcopy
        lda #<blkd_src          ; part D to $9C00
        sta $fb
        lda #>blkd_src
        sta $fc
        lda #<DBASE
        sta $fd
        lda #>DBASE
        sta $fe
        ldx #BLKD_PAGES
        jsr bcopy
        jmp start

; PAL or NTSC: find the highest raster line (IRQ must be off; startup
; only, therefore in the startup area)
palntsc
-       lda $d012
-       cmp $d012
        beq -
        bmi --
        cmp #$20                ; PAL: $37 (line 311), NTSC: $05/$06
        lda #50
        bcs +
        lda #60
+       sta fps
        rts
        .dsection vboot         ; startup routines (viz_*.asm), run once
; CIA 2: timer A underflows once per frame (PAL 63*312, NTSC 65*263
; cycles), timer B counts these underflows from $FFFF.  No NMIs.
cia2init
        lda #$7f
        sta $dd0d
        lda #0
        sta $dd0e
        sta $dd0f
        ldx #<(63*312-1)
        ldy #>(63*312-1)
        lda fps
        cmp #60
        bne +
        ldx #<(65*263-1)
        ldy #>(65*263-1)
+       stx $dd04
        sty $dd05
        lda #$ff
        sta $dd06
        sta $dd07
        sta fblo
        sta fbhi
        lda #$51                ; timer B: counts underflows of A, load, start
        sta $dd0f
        lda #$11                ; timer A: load, start, continuous
        sta $dd0e
        lda #$5a                ; seed the random generator (vrand)
        sta vrnd
        lda #0                  ; draw list empty (vput, vizdraw)
        sta dln
        sta eln
        .if SID_SNOOP
        ldx #SHN-1              ; clear the SID register copy (sp_snoop)
-       sta SH,x
        dex
        bpl -
        .endif
        rts

bcopy   ldy #0
-       lda ($fb),y
        sta ($fd),y
        iny
        bne -
        inc $fc
        inc $fe
        dex
        bne -
        rts

; =====================================================================
;  Part A: program from $A000
; =====================================================================
blka_src
        .logical $a000

start   ldx #$ff
        txs
        lda #<vstart            ; clear the variables
        sta p
        lda #>vstart
        sta p+1
        ldy #0
-       lda p+1
        cmp #>vend
        bcc +
        lda p
        cmp #<vend
        bcs ++
+       lda #0
        sta (p),y
        inc p
        bne -
        inc p+1
        bne -
+       lda #<nmiret            ; NMI vector in RAM under the KERNAL
        sta $fffa               ; (effective only while the KERNAL is
        lda #>nmiret            ; banked out for the lists)
        sta $fffb
        lda #COL_SCREEN
        sta $d021
        lda #$17                ; character set upper/lower case
        sta $d018
        lda #$80                ; lock C=+SHIFT switching
        sta $0291
        jsr pl_clear            ; empty playlist (enables IRQs)
        sei
        jsr palntsc
        jsr cia2init            ; frame counter, draw list, random seed
        jsr vz_boot             ; visualization (VIS_FILE)
        jsr irqvbi
        cli
        jsr clrscr
        jsr k_title
        jsr fb_init
        jsr drawmain
        jsr ststate

; Main loop: display and keyboard once per frame
mainlp  jsr frame
        jsr vizdraw             ; draw the visualization at once (frame
                                ; is computed), then everything else
        .if !PROGRESS_BAR       ; (with PROGRESS_BAR progbar draws the
        jsr vis                 ; play time, only on a new second)
        .endif
        jsr vz_frame
        jsr progbar
        jsr autochk             ; playlist: play time over?
        jsr SCNKEY
        jsr GETIN
        cmp #0
        beq mainlp
        ldx #nmkeys-1
-       cmp mkeys,x
        beq +
        dex
        bpl -
        bmi mainlp
+       txa
        asl
        tax
        lda mkhand+1,x
        pha
        lda mkhand,x
        pha
        rts
; F3 browser, F1 playlist, + - subtune, SPACE, CRSR > <, F7 quit
; (save playlist: S in the playlist)
mkeys   .byte $86, $85, '+', '-', ' ', $1d, $9d, $88
nmkeys  = * - mkeys
mkhand  .word k_load-1, k_list-1, k_next-1, k_prev-1
        .word k_space-1, k_pnext-1, k_pprev-1, k_quit-1

; + / -: subtune
k_next  lda hastune
        beq k_rt
        lda song
        cmp songs
        bcs k_rt
        inc song
        bne k_start
k_prev  lda hastune
        beq k_rt
        lda song
        cmp #2
        bcc k_rt
        dec song
k_start jsr startsong
k_show  jsr drawmain
        jsr ststate
k_rt    jmp mainlp
; SPACE: pause / resume (stopped: from the start)
k_space jsr spctog
        jmp k_show

; SPACE (main screen, browser, playlist): pause / resume, stopped:
; from the start.  Nothing without a tune.
spctog  lda hastune
        beq st_rt
        lda paused
        bne +
        lda playing
        beq ++
        jmp pausesong
+       jmp resumesong
+       jmp startsong
st_rt   rts

; F3: show the file browser, then load and play the file
k_load  jsr browse
        bcs +                   ; STOP, F3, F1 or error
        jsr brplay              ; RETURN: play (playlist or single)
        jmp k_pres
+       lda bf5                 ; F1 in the browser: straight to the playlist
        bne k_list
        jmp k_show
k_err   jsr drawmain            ; error: show the message
        jsr stclear
        ldx lmsg
        ldy lmsg+1
        jsr stmsg
        jmp mainlp

; F1: playlist
k_list  jsr plview
; Evaluate the result of plview, pl_next, pl_prev
k_pres
        .if PL_FILES
        cmp #4                  ; playlist loaded: show it
        beq k_list
        .endif
        cmp #2
        beq k_err
        cmp #3
        bne k_show
        jsr drawmain            ; end of the playlist
        jsr stclear
        #msg m_plend
        jmp mainlp
; CRSR > / <: next / previous tune of the playlist
k_pnext lda #0
        jsr pl_next
        cmp #0
        beq k_rt
        bne k_pres
k_pprev jsr pl_prev
        cmp #0
        beq k_rt
        bne k_pres

; F7: quit after confirmation.  The music keeps playing meanwhile.
k_quit  ldx #<m_qexit
        ldy #>m_qexit
        jsr confirm
        bcc +
        jsr ststate
        jmp mainlp
+       sei                     ; sound off, reset
        jsr sidoff
        jmp $fce2

; autochk (play time, fade-out, silence): part D

; Show the file browser (look for the UCI again if needed).
; Carry clear: file selected (nbuf/nlen, folder changed)
browse  lda #0                  ; 1 = left with F1
        sta bf5
        lda ucion
        bne +
        jsr fb_init
        lda ucion
        bne +
        sec
        rts
+       lda #0                  ; chip sprites off (the browser draws itself)
        sta $d015
        jmp fb_select

; Load and play file nbuf/nlen from the current folder
; (selected directly, not from the playlist)
playdir lda #0
        sta plon
; Load and play file nbuf/nlen from the current folder.
; Carry set: error, lmsg points to the message
playfile
        jsr stopsong
        jsr clrscr
        jsr k_title
        jsr stclear
        #msg m_loading
        jsr stname
        jsr loadsid
        bcs +
        jsr startsong
        clc
+       rts

; Confirmation X/Y in the status line.  Carry clear: Y pressed
confirm txa
        jsr stshowm
        jsr getkey
        cmp #'Y'
        beq +
        cmp #$d9                ; SHIFT+Y
        beq +
        sec
        rts
+       clc
        rts

; Message A/Y (low/high) to the status line
stshowm sta cfq
        sty cfq+1
        jsr stclear
        ldx cfq
        ldy cfq+1
        jmp stmsg

; A in decimal to numbuf: 3 characters, leading zeros as spaces
dec3    ldx #'0'
-       cmp #100
        bcc +
        sbc #100
        inx
        bne -
+       stx numbuf
        ldx #'0'
-       cmp #10
        bcc +
        sbc #10
        inx
        bne -
+       stx numbuf+1
        ora #'0'
        sta numbuf+2
        lda numbuf
        cmp #'0'
        bne +
        lda #' '
        sta numbuf
        lda numbuf+1
        cmp #'0'
        bne +
        lda #' '
        sta numbuf+1
+       rts

; A in decimal to the status line
stnum   jsr dec3
        ldy #0
-       lda numbuf,y
        cmp #' '
        beq +
        sty kidx
        jsr stputc
        ldy kidx
+       iny
        cpy #3
        bne -
        rts

; Status line according to the state
ststate jsr stclear
        lda ucion
        bne +
        #msg m_nouci
        rts
+       lda hastune
        bne +
        #msg m_ready
        rts
+       lda playing
        bne +
        lda paused
        beq ++
        #msg m_pause
        rts
+       #msg m_play
        jmp streason            ; reason for the last advance
+       #msg m_stop
        rts

; ---------------------------------------------------------------------
;  Timing and keyboard
; ---------------------------------------------------------------------
; Wait for the next frame (raster line 248, lower border) and count
; the play time.  Independent of the IRQ, which belongs to the music.
frame
-       jsr fr_vis              ; wait until the beam is in the visible
        bcs -                   ; area (lines 50-247) ...
-       jsr fr_vis              ; ... and until it has left it
        bcc -
        jsr frdelta             ; how many frames since the last time?
        beq fr_end              ; (counter in CIA 2, see cia2init)
fr_one
        .if SID_SNOOP
        jsr vsim                ; envelopes of voices 1 and 2
        .endif
        lda playing
        beq +
        .if SILENCE_SKIP
        .if FADE_OUT
        lda fpat                ; tune volume 0: silent
        beq fr_vol
        lda d418s
        and #$0f
        beq fr_sil
fr_vol
        .endif
        lda SID+$1c             ; silence: envelope of voice 3 is 0,
        .if SID_SNOOP           ; since 0.2.19 also those of voices 1 and 2
        ora elev
        ora elev+1
        .endif
        beq fr_sil
        lda #1                  ; sound: a voice was active, reset counter
        sta sqact
        lda #0
        sta sqfr
        sta sqsec
        beq fr_tim
fr_sil  inc sqfr
        lda sqfr
        cmp fps
        bcc fr_tim
        lda #0
        sta sqfr
        lda sqsec
        cmp #255
        beq fr_tim
        inc sqsec
fr_tim
        .endif
        inc fcnt
        lda fcnt
        cmp fps
        bcc +
        lda #0
        sta fcnt
        inc tsec
        lda tsec
        cmp #60
        bcc +
        lda #0
        sta tsec
        inc tmin
+       dec nfrc
        bne fr_one
fr_end  rts

; Status line: Playing. Quiet Ns (sqshow = 0: Playing. only)
stquiet jsr stclear
        #msg m_play
        lda sqshow
        beq +
        #msg m_quiet
        lda sqshow
        jsr stnum
        lda #'s'
        jsr stputc
+       rts

; After Playing.: why it last advanced (once)
streason
        lda nreason             ; since 0.2.2: Playing! instead of Skipped: ...
        beq sr_rt
        lda #0
        sta nreason
        lda #'!'
        jmp stputc
sr_rt   rts

; Carry clear: raster line 50-247 (visible area).  Since 0.2.1;
; before, frame waited for the window $F8-$FF (8 lines).  A 4x speed
; tune whose calls run in sync with the frame could cover this window
; every time: the screen froze.
fr_vis  lda $d011
        bmi fv_no               ; line 256-311
        lda $d012
        cmp #50
        bcc fv_no
        cmp #248                ; carry clear: below 248
        rts
fv_no   sec
        rts

; Wait for a key (A = key).  The keyboard is scanned here directly,
; once per frame.
getkey  jsr frame
        jsr SCNKEY
        jsr GETIN
        cmp #0
        beq getkey
        rts

; RUN/STOP pressed?  Z set: yes
stopchk jsr UDTIM
        jmp KSTOP


; ---------------------------------------------------------------------
;  IRQ sources
; ---------------------------------------------------------------------
; Own IRQ, once per frame (raster line 0).  Leaves SEI set.
irqvbi  sei
        lda #$7f                ; CIA 1: no IRQs
        sta $dc0d
        lda $dc0d
        lda #<ourirq
        sta $0314
        lda #>ourirq
        sta $0315
        lda $d011
        and #$7f
        sta $d011
        lda #0
        sta $d012
        lda #$01
        sta $d01a
        lda #$ff
        sta $d019
        rts

; CIA 1 timer A as after power-on (60 Hz), no raster IRQ
irqcia  sei
        lda #0
        sta $d01a
        lda #$ff
        sta $d019
        lda #$7f
        sta $dc0d
        lda #$25                ; PAL: $4025
        ldx #$40
        ldy fps
        cpy #60
        bne +
        lda #$95                ; NTSC: $4295
        ldx #$42
+       sta $dc04
        stx $dc05
        lda #$11                ; load and start the timer
        sta $dc0e
        lda #$81
        sta $dc0d
        lda $dc0d
        rts

sidoff  ldx #$18
        lda #0
-       sta SID,x
        dex
        bpl -
        rts

; ---------------------------------------------------------------------
;  Playback
; ---------------------------------------------------------------------
; Start subtune song
startsong
        sei
        lda #0
        sta playing
        sta paused
        jsr sidoff
        lda lplay
        ora lplay+1
        bne ss_own
        lda #2                  ; play address 0: the tune brings
        sta spd                 ; its own IRQ
        jsr irqcia
        lda #<KIRQ
        sta $0314
        lda #>KIRQ
        sta $0315
        jmp ss_init
ss_own  lda lplay
        sta playjsr+1
        lda lplay+1
        sta playjsr+2
        jsr getspeed
        sta spd
        cmp #0
        bne +
        jsr irqvbi
        jmp ss_init
+       jsr irqcia
        lda #<ourirq
        sta $0314
        lda #>ourirq
        sta $0315
ss_init lda linit
        sta initjsr+1
        lda linit+1
        sta initjsr+2
        ldx song
        dex
        txa
        jsr callinit
        lda #0
        sta sqact               ; restart silence detection
        sta sqfr
        sta sqsec
        sta sqshow
        .if SID_SNOOP
        sta elev                ; voices 1 and 2: restart (init writes
        sta elev+1              ; the registers again)
        sta SH+4
        sta SH+11
        .endif
        sta fstate              ; restart the fade-out
        sta fcnt2
        sta fcnt
        sta tsec
        sta tmin
        jsr frdelta             ; do not count load and init time
        lda #1
        sta playing
        cli
        rts

; Stop the music, own IRQ back
stopsong
        sei
        lda #0
        sta playing
        sta paused
        jsr irqvbi
        jsr sidoff
        cli
        rts

; Pause: stop calling the play routine, volume 0.  If the tune brings
; its own IRQ (play address 0), its IRQ vector is saved and replaced by
; the own IRQ (which calls nothing).
pausesong
        sei
        lda #0
        sta playing
        lda #1
        sta paused
        lda spd
        cmp #2
        bne +
        lda $0314
        sta psv
        lda $0315
        sta psv+1
        lda #<ourirq
        sta $0314
        lda #>ourirq
        sta $0315
+       lda #0
        sta SID+$18
        cli
        rts
; Resume after pause.  Volume: the tune's value with redirected $D418,
; otherwise 15 (most tunes write $D418 continuously).
resumesong
        sei
        jsr vres
        lda spd
        cmp #2
        bne +
        lda psv
        sta $0314
        lda psv+1
        sta $0315
+       lda #0
        sta paused
        lda #1
        sta playing
        cli
        rts

; RETURN on a file in the browser (name in nbuf/nlen, current folder):
; always plays it as a single tune (since 0.9.23; the playlist starts
; from the playlist view or with CRSR).  A afterwards: 1 = playing,
; 2 = error (lmsg)
brplay
        .if PL_FILES
        lda brec                ; playlist file (.que): load
        cmp #4
        bne +
        jsr plload
        lda #4                  ; then show the playlist
        rts
+
        .endif
        jsr playdir
        lda #1
        bcc +
        lda #2
+       rts

; Subtune speed from the header: A = 0 frame (VBI), 1 CIA timer.
; Bit n of the 32-bit field (n = subtune - 1, at most 31)
getspeed
        ldx song
        dex
        cpx #32
        bcc +
        ldx #31
+       txa
        and #7
        tay
        txa
        lsr
        lsr
        lsr
        sta kn
        lda #3
        sec
        sbc kn
        tax
        lda hdr+$12,x
        and bitmask,y
        beq +
        lda #1
+       rts
bitmask .byte 1,2,4,8,16,32,64,128

; ---------------------------------------------------------------------
;  Load a SID file (name in nbuf/nlen, current folder).
;  Carry set: error, lmsg points to the message
; ---------------------------------------------------------------------
loadsid lda #0
        sta phase
        sta hcnt
        sta lerr
        sta lacnt
        jsr uopenr              ; open for reading
        bcc +
        jmp ld_uerr
+
        lda #$07                ; FILE_INFO: file size
        jsr ucmd
        jsr ucirun
        bcc +
ld_cej  jmp ld_cerr
+       jsr uciok
        bcs ld_cej
        lda URBUF+2             ; 64 KB or more: not a tune
        ora URBUF+3
        beq +
        lda #6
        sta lerr
        jmp ld_ferr
+       lda URBUF
        sta usize
        lda URBUF+1
        sta usize+1
ld_lp   lda usize               ; anything left to read?
        ora usize+1
        beq ld_done
        lda #<$4000             ; chunk: at most 16 KB
        sta uchk
        lda #>$4000
        sta uchk+1
        lda usize+1
        cmp #>$4000
        bcs +
        lda usize               ; remainder is smaller
        sta uchk
        lda usize+1
        sta uchk+1
+       lda #$04                ; READ_DATA
        jsr ucmd
        lda uchk
        jsr uaddb
        lda uchk+1
        jsr uaddb
        lda #<cb_sid
        sta ucbv
        lda #>cb_sid
        sta ucbv+1
        lda #0
        sta rdcnt
        sta rdcnt+1
        jsr ucirun
        bcs ld_cerr
        lda lerr
        bne ld_ferr
        jsr uciok
        bcs ld_cerr
        lda rdcnt               ; nothing received: error
        ora rdcnt+1
        bne +
        lda #7
        sta lerr
        bne ld_ferr
+       sec                     ; remainder = remainder - read
        lda usize
        sbc rdcnt
        sta usize
        lda usize+1
        sbc rdcnt+1
        sta usize+1
        bcs ld_lp               ; (more than expected: done)
ld_done jsr uclose
        lda phase               ; data must have started
        cmp #2
        beq ld_good
        lda #5
        sta lerr
        bne ld_msg
ld_ferr jsr uclose
ld_msg  ldx lerr
        lda errlo-1,x
        sta lmsg
        lda errhi-1,x
        sta lmsg+1
        jmp ld_fail
ld_cerr jsr ukeep               ; keep the UCI message, close
        jsr uclose
        jmp +
ld_uerr jsr ukeep
+       lda #<msgbuf
        sta lmsg
        lda #>msgbuf
        sta lmsg+1
ld_fail lda #COL_BORDER
        sta $d020
        sec
        rts

; Loaded: take over and evaluate the header
ld_good ldx #127
-       lda hnew,x
        sta hdr,x
        dex
        bpl -
        lda dst
        sta lend
        lda dst+1
        sta lend+1
        lda hdr+$0b             ; init address (0 = load address)
        sta linit
        lda hdr+$0a
        sta linit+1
        ora linit
        bne +
        lda lload
        sta linit
        lda lload+1
        sta linit+1
+       lda hdr+$0d             ; play address (0 = own IRQ)
        sta lplay
        lda hdr+$0c
        sta lplay+1
        lda hdr+$0f             ; number of subtunes
        ldx hdr+$0e
        beq +
        lda #255
+       cmp #0
        bne +
        lda #1
+       sta songs
        lda hdr+$11             ; start subtune
        beq +
        cmp songs
        bcc ++
        beq ++
+       lda #1
+       sta song
        lda #1
        sta hastune
        jsr snpatch             ; redirect $D418 and voices 1/2 (sp_snoop)
        lda #COL_BORDER
        sta $d020
        clc
        rts

uclose  lda #$03                ; CLOSE_FILE
        jsr ucmd
        jmp ucirun

; One data block from READ_DATA (URBUF, length url).
; phase 0: collect the header (up to the data offset doff)
; phase 1: two bytes load address (if the header holds 0)
; phase 2: copy data to the load address
; Carry set: error (lerr), stop reading
cb_sid
        .if LOAD_FLASH
        inc $d020               ; border flashes as indicator
        .endif
        clc
        lda rdcnt
        adc url
        sta rdcnt
        lda rdcnt+1
        adc url+1
        sta rdcnt+1
        lda #<URBUF
        sta r
        lda #>URBUF
        sta r+1
        lda url
        sta kcnt
        lda url+1
        sta kcnt+1
cs_lp   lda kcnt
        ora kcnt+1
        bne +
        clc
        rts
+       lda phase
        cmp #2
        bne +
        jmp cs_bulk
+       ldy #0                  ; fetch one byte
        lda (r),y
        sta kb
        #inc16 r
        lda kcnt
        bne +
        dec kcnt+1
+       dec kcnt
        lda phase
        bne cs_la
        ldx hcnt                ; header
        cpx #128
        bcs +
        lda kb
        sta hnew,x
+       inc hcnt
        lda hcnt
        cmp #8
        bcc cs_lp
        bne +
        jsr chkhdr              ; check signature and data offset
        bcs cs_fail
+       lda hcnt
        cmp doff
        bne cs_lp
        lda hnew+8              ; header complete: load address
        ora hnew+9
        bne +
        lda #1                  ; precedes the data
        sta phase
        bne cs_lp
+       lda hnew+9
        sta dst
        lda hnew+8
        sta dst+1
        jmp cs_set
cs_la   ldx lacnt
        lda kb
        sta dst,x
        inc lacnt
        cpx #1
        beq cs_set
        jmp cs_lp
cs_set  lda dst+1
        cmp #>TUNEMIN
        bcs +
        lda #3
        sta lerr
        bne cs_fail
+       lda dst
        sta lload
        lda dst+1
        sta lload+1
        lda #2
        sta phase
        jmp cs_lp
cs_fail sec
        rts
cs_bulk clc                     ; end = target + length, must fit
        lda dst
        adc kcnt
        sta tmpe
        lda dst+1
        adc kcnt+1
        sta tmpe+1
        bcs cs_big
        cmp #>TUNEMAX
        bcc cs_cp
        bne cs_big
        lda tmpe
        bne cs_big
cs_cp   lda #0                  ; the old tune is gone from here on
        sta hastune
        lda dst
        sta p
        lda dst+1
        sta p+1
        ldy #0
        ldx kcnt+1
        beq cs_r
-       lda (r),y
        sta (p),y
        iny
        bne -
        inc r+1
        inc p+1
        dex
        bne -
cs_r    ldx kcnt
        beq cs_e
-       lda (r),y
        sta (p),y
        iny
        dex
        bne -
cs_e    lda tmpe
        sta dst
        lda tmpe+1
        sta dst+1
        clc
        rts
cs_big  lda #4
        sta lerr
        sec
        rts

; Check the first 8 header bytes: "PSID", data offset $76-$80.
; Carry set: error (lerr)
chkhdr  ldx #3
-       lda hnew,x
        cmp m_psid,x
        bne ch_no
        dex
        bpl -
        lda hnew+6
        bne ch_bad
        lda hnew+7
        cmp #$76
        bcc ch_bad
        cmp #$81
        bcs ch_bad
        sta doff
        clc
        rts
ch_no   ldx #3                  ; RSID?
-       lda hnew,x
        cmp m_rsid,x
        bne ch_bad
        dex
        bpl -
        lda #2
        sta lerr
        sec
        rts
ch_bad  lda #1
        sta lerr
        sec
        rts
m_psid  .text "PSID"
m_rsid  .text "RSID"

errlo   .byte <e_nosid, <e_rsid, <e_low, <e_big, <e_short, <e_big, <e_nodata
errhi   .byte >e_nosid, >e_rsid, >e_low, >e_big, >e_short, >e_big, >e_nodata

; ---------------------------------------------------------------------
;  Screen: basic routines
; ---------------------------------------------------------------------
clrscr  lda #0                  ; sprites off (on only on the main screen)
        sta $d015
        ldx #0
-       lda #$20
        sta SCREEN,x
        sta SCREEN+$100,x
        sta SCREEN+$200,x
        sta SCREEN+$2e8,x
        lda #COL_VALUE
        sta $d800,x
        sta $d900,x
        sta $da00,x
        sta $dae8,x
        inx
        bne -
        lda #23                 ; colours of the two bottom rows
        sta drow2
        lda #COL_STATUS
        jsr rowcol
        lda #22
        sta drow2
        lda #COL_INFO
        jsr rowcol
        lda #24
        sta drow2
        lda #COL_INFO
        jsr rowcol
        lda #COL_BORDER
        sta $d020
        rts

; Write position: row A, column Y (sets sc, cc, scol)
k_goto  sty scol
        tay
        jmp vrowp

; Screen code A in colour pcol at the write position (X preserved)
k_putsc ldy scol
        cpy #40
        bcs +
        sta (sc),y
        lda pcol
        sta (cc),y
        inc scol
+       rts

; Character A (ASCII) at the write position (X becomes 0)
k_putc  jsr a2s
        ora pinv
        jmp k_putsc

; Text X/Y (low/high, 0-terminated) at the write position
k_puts  jsr tfix
        stx r
        sty r+1
        ldy #0
-       lda (r),y
        beq +
        sty kidx
        jsr k_putc
        ldy kidx
        iny
        bne -
+       rts

; Header field: at most 32 characters from X/Y, 0-terminated
k_putn  stx r
        sty r+1
        ldy #0
-       cpy #32
        beq +
        lda (r),y
        beq +
        sty kidx
        jsr k_putc
        ldy kidx
        iny
        bne -
+       rts

; Spaces up to column A
k_spto  sta kend
-       lda scol
        cmp kend
        bcs +
        lda #' '
        jsr k_putc
        jmp -
+       rts

; A as two hex digits
k_phex  pha
        lsr
        lsr
        lsr
        lsr
        jsr kh_d
        pla
        and #$0f
kh_d    cmp #10
        bcc +
        adc #6                  ; A-F (carry is set)
+       adc #'0'
        jmp k_putc

; A in decimal (0-255) without leading zeros
k_pdec  jsr dec3
        ldy #0
-       lda numbuf,y
        cmp #' '
        beq +
        sty kidx
        jsr k_putc
        ldy kidx
+       iny
        cpy #3
        bne -
        rts

; A in decimal, two digits (00-99)
k_p2    jsr dec3
        lda numbuf+1
        cmp #' '
        bne +
        lda #'0'
+       jsr k_putc
        lda numbuf+2
        jmp k_putc

; Title line (row 0, reversed)
k_title #at 0, 0, COL_TOPBAR
        lda #$80
        sta pinv
        #puts m_title
        lda hastune             ; right: SID addresses of the tune
        beq kt_end
        ldx #0                  ; additional SIDs (PSID v3 / v4)
        lda hdr+5
        cmp #3
        bcc kt_n
        lda hdr+$7a
        jsr sidok
        bcs kt_n
        sta sids
        inx
        lda hdr+5
        cmp #4
        bcc kt_n
        lda hdr+$7b
        jsr sidok
        bcs kt_n
        sta sids+1
        inx
kt_n    stx nsid
        lda #34                 ; right-aligned: 39 - 5 - 6 per extra SID
-       dex
        bmi +
        sec
        sbc #6
        jmp -
+       jsr k_spto
        lda #$d4                ; always $D400
        sta padh
        lda #0
        sta padl
        jsr k_padr
        lda #0
        sta kidx2
-       lda kidx2
        cmp nsid
        beq kt_end
        lda #' '
        jsr k_putc
        ldy kidx2
        lda sids,y              ; $xy -> $Dxy0
        pha
        lsr
        lsr
        lsr
        lsr
        ora #$d0
        sta padh
        pla
        asl
        asl
        asl
        asl
        sta padl
        jsr k_padr
        inc kidx2
        jmp -
kt_end  lda #40
        jsr k_spto
        lda #0
        sta pinv
        rts

; Print address padh/padl as $XXXX
k_padr  lda #'$'
        jsr k_putc
        lda padh
        jsr k_phex
        lda padl
        jmp k_phex

; Valid address of an additional SID in the header?  ($42-$7F or
; $E0-$FE, even).  Carry clear: yes, A unchanged
sidok   tay
        and #1
        bne sk_no
        tya
        cmp #$42
        bcc sk_no
        cmp #$80
        bcc sk_ok
        cmp #$e0
        bcc sk_no
        cmp #$ff
        bcs sk_no
sk_ok   tya
        clc
        rts
sk_no   sec
        rts

; ---------------------------------------------------------------------
;  Main screen
; ---------------------------------------------------------------------
drawmain
        jsr clrscr
        jsr k_title
        lda #<m_info
        ldy #>m_info
        jsr infopg
        lda #COL_INFO           ; row 22: +/- only if there are subtunes
        ldx #22
        jsr krowset
        lda #<m_info2
        ldy #>m_info2
        ldx songs
        cpx #2
        bcs +
        lda #<m_info3
        ldy #>m_info3
+       jsr keyrow
        jsr vz_show             ; visualization: build the picture
        lda hastune
        bne +
        #at R_TITLE, 0, COL_HINT
        #puts m_notune
        #at R_REL, 0, COL_HINT  ; entries in the playlist
        #puts m_plcnt
        lda plcount
        jmp k_pdec
+       #at R_TITLE, 0, COL_LABEL
        #puts m_ltitle
        #at R_TITLE, VCOL, COL_VALUE
        ldx #<(hdr+$16)
        ldy #>(hdr+$16)
        jsr k_putn
        #at R_AUTH, 0, COL_LABEL
        #puts m_lauth
        #at R_AUTH, VCOL, COL_VALUE
        ldx #<(hdr+$36)
        ldy #>(hdr+$36)
        jsr k_putn
        #at R_REL, 0, COL_LABEL
        #puts m_lrel
        lda #C_LIST             ; video standard from the header (PSID v2+), in
        jsr k_spto              ; the label colour (still set): column 28
        lda hdr+5               ; above List; empty if unknown
        cmp #2
        bcc dm_nc
        lda hdr+$77
        and #$0c                ; 4 PAL, 8 NTSC, $0C both
        beq dm_nc
        lsr
        lsr
        tax
        ldy vidhi-1,x
        lda vidlo-1,x
        tax
        jsr k_puts
dm_nc
        #at R_REL, VCOL, COL_VALUE
        lda #0                  ; release up to column 26 (0.9.26)
        sta hdr+$56+C_LIST-1-VCOL
        ldx #<(hdr+$56)
        ldy #>(hdr+$56)
        jsr k_putn
        #at R_SONG, 0, COL_LABEL    ; Song 1/3   Time 0:12/3:00   List 2/9
        #puts m_lsong
        #at R_SONG, 5, COL_VALUE
        lda song
        jsr k_pdec
        lda #'/'
        jsr k_putc
        lda songs
        jsr k_pdec
        #at R_SONG, C_TIME, COL_LABEL
        #puts m_ltime
        #at R_SONG, C_LIST, COL_LABEL
        #puts m_llist
        #at R_SONG, C_LIST+5, COL_VALUE
        lda #0                  ; position in the playlist (0 = single)
        ldx plon
        beq +
        ldx plcur
        inx
        txa
+       jsr k_pdec
        lda #'/'
        jsr k_putc
        lda plcount
        jsr k_pdec
        lda #$fe                ; redraw the bar (clrscr has set the
        sta pbn                 ; status line colours)
        jmp vis

;---------------------------------------------------------------------
; Status line as progress bar (once per frame on the main screen).
; The line is reversed, so its colour is the background.
; Limit: play time from the playlist, for single tunes the default
; DEFAULT_MIN:DEFAULT_SEC.  First round: the first n characters
; COL_PROG_DONE, the rest COL_PROG_REST, n = 40 * time / limit.
; Once full, it empties from the left in the next round, and so on.
; Without a tune or when stopped: all COL_STATUS.
; Computed only when the second changes.
;---------------------------------------------------------------------
progbar .if PROGRESS_BAR
        lda #$ff                ; $FF = no bar
        ldx hastune
        beq pb_go
        ldx playing             ; playing or paused
        bne +
        ldx paused
        beq pb_go
+       lda pbn                 ; already computed for this second?
        cmp #$fe
        bcs pb_calc
        lda tsec
        cmp pbsec
        bne pb_calc
        lda tmin
        cmp pbmin
        bne pb_calc
        rts
pb_go   jmp pb_set
pb_calc jsr vis                 ; new second: show the play time (since
                                ; 0.2.21 only then; before the calculation:
                                ; vis needs sc/cc = pbt)
        lda tsec
        sta pbsec
        lda tmin
        sta pbmin
        lda tlmin               ; limit in seconds: from the playlist
        ldx tlsec
        ldy plon
        bne +
        lda #DEFAULT_MIN        ; single tune: the default
        ldx #DEFAULT_SEC
+       jsr pb_s60
        lda pbe
        sta pbl
        lda pbe+1
        sta pbl+1
        ora pbl
        bne +
        lda #40                 ; limit 0:00: full
        jmp pb_set
+       lda pbl                 ; twice the limit (one round: full, empty)
        asl
        sta pb2
        lda pbl+1
        rol
        sta pb2+1
        lda tmin                ; play time in seconds
        ldx tsec
        jsr pb_s60
-       lda pbe                 ; remainder after full rounds
        cmp pb2
        lda pbe+1
        sbc pb2+1
        bcc +
        sta pbe+1
        lda pbe
        sbc pb2
        sta pbe
        jmp -
+       lda #0                  ; second half: the bar empties
        sta pbph
        lda pbe
        cmp pbl
        lda pbe+1
        sbc pbl+1
        bcc +
        sta pbe+1
        lda pbe
        sbc pbl
        sta pbe
        lda #$40
        sta pbph
+       lda #0                  ; times 40
        sta pbe+2
        ldx #3                  ; times 8
-       asl pbe
        rol pbe+1
        rol pbe+2
        dex
        bne -
        lda pbe                 ; keep (times 8)
        sta pbt
        lda pbe+1
        sta pbt+1
        lda pbe+2
        sta pbt+2
        asl pbe                 ; times 32
        rol pbe+1
        rol pbe+2
        asl pbe
        rol pbe+1
        rol pbe+2
        clc                     ; 32 + 8 = 40
        lda pbe
        adc pbt
        sta pbe
        lda pbe+1
        adc pbt+1
        sta pbe+1
        lda pbe+2
        adc pbt+2
        sta pbe+2
        ldx #0                  ; n = how often the limit fits
pb_div  cpx #40
        bcs pb_n
        lda pbl
        ora pbl+1
        beq pb_n40
        sec
        lda pbe
        sbc pbl
        sta pbt
        lda pbe+1
        sbc pbl+1
        sta pbt+1
        lda pbe+2
        sbc #0
        bcc pb_n
        sta pbe+2
        lda pbt
        sta pbe
        lda pbt+1
        sta pbe+1
        inx
        bne pb_div
pb_n40  ldx #40
pb_n    txa
        ora pbph                ; bit 6: second half
pb_set  cmp pbn                 ; same as drawn: nothing to do
        beq pb_rt
        sta pbn
        ldx #COL_STATUS         ; no bar: all COL_STATUS
        stx pbt+1
        stx pbt+2
        ldx #0
        cmp #$ff
        beq +
        ldx #COL_PROG_DONE      ; left played, right remaining
        stx pbt+1
        ldx #COL_PROG_REST
        stx pbt+2
        and #$40
        beq pb_len
        ldx #COL_PROG_REST      ; second half: left already empty again
        stx pbt+1
        ldx #COL_PROG_DONE
        stx pbt+2
pb_len  lda pbn
        and #$3f
        tax
+       stx pbt                 ; boundary in the bar
        ldx #39
pb_lp   lda pbt+2
        cpx pbt
        bcs +
        lda pbt+1
+       sta $d800+23*40,x
        dex
        bpl pb_lp
pb_rt   rts
        .else
        rts
        .endif
; A minutes, X seconds -> pbe/pbe+1 = A*60 + X (also for autochk)
pb_s60  stx pbt
        sta pbe
        lda #0
        sta pbe+1
        ldy #2                  ; times 4
-       asl pbe
        rol pbe+1
        dey
        bne -
        lda pbe                 ; keep times 4
        sta pbt+1
        lda pbe+1
        sta pbt+2
        ldy #4                  ; times 64
-       asl pbe
        rol pbe+1
        dey
        bne -
        sec                     ; 64 - 4 = 60
        lda pbe
        sbc pbt+1
        sta pbe
        lda pbe+1
        sbc pbt+2
        sta pbe+1
        clc                     ; + seconds
        lda pbe
        adc pbt
        sta pbe
        bcc +
        inc pbe+1
+       rts

; Show the play time (from the playlist: with limit).  Since 0.2.21
; called from progbar on a new second (every frame without PROGRESS_BAR) and from drawmain
vis     lda hastune
        bne +
        rts
+       #at R_SONG, C_TIME+5, COL_VALUE
        lda tmin
        jsr k_pdec
        lda #':'
        jsr k_putc
        lda tsec
        jsr k_p2
        lda plon
        beq +
        lda #'/'
        jsr k_putc
        lda tlmin
        jsr k_pdec
        lda #':'
        jsr k_putc
        lda tlsec
        jsr k_p2
+       lda #C_LIST
        jmp k_spto

; ---------------------------------------------------------------------
;  File browser and UCI (adapted copies of the module), playlist
; ---------------------------------------------------------------------
        .include "sp_browser.asm"
        .include "sp_playlist.asm"
vz_a0
        .include VIS_FILE       ; visualization (option above)
vz_a1
        .include "sp_snoop.asm" ; SID snooping (since 0.2.19)
        .if PL_FILES
        .include "sp_plfile.asm"
        .endif

; ---------------------------------------------------------------------
;  Services for the visualization (and the main program)
; ---------------------------------------------------------------------
; Random number (8 bit, Galois LFSR).  X and Y preserved
vrand   lda vrnd
        asl
        bcc +
        eor #$1d
+       sta vrnd
        rts

; Row Y: sc = screen, cc = colour RAM
vrowp   lda rowlo,y
        sta sc
        sta cc
        lda rowhi,y
        sta sc+1
        clc
        adc #>($d800-SCREEN)
        sta cc+1
        rts


; ---------------------------------------------------------------------
;  Texts (ASCII, printed via a2s)
; ---------------------------------------------------------------------
; Text X/Y (low/high): if it lies under the KERNAL (from TXTBASE), it
; is copied to tbuf with the KERNAL banked out; X/Y then point to tbuf.
; The I flag is preserved.  A is changed.
tfix    cpy #>TXTBASE
        bcc tf_rt
        stx tq
        sty tq+1
        php
        sei
        lda $01
        pha
        lda #$35                ; KERNAL off, I/O on
        sta $01
        ldy #0
-       lda (tq),y
        sta tbuf,y
        beq +
        iny
        cpy #TBUFL-1
        bne -
        lda #0
        sta tbuf,y
+       pla
        sta $01
        plp
        ldx #<tbuf
        ldy #>tbuf
tf_rt   rts

; Texts read character by character stay here.
; All others live under the KERNAL (part T, from TXTBASE).
m_empty .null "(no folders or SID files)"
m_pal   .null "PAL"               ; video standard (drawmain)
m_ntsc  .null "NTSC"
m_both  .null "P/N"
vidlo   .byte <m_pal, <m_ntsc, <m_both        ; 1 PAL, 2 NTSC, 3 both
vidhi   .byte >m_pal, >m_ntsc, >m_both
m_uhome #START_FOLDER           ; start folder (option above)
        .byte 0
m_uto   .null "UCI: no response"
m_uok   .null "00,OK"

blka_lend
        .here
blka_end
BLKA_PAGES = >(blka_end - blka_src + 255)
        .cerror $a000 + BLKA_PAGES*256 > $c000, "Part A exceeds $BFFF"

; =====================================================================
;  Part T: texts in RAM under the KERNAL (right below the vectors).
;  Read only via tfix (k_puts, stmsg, infopg, ustset), which copies
;  them to tbuf with the KERNAL banked out.
; =====================================================================
blkt_src
        .logical TXTBASE
m_title .text " PSID Player "
        #VERSION
        .byte 0
m_info  .null " ~F3~ Load ~F1~ Playlist ~SPACE~ Pause ~F7~ Quit"
m_info2 .null " ~+/-~ Subtune  ~CRSR</>~ Prev/Next in list"
m_info3 .null " ~CRSR</>~ Prev/Next in list"
m_llist .null "List"
m_plcnt .null "Playlist entries: "
m_plend .null " End of playlist."
m_qexit .null " Quit player? Press Y to confirm"
m_qclear .null " Clear playlist? Press Y to confirm"
m_added .null " Added "
m_files .null " file(s). List: "
m_plfull .null " Playlist is full"
m_plfold .null " Too many folders in the playlist"
m_plmem .null " Playlist memory is full"
m_ppath .null " Path too long for the playlist"
m_pltitle .null " Playlist  "
m_free  .null "Free "
m_plkeys .null " ~RETURN~ Play ~F1~ Back ~F3~ Browser"
        .if PL_FILES
m_plkey2 .null " ~DEL~ Remove ~M~ Move ~S~ Save ~CLR~ Clear"
        .else
m_plkey2 .null " ~DEL~ Remove  ~M~ Move  ~CLR~ Clear"
        .endif
m_plmove .null " Move: CRSR up/down, RETURN or M drops"
m_plemp1 .null "The playlist is empty."
m_plemp2 .null "Press F3, add SID files with +"
m_notune .null "Press F3 to load a SID file"
m_ltitle .null "Title"
m_lauth .null "Author"
m_lrel  .null "Release"
m_lsong .null "Song"
m_of    .null " / "
m_ltime .null "Time"
m_ready .null " Ready."
m_play  .null " Playing"
m_stop  .null " Stopped. SPACE plays again."
m_pause .null " Paused. SPACE resumes."
m_quiet .null " Quiet "
m_gap   .null " Next song ..."
m_nouci .null " UCI not found: enable Command Interface"
m_loading .null " Loading "
e_nosid .null " Not a SID file (no PSID header)"
e_rsid  .null " RSID tunes are not supported yet"
e_low   .null " Load address is below $0800"
e_big   .null " Tune too big: must end below $9C00"
e_short .null " File too short"
e_nodata .null " UCI: read error (no data)"
m_pgb   .null " ~RETURN~ Play ~+~ Add  ~F1~ Playlist  ~F3~ Back"
m_more  .null " List full: more entries not shown"
        .if PL_FILES
m_pgs   .null " ~RETURN~ Open  ~S~ Save here  ~F3~ Back"
m_sp    .null " SAVE: choose a folder"
        .endif
m_rsidno .null " RSID not supported (not added)"
m_rsidsk .null " RSID"
m_lp    .null " LOAD: choose a SID file"
m_gone  .null "Entry not found"
m_long  .null "Name too long (63 characters at most)"
m_unact .null "UCI inactive (please check $DF00-$DFFF)"

blkt_lend
        .here
blkt_end
TXTLEN  = blkt_end - blkt_src
TXTBASE = ($fffa - TXTLEN) & $ff00
BLKT_PAGES = >(TXTLEN + 255)
        .cerror TXTBASE + BLKT_PAGES*256 > $10000, "Texts too long"

; =====================================================================
;  Part O: overlays (sp_snoop.asm, sp_plfile.asm) in RAM under the
;  KERNAL, right below the texts.  They are only stored there and run
;  in the window OVL.  Always present since 0.2.19 (SID snooping).
; =====================================================================
blko_src
        .dsection ovsn          ; overlay 0: SID snooping (sp_snoop.asm)
        .dsection ovpl          ; overlays 1, 2: playlist (sp_plfile.asm)
blko_end
BLKO_PAGES = >(blko_end - blko_src + 255)
OVBASE  = TXTBASE - BLKO_PAGES*256

; =====================================================================
;  Part C: from $C000.  This part calls the tune and stays visible
;  even if the tune changes $01.
; =====================================================================
blkc_src
        .logical $c000

; Own IRQ: call the play routine.  Entered via $0314; the KERNAL has
; already saved A, X and Y.
ourirq  lda $dc0d               ; acknowledge both sources
        lda $d019
        sta $d019
        lda playing
        beq oi_x
        jsr zp_in
playjsr jsr $ffff               ; address patched in
        lda #$36                ; restore the memory configuration
        sta $01
        jsr vout                ; $D418 (fade-out)
        jsr zp_out              ; (raster time is no longer measured
                                ; since 0.2.21; it was not displayed)
oi_x    jmp KIRQEND

nmiret  rti                     ; NMI while the KERNAL is off

; Call the tune's init routine, A = subtune (from 0).  SEI is set.
callinit
        sta ci_a+1
        jsr zp_in
ci_a    lda #0
        tax
        tay
initjsr jsr $ffff               ; address patched in
        sei
        lda #$36
        sta $01
        jsr vout
        jmp zp_out

; Swap the zero page with the tune's copy (zp_in and zp_out are the
; same).  Unrolled since 0.2.6: 14 cycles per byte, about 400 instead
; of 880 cycles per play call.  X is changed.
zp_in
zp_out
        .for i = 0, i < ZPN, i += 1
        ldx ZPB+i
        lda zptune+i
        sta ZPB+i
        stx zptune+i
        .next
        rts

; UCI (placed here: no room left in part A)
        .include "sp_uci.asm"
        .include "sp_pledit.asm"
        .dsection bpartc        ; part of the browser (sp_browser.asm)
vz_c0
        .dsection vpartc        ; visualization code in part C
vz_c1

blkc_lend
        .here
blkc_end
BLKC_PAGES = >(blkc_end - blkc_src + 255)

; =====================================================================
;  Part D: from $9C00 (since 0.2.0).  Tunes must end below
;  (TUNEMAX).  Key caps, fade-out, auto-advance, draw list, stubs.
; =====================================================================
DBASE   = $9c00
FSTEP   = (FADE_SEC * 50 + 7) / 15  ; frames per volume step
blkd_src
        .logical DBASE

; ---------------------------------------------------------------------
;  Key help with caps: ~ in a text toggles reverse.
;  Normal characters in kcoln, caps reversed in COL_KEYCAP.
; ---------------------------------------------------------------------
; Row X, colour A for keyrow
krowset sta kcoln
        stx krow
        rts
; Text A/Y (low/high) in row krow
keyrow  tax
        jsr tfix
        stx q
        sty q+1
        ldy krow
        jsr vrowp
        ldy #39
-       lda #$20
        sta (sc),y
        lda kcoln
        sta (cc),y
        dey
        bpl -
        lda #0
        sta kinv
        sta ksrc
        sta kdst
kr_lp   ldy ksrc
        lda (q),y
        beq kr_rt
        inc ksrc
        cmp #1                  ; ~: cap on/off
        bne +
        lda kinv
        eor #$80
        sta kinv
        jmp kr_lp
+       jsr a2s
        ora kinv
        ldy kdst
        cpy #40
        bcs kr_lp
        sta (sc),y
        lda kcoln
        ldx kinv
        beq +
        lda #COL_KEYCAP
+       sta (cc),y
        inc kdst
        jmp kr_lp
kr_rt   rts

; ---------------------------------------------------------------------
;  Fade-out: the tune's writes to $D418 (STA/STX/STY $D418) are
;  redirected to d418s after loading (since 0.2.19 in snscan,
;  sp_snoop.asm).  After each play and init call vout writes the
;  tune's filter bits and the lower of the two volumes (tune, fvol).
;  Tunes with their own IRQ (play address 0) are not redirected: vout
;  would never run for them.
; ---------------------------------------------------------------------
; Write $D418 (from IRQ and init; A and Y are changed)
vout    lda fpat
        beq vo_rt
        lda d418s
        and #$0f
        cmp fvol
        bcc +
        lda fvol
+       sta vtmpi
        lda d418s
        and #$f0
        ora vtmpi
        sta SID+$18
vo_rt   rts
; after a pause
vres    lda fpat
        bne vout
        lda #$0f
        sta SID+$18
        rts

; ---------------------------------------------------------------------
;  Playlist, once per frame on the main screen: play time over
;  (fade out first, then GAP_SEC of silence) or SILENCE_SEC seconds
;  of silence, then the next tune.  Silence counts only once a voice
;  has been heard in this subtune (sqact).
; ---------------------------------------------------------------------
autochk lda plon
        bne +
        rts
+       lda fstate
        cmp #2
        bne +
        jmp ac_gap
+       lda playing
        bne +
        rts
+
        .if AUTO_NEXT
        lda tmin                ; play time over?
        cmp tlmin
        bcc ac_fade
        bne +
        lda tsec
        cmp tlsec
        bcc ac_fade
+       lda fstate              ; (if a fade-out because of silence
        bne +                   ; is running, that stays the reason)
        lda #1
        sta freason
+       jmp ac_end
ac_fade
        .if FADE_OUT
        lda fpat
        beq ac_sil
        lda fstate
        bne ac_sil
        lda tlmin               ; start: play time + FADE_SEC >= limit
        ldx tlsec
        jsr pb_s60
        lda pbe
        sta fpe
        lda pbe+1
        sta fpe+1
        lda tmin
        ldx tsec
        jsr pb_s60
        clc
        lda pbe
        adc #FADE_SEC
        sta pbe
        bcc +
        inc pbe+1
+       lda pbe
        cmp fpe
        lda pbe+1
        sbc fpe+1
        bcc ac_sil
        lda #1                  ; reason: play time
        jsr fstart
        .endif
ac_sil
        .endif
        .if SILENCE_SKIP
        lda sqact
        beq ac_fst
        lda sqsec               ; show the silent seconds
        cmp sqshow
        beq +
        sta sqshow
        jsr stquiet
+       lda fstate
        bne ac_fst
        lda sqsec
        cmp #SILENCE_SEC
        bcc ac_fst
        lda #2                  ; reason: silence
        .if FADE_OUT
        ldx fpat                ; redirected: fade out (voices 1 and 2
        beq +                   ; might still play)
        jsr fstart
        jmp ac_fst
+
        .endif
        sta freason
        jmp ac_end
        .endif
ac_fst
        .if FADE_OUT
        lda fstate              ; fade-out: quieter every FSTEP frames,
        beq ac_rt               ; end at 0
        lda fcnt2
        clc
        adc nfr
        sta fcnt2
        cmp #FSTEP
        bcc ac_rt
        sbc #FSTEP
        sta fcnt2
        lda fvol
        beq ac_end
        dec fvol
        .endif
ac_rt   rts
ac_end
        .if GAP_SEC > 0 || FADE_OUT
        jsr stopsong            ; sound off, short silence
        lda #2
        sta fstate
        lda #1                  ; (GAP_SEC 0: one frame)
        ldx #GAP_SEC
        beq +
        lda #0
-       clc
        adc fps
        dex
        bne -
+       sta gapcnt
        jsr stclear
        #msg m_gap
        rts
        .endif
ac_gap
        .if GAP_SEC > 0 || FADE_OUT
        lda gapcnt
        sec
        sbc nfr
        sta gapcnt
        beq +
        bcs ac_rt
+
        .endif
        lda freason             ; reason for the display
        sta nreason
        pla                     ; do not return to the main loop
        pla
        lda #1
        jsr pl_next
        jmp k_pres

        .if FADE_OUT
; Start the fade-out, A = reason (1 play time, 2 silence)
fstart  sta freason
        lda #1
        sta fstate
        lda #15
        sta fvol
        lda #0
        sta fcnt2
        rts
        .endif

; Frames since the last call from CIA 2 timer B (counts the underflows
; of timer A, one per frame) to nfr and nfrc, at most 50.  This keeps
; the play time correct when the main program misses frames because a
; fast tune needs a lot of CPU time.  Z set: none
frdelta
-       lda $dd07
        ldx $dd06
        cmp $dd07
        bne -
        pha
        stx nfrl
        sec
        lda fblo
        sbc nfrl
        sta nfr
        pla
        sta fbhi2
        lda fbhi
        sbc fbhi2
        ldx nfrl                ; keep
        stx fblo
        ldx fbhi2
        stx fbhi
        cmp #0
        bne +
        lda nfr
        cmp #51
        bcc ++
+       lda #50
+       sta nfr
        sta nfrc
        rts

; ---------------------------------------------------------------------
;  Draw list (part D)
; ---------------------------------------------------------------------
DLMAX   = 40                    ; sparks 28, embers 8, arc 7, stars (rarely all)
; Put character vch in colour A at row sc, column Y into the list
; (X and Y preserved)
vput    stx vpx
        ldx dln
        cpx #DLMAX
        bcs +
        sta dco,x               ; (since 0.2.21 without going through vco)
        tya
        clc
        adc sc
        sta dlo,x
        lda sc+1
        adc #0
        sta dhi,x
        lda vch
        sta dch,x
        inx
        stx dln
+       ldx vpx
        rts

; Right after the frame ends: clear the cells of the previous frame,
; draw the list and keep it as "previous frame"
vizdraw ldx eln
-       dex
        bmi +
        lda elo,x
        sta sc
        lda ehi,x
        sta sc+1
        ldy #0
        lda #$20
        sta (sc),y
        jmp -
+       ldx #0
-       cpx dln
        beq +
        lda dlo,x
        sta sc
        sta cc
        sta elo,x
        lda dhi,x
        sta sc+1
        sta ehi,x
        clc
        adc #>($d800-SCREEN)
        sta cc+1
        ldy #0
        lda dch,x
        sta (sc),y
        lda dco,x
        sta (cc),y
        inx
        bne -
+       stx eln
        lda #0
        sta dln
        rts

vz_d0
        .dsection vpartd        ; visualization code in part D
vz_d1
        .dsection snpd          ; tables of sp_snoop.asm

blkd_lend
        .here
blkd_end
BLKD_PAGES = >(blkd_end - blkd_src + 255)

; Part D variables (not cleared; cia2init sets dln and eln)
        .virtual blkd_lend
vch     .byte ?                 ; vput: character, X
vpx     .byte ?
dln     .byte ?                 ; entries of the new list
eln     .byte ?                 ; entries of the old list
dlo     .fill DLMAX             ; new list: address, character, colour
dhi     .fill DLMAX
dch     .fill DLMAX
dco     .fill DLMAX
elo     .fill DLMAX             ; old list: address
ehi     .fill DLMAX
fpe     .word ?
vtmpi   .byte ?                 ; vout (in the IRQ)
        .if SID_SNOOP
SPOOL   .fill SNMAX*7           ; stubs (built when loading)
spn     .byte ?                 ;   number in use
snlo    .byte ?                 ; snscan: register
        .endif
snop    .byte ?                 ; snscan: opcode
snown   .byte ?                 ;   0 = tune with its own IRQ
vendd
        .endv
        .cerror vendd > $a000, "Part D exceeds $9FFF"

; ---------------------------------------------------------------------
;  Variables and buffers (right after part C, cleared at startup)
; ---------------------------------------------------------------------
        .virtual blkc_lend      ; right after part C
vstart
playing .byte ?                 ; 1 = music playing
hastune .byte ?                 ; 1 = a tune is loaded
fps     .byte ?                 ; frames per second: 50 PAL, 60 NTSC
song    .byte ?                 ; current subtune (from 1)
songs   .byte ?                 ; number of subtunes
spd     .byte ?                 ; 0 frame, 1 CIA timer, 2 own IRQ
fcnt    .byte ?                 ; play time: frames, seconds, minutes
tsec    .byte ?
tmin    .byte ?
lload   .word ?                 ; load address
lend    .word ?                 ; end + 1
linit   .word ?
lplay   .word ?
zptune  .fill ZPN               ; tune zero page (while the tune runs:
                                ; the program's)
hdr     .fill 128               ; header of the loaded tune
hnew    .fill 128               ; header while loading
prec2   = hnew                  ; playlist: swapping (never while loading)
pfbuf   = hnew                  ; playlist: one folder (never while loading)
        .cerror PLREC > 128 || PFREC > 128, "hnew too small"
hcnt    .byte ?
doff    .byte ?                 ; data offset in the file
phase   .byte ?
lacnt   .byte ?
lerr    .byte ?                 ; load error (1-7)
lmsg    .word ?                 ; pointer to the message
dst     .word ?                 ; target of the next data
tmpe    .word ?
kcnt    .word ?
kb      .byte ?
usize   .word ?
uchk    .word ?
rdcnt   .word ?
scol    .byte ?                 ; write position: column
pcol    .byte ?                 ; write colour
pinv    .byte ?                 ; $80 = reversed
kidx    .byte ?
kn      .byte ?
kv      .byte ?
kend    .byte ?
klead   .byte ?
nsid    .byte ?                 ; title bar: additional SIDs (0-2)
sids    .fill 2                 ;   their header addresses ($42 = $D420)
padh    .byte ?
padl    .byte ?
kidx2   .byte ?
h4      .fill 4                 ; isrsid: first 4 bytes
ad0     .byte ?                 ; addallck: first new entry
rsk     .byte ?                 ;   removed RSIDs
tbuf    .fill TBUFL             ; text from RAM under the KERNAL
cfq     .word ?
numbuf  .fill 3
; Playlist
plcount .byte ?                 ; number of entries
plcur   .byte ?                 ; last played entry ($FF = none)
plon    .byte ?                 ; 1 = the playing tune is entry plcur
plauto  .byte ?
pldir   .byte ?                 ; 0 = forward, 1 = backward
pltry   .byte ?                 ; attempts while skipping
plidx   .byte ?
pli     .byte ?
plj     .byte ?
plf     .byte ?
plty    .byte ?
pltl    .byte ?
pvsel   .byte ?                 ; view: entry under the cursor
pvtop   .byte ?                 ; view: first visible entry
tlmin   .byte ?                 ; play time of the current tune
tlsec   .byte ?
alln    .byte ?
allerr  .word ?
gderr   .byte ?                 ; + on a folder: 1 = UCI error
pvmove  .byte ?                 ; playlist: 1 = entry is being moved
plf2    .byte ?
plk     .byte ?
plk2    .byte ?
plgi    .byte ?                 ; plget: requested entry
plci    .byte ?                 ; plget: cached entry
plcp    .word ?                 ;   and its address
pleend  .word ?                 ; end of the entries
plflo   .word ?                 ; lowest folder
plfree  .word ?                 ; free (plfrei)
plneed  .word ?
plnewf  .byte ?
mvl     .word ?                 ; move: length
mvn     .byte ?                 ;   chunk
kw16    .word ?                 ; k_pw16
vrnd    .byte ?                 ; random (vrand)
vz_v0
        .dsection vvarc         ; visualization variables (viz_*.asm)
vz_v1
kx16    .byte ?
pbn     .byte ?                 ; bar: drawn length ($FF none)
pbsec   .byte ?                 ;   computed for this play time
pbmin   .byte ?
pbph    .byte ?                 ;   $40 = second half of the round
paused  .byte ?                 ; 1 = paused (SPACE)
psv     .word ?                 ; pause: the tune's IRQ vector
bf5     .byte ?                 ; browser left: 1 with F1, 2 with S
bsave   .byte ?                 ; 1 = browser for saving (S)
ovn     .byte ?                 ; overlay currently swapped
sqshow  .byte ?                 ;   silent seconds shown
fstate  .byte ?                 ; fade-out: 0 normal, 1 fading, 2 pause
fcnt2   .byte ?                 ;   frames to the next step
fvol    .byte ?                 ;   volume 0-15
fpat    .byte ?                 ;   1 = the tune's $D418 is redirected
d418s   .byte ?                 ;   where the tune writes it
gapcnt  .byte ?                 ;   pause frames
nreason .byte ?                 ; 1 = play time, 2 = silence (display)
nfr     .byte ?                 ; frames since the last frame call
nfrc    .byte ?
nfrl    .byte ?
fblo    .byte ?                 ; last state of CIA 2 timer B
fbhi    .byte ?
fbhi2   .byte ?
freason .byte ?                 ; reason of the running fade-out
krow    .byte ?                 ; keyrow: row, colour, state
kcoln   .byte ?
kinv    .byte ?
ksrc    .byte ?
kdst    .byte ?
sqact   .byte ?                 ; silence: 1 = a voice has been heard
        .if SID_SNOOP
elev    .fill 2                 ; voices 1 and 2: derived envelope
eph     .fill 2                 ;   0 attack, 1 decay/sustain, 2 release
vstmp   .byte ?
        .endif
sqfr    .byte ?                 ;   silent frames (up to fps)
sqsec   .byte ?                 ;   silent seconds
prec    .fill PLREC             ; one playlist entry
; Browser
pathcut .byte ?                 ; 1 = path was longer than PMAX
stcol   .byte ?
bvalid  .byte ?                 ; 1 = list has been read
bsel    .byte ?                 ; entry under the cursor
btop    .byte ?                 ; first visible entry
bcount  .byte ?                 ; number of entries
bmore   .byte ?                 ; 1 = list full, folder has more
broot   .byte ?                 ; 1 = root folder
bidx    .byte ?
bpend   .byte ?                 ; cursor + 1 after .. (0 = none)
bsp     .byte ?                 ; folder depth
bstk    .fill BSTK              ; cursor per level
drow2   .byte ?
dx      .byte ?
dord    .word ?                 ; entry number while reading
dtgt    .word ?                 ; requested number
nfound  .byte ?
nlim    .byte ?
nlen    .byte ?
nbuf    .fill NMAX+1            ; full name of the selection
pathlen .byte ?
pathbuf .fill PMAX+1
brec    .fill BRECL             ; one list entry
bkmem   .byte ?
msgbuf  .fill 40
; UCI
ucion   .byte ?                 ; 1 = UCI detected
ucl     .word ?
ubt     .byte ?
ucbv    .word ?
ustl    .byte ?
url     .word ?
uto     .fill 3
uwhere  .byte ?
ust     .byte ?
ustreg  .byte ?
USTAT   .fill 80                ; UCI status text
UCBUF   .fill 128               ; UCI command buffer
URBUF   .fill 1024              ; UCI response buffer
vend
        .endv
        .cerror vend > $d000, "Variables exceed $CFFF"

; ---------------------------------------------------------------------
;  Limit for the visualization (since 0.2.20): no viz_*.asm may use
;  more than viz_sid_funken.asm 1.0, so the player always keeps the
;  same remainder whichever file VIS_FILE selects.  Not checked (rule
;  only): stack area at most $0100-$017F, sprite data only in the 5
;  blocks $0200, $02C0, $0340, $0380, $03C0.  The startup area (vboot)
;  does not count; the tune overwrites it later.
; ---------------------------------------------------------------------
VIZ_MAX_A = 866                 ; part A (incl. overlay window)
VIZ_MAX_C = 265                 ; part C, code
VIZ_MAX_V = 15                  ; part C, variables
VIZ_MAX_D = 0                   ; part D
        .cerror vz_a1 - vz_a0 > VIZ_MAX_A, "Visualization too large: part A ", vz_a1 - vz_a0, " of at most ", VIZ_MAX_A, " bytes"
        .cerror vz_c1 - vz_c0 > VIZ_MAX_C, "Visualization too large: part C ", vz_c1 - vz_c0, " of at most ", VIZ_MAX_C, " bytes"
        .cerror vz_v1 - vz_v0 > VIZ_MAX_V, "Visualization too large: variables ", vz_v1 - vz_v0, " of at most ", VIZ_MAX_V, " bytes"
        .cerror vz_d1 - vz_d0 > VIZ_MAX_D, "Visualization too large: part D ", vz_d1 - vz_d0, " of at most ", VIZ_MAX_D, " bytes"
