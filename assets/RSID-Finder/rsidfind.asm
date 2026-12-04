; =====================================================================
;  RSID FINDER fuer Ultimate 64 / C64 Ultimate / 1541 Ultimate-II(+)
;  Version 0.0.1
;  supertoq 2026
;
;  Durchsucht einen Ordner auf dem USB-Stick (oder der SD-Karte) samt
;  allen Unterordnern und zeigt, welche .sid-Dateien RSID sind.  Dazu
;  werden von jeder Datei nur die ersten 4 Bytes gelesen ("PSID" oder
;  "RSID").  Das Programm schreibt, verschiebt und loescht nichts.
;  Im Ultimate-Menue muss "Command Interface" eingeschaltet sein.
;
;  Assemblieren:  64tass -C rsidfind.asm -o rsidfind.prg
;                 (rf_uci.asm im selben Ordner)
;
;  Bedienung:
;    F3            Ordner waehlen (RETURN oeffnet, F3 oder STOP nimmt
;                  den Ordner, in dem man gerade steht)
;    RETURN        Suche starten (RUN/STOP bricht ab)
;    CRSR, F4/F6, HOME   Ergebnisliste blaettern
;    F7            Programm beenden (Rueckfrage, mit Y bestaetigen)
;
;  Speicher:
;    $0801-$2FFF   Programm, Variablen, UCI-Puffer
;    $3000-$9FFF   Ordnerinhalte waehrend der Suche (je Ebene)
;    $A000-$CFFF   Ergebnisliste: 299 Bildschirmzeilen (BASIC ist aus)
; =====================================================================
        .cpu "6502"
        .enc "ascii"
        .cdef $00, $ff, $00

; =====================================================================
;  OPTIONEN  -  vor dem Assemblieren nach Wunsch aendern
; =====================================================================
VERSION .macro
        .text "0.0.1"
        .endm

;  0 schwarz   1 weiss     2 rot        3 tuerkis
;  4 violett   5 gruen     6 blau       7 gelb
;  8 orange    9 braun    10 hellrot   11 dunkelgrau
; 12 grau     13 hellgruen 14 hellblau  15 hellgrau
COL_BORDER      = 0     ; Rahmen
COL_SCREEN      = 0     ; Hintergrund
COL_TOPBAR      = 10    ; obere Leiste
COL_STATUS      = 12    ; Statuszeile (invertiert)
COL_INFO        = 15    ; Tastenhilfe
COL_LABEL       = 12    ; Bezeichnungen (Folder, PSID ...)
COL_VALUE       = 1     ; Werte dazu
COL_RSIDNUM     = 7     ; Anzahl der RSIDs
COL_FOLDER      = 14    ; Ergebnisliste: Ordner
COL_RSID        = 1     ; Ergebnisliste: RSID-Dateien
COL_DIR         = 15    ; Ordnerwahl: Ordner
COL_SELECT      = 7     ; Ordnerwahl: Zeile unter dem Zeiger

START_FOLDER .macro     ; Startordner
        .text "/"
        .endm

; =====================================================================
;  Ende der Optionen
; =====================================================================

SCREEN  = $0400
STAT    = SCREEN+23*40
INFO    = SCREEN+24*40
BUF     = $3000                 ; Ordnerinhalte (Suche, Ordnerwahl)
BUFEND  = $a000
LINES   = $a000                 ; Ergebnisliste, je Zeile 40 + 1 Bytes
LINEW   = 41
MAXLIN  = ($d000 - LINES) / LINEW
MAXDEP  = 32                    ; tiefste Ordnerebene
NAMEMAX = 127                   ; laengster Name, der geprueft wird
PMAX    = 160                   ; laengster Pfad
VROW    = 7                     ; Ergebnisliste: Zeilen 7-21
VROWS   = 15
CREC    = 64                    ; Ordnerwahl: Bytes je Eintrag
CMAX    = 255
CROWS   = 21                    ; Ordnerwahl: Zeilen 1-21

UCI_CTRL = $df1c
UCI_CMD  = $df1d
UCI_DATA = $df1e
UCI_STAT = $df1f
GETIN   = $ffe4
SCNKEY  = $ff9f
UDTIM   = $ffea
KSTOP   = $ffe1

ALT_LBRACE      = 168
ALT_RBRACE      = 169
ALT_TILDE       = 173
ALT_BACKTICK    = 167
ALT_PIPE        = 93
ALT_UNDERSCORE  = 100
ALT_BACKSLASH   = 28
ALT_CARET       = 30
ALT_OTHER       = 174

; Zero Page
p       = $40
q       = $42
r       = $44
sc      = $46
cc      = $48
ur      = $4a
ux      = $4c
wp      = $4e                   ; Schreibzeiger beim Lesen eines Ordners
ip      = $50                   ; Lesezeiger in den Eintraegen
lt      = $52                   ; lnaddr

at      .macro                  ; Zeile, Spalte, Farbe
        lda #\1
        ldy #\2
        jsr goto
        lda #\3
        sta pcol
        .endm
puts    .macro
        lda #<\1
        ldy #>\1
        jsr k_puts
        .endm
msg     .macro
        lda #<\1
        ldy #>\1
        jsr stmsg
        .endm

; ---------------- BASIC-Startzeile ----------------
        * = $0801
        .word (+), 2026
        .null $9e, format("%d", start)
+       .word 0

start   sei
        lda #$36                ; BASIC aus: $A000-$BFFF ist RAM
        sta $01
        ldx #$ff
        txs
        cli
        lda #<vstart            ; Variablen loeschen
        sta p
        lda #>vstart
        sta p+1
        ldy #0
-       lda #0
        sta (p),y
        inc p
        bne +
        inc p+1
+       lda p+1
        cmp #>vend
        bcc -
        bne +
        lda p
        cmp #<vend
        bcc -
+       lda #COL_BORDER
        sta $d020
        lda #COL_SCREEN
        sta $d021
        lda #$17                ; Gross/Klein
        sta $d018
        lda #$80                ; C=+SHIFT sperren
        sta $0291
        jsr ucidet
        lda ucion
        beq +
        jsr getpath             ; Startordner merken
        jsr keeppath
+       jsr drawmain

; Hauptschleife
mainlp  jsr getkey
        ldx #nmk-1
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
mkeys   .byte $86, $0d, $88, $11, $91, $8a, $8b, $13
nmk     = * - mkeys
mkhand  .word k_folder-1, k_scan-1, k_quit-1, k_down-1, k_up-1, k_pgup-1, k_pgdn-1, k_home-1

; F3: Ordner waehlen
k_folder
        jsr needuci
        bcs k_back
        jsr choose
k_back  jsr drawmain
        jmp mainlp

; RETURN: suchen
k_scan  jsr needuci
        bcs k_back
        jsr scan
        jsr drawmain
        jsr summary
        jmp mainlp

; F7: beenden nach Rueckfrage
k_quit  jsr stclear
        #msg m_qexit
        jsr getkey
        cmp #'Y'
        beq +
        cmp #$d9
        beq +
        jsr showstat
        jmp mainlp
+       sei
        jmp $fce2

; Ergebnisliste blaettern
k_down  lda vtop
        clc
        adc #VROWS
        tax
        lda vtop+1
        adc #0
        cmp nlines+1
        bcc +
        bne kv_no
        cpx nlines
        bcs kv_no
+       inc vtop
        bne kv_draw
        inc vtop+1
        bne kv_draw
k_up    lda vtop
        ora vtop+1
        beq kv_no
        lda vtop
        bne +
        dec vtop+1
+       dec vtop
kv_draw jsr vdraw
kv_no   jmp mainlp
k_pgdn  ldx #VROWS
-       stx kcnt
        lda vtop                ; noch Platz nach unten?
        clc
        adc #VROWS
        tay
        lda vtop+1
        adc #0
        cmp nlines+1
        bcc +
        bne kv_draw
        cpy nlines
        bcs kv_draw
+       inc vtop
        bne +
        inc vtop+1
+       ldx kcnt
        dex
        bne -
        beq kv_draw
k_pgup  ldx #VROWS
-       lda vtop
        ora vtop+1
        beq kv_draw
        lda vtop
        bne +
        dec vtop+1
+       dec vtop
        dex
        bne -
        beq kv_draw
k_home  lda #0
        sta vtop
        sta vtop+1
        beq kv_draw

; UCI da?  Carry gesetzt: nein (Meldung steht in der Statuszeile)
needuci lda ucion
        bne +
        jsr ucidet
        lda ucion
        beq nu_no
        jsr getpath
        jsr keeppath
+       jsr ucihere
        bcc +
nu_no   jsr stclear
        #msg m_nouci
        jsr getkey
        sec
        rts
+       clc
        rts

; ---------------------------------------------------------------------
;  Takt und Tastatur
; ---------------------------------------------------------------------
frame   lda $d012
        cmp #$f8
        bcs frame
-       lda $d012
        cmp #$f8
        bcc -
        rts

getkey  jsr frame                ; (der IRQ des KERNAL fragt die Tastatur ab)
        jsr GETIN
        cmp #0
        beq getkey
        rts

; RUN/STOP gedrueckt?  Z gesetzt: ja
stopchk jsr UDTIM
        jmp KSTOP

; ---------------------------------------------------------------------
;  Bildschirm
; ---------------------------------------------------------------------
clrscr  ldx #0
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
        lda #23
        ldx #COL_STATUS
        jsr rowcol
        lda #24
        ldx #COL_INFO
        jsr rowcol
        lda #22
        ldx #COL_INFO
        jmp rowcol

; Zeile A ganz in Farbe X
rowcol  tay
        lda rowlo,y
        sta q
        lda rowhi,y
        clc
        adc #>($d800-SCREEN)
        sta q+1
        txa
        ldy #39
-       sta (q),y
        dey
        bpl -
        rts

; Schreibposition: Zeile A, Spalte Y
goto    tax
        lda rowlo,x
        sta sc
        sta cc
        lda rowhi,x
        sta sc+1
        clc
        adc #>($d800-SCREEN)
        sta cc+1
        sty scol
        rts

; Bildschirmcode A an die Schreibposition (X bleibt)
putsc   ldy scol
        cpy #40
        bcs +
        ora pinv
        sta (sc),y
        lda pcol
        sta (cc),y
        inc scol
+       rts

; ASCII A an die Schreibposition
putc    stx kx
        jsr a2s
        ldx kx
        jmp putsc

; Text A/Y (Ende 0)
k_puts  sta r
        sty r+1
        ldy #0
-       lda (r),y
        beq +
        sty kidx
        jsr putc
        ldy kidx
        iny
        bne -
+       rts

; Leerzeichen bis vor Spalte A
spto    sta kend
-       lda scol
        cmp kend
        bcs +
        lda #' '
        jsr putc
        jmp -
+       rts

; Zahl A/X (0-65535) dezimal ohne fuehrende Nullen
pw16    sta kw
        stx kw+1
        lda #0
        sta klead
        ldx #0
pw_dig  ldy #0
pw_sub  lda kw
        sec
        sbc pwlo,x
        pha
        lda kw+1
        sbc pwhi,x
        bcc pw_out
        sta kw+1
        pla
        sta kw
        iny
        bne pw_sub
pw_out  pla
        tya
        bne +
        lda klead
        beq pw_nx
        lda #0
+       ora #'0'
        stx kx2
        jsr putc
        ldx kx2
        inc klead
pw_nx   inx
        cpx #4
        bne pw_dig
        lda kw
        ora #'0'
        jmp putc
pwlo    .byte <10000, <1000, <100, <10
pwhi    .byte >10000, >1000, >100, >10

; Zaehler (16 Bit, Adresse A/Y) ausgeben
pcount  sta r
        sty r+1
        ldy #0
        lda (r),y
        pha
        iny
        lda (r),y
        tax
        pla
        jmp pw16

; Pfad pathbuf/pathlen ab der Schreibposition, hoechstens bis Spalte
; 39; zu lang: "..." und das Ende
ppath   lda #40
        sec
        sbc scol
        sta kend                ; Platz
        ldx #0
        lda pathlen
        cmp kend
        bcc pp_lp
        beq pp_lp
        lda #'.'
        jsr putc
        lda #'.'
        jsr putc
        lda #'.'
        jsr putc
        lda pathlen             ; Ende zeigen: pathlen - (Platz - 3)
        sec
        sbc kend
        clc
        adc #3
        tax
pp_lp   cpx pathlen
        beq +
        lda pathbuf,x
        stx kx3
        jsr putc
        ldx kx3
        inx
        bne pp_lp
+       rts

; Statuszeile
stclear ldx #39
        lda #$a0
-       sta STAT,x
        dex
        bpl -
        lda #0
        sta stcol
        rts
stputc  jsr a2s
        ora #$80
        ldx stcol
        cpx #40
        bcs +
        sta STAT,x
        inc stcol
+       rts
stmsg   sta r
        sty r+1
        ldy #0
-       lda (r),y
        beq +
        sty kidx
        jsr stputc
        ldy kidx
        iny
        bne -
+       rts
showdrv ldy #0                  ; msgbuf in die Statuszeile
-       lda msgbuf,y
        beq +
        sty kidx
        jsr stputc
        ldy kidx
        iny
        bne -
+       rts

; Tastenhilfe A/Y in Zeile 24
info    sta r
        sty r+1
        ldy #39
        lda #$20
-       sta INFO,y
        dey
        bpl -
        ldy #0
-       lda (r),y
        beq +
        jsr a2s
        sta INFO,y
        iny
        bne -
+       rts

; ASCII A -> Bildschirmcode (X wird 0)
a2s     cmp #$80
        bcs +
        tax
        lda a2stab,x
        ldx #0
        rts
+       lda #ALT_OTHER
        ldx #0
        rts
a2stab  .for i = 0, i < 128, i += 1
        .byte i < $20 ? ALT_OTHER : i < $40 ? i : i == $40 ? 0 : i < $5b ? i : i == $5c ? ALT_BACKSLASH : i == $5e ? ALT_CARET : i == $5f ? ALT_UNDERSCORE : i < $60 ? i & $1f : i == $60 ? ALT_BACKTICK : i < $7b ? i & $1f : i == $7b ? ALT_LBRACE : i == $7c ? ALT_PIPE : i == $7d ? ALT_RBRACE : i == $7e ? ALT_TILDE : ALT_OTHER
        .next
rowlo   .for i = 0, i < 25, i += 1
        .byte <(SCREEN+i*40)
        .next
rowhi   .for i = 0, i < 25, i += 1
        .byte >(SCREEN+i*40)
        .next

; ---------------------------------------------------------------------
;  Hauptbild
; ---------------------------------------------------------------------
drawmain
        jsr clrscr
        jsr title
        lda #<m_info
        ldy #>m_info
        jsr info
        #at 2, 0, COL_LABEL
        #puts m_lfold
        #at 2, 8, COL_VALUE
        jsr startshow
        jsr counts
        jsr vdraw
        jmp showstat

; Startordner (spath) zeigen
startshow
        ldx #0
-       cpx spathl
        beq +
        lda spath,x
        sta pathbuf,x
        inx
        bne -
+       stx pathlen
        jmp ppath

; Titelleiste
title   #at 0, 0, COL_TOPBAR
        lda #$80
        sta pinv
        #puts m_title
        lda #40
        jsr spto
        lda #0
        sta pinv
        rts

; Zaehler in Zeile 4 und 5
counts  #at 4, 0, COL_LABEL
        #puts m_lfdrs
        #at 4, 8, COL_VALUE
        lda #<nfold
        ldy #>nfold
        jsr pcount
        lda #20
        jsr spto
        lda #COL_LABEL
        sta pcol
        #puts m_lsids
        lda #COL_VALUE
        sta pcol
        lda #<nsids
        ldy #>nsids
        jsr pcount
        lda #40
        jsr spto
        #at 5, 0, COL_LABEL
        #puts m_lpsid
        #at 5, 8, COL_VALUE
        lda #<npsid
        ldy #>npsid
        jsr pcount
        lda #20
        jsr spto
        lda #COL_LABEL
        sta pcol
        #puts m_lrsid
        lda #COL_RSIDNUM
        sta pcol
        lda #<nrsid
        ldy #>nrsid
        jsr pcount
        lda #40
        jsr spto
        #at 6, 0, COL_LABEL
        #puts m_lother
        #at 6, 8, COL_VALUE
        lda #<nother
        ldy #>nother
        jsr pcount
        lda #20
        jsr spto
        lda #COL_LABEL
        sta pcol
        #puts m_lerr
        lda #COL_VALUE
        sta pcol
        lda #<nerr
        ldy #>nerr
        jsr pcount
        lda #40
        jmp spto

; Statuszeile nach dem Zustand
showstat
        lda ucion
        bne +
        jsr stclear
        #msg m_nouci
        rts
+       lda scanned
        bne summary
        jsr stclear
        #msg m_ready
        rts

; Ergebnis der Suche in der Statuszeile
summary jsr stclear
        lda aborted
        beq +
        #msg m_abort
        jmp sm_full
+       #msg m_done
        lda nrsid
        ora nrsid+1
        bne sm_full
        #msg m_nonef
sm_full lda lfull
        beq +
        #msg m_lfull
+       lda nskip               ; zu tief, zu lang oder zu viele
        beq +
        #msg m_skip
+       rts

; Ergebnisliste zeigen (Zeilen VROW..VROW+VROWS-1 ab vtop)
vdraw   lda vtop                ; Zeiger auf Zeile vtop
        sta kw
        lda vtop+1
        sta kw+1
        jsr lnaddr
        lda #0
        sta kcnt
vd_lp   lda kcnt
        clc
        adc #VROW
        tax
        lda rowlo,x
        sta sc
        sta cc
        lda rowhi,x
        sta sc+1
        clc
        adc #>($d800-SCREEN)
        sta cc+1
        lda kw                  ; Zeile vorhanden?
        cmp nlines
        lda kw+1
        sbc nlines+1
        bcs vd_clr
        ldy #39
-       lda (p),y
        sta (sc),y
        dey
        bpl -
        ldy #40
        lda (p),y
        ldy #39
-       sta (cc),y
        dey
        bpl -
        lda p
        clc
        adc #LINEW
        sta p
        bcc +
        inc p+1
+       inc kw
        bne vd_nx
        inc kw+1
        bne vd_nx
vd_clr  ldy #39
        lda #$20
-       sta (sc),y
        dey
        bpl -
vd_nx   inc kcnt
        lda kcnt
        cmp #VROWS
        bne vd_lp
        lda nlines+1            ; mehr als eine Seite: Hinweis in Zeile 22
        bne +
        lda nlines
        cmp #VROWS+1
        bcc ++
+       #at 22, 0, COL_INFO
        #puts m_scroll
+       rts

; Adresse der Ergebniszeile kw nach p (p = LINES + kw * 41)
lnaddr  lda #<LINES
        sta p
        lda #>LINES
        sta p+1
        lda kw
        sta lt
        lda kw+1
        sta lt+1
        ldx #LINEW              ; 41 mal addieren (kw hoechstens 299)
-       clc
        lda p
        adc lt
        sta p
        lda p+1
        adc lt+1
        sta p+1
        dex
        bne -
        rts

; ---------------------------------------------------------------------
;  Ordner waehlen: zeigt nur Ordner.  RETURN oeffnet, F3 oder STOP
;  nimmt den Ordner, in dem man steht.
; ---------------------------------------------------------------------
choose  lda #0
        sta csel
        sta ctop
ch_load jsr cload
        bcc ch_show
        jsr getkey              ; Fehler lesen lassen
ch_show jsr cdraw
ch_lp   jsr getkey
        cmp #$86                ; F3 oder STOP: diesen Ordner nehmen
        beq ch_take
        cmp #$03
        beq ch_take
        cmp #$0d
        beq ch_open
        ldx ccount
        beq ch_lp
        cmp #$11
        bne +
        ldx csel
        inx
        cpx ccount
        bcs ch_lp
        stx csel
        bcc ch_show
+       cmp #$91
        bne +
        lda csel
        beq ch_lp
        dec csel
        jmp ch_show
+       cmp #$13
        bne +
        lda #0
        sta csel
        beq ch_show
+       cmp #$8b                ; F6: Seite weiter
        bne +
        lda csel
        clc
        adc #CROWS
        bcs ch_last
        cmp ccount
        bcc ch_set
ch_last ldx ccount
        dex
        txa
ch_set  sta csel
        jmp ch_show
+       cmp #$8a                ; F4: Seite zurueck
        bne ch_lp
        lda csel
        sec
        sbc #CROWS
        bcs ch_set
        lda #0
        beq ch_set
ch_take jsr getpath
        jmp keeppath
ch_open lda ccount
        beq ch_lp
        lda csel                ; Eintrag: Adresse BUF + csel * 64
        jsr caddr
        ldy #0
        lda (p),y
        bne +
        lda #2                  ; .. (Laenge 0): eine Ebene hoeher
        sta nlen
        lda #'.'
        sta nbuf
        sta nbuf+1
        bne ch_cd
+       sta nlen
        tax
        ldy #1
-       lda (p),y
        sta nbuf-1,y
        iny
        dex
        bne -
ch_cd   jsr cd_nbuf
        bcc +
        jsr ushow
        jsr getkey
        jmp ch_show
+       lda #0
        sta csel
        sta ctop
        jmp ch_load

caddr   sta p                   ; A * 64 + BUF
        lda #0
        sta p+1
        ldx #6
-       asl p
        rol p+1
        dex
        bne -
        lda p+1
        clc
        adc #>BUF
        sta p+1
        rts

; Ordner lesen: .. (ausser im Stamm), dann alle Unterordner
; Carry gesetzt: Fehler (Meldung in der Statuszeile)
cload   lda #0
        sta ccount
        jsr getpath
        bcs cl_err
        lda pathlen             ; Stamm "/": kein ..
        cmp #1
        bne +
        lda pathbuf
        cmp #'/'
        beq ++
+       lda #0                  ; .. = Eintrag mit Laenge 0
        jsr caddr
        lda #0
        tay
        sta (p),y
        inc ccount
+       lda #$13
        jsr ucmd
        jsr ucirun
        bcs cl_err
        lda ustl
        beq +
        lda USTAT               ; 01,DIRECTORY EMPTY
        cmp #'0'
        bne cl_err
        lda USTAT+1
        cmp #'1'
        beq cl_ok
        jsr uciok
        bcs cl_err
+       lda #$14
        jsr ucmd
        lda #<cb_cdir
        sta ucbv
        lda #>cb_cdir
        sta ucbv+1
        jsr ucirun
        bcs cl_err
cl_ok   clc
        rts
cl_err  jsr ushow
        sec
        rts

; Ein Eintrag beim Lesen fuer die Ordnerwahl: nur Ordner
cb_cdir jsr entchk
        cmp #2
        bne cc_ok
        cpx #CREC
        bcs cc_ok               ; Name zu lang fuer die Wahl
        lda ccount
        cmp #CMAX
        bcs cc_ok
        stx kx
        jsr caddr
        ldy #0
        lda kx
        sta (p),y
        tax
-       iny                     ; URBUF+1.. = Name
        lda URBUF,y
        sta (p),y
        dex
        bne -
        inc ccount
cc_ok   clc
        rts

; Ordnerwahl zeigen
cdraw   jsr clrscr
        #at 0, 0, COL_TOPBAR    ; Pfad invers
        lda #$80
        sta pinv
        jsr getpath
        jsr ppath
        lda #40
        jsr spto
        lda #0
        sta pinv
        lda csel                ; Zeiger sichtbar halten
        cmp ctop
        bcs +
        sta ctop
+       sec
        sbc ctop
        cmp #CROWS
        bcc +
        lda csel
        sec
        sbc #CROWS-1
        sta ctop
+       lda #0
        sta kcnt
cd_lp   lda kcnt
        clc
        adc ctop
        bcs cd_nx
        cmp ccount
        bcs cd_nx
        sta kidx2
        lda kcnt
        clc
        adc #1
        ldy #0
        jsr goto
        lda #COL_DIR
        ldx kidx2
        cpx csel
        bne +
        lda #COL_SELECT
+       sta pcol
        lda #' '
        cpx csel
        bne +
        lda #'>'
+       jsr putc
        lda #' '
        jsr putc
        lda kidx2
        jsr caddr
        ldy #0
        lda (p),y
        bne +
        lda #'.'
        jsr putc
        lda #'.'
        jsr putc
        jmp cd_nx
+       sta kend2
        lda #1
        sta kidx
-       ldy kidx
        lda (p),y
        jsr putc
        ldy kidx
        cpy kend2
        beq +
        inc kidx
        bne -
+       lda #'/'
        jsr putc
cd_nx   inc kcnt
        lda kcnt
        cmp #CROWS
        beq +
        jmp cd_lp
+       lda ccount              ; nur ..: Hinweis
        cmp #2
        bcs +
        #at 3, 2, COL_INFO
        #puts m_nosub
+       lda #<m_cinfo
        ldy #>m_cinfo
        jsr info
        jsr stclear
        #msg m_choose
        rts

; Pfad pathbuf merken (Ordner der Suche)
keeppath
        ldx #0
-       cpx pathlen
        beq +
        lda pathbuf,x
        sta spath,x
        inx
        bne -
+       stx spathl
        rts

; ---------------------------------------------------------------------
;  Suche
;  Je Ordnerebene d liegt der Inhalt des Ordners in BUF ab fbase[d]:
;  Eintraege [Art][Laenge][Name], Art 2 = Ordner, 3 = .sid, 0 = Ende.
;  Zuerst werden alle Dateien geprueft, dann geht es der Reihe nach in
;  die Unterordner (iter[d] merkt, wo es weitergeht).
; ---------------------------------------------------------------------
scan    ldx #nclr-1             ; Zaehler und Liste auf 0
        lda #0
-       sta nfold,x
        dex
        bpl -
        sta vtop
        sta vtop+1
        lda #1
        sta scanned
        jsr drawmain
        lda #<m_sinfo
        ldy #>m_sinfo
        jsr info
        jsr stclear
        #msg m_scan
        jsr cdstart             ; in den gewaehlten Ordner (absolut)
        bcc +
        jsr ushow
        inc nerr
        jsr getkey
        rts
+       lda #0
        sta depth
        lda #<BUF
        sta fbasel
        lda #>BUF
        sta fbaseh
        jsr enter
        bcc sc_dirs
        jmp sc_end
sc_dirs ldx depth               ; naechster Unterordner auf dieser Ebene
        lda iterl,x
        sta ip
        lda iterh,x
        sta ip+1
-       ldy #0
        lda (ip),y
        beq sc_up               ; keiner mehr
        cmp #2
        beq sc_sub
        jsr ipnext
        jmp -
sc_sub  ldy #1                  ; Name nach nbuf
        lda (ip),y
        sta nlen
        tax
        ldy #2
-       lda (ip),y
        sta nbuf-2,y
        iny
        dex
        bne -
        jsr ipnext
        ldx depth
        lda ip
        sta iterl,x
        lda ip+1
        sta iterh,x
        cpx #MAXDEP-1           ; zu tief: auslassen
        bcc +
        inc nskip
        jmp sc_dirs
+       jsr cd_nbuf
        bcc +
        inc nerr                ; Ordner nicht erreichbar
        bne sc_dirs
        inc nerr+1
        jmp sc_dirs
+       ldx depth               ; neue Ebene hinter dem Ende der alten
        lda fendl,x
        clc
        adc #1
        sta fbasel+1,x
        lda fendh,x
        adc #0
        sta fbaseh+1,x
        inc depth
        jsr enter
        bcs sc_end
        jmp sc_dirs
sc_up   lda depth               ; Ebene fertig: eine hoeher
        beq sc_end
        lda #'.'
        sta nbuf
        sta nbuf+1
        lda #2
        sta nlen
        jsr cd_nbuf
        dec depth
        jmp sc_dirs
sc_end  jmp cdstart              ; zurueck in den gewaehlten Ordner

; In den gewaehlten Ordner wechseln (absoluter Pfad, leer = Stamm)
cdstart lda #'/'
        sta nbuf
        ldx #0
-       cpx spathl
        beq +
        lda spath,x
        sta nbuf,x
        inx
        bne -
+       txa
        bne +
        inx
+       stx nlen
        jmp cd_nbuf

; Lesezeiger ip auf den naechsten Eintrag
ipnext  ldy #1
        lda (ip),y
        clc
        adc #2
        adc ip
        sta ip
        bcc +
        inc ip+1
+       rts

; In einen Ordner hinein: zaehlen, lesen, Dateien pruefen
; Carry gesetzt: RUN/STOP (abgebrochen)
enter   inc nfold
        bne +
        inc nfold+1
+       lda #0
        sta hdrdone
        ldx depth               ; Schreibzeiger: Anfang dieser Ebene
        lda fbasel,x
        sta wp
        lda fbaseh,x
        sta wp+1
        jsr getpath
        bcc +
        jmp en_err
+       #at 3, 0, COL_LABEL     ; Zeile 3: Ordner, der gerade dran ist
        #puts m_lnow
        #at 3, 8, COL_VALUE
        jsr ppath
        lda #40
        jsr spto
        lda #$13                ; Inhalt lesen
        jsr ucmd
        jsr ucirun
        bcs en_err
        lda ustl
        beq +
        lda USTAT
        cmp #'0'
        bne en_err
        lda USTAT+1
        cmp #'1'                ; leer
        beq en_end
        jsr uciok
        bcs en_err
+       lda #$14
        jsr ucmd
        lda #<cb_scan
        sta ucbv
        lda #>cb_scan
        sta ucbv+1
        jsr ucirun
        bcc en_end
en_err  inc nerr                ; Ordner nicht lesbar: als leer werten
        bne en_end
        inc nerr+1
en_end  ldy #0                  ; Endemarke
        tya
        sta (wp),y
        ldx depth
        lda wp
        sta fendl,x
        lda wp+1
        sta fendh,x
        lda fbasel,x            ; Dateien pruefen
        sta iterl,x
        sta ip
        lda fbaseh,x
        sta iterh,x
        sta ip+1
en_lp   ldy #0
        lda (ip),y
        beq en_ok
        cmp #3
        bne en_nx
        jsr stopchk
        beq en_stop
        jsr check
        jsr counts
en_nx   jsr ipnext
        jmp en_lp
en_ok   jsr counts
        clc
        rts
en_stop lda #1
        sta aborted
        jsr counts
        sec
        rts

; Ein Verzeichniseintrag beim Suchen: Ordner und .sid ablegen
cb_scan jsr entchk
        cmp #0
        beq cs_ok
        cpx #NAMEMAX+1
        bcc +
        inc nskip               ; Name zu lang
        bcs cs_ok
+       sta kb
        stx kx
        lda wp                  ; passt noch: wp + Laenge + 3 < BUFEND
        clc
        adc kx
        lda wp+1
        adc #0
        cmp #>BUFEND-1
        bcc +
        inc nskip               ; kein Platz mehr
        jmp cs_ok
+       ldy #0
        lda kb
        sta (wp),y
        iny
        lda kx
        sta (wp),y
        ldx #0
-       lda URBUF+1,x
        iny
        sta (wp),y
        inx
        cpx kx
        bne -
        lda kx
        clc
        adc #2
        adc wp
        sta wp
        bcc cs_ok
        inc wp+1
cs_ok   clc
        rts

; Eintrag pruefen: A = 0 weglassen, 2 Ordner, 3 .sid; X = Laenge
entchk  jsr namelen
        txa
        beq ec_no
        lda URBUF+1             ; mit . am Anfang: weglassen
        cmp #'.'
        beq ec_no
        lda URBUF
        and #$10
        beq +
        lda #2
        rts
+       cpx #5
        bcc ec_no
        lda URBUF-3,x
        cmp #'.'
        bne ec_no
        lda URBUF-2,x
        jsr upcase
        cmp #'S'
        bne ec_no
        lda URBUF-1,x
        jsr upcase
        cmp #'I'
        bne ec_no
        lda URBUF,x
        jsr upcase
        cmp #'D'
        bne ec_no
        lda #3
        rts
ec_no   lda #0
        rts

; Laenge des Namens im Antwortblock nach X (hoechstens 255)
namelen ldx #0
        lda url+1
        bne nl_big
        lda url
        beq nl_rt
        sec
        sbc #1
        sta nlim
        jmp nl_lp
nl_big  lda #255
        sta nlim
nl_lp   cpx nlim
        beq nl_rt
        lda URBUF+1,x
        beq nl_rt
        inx
        bne nl_lp
nl_rt   rts

; Datei an ip pruefen: erste 4 Bytes lesen
check   inc nsids
        bne +
        inc nsids+1
+       lda #0
        sta hdr4
        sta hdr4+1
        sta hdr4+2
        sta hdr4+3
        lda #$02                ; OPEN_FILE zum Lesen
        jsr ucmd
        lda #$01
        jsr uaddb
        ldy #1
        lda (ip),y
        sta kx
        lda #2
        sta kidx
-       ldy kidx                ; (uaddb veraendert Y)
        lda (ip),y
        jsr uaddb
        inc kidx
        dec kx
        bne -
        jsr ucirun
        bcs ck_err
        jsr uciok
        bcs ck_err
        lda #$04                ; READ_DATA: 4 Bytes
        jsr ucmd
        lda #4
        jsr uaddb
        lda #0
        jsr uaddb
        lda #<cb_hdr
        sta ucbv
        lda #>cb_hdr
        sta ucbv+1
        jsr ucirun
        php
        lda #$03                ; CLOSE_FILE
        jsr ucmd
        jsr ucirun
        plp
        bcs ck_err
        ldx #3                  ; RSID?
-       lda hdr4,x
        cmp m_rsid,x
        bne ck_ps
        dex
        bpl -
        inc nrsid
        bne +
        inc nrsid+1
+       jmp addres
ck_ps   ldx #3                  ; PSID?
-       lda hdr4,x
        cmp m_psid,x
        bne ck_oth
        dex
        bpl -
        inc npsid
        bne +
        inc npsid+1
+       rts
ck_oth  inc nother
        bne +
        inc nother+1
+       rts
ck_err  inc nerr
        bne +
        inc nerr+1
+       rts

; Antwort von READ_DATA: erste 4 Bytes merken
cb_hdr  ldx #0
-       cpx url
        bcs +
        cpx #4
        bcs +
        lda URBUF,x
        sta hdr4,x
        inx
        bne -
+       clc
        rts

; RSID gefunden: beim ersten im Ordner den Pfad als Zeile, dann den
; Dateinamen (eingerueckt).  Lange Texte gehen ueber mehrere Zeilen.
addres  lda hdrdone
        bne +
        inc hdrdone
        lda #<pathbuf
        sta r
        lda #>pathbuf
        sta r+1
        lda pathlen
        ldx #COL_FOLDER
        ldy #0
        jsr addtext
+       lda ip
        clc
        adc #2
        sta r
        lda ip+1
        adc #0
        sta r+1
        ldy #1
        lda (ip),y
        ldx #COL_RSID
        ldy #2
        jsr addtext
        lda nlines              ; Liste zeigen: das Ende sichtbar
        sec
        sbc #VROWS
        tax
        lda nlines+1
        sbc #0
        bcs +
        lda #0
        tax
+       stx vtop
        sta vtop+1
        jmp vdraw

; Text r (Laenge A, ASCII) in Farbe X, Einzug Y als Ergebniszeilen
addtext sta tlen
        stx tcol
        sty tind
        lda #0
        sta tpos
at_line lda nlines              ; Liste voll?
        cmp #<MAXLIN
        lda nlines+1
        sbc #>MAXLIN
        bcc +
        lda #1
        sta lfull
        rts
+       lda nlines
        sta kw
        lda nlines+1
        sta kw+1
        jsr lnaddr
        ldy #39                 ; leere Zeile
        lda #$20
-       sta (p),y
        dey
        bpl -
        ldy #40
        lda tcol
        sta (p),y
        ldy tind                ; Text ab Spalte tind
-       ldx tpos
        cpx tlen
        beq at_done
        sty kidx
        stx kx
        txa
        tay
        lda (r),y
        jsr a2s
        ldy kidx
        sta (p),y
        inc tpos
        iny
        cpy #40
        bcc -
at_done inc nlines
        bne +
        inc nlines+1
+       lda tpos
        cmp tlen
        bcc at_line
        rts

; ---------------------------------------------------------------------
;  UCI-Hilfen
; ---------------------------------------------------------------------
; CHANGE_DIR mit nbuf/nlen.  Carry gesetzt: Fehler
cd_nbuf lda #$11
        jsr ucmd
        ldx #0
-       cpx nlen
        beq +
        lda nbuf,x
        jsr uaddb
        inx
        bne -
+       jsr ucirun
        bcs +
        jsr uciok
+       rts

; GET_PATH nach pathbuf/pathlen.  Carry gesetzt: Fehler
getpath lda #0
        sta pathlen
        lda #$12
        jsr ucmd
        lda #<cb_path
        sta ucbv
        lda #>cb_path
        sta ucbv+1
        jmp ucirun
cb_path ldx #0
-       cpx url
        beq +
        cpx #PMAX
        bcs +
        lda URBUF,x
        beq +
        sta pathbuf,x
        inx
        bne -
+       stx pathlen
        clc
        rts

        .include "rf_uci.asm"

; ---------------------------------------------------------------------
;  Texte (ASCII)
; ---------------------------------------------------------------------
m_title .text " RSID Finder "
        #VERSION
        .byte 0
m_info  .null " F3 Folder  RETURN Scan  F7 Exit"
m_sinfo .null " RUN/STOP aborts the scan"
m_cinfo .null " RETURN Open  F3/STOP Use this folder"
m_scroll .null " CRSR F4/F6 HOME: scroll the list"
m_choose .null " Choose the folder to scan"
m_nosub .null "(no subfolders)"
m_lfold .null "Folder"
m_lnow  .null "Now"
m_lfdrs .null "Folders"
m_lsids .null "SID files "
m_lpsid .null "PSID"
m_lrsid .null "RSID      "
m_lother .null "Other"
m_lerr  .null "Errors    "
m_ready .null " Ready. RETURN scans the folder."
m_scan  .null " Scanning ..."
m_done  .null " Done."
m_abort .null " Aborted."
m_nonef .null " No RSID found."
m_lfull .null " List full."
m_skip  .null " Some skipped."
m_qexit .null " Exit? Press Y to confirm"
m_nouci .null " UCI not found: enable Command Interface"
m_psid  .text "PSID"
m_rsid  .text "RSID"
m_uhome #START_FOLDER
        .byte 0
m_uto   .null "UCI: no response"
m_uok   .null "00,OK"
m_unact .null "UCI inactive (please check $DF00-$DFFF)"

; ---------------------------------------------------------------------
;  Variablen (beim Start geloescht)
; ---------------------------------------------------------------------
        .virtual *
vstart
nfold   .word ?                 ; Zaehler (16 Bit), ab hier bis nclr
nsids   .word ?
npsid   .word ?
nrsid   .word ?
nother  .word ?
nerr    .word ?
nlines  .word ?                 ; Zeilen der Ergebnisliste
nskip   .byte ?                 ; ausgelassen (Name zu lang, zu tief)
lfull   .byte ?
aborted .byte ?
nclr    = * - nfold
scanned .byte ?
vtop    .word ?                 ; erste sichtbare Ergebniszeile
depth   .byte ?
fbasel  .fill MAXDEP
fbaseh  .fill MAXDEP
fendl   .fill MAXDEP
fendh   .fill MAXDEP
iterl   .fill MAXDEP
iterh   .fill MAXDEP
hdrdone .byte ?
hdr4    .fill 4
tlen    .byte ?
tcol    .byte ?
tind    .byte ?
tpos    .byte ?
ccount  .byte ?                 ; Ordnerwahl
csel    .byte ?
ctop    .byte ?
scol    .byte ?
pcol    .byte ?
pinv    .byte ?
stcol   .byte ?
kidx    .byte ?
kidx2   .byte ?
kend    .byte ?
kend2   .byte ?
klead   .byte ?
kcnt    .byte ?
kw      .word ?
kx      .byte ?
kx2     .byte ?
kx3     .byte ?
kb      .byte ?
nlim    .byte ?
nlen    .byte ?
nbuf    .fill 256
pathlen .byte ?
pathbuf .fill PMAX+1
spathl  .byte ?
spath   .fill PMAX+1
msgbuf  .fill 40
ucion   .byte ?
ucl     .word ?
ubt     .byte ?
ucbv    .word ?
ustl    .byte ?
url     .word ?
uto     .fill 3
uwhere  .byte ?
ust     .byte ?
ustreg  .byte ?
USTAT   .fill 80
UCBUF   .fill 256
URBUF   .fill 1024
vend
        .endv
        .cerror vend > BUF, "Programm und Variablen reichen ueber $2FFF"
