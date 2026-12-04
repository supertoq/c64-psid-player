; =====================================================================
;  sp_playlist.asm  -  playlist of the PSID player
;
;  Everything lives in RAM under the I/O area ($D000-$DFFF, 4096 bytes).
;  Access only between pl_in and pl_out (SEI, $01 = $34).
;
;  Entries grow upward from PLBASE, each as long as its name:
;    +0 folder number
;    +1 file name length n (at most NMAX)
;    +2 play time minutes   (0:00 = default DEFAULT_MIN/DEFAULT_SEC;
;    +3 play time seconds    not yet adjustable, reserved)
;    +4 file name (n characters)        -> entry = 4 + n bytes
;  Folders grow downward from PLEND, each path stored once:
;    +0 path length p, +1 number, +2 path as returned by GET_PATH
;                                        -> folder = 2 + p bytes
;  Free space lies between the end of the entries (pleend) and the
;  lowest folder (plflo).  A folder no longer used by any entry is
;  released when entries are removed.
;
;  Interface: plget A copies an entry to prec, pfget X copies folder X
;  to pfbuf (+0 length, +1 path).
;
;  Saving and loading as a file: sp_plfile.asm.
; =====================================================================

PLBASE  = $d000
PLEND   = $e000
PLMAX   = 250                   ; max. entries ($FF = none)
PLREC   = 4+NMAX                ; longest entry
PFREC   = PMAX+1
PLCHUNK = 128                   ; move in chunks (music keeps playing)

; Map / unmap the RAM under the I/O area
; (X, Y and carry preserved)
pl_in   sei
        lda $01
        sta bkmem
        lda #$34                ; all RAM
        sta $01
        rts
pl_out  lda bkmem
        sta $01
        cli
        rts

; Reset the plget cache to the start (after any list change)
plcres  lda #0
        sta plci
        lda #<PLBASE
        sta plcp
        lda #>PLBASE
        sta plcp+1
        rts

; Read entry A into prec; afterwards plcp = address of the entry.
; The position of the last entry read is cached, which keeps drawing
; the list fast.
plget   sta plgi
        jsr pl_in
        lda plgi
        cmp plci
        bcs +
        jsr plcres              ; before it: from the start
+       lda plcp
        sta q
        lda plcp+1
        sta q+1
-       lda plci
        cmp plgi
        beq pg_cp
        ldy #1                  ; next entry: + 4 + length
        lda (q),y
        clc
        adc #4
        adc q
        sta q
        bcc +
        inc q+1
+       inc plci
        jmp -
pg_cp   lda q
        sta plcp
        lda q+1
        sta plcp+1
        ldy #1
        lda (q),y
        clc
        adc #3
        tay
-       lda (q),y
        sta prec,y
        dey
        bpl -
        jmp pl_out

; Find folder X (between pl_in and pl_out): q = address.
; Carry set: not found.  X preserved.
pl_fid  stx plf2
        lda plflo
        sta q
        lda plflo+1
        sta q+1
-       lda q+1
        cmp #>PLEND
        bcs fi_no
        ldy #1
        lda (q),y
        cmp plf2
        beq fi_yes
        dey
        lda (q),y
        clc
        adc #2
        adc q
        sta q
        bcc -
        inc q+1
        bne -
fi_no   sec
        rts
fi_yes  clc
        rts

; Read folder X into pfbuf (+0 length, +1 path; 0 = not found).
; X preserved.
pfget   jsr pl_in
        jsr pl_fid
        lda #0
        sta pfbuf
        bcs +
        ldy #0
        lda (q),y
        sta pfbuf
        tax
        beq +
        ldy #2
-       lda (q),y
        sta pfbuf-1,y
        iny
        dex
        bne -
+       ldx plf2
        jmp pl_out

; Find folder pathbuf/pathlen.  Carry clear: found, X = number
pl_ffind
        jsr pl_in
        lda plflo
        sta q
        lda plflo+1
        sta q+1
ff_lp   lda q+1
        cmp #>PLEND
        bcs ff_no
        ldy #0
        lda (q),y
        cmp pathlen
        bne ff_nx
        ldy #2
        ldx #0
-       cpx pathlen
        beq ff_yes
        lda (q),y
        cmp pathbuf,x
        bne ff_nx
        inx
        iny
        bne -
ff_yes  ldy #1
        lda (q),y
        tax
        jsr pl_out
        clc
        rts
ff_nx   ldy #0
        lda (q),y
        clc
        adc #2
        adc q
        sta q
        bcc ff_lp
        inc q+1
        bne ff_lp
ff_no   jsr pl_out
        sec
        rts

; Free number for a new folder in X.  Carry set: none left
pl_newid
        jsr pl_in
        ldx #0
-       jsr pl_fid
        bcs +
        inx
        cpx #255
        bcc -
        jsr pl_out
        sec
        rts
+       jsr pl_out
        clc
        rts

; Free space to plfree (plflo - pleend)
plfrei  sec
        lda plflo
        sbc pleend
        sta plfree
        lda plflo+1
        sbc pleend+1
        sta plfree+1
        rts

; Append file nbuf/nlen of the current folder (pathbuf).
; Carry set: not possible, A/Y = message
pl_add  lda plcount
        cmp #PLMAX
        bcc +
        lda #<m_plfull
        ldy #>m_plfull
        sec
        rts
+       lda pathcut
        bne +
        lda pathlen
        bne ++
+       lda #<m_ppath
        ldy #>m_ppath
        sec
        rts
+       lda nlen                ; room for the entry
        clc
        adc #4
        sta plneed
        lda #0
        sta plneed+1
        sta plnewf
        jsr pl_ffind            ; folder already present?
        bcc pa_have
        jsr pl_newid            ; no: new folder
        bcc +
        lda #<m_plfold
        ldy #>m_plfold
        sec
        rts
+       inc plnewf
        lda pathlen             ; plus room for the folder
        clc
        adc #2
        adc plneed
        sta plneed
        bcc pa_have
        inc plneed+1
pa_have stx plf
        jsr plfrei              ; does it still fit?
        lda plfree+1
        cmp plneed+1
        bcc pa_mem
        bne +
        lda plfree
        cmp plneed
        bcs +
pa_mem  lda #<m_plmem
        ldy #>m_plmem
        sec
        rts
+       lda plnewf              ; create the new folder at the bottom
        beq pa_ent
        lda pathlen
        clc
        adc #2
        sta plk
        sec
        lda plflo
        sbc plk
        sta plflo
        sta q
        lda plflo+1
        sbc #0
        sta plflo+1
        sta q+1
        jsr pl_in
        ldy #0
        lda pathlen
        sta (q),y
        iny
        lda plf
        sta (q),y
        ldx #0
-       cpx pathlen
        beq +
        lda pathbuf,x
        iny
        sta (q),y
        inx
        bne -
+       jsr pl_out
pa_ent  lda plf                 ; append the entry
        sta prec
        lda nlen
        sta prec+1
        lda #0
        sta prec+2
        sta prec+3
        ldx #0
-       cpx nlen
        beq +
        lda nbuf,x
        sta prec+4,x
        inx
        bne -
+       lda pleend
        sta q
        lda pleend+1
        sta q+1
        jsr pl_in
        ldy nlen
        iny
        iny
        iny
-       lda prec,y
        sta (q),y
        dey
        bpl -
        jsr pl_out
        lda nlen
        clc
        adc #4
        adc pleend
        sta pleend
        bcc +
        inc pleend+1
+       inc plcount
        clc
        rts

; Moving, removing, swapping, clearing: sp_pledit.asm (part C)

; Change to the folder of entry prec (from the root, one level at a
; time).  The browser re-reads its list afterwards.
; Carry set: error (message in USTAT)
plcd    jsr binval
        lda #0
        sta bsp
        sta bpend
        jsr cd_root
        bcs pc_rt
        ldx prec
        jsr pfget
        lda pfbuf
        sta pltl
        beq pc_ok
        ldy #1
        ldx #0
pc_ch   lda pfbuf,y
        cmp #'/'
        beq pc_sep
        cpx #NMAX
        bcs +
        sta nbuf,x
        inx
+       jmp pc_nx
pc_sep  jsr pc_cd
        bcs pc_rt
        ldx #0
pc_nx   cpy pltl
        beq +
        iny
        bne pc_ch
+       jsr pc_cd               ; last part without trailing /
        bcs pc_rt
pc_ok   clc
pc_rt   rts
pc_cd   txa                     ; change to the part in nbuf (length X)
        beq +
        sta nlen
        sty plty
        jsr cd_nbuf
        ldy plty
        rts
+       clc
        rts

; Play entry A.  A afterwards: 1 = playing, 2 = error (lmsg)
pl_play sta plidx
        sta plcur
        jsr plget
        jsr plcd
        bcc +
        jsr ukeep               ; folder missing: UCI message
        lda #<msgbuf
        sta lmsg
        lda #>msgbuf
        sta lmsg+1
        jmp pp_err
+       jsr pr2nb               ; file name
        lda prec+2              ; play time: entry or default
        ldx prec+3
        cmp #0
        bne +
        cpx #0
        bne +
        lda #DEFAULT_MIN
        ldx #DEFAULT_SEC
+       sta tlmin
        stx tlsec
        jsr playfile
        bcs pp_err
        lda #1
        sta plon
        rts
pp_err  lda #0
        sta plon
        lda #2
        rts

; Next tune.  A = 1: automatic (time limit reached), 0: key.
; A afterwards: 0 = nothing done, 1 = playing, 2 = error, 3 = end of list
; Entries that cannot be played (missing folder or file, not a PSID
; ...) are skipped silently.  If none plays, it stops after one round
; with an error (message of the last attempt).
pl_next sta plauto
        ldx #0
        .byte $2c               ; (skips ldx #1)
; Previous tune (result as pl_next)
pl_prev ldx #1
        stx pldir
        lda plcount
        beq pn_none
        sta pltry
pn_lp   ldx plcur
        lda pldir
        bne pn_bk
        inx                     ; ($FF = none yet: the first one)
        cpx plcount
        bcc pn_go
        .if PL_REPEAT
        ldx #0                  ; at the end: start over
        .else
        lda plauto
        beq pn_none
        jsr stopsong
        lda #0
        sta plon
        lda #3
        rts
        .endif
pn_go   txa
        jsr pl_play
        cmp #2
        bne pn_rt
        dec pltry               ; not playable: try the next one
        bne pn_lp
        jsr stopsong            ; none playable: stop
        lda #2
pn_rt   rts
pn_none lda #0
        rts
pn_bk   cpx #0
        beq +
        cpx #$ff
        beq +
        dex
        jmp pn_go
+       .if PL_REPEAT
        ldx plcount             ; at the start: the last one
        dex
        .else
        ldx #0
        .endif
        jmp pn_go

; ---------------------------------------------------------------------
;  Playlist view
;  CRSR up/down, F4/F6, HOME: cursor   RETURN: play
;  DEL: remove   M: move (CRSR up/down, RETURN or M drops)
;  CLR: clear (asks first)   F3: browser to add files
;  STOP or F1: back   SPACE: pause / resume
;  A afterwards: 0 = back, 1 = playing, 2 = error (lmsg)
; ---------------------------------------------------------------------
PVROWS  = BROWS-1               ; list rows (row 22 = keys)

plview  lda #0
        sta pvmove
pv_new  jsr clrscr
        lda #COL_PL_BORDER      ; (after clrscr, which sets COL_BORDER)
        sta $d020
        lda #COL_PL_KEYS
        ldx #22
        jsr krowset
        lda #<m_plkeys
        ldy #>m_plkeys
        jsr keyrow
        lda #<m_plkey2
        ldy #>m_plkey2
        jsr infopg
pv_draw jsr pvdraw
pv_lp   jsr getkey
        ldx pvmove
        beq pv_key
        cmp #$11                ; moving: down
        bne +
        ldx pvsel
        inx
        cpx plcount
        bcs pv_lpk
        txa
        tay
        ldx pvsel
        jsr pl_swap
        inc pvsel
        jmp pv_draw
+       cmp #$91                ; up
        bne +
        ldx pvsel
        beq pv_lpj
        ldy pvsel
        dey
        jsr pl_swap
        dec pvsel
        jmp pv_draw
+       cmp #$0d                ; RETURN, M, STOP: drop
        beq pv_drop
        cmp #'M'
        beq pv_drop
        cmp #$cd                ; SHIFT+M
        beq pv_drop
        cmp #$03
        bne pv_lpj
pv_drop lda #0
        sta pvmove
        jmp pv_draw
pv_key  cmp #$0d
        bne +
        lda plcount
        beq pv_lpj
        lda pvsel
        jmp pl_play
+       cmp #$03                ; STOP
        beq pv_back
        cmp #$85                ; F1
        bne +
pv_back lda #0
        rts
+       cmp #' '                ; SPACE: pause / resume
        bne +
        jsr spctog
        jsr ststate
pv_lpk  jmp pv_lp
+
        .if PL_FILES
        cmp #'S'                ; S: save the playlist
        bne +
        jsr plsave
        jmp pv_new
+
        .endif
        cmp #$86                ; F3: browser, + appends
        bne pv_more
        jsr browse
        bcc +
        jmp pv_new              ; STOP: back to the view
+       jmp brplay              ; RETURN: play (list or single)
pv_more ldx plcount             ; everything else needs entries
        bne +
pv_lpj  jmp pv_lp
+       cmp #$11                ; CRSR down
        bne +
        ldx pvsel
        inx
        cpx plcount
        bcs pv_lpj
        stx pvsel
        jmp pv_draw
+       cmp #$91                ; CRSR up
        bne +
        ldx pvsel
        beq pv_lpj
        dec pvsel
        jmp pv_draw
+       cmp #$8b                ; F6: page down
        bne +
        lda pvsel
        clc
        adc #PVROWS
        bcs pv_last
        cmp plcount
        bcc pv_set
pv_last ldx plcount
        dex
        txa
pv_set  sta pvsel
        jmp pv_draw
+       cmp #$8a                ; F4: page up
        bne +
        lda pvsel
        sec
        sbc #PVROWS
        bcs pv_set
        lda #0
        beq pv_set
+       cmp #$13                ; HOME
        bne +
        lda #0
        beq pv_set
+       cmp #$14                ; DEL: remove
        bne +
        lda pvsel
        jsr pl_del
        jmp pv_draw
+       cmp #'M'                ; M: move
        beq +
        cmp #$cd
        bne ++
+       lda #1
        sta pvmove
        jmp pv_draw
+       cmp #$93                ; CLR: clear (asks first)
        bne pv_lpj
        ldx #<m_qclear
        ldy #>m_qclear
        jsr confirm
        bcs +
        jsr pl_clear
+       jmp pv_draw

; Draw the view
pvdraw  ldx plcount             ; keep the cursor in range
        beq +
        dex
+       cpx pvsel
        bcs +
        stx pvsel
+       lda pvsel               ; keep the cursor visible
        cmp pvtop
        bcs +
        sta pvtop
+       sec
        sbc pvtop
        cmp #PVROWS
        bcc +
        lda pvsel
        sec
        sbc #PVROWS-1
        sta pvtop
+       #at 0, 0, COL_PL_TITLE  ; top bar
        lda #$80
        sta pinv
        #puts m_pltitle
        lda plcount
        jsr k_pdec
        #puts m_of
        lda #PLMAX
        jsr k_pdec
        lda #30                 ; right: free memory in bytes
        jsr k_spto
        #puts m_free
        jsr plfrei
        lda plfree
        ldx plfree+1
        jsr k_pw16
        lda #40
        jsr k_spto
        lda #0
        sta pinv
        lda #1
        sta drow2
pv_rows lda drow2               ; entry pvtop + row - 1
        clc
        adc pvtop
        bcs pv_clr
        sbc #0                  ; (carry clear: minus 1)
        cmp plcount
        bcs pv_clr
        jsr pvrow
        jmp pv_nx
pv_clr  jsr sd_clr
        lda #COL_PL_ENTRY
        jsr rowcol
pv_nx   inc drow2
        lda drow2
        cmp #PVROWS+1
        bcc pv_rows
        jsr stclear
        lda pvmove              ; moving: help in the status line
        beq +
        ldx #<m_plmove
        ldy #>m_plmove
        jmp stmsg
+       lda plcount
        bne +
        #at 2, 2, COL_HINT      ; empty: hint
        #puts m_plemp1
        #at 3, 2, COL_HINT
        #puts m_plemp2
        rts
+       lda pvsel               ; status line: folder of the entry
        jsr plget
        ldx prec
        jsr pfget
        lda pfbuf
        sta pltl
        beq pv_rt
        lda #' '
        jsr stputc
        ldy #1                  ; long path: show the end
        lda pltl
        cmp #40
        bcc +
        sbc #38
        tay
+
-       lda pfbuf,y
        sty kidx
        jsr stputc
        ldy kidx
        cpy pltl
        beq pv_rt
        iny
        bne -
pv_rt   rts

; Show entry A in row drow2: cursor, number, * = playing, name
pvrow   sta bidx
        jsr plget
        jsr sd_clr
        lda #COL_PL_ENTRY
        ldx plon
        beq +
        ldx bidx
        cpx plcur
        bne +
        lda #COL_PL_PLAYING
+       ldx bidx
        cpx pvsel
        bne +
        lda #COL_PL_SELECT
        ldx pvmove
        beq +
        lda #COL_PL_MOVE
+       jsr rowcol
        ldy #0
        lda bidx
        cmp pvsel
        bne +
        lda #'>'
        sta (sc),y
+       ldx bidx
        inx
        txa
        jsr dec3
        ldy #1
        lda numbuf
        sta (sc),y
        iny
        lda numbuf+1
        sta (sc),y
        iny
        lda numbuf+2
        sta (sc),y
        lda plon
        beq +
        lda bidx
        cmp plcur
        bne +
        ldy #4
        lda #'*'
        sta (sc),y
+       ldy #5
        ldx #0
-       cpx prec+1
        beq +
        cpy #40
        bcs +
        lda prec+4,x
        stx dx
        jsr a2s
        ldx dx
        sta (sc),y
        iny
        inx
        bne -
+       rts

; Print A/X (low/high, 0-65535) in decimal without leading zeros
k_pw16  sta kw16
        stx kw16+1
        lda #0
        sta klead
        ldx #0
pw_dig  ldy #0
pw_sub  lda kw16                ; subtract as often as possible
        sec
        sbc pw16lo,x
        pha
        lda kw16+1
        sbc pw16hi,x
        bcc pw_out
        sta kw16+1
        pla
        sta kw16
        iny
        bne pw_sub
pw_out  pla
        tya
        bne +
        lda klead               ; skip leading zeros
        beq pw_nx
        lda #0
+       ora #'0'
        stx kx16
        jsr k_putc
        ldx kx16
        inc klead
pw_nx   inx
        cpx #4
        bne pw_dig
        lda kw16                ; units always
        ora #'0'
        jmp k_putc
pw16lo  .byte <10000, <1000, <100, <10
pw16hi  .byte >10000, >1000, >100, >10
