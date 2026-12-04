; =====================================================================
;  sp_plfile.asm  -  playlist files (.que), since 0.2.5
;
;  Save: S in the playlist.  The browser shows folders; S saves in the
;  current folder (RETURN on a .que file offers its name).  Then enter
;  a name; an existing file asks before overwriting.
;  Load: RETURN on a .que file in the browser.  A non-empty playlist
;  asks before it is replaced.  Missing files and folders are skipped
;  only during playback.
;
;  File format: text, first line PSIDQUE, then one full path per line,
;  e.g. /Usb0/Music/Hubbard/Commando.sid.  Lines end with LF ($0A); CR
;  and CR LF are accepted when loading.  Lines over 127 characters,
;  folders over 79 and names over 63 characters are skipped.
;
;  Overlays: save and load live in RAM under the KERNAL (part O) and are
;  swapped into the visualization window (OVL = vz_win) when called.
;  The visualization runs only on the main screen, an overlay only from
;  the playlist or browser.  Swapping uses 8-byte chunks with the IRQ
;  (music) running in between.  An overlay may use everything except
;  the window; its variables live inside the overlay (swapped with it).
; =====================================================================

NQMAX   = 20                    ; max. length of a playlist file name

; Overlay calls (plsave, plload), swapping and tables: sp_snoop.asm
; (since 0.2.19, next to overlay 0)

; =====================================================================
;  Part O: overlays (copied to OVBASE at startup)
; =====================================================================
        .section ovpl           ; in part O (sp_snoop.asm), since 0.2.19

; ---------------------------------------------------------------------
;  Overlay 1: save playlist (overlay 0 until 0.2.18)
; ---------------------------------------------------------------------
ovs_src
        .logical OVL
        lda plcount
        bne +
        ldx #<o_empty           ; empty: nothing to save
        ldy #>o_empty
        jmp confirm
+       lda #1                  ; browser: choose a folder
        sta bsave
        jsr browse
        lda #0
        sta bsave
        bcc os_file             ; RETURN on a file
        lda bf5
        cmp #2
        beq os_8                ; S: save here
        rts                     ; STOP, F3, F1: cancel
os_file lda brec                ; .que: offer its name
        cmp #4
        bne os_8
        lda nlen
        sec
        sbc #4
        sta nlen
        bne os_name
os_8    lda #8                  ; default: playlist
        sta nlen
        ldx #7
-       lda o_defn,x
        sta nbuf,x
        dex
        bpl -
; Enter the name (without .que)
os_name jsr stclear
        ldx #<o_name
        ldy #>o_name
        jsr stmsg
        jsr stname
        ldx #<o_que
        ldy #>o_que
        jsr stmsg
        jsr getkey
        cmp #$0d
        beq os_ok
        cmp #$03                ; STOP: cancel
        bne +
        rts
+       cmp #$14                ; DEL
        bne +
        lda nlen
        beq os_name
        dec nlen
        jmp os_name
+       jsr o_k2a               ; key -> character (0 = not allowed)
        beq os_name
        ldx nlen
        cpx #NQMAX
        bcs os_name
        sta nbuf,x
        inc nlen
        jmp os_name
os_ok   lda nlen
        beq os_name
        tax                     ; append .que
        ldy #0
-       lda o_que,y
        sta nbuf,x
        inx
        iny
        cpy #4
        bne -
        stx nlen
        jsr uopenr              ; already exists?
        bcs os_new
        jsr uclose
        ldx #<o_over
        ldy #>o_over
        jsr confirm
        bcc os_new
        rts
os_werr jsr ukeep               ; write error: keep the message,
        jsr uclose              ; close, show it
        jsr stclear
        jsr showdrv
        jmp getkey
os_uerr jsr ushow
        jmp getkey
os_new  lda #$0e                ; write, create, overwrite
        jsr uopen
        bcs os_uerr
        jsr o_wbeg
        ldx #0                  ; signature
-       lda o_hdr,x
        jsr o_wb
        bcs os_werr
        inx
        cpx #8
        bne -
        lda #0
        sta plj
os_ent  lda plj                 ; per entry: path, name, LF
        cmp plcount
        bcs os_end
        jsr plget
        ldx prec
        jsr pfget               ; folder to pfbuf (+0 length, +1 path)
        ldx #0
-       cpx pfbuf
        beq +
        lda pfbuf+1,x
        jsr o_wb
        bcs os_werr
        inx
        bne -
+       lda pfbuf,x             ; add / if the last character is not /
        cmp #'/'
        beq +
        lda #'/'
        jsr o_wb
        bcs os_werr
+       ldx #0
-       cpx prec+1
        beq +
        lda prec+4,x
        jsr o_wb
        bcs os_werr
        inx
        bne -
+       lda #$0a
        jsr o_wb
        bcs os_werr
        inc plj
        bne os_ent
os_end  lda ucl                 ; write the rest
        cmp #5
        bcc +
        jsr urunok
        bcc +
        jmp os_werr
+       jsr uclose
        jsr binval              ; browser: re-read the list (new file)
        jsr stclear
        ldx #<o_saved
        ldy #>o_saved
        jsr stmsg
        lda plcount
        jsr stnum
        ldx #<o_anykey
        ldy #>o_anykey
        jsr stmsg
        jmp getkey

; Add byte A to the write command; when full (128 bytes) send it and
; start a new one.  X is preserved.  Carry set: error (text in USTAT)
o_wb    jsr uaddb
        lda ucl
        bpl o_ok                ; still below 128
        stx o_x
        jsr urunok
        ldx o_x
        bcs o_rt
o_wbeg  lda #$05                ; WRITE_DATA: $01 $05 0 0 data
        jsr ucmd
        lda #0
        jsr uaddb
        jsr uaddb
o_ok    clc
o_rt    rts

; Key A -> name character: a-z A-Z 0-9 - _ (else 0)
o_k2a   cmp #$41
        bcc o_k2lo
        cmp #$5b
        bcs +
        ora #$20                ; a-z
        rts
+       cmp #$5f                ; left arrow: _
        beq o_kok
        cmp #$c1
        bcc o_kno
        cmp #$db
        bcs o_kno
        and #$7f                ; A-Z
        rts
o_k2lo  cmp #'-'
        beq o_kok
        cmp #'0'
        bcc o_kno
        cmp #'9'+1
        bcc o_kok
o_kno   lda #0
o_kok   ora #0                  ; Z set: not allowed
        rts

o_x     .byte 0
o_defn  .text "playlist"
o_hdr   .text "PSIDQUE", $0a
o_name  .null " Name: "
o_que   .null ".que"
o_over  .null " File exists. Overwrite? Press Y"
o_empty .null " Playlist is empty"
o_saved .null " Saved: "
o_anykey .null " entries"
        .here
ovs_end

; ---------------------------------------------------------------------
;  Overlay 2: load playlist (overlay 1 until 0.2.18); file nbuf/nlen in the current folder
; ---------------------------------------------------------------------
ovl_src
        .logical OVL
        lda plcount             ; list not empty: replace?
        beq +
        ldx #<o_repl
        ldy #>o_repl
        jsr confirm
        bcc +
        rts
+       jsr uopenr
        bcc +
        jsr ushow
        jmp getkey
+       lda #0
        sta ol_pos
        sta ol_hdr
        sta alln                ; loaded
        sta rsk                 ; skipped
        sta allerr+1            ; abort (message in allerr)
        lda #$04                ; READ_DATA: everything (up to 64 KB)
        jsr ucmd
        lda #$ff
        jsr uaddb
        jsr uaddb
        lda #<ol_cb
        sta ucbv
        lda #>ol_cb
        sta ucbv+1
        jsr ucirun
        lda allerr+1
        bne +
        jsr ol_line             ; last line without line end
+       jsr uclose
        jsr binval              ; pathbuf belongs to the browser again
        lda allerr+1            ; abort: message
        beq +
        tay
        lda allerr
        jsr stshowm
        jmp getkey
+       jsr stclear             ; Loaded: n, skipped m
        ldx #<o_loaded
        ldy #>o_loaded
        jsr stmsg
        lda alln
        jsr stnum
        lda rsk
        beq +
        ldx #<o_skip
        ldy #>o_skip
        jsr stmsg
        lda rsk
        jsr stnum
+       jmp getkey

; One data block (URBUF, length url): split into lines
ol_cb   lda #<URBUF
        sta r
        lda #>URBUF
        sta r+1
        lda url
        sta kcnt
        lda url+1
        sta kcnt+1
ol_lp   lda kcnt
        ora kcnt+1
        bne +
        clc
        rts
+       lda kcnt
        bne +
        dec kcnt+1
+       dec kcnt
        ldy #0
        lda (r),y
        inc r
        bne +
        inc r+1
+       cmp #$0d
        beq ol_eol
        cmp #$0a
        beq ol_eol
        ldx ol_pos              ; 128 characters or more: too long ($80)
        bmi ol_lp
        sta hnew,x
        inc ol_pos
        jmp ol_lp
ol_eol  jsr ol_line
        bcc ol_lp
        rts                     ; abort

; Process line hnew (length ol_pos).  Carry set: abort
ol_line ldx ol_pos
        beq ol_ok               ; empty line
        lda #0
        sta ol_pos
        txa
        bmi ol_skip             ; too long
        lda ol_hdr
        bne ol_ent
        cpx #7                  ; first line: signature PSIDQUE
        bcc ol_bad
        ldy #6
-       lda hnew,y
        cmp ol_id,y
        bne ol_bad
        dey
        bpl -
        inc ol_hdr
        jsr pl_clear            ; only now clear the old list
        clc
        rts
ol_skip inc rsk
ol_ok   clc
        rts
ol_bad  lda #<o_noque
        sta allerr
        lda #>o_noque
        sta allerr+1
        sec
        rts
ol_ent  stx kv                  ; length; find the last /
        dex
-       lda hnew,x
        cmp #'/'
        beq +
        dex
        bpl -
        bmi ol_skip             ; no /
+       inx                     ; folder including /
        cpx #PMAX+1
        bcs ol_skip
        stx pathlen
        lda kv                  ; name: the rest
        sec
        sbc pathlen
        beq ol_skip
        cmp #NMAX+1
        bcs ol_skip
        sta nlen
        ldx #0
-       lda hnew,x
        sta pathbuf,x
        inx
        cpx pathlen
        bne -
        ldy #0
-       lda hnew,x
        sta nbuf,y
        inx
        iny
        cpy nlen
        bne -
        lda #0
        sta pathcut
        jsr pl_add
        bcc +
        sta allerr              ; e.g. list full: abort
        sty allerr+1
        rts
+       inc alln
        clc
        rts

ol_pos  .byte 0
ol_hdr  .byte 0
ol_id   .text "PSIDQUE"
o_repl  .null " Replace playlist? Press Y"
o_loaded .null " Loaded: "
o_skip  .null ", skipped: "
o_noque .null " Not a playlist file"
        .here
ovl_end

        .send ovpl
