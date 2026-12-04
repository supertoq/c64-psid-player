; =====================================================================
;  sp_browser.asm  -  file browser of the PSID player
;  Copy of the file browser module (filebrowser.asm), adapted:
;    - UCI only (USB stick / SD card), no disk drives
;    - shows folders and files ending in .sid (and .que with PL_FILES)
;    - names up to NMAX characters: the list keeps the first BNAME
;      characters and the entry number in the folder; the full name is
;      read from the folder again on RETURN
;    - selection only (LOAD), no name input
;    - + appends the file under the cursor to the playlist; on a
;      folder all SID files in it
;    - keys via the main program's getkey (own keyboard scan)
;
;  fb_init     detect the UCI, start folder m_uhome
;  fb_select   show the browser.  Carry clear: file selected, name in
;              nbuf/nlen (folder already changed).
;              Carry set: STOP or error.
;  List in RAM under the KERNAL from BLIST, BMAX entries of 32 bytes:
;    +0 type (0 = .., 2 = folder, 3 = file, 4 = .que)
;    +1 entry number in the folder (2 bytes)
;    +3 length of the full name (at most 255)
;    +4 the first BNAME characters of the name
; =====================================================================

inc16   .macro
        inc \1
        bne _skip
        inc \1+1
_skip
        .endm

msg     .macro
        ldx #<\1
        ldy #>\1
        jsr stmsg
        .endm

fb_init = ucidet

; Convert an ASCII character to a screen code.
; Input in A, screen code returned in A.
; X is 0 afterwards.
a2s     cmp #$40                ; below $40 (digits, space, punctuation):
        bcc a2s_lo              ; no special characters (since 0.2.21)
        ldx #NA2S-1             ; no 128-byte table since 0.2.2
-       cmp a2sin,x             ; special characters
        beq a2s_sp
        dex
        bpl -
a2s_lo  ldx #0
        cmp #$20
        bcc a2s_np              ; control characters
        cmp #$5b
        bcc a2s_rt              ; $20-$5A: unchanged
        cmp #$7b
        bcs a2s_np              ; $7B and up: not printable
        and #$1f                ; $5B-$7A (lower case): & $1F
a2s_rt  rts
a2s_sp  lda a2sout,x
        ldx #0
        rts
a2s_np  lda #ALT_OTHER
        rts
; Special characters and their screen codes (substitutes from the options)
a2sin   .byte $40, $5c, $5e, $5f, $60, $7b, $7c, $7d, $7e
a2sout  .byte 0, ALT_BACKSLASH, ALT_CARET, ALT_UNDERSCORE, ALT_BACKTICK
        .byte ALT_LBRACE, ALT_PIPE, ALT_RBRACE, ALT_TILDE
NA2S    = a2sout - a2sin

rowlo   .for i = 0, i < 25, i += 1
        .byte <(SCREEN+i*40)
        .next
rowhi   .for i = 0, i < 25, i += 1
        .byte >(SCREEN+i*40)
        .next

; ---------------------------------------------------------------------
;  Status line (reversed) and info line
; ---------------------------------------------------------------------
stclear ldx #39
        lda #$a0
-       sta STAT,x
        dex
        bpl -
        lda #0
        sta stcol
        rts

stputc  jsr a2s                 ; print character A
        ora #$80
        ldx stcol
        cpx #40
        bcs +
        sta STAT,x
        inc stcol
+       rts

stmsg   jsr tfix                ; print text, address in X (low) and Y (high)
        stx p
        sty p+1
        ldy #0                  ; terminated by 0
-       lda (p),y
        beq +
        jsr stputc
        iny
        bne -
+       rts

showdrv ldx #<msgbuf            ; text from msgbuf to the status line
        ldy #>msgbuf
        jmp stmsg

; Write text (A = low, Y = high) to the info line (with ~ key caps)
infopg  pha
        lda #COL_INFO
        ldx #24
        jsr krowset
        pla
        jmp keyrow

; ---------------------------------------------------------------------
;  Browser
;  CRSR up/down, F4/F6 (page), HOME: move the cursor
;  RETURN: enter folder or .., select a file (play)
;  +: append the file to the playlist (on a folder: all files)
;  F1: to the playlist (bf5 = 1, otherwise like STOP)
;  SPACE: pause / resume
;  STOP or F3: back.  Folder and cursor are kept for next time.
; ---------------------------------------------------------------------
fb_select
        jsr ucihere
        bcc +
        lda #<m_unact
        ldy #>m_unact
        jsr ushow_m
        jsr getkey
        sec
        rts
+       lda #COL_BR_BORDER
        sta $d020
gn_list lda bvalid              ; read the list if needed
        bne gn_show
        jsr bload
        bcc +
        jsr getkey              ; leave the error message readable
        sec
        rts
+       lda #1
        sta bvalid
        lda bpend               ; after ..: cursor on the folder we
        beq gn_show             ; came from
        sec
        sbc #1
        cmp bcount
        bcc +
        lda #0
+       sta bsel
        lda #0
        sta bpend
gn_show lda #<m_pgb
        ldy #>m_pgb
        ldx bmore
        beq +
        lda #<m_more
        ldy #>m_more
+
        .if PL_FILES
        ldx bsave               ; saving: different key help
        beq +
        lda #<m_pgs
        ldy #>m_pgs
+
        .endif
        jsr infopg
        jsr bdraw
        jsr stclear
        ldx #<m_lp
        ldy #>m_lp
        .if PL_FILES
        lda bsave
        beq +
        ldx #<m_sp
        ldy #>m_sp
+
        .endif
        jsr stmsg
gn_lp   jsr getkey
        cmp #$0d
        bne +
        jmp gn_ok
+       cmp #$03                ; STOP or F3: back
        beq gn_stop
        cmp #$86
        bne +
gn_stop sec
        rts
+       cmp #$85                ; F1: to the playlist (like STOP, bf5 = 1)
        bne +
        lda #1
        sta bf5
        sec
        rts
+       cmp #' '                ; SPACE: pause / resume
        bne +
        jsr spctog
        jsr ststate
        jmp gn_lp
+
        .if PL_FILES
        cmp #'S'                ; saving: S saves here
        bne +
        ldx bsave
        beq +
        lda #2                  ; (bf5 = 2)
        sta bf5
        sec
        rts
+
        .endif
        cmp #'+'                ; append to the playlist
        bne +
        jmp gn_add
+       ldx #nbkeys-1           ; cursor keys
-       cmp bkeys,x
        beq gn_bk
        dex
        bpl -
        bmi gn_lp
gn_bk   lda bcount
        beq gn_lp
        txa
        asl
        tax
        lda bkhand+1,x
        pha
        lda bkhand,x
        pha
        rts
bkeys   .byte $11,$91,$8b,$8a,$13,$9d ; $9D = SHIFT+CRSR: one level up
nbkeys  = * - bkeys
bkhand  .word bk_dn-1,bk_up-1,bk_pd-1,bk_pu-1,bk_hm-1,bk_bk-1
bk_dn   ldx bsel
        inx
        cpx bcount
        bcs bk_no
        stx bsel
        bcc bk_mv
bk_up   ldx bsel
        beq bk_no
        dex
        stx bsel
        jmp bk_mv
bk_pd   lda bsel                ; page down
        clc
        adc #BROWS
        bcs +
        cmp bcount
        bcc ++
+       ldx bcount
        dex
        txa
+       sta bsel
        jmp bk_mv
bk_pu   lda bsel                ; page up
        sec
        sbc #BROWS
        bcs +
        lda #0
+       sta bsel
        jmp bk_mv
bk_hm   lda #0
        sta bsel
bk_mv   jsr bdraw
bk_no   jmp gn_lp
; SHIFT+CRSR left: one level up like RETURN on .. (since 0.9.24).  Waits
; until the key is released and clears the keyboard buffer, so holding
; the key moves up only one level.  Nothing in the root folder.
bk_bk   lda broot
        bne bk_no
-       jsr SCNKEY              ; (the player IRQ does not scan the keyboard)
        lda $c5
        cmp #$40
        bne -
        lda #0
        sta $c6
        jmp gn_up

; RETURN: entry under the cursor
gn_ok   lda bcount
        beq bk_no
        lda bsel
        jsr bget
        lda brec
        beq gn_up               ; ..
        jsr bfetch              ; fetch the full name
        bcs gn_err
        lda brec
        cmp #2
        beq gn_dir
        clc                     ; file: name is in nbuf/nlen
        rts
gn_dir  jsr cd_nbuf             ; folder: enter it
        bcs gn_err
        ldx bsp                 ; remember the cursor for the way back
        cpx #BSTK
        bcs +
        lda bsel
        sta bstk,x
+       inc bsp
        jsr binval
        jmp gn_list
gn_up   jsr cd_up               ; one level up
        bcs gn_err
        jsr binval
        lda bsp
        beq +
        dec bsp
        ldx bsp
        cpx #BSTK
        bcs +
        lda bstk,x
        clc
        adc #1
        sta bpend
+       jmp gn_list
gn_err  jsr ushow
        jsr getkey
        jmp gn_show

; +: append the file under the cursor to the playlist, cursor down.
;    On a folder: all SID files in it (no subfolders).
gn_add  lda bcount
        beq ga_rt
        lda bsel
        jsr bget
        lda brec
        beq ga_rt               ; ..
        cmp #4
        bcs ga_rt
        jsr bfetch
        bcc +
        jmp gn_err
+       lda brec
        cmp #2
        bne +
        jmp gn_addd
+       jsr pl_addck            ; RSIDs are rejected
        bcc +
        jsr stshowm             ; not possible: message
        jmp gn_lp
+       jsr stclear
        #msg m_added
        jsr stpln
        lda #' '
        jsr stputc
        jsr stname
        jsr ga_step
ga_rt   jmp gn_lp

; Cursor one row down (option PL_STEP), redraw the list
ga_step .if PL_STEP
        ldx bsel
        inx
        cpx bcount
        bcs +
        stx bsel
+
        .endif
        jmp bdraw

; + on a folder (name in nbuf): enter, append all SID files, go back.
; The browser list stays valid.
gn_addd jsr cd_nbuf             ; into the folder
        bcs gl_err
        jsr getpath             ; pathbuf = path of this folder
        bcs +
        jsr addallck            ; (RSIDs removed again afterwards)
+       lda #0                  ; remember a UCI error
        rol
        sta gderr
        beq +
        jsr ukeep               ; message to msgbuf
+       jsr cd_up               ; back
        bcs gd_lost
        jsr getpath
        bcs gd_lost
        lda gderr
        beq +
        jsr stclear             ; read error: show the message
        jsr showdrv
        jsr getkey
        jmp gn_show
+       jsr allmsgck
        jsr ga_step
        jmp gn_lp
gd_lost jsr ushow               ; way back failed: re-read the list
        jsr getkey
        jsr binval
        lda #0
        sta bsp
        jmp gn_list
gl_err  jmp gn_err

; Append all SID files of the current folder to the playlist.
; Carry set: UCI error (message in USTAT)
; alln = count, allerr+1 <> 0: aborted (e.g. list full)
addall  lda #0
        sta alln
        sta allerr+1
        ldx #<cb_all
        ldy #>cb_all
        jmp udir

; Result of addall in the status line
allmsg  lda allerr+1            ; aborted: message
        beq +
        tay
        lda allerr
        jmp stshowm
+       jsr stclear
        #msg m_added
        lda alln
        jsr stnum
        #msg m_files
; plcount/PLMAX to the status line
stpln   lda plcount
        jsr stnum
        lda #'/'
        jsr stputc
        lda #PLMAX
        jmp stnum
; Name nbuf/nlen to the status line
stname  ldy #0
-       cpy nlen
        beq +
        lda nbuf,y
        jsr stputc
        iny
        bne -
+       rts

; GET_PATH: path of the current folder to pathbuf/pathlen.
; Carry set: error (message in USTAT)
getpath lda #$12
        ldx #<cb_path
        ldy #>cb_path
        jmp ucbrun

; One directory entry: append a SID file (names too long are skipped)
cb_all  jsr entchk
        cmp #3
        bne ca_ok
        cpx #NMAX+1
        bcs ca_ok
        jsr urb2nb
        jsr pl_add
        bcc +
        sta allerr              ; e.g. list full: stop reading
        sty allerr+1
        sec
        rts
+       inc alln
ca_ok   clc
        rts

; Name from the response (URBUF+1, length X) to nbuf/nlen
urb2nb  stx nlen
        ldx #0
-       cpx nlen
        beq +
        lda URBUF+1,x
        sta nbuf,x
        inx
        bne -
+       rts

; Name of entry prec to nbuf/nlen
pr2nb   ldx #0
-       cpx prec+1
        beq +
        lda prec+4,x
        sta nbuf,x
        inx
        bne -
+       stx nlen
        rts

; Invalidate the list, cursor to the top
binval  lda #0
        sta bvalid
        sta bsel
        sta btop
        rts

; CHANGE_DIR with the name in nbuf (length nlen).
; Carry set: error (message in USTAT)
; One level up (..) / to the root (/)
cd_up   lda #'.'
        sta nbuf+1
        ldx #2
        bne cd_x
cd_root lda #'/'
        ldx #1
cd_x    sta nbuf
        stx nlen
cd_nbuf lda #$11
        jsr ucmd
        jsr uaddname
; Send the command, check the status.  Carry set: error (message in USTAT)
urunok  jsr ucirun
        bcs +
        jsr uciok
+       rts

; Append name nbuf/nlen to the command
uaddname
        ldx #0
-       cpx nlen
        beq +
        lda nbuf,x
        jsr uaddb
        inx
        bne -
+       rts

; Open file nbuf/nlen, A = mode (1 read).  Carry set: error
uopenr  lda #$01
uopen   pha
        lda #$02                ; OPEN_FILE
        jsr ucmd
        pla
        jsr uaddb
        jsr uaddname
        jmp urunok

; Send command A with callback X/Y (low/high) for the response blocks
ucbrun  jsr ucmd
        stx ucbv
        sty ucbv+1
        jmp ucirun

; Open and read the current folder, callback X/Y per entry.
; Empty folder ("01,DIRECTORY EMPTY"): done.  Carry set: error
udir    txa
        pha
        tya
        pha
        lda #$13                ; OPEN_DIR
        jsr ucmd
        jsr ucirun
        bcs ud_x
        lda ustl
        beq ud_rd
        lda USTAT
        cmp #'0'
        bne ud_er
        lda USTAT+1
        cmp #'1'
        beq ud_ok
        jsr uciok
        bcs ud_x
ud_rd   pla                     ; READ_DIR
        tay
        pla
        tax
        lda #$14
        jmp ucbrun
ud_ok   clc
        .byte $24               ; (skips sec)
ud_er   sec
ud_x    pla
        pla
        rts

; Read the list of the current folder.
; Carry set: error (message shown in the status line)
bload   lda #0
        sta bcount
        sta bmore
        sta pathlen
        sta dord
        sta dord+1
        sta broot
        jsr getpath             ; path = title
        bcs bu_err
        lda pathlen             ; path "/" = root
        cmp #1
        bne +
        lda pathbuf
        cmp #'/'
        bne +
        inc broot
+       lda broot
        bne +
        lda #0                  ; entry ..
        sta brec
        jsr badd
+       ldx #<cb_bent
        ldy #>cb_bent
        jsr udir
        bcs bu_err
        rts
bu_err  jsr ushow
        jsr cd_root             ; back to the root so the next
                                ; attempt starts there
        lda #0
        sta bsp
        sec
        rts

; Path from the response to pathbuf/pathlen (at most PMAX characters)
cb_path ldx #0
        stx pathcut
-       cpx url
        beq +
        cpx #PMAX
        bcc cp_ch
        lda #1                  ; longer than PMAX: truncated
        sta pathcut
        bne +
cp_ch   lda URBUF,x
        beq +
        sta pathbuf,x
        inx
        bne -
+       stx pathlen
        clc
        rts

; Name length in the response block (URBUF = attribute, then name) to X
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

; One UCI directory entry: URBUF = attribute, name.
; Folders and files ending in .sid go into the list.
; Carry set: stop reading (STOP pressed or list full)
cb_bent jsr stopchk
        bne +
        sec
        rts
+       lda dord                ; entry number in the folder
        sta brec+1
        lda dord+1
        sta brec+2
        #inc16 dord
        jsr entchk
        sta brec
        stx brec+3
        cmp #0
        beq cb_skip
        ldx #0                  ; start of the name
-       cpx brec+3
        beq +
        cpx #BNAME
        beq +
        lda URBUF+1,x
        sta brec+4,x
        inx
        bne -
+       lda bcount
        cmp #BMAX
        bcc +
        lda #1                  ; list full
        sta bmore
        sec
        rts
+       jsr badd
cb_skip clc
        rts

; Check the entry in the response block: A = 0 skip, 2 folder,
; 3 file ending in .sid.  X = name length
entchk  jsr namelen
        txa
        beq ec_skip
        lda URBUF+1             ; skip names starting with .
        cmp #'.'
        beq ec_skip
        lda URBUF
        and #$10
        beq +
        lda #2                  ; folder
        rts
+       cpx #5                  ; file: extension .sid (3) or .que (4)?
        bcc ec_skip
        lda URBUF-3,x
        cmp #'.'
        bne ec_skip
        ldy #0
ec_ty   lda URBUF-2,x           ; (ora #$20: case-insensitive)
        ora #$20
        cmp ectab,y
        bne ec_nx
        lda URBUF-1,x
        ora #$20
        cmp ectab+1,y
        bne ec_nx
        lda URBUF,x
        ora #$20
        cmp ectab+2,y
        bne ec_nx
        tya                     ; 0 -> 3, 3 -> 4
        beq +
        lda #1
+       adc #2                  ; (carry set by the last cmp: + 3)
        rts
ec_nx
        .if PL_FILES            ; (without playlist files only .sid)
        cpy #3
        beq ec_skip
        ldy #3
        bne ec_ty
        .endif
ec_skip lda #0
        rts
ectab   .text "sidque"

; Add entry brec to the end of the list (at most BMAX entries)
badd    lda bcount
        cmp #BMAX
        bcs +
        jsr bput
        inc bcount
+       rts

; Full name of entry brec (number brec+1/+2) to nbuf/nlen.
; Carry set: error (message in USTAT)
bfetch  lda brec+1
        sta dtgt
        lda brec+2
        sta dtgt+1
        lda #0
        sta dord
        sta dord+1
        sta nfound
        ldx #<cb_ord
        ldy #>cb_ord
        jsr udir
        bcs bf_rt
        lda nfound
        cmp #1
        beq bf_ok
        cmp #2
        beq +
        lda #<m_gone
        ldy #>m_gone
        jmp ustset
+       lda #<m_long
        ldy #>m_long
        jmp ustset
bf_ok   clc
bf_rt   rts

; Find entry number dtgt and take its name
cb_ord  lda dord
        cmp dtgt
        bne co_nx
        lda dord+1
        cmp dtgt+1
        bne co_nx
        jsr namelen
        cpx #NMAX+1
        bcc +
        lda #2                  ; name too long
        sta nfound
        sec
        rts
+       jsr urb2nb
        lda #1
        sta nfound
        sec                     ; found: stop reading
        rts
co_nx   #inc16 dord
        clc
        rts

; Show the list: path reversed in row 0, BROWS entries below
bdraw   lda bsel                ; keep the cursor visible
        cmp btop
        bcs +
        sta btop
+       sec
        sbc btop
        cmp #BROWS
        bcc +
        lda bsel
        sec
        sbc #BROWS-1
        sta btop
+       lda #0
        sta drow2
        jsr sd_clr
        ldx #0                  ; long path: show the end
        lda pathlen
        cmp #41
        bcc +
        sec
        sbc #40
        tax
+       ldy #0
-       cpx pathlen
        beq bt_pad
        lda pathbuf,x
        stx dx
        jsr a2s
        ldx dx
        ora #$80
        sta (sc),y
        inx
        iny
        cpy #40
        bcc -
bt_pad  cpy #40
        bcs +
        lda #$a0
        sta (sc),y
        iny
        bne bt_pad
+       lda #COL_BR_PATH
        jsr rowcol
        lda #1                  ; rows 1 to BROWS
        sta drow2
bt_lp   lda drow2               ; entry btop + row - 1
        clc
        adc btop
        bcs bt_clr
        sbc #0                  ; (carry clear: minus 1)
        cmp bcount
        bcs bt_clr
        jsr brow
        jmp bt_nx
bt_clr  jsr sd_clr
        lda #COL_BR_FILE
        jsr rowcol
bt_nx   inc drow2
        lda drow2
        cmp #BROWS+1
        bcc bt_lp
        lda bcount              ; empty: hint
        bne +
        ldy #0
-       lda m_empty,y
        beq +
        jsr a2s
        sta SCREEN+40+2,y
        iny
        bne -
+       rts

; Show entry A in row drow2
brow    sta bidx
        jsr bget
        jsr sd_clr
        lda #COL_BR_FOLDER            ; colour: folders and .. in COL_BR_FOLDER
        ldx brec
        cpx #3                  ; files in COL_BR_FILE
        bcc +
        lda #COL_BR_FILE
+       ldx bidx                ; row under the cursor in COL_BR_SELECT
        cpx bsel
        bne +
        lda #COL_BR_SELECT
+       jsr rowcol
        lda bidx
        cmp bsel
        bne +
        lda #'>'
        ldy #0
        sta (sc),y
+       ldy #2
        lda brec
        bne br_nm
        lda #'.'                ; ..
        sta (sc),y
        iny
        sta (sc),y
        rts
br_nm   ldx #0                  ; name
-       cpx brec+3
        beq br_end
        cpx #BNAME
        beq br_cut
        lda brec+4,x
        stx dx
        jsr a2s
        ldx dx
        sta (sc),y
        iny
        inx
        bne -
br_cut  lda #'.'                ; longer name: append ...
        sta (sc),y
        iny
        sta (sc),y
        iny
        sta (sc),y
        iny
br_end  lda brec
        cmp #2                  ; folder: append /
        bne +
        lda #'/'
        sta (sc),y
+       rts

; Set colour A for row drow2
rowcol  pha                     ; (also sets sc and cc)
        ldy drow2
        jsr vrowp
        pla
        ldy #39
-       sta (cc),y
        dey
        bpl -
        rts

; Clear row drow2; sc points to the row afterwards
sd_clr  ldy drow2
        jsr vrowp
        ldy #39
        lda #$20
-       sta (sc),y
        dey
        bpl -
        rts

; Address of entry A in RAM under the KERNAL to q
baddr   pha
        and #7
        asl
        asl
        asl
        asl
        asl
        sta q
        pla
        lsr
        lsr
        lsr
        clc
        adc #>BLIST
        sta q+1
        rts
; Write brec to entry A / read entry A into brec
bput    jsr baddr
        sei
        lda $01                 ; save the memory configuration
        sta bkmem
        lda #$35                ; KERNAL off (RAM visible), I/O on
        sta $01
        ldy #BRECL-1
-       lda brec,y
        sta (q),y
        dey
        bpl -
        bmi bk_end
bget    jsr baddr
        sei
        lda $01
        sta bkmem
        lda #$35
        sta $01
        ldy #BRECL-1
-       lda (q),y
        sta brec,y
        dey
        bpl -
bk_end  lda bkmem               ; restore the memory configuration
        sta $01
        cli
        rts

; ---------------------------------------------------------------------
;  Keep RSIDs out of the playlist (part C, section bpartc; until
;  0.2.19 in the visualization section vpartc)
; ---------------------------------------------------------------------
        .section bpartc
; Is file nbuf/nlen in the current folder an RSID?  Reads the first
; 4 bytes.  Carry set: yes.  (Read errors count as no; loading
; reports them later.)
isrsid  lda #0
        sta h4
        jsr uopenr              ; open for reading
        bcs ir_no
        lda #$04                ; READ_DATA: 4 bytes
        jsr ucmd
        lda #4
        jsr uaddb
        lda #0
        jsr uaddb
        lda #<cb_h4
        sta ucbv
        lda #>cb_h4
        sta ucbv+1
        jsr ucirun
        jsr uclose
        ldx #3
-       lda h4,x
        cmp m_rsid,x
        bne ir_no
        dex
        bpl -
        sec
        rts
ir_no   clc
        rts
cb_h4   ldx #0
-       cpx url
        bcs +
        cpx #4
        bcs +
        lda URBUF,x
        sta h4,x
        inx
        bne -
+       clc
        rts

; + on a file: reject RSIDs, otherwise pl_add.
; Carry set: not possible, A/Y = message
pl_addck
        jsr isrsid
        bcc +
        lda #<m_rsidno
        ldy #>m_rsidno
        rts
+       jmp pl_add

; + on a folder: append all (addall), then check the new entries
; and remove RSIDs again (rsk = count).
; Carry set: UCI error
addallck
        lda plcount
        sta ad0
        lda #0
        sta rsk
        jsr addall
        bcs ak_rt
        php
ak_lp   lda ad0                 ; more new entries?
        cmp plcount
        bcs ak_end
        jsr plget               ; name to nbuf
        jsr pr2nb
        jsr isrsid
        bcc +
        lda ad0                 ; RSID: remove it again
        jsr pl_del
        inc rsk
        dec alln
        jmp ak_lp
+       inc ad0
        jmp ak_lp
ak_end  plp
ak_rt   rts

; Message after + on a folder, plus "-n RSID"
allmsgck
        jsr allmsg
        lda rsk
        beq +
        lda #' '
        jsr stputc
        lda #'-'
        jsr stputc
        lda rsk
        jsr stnum
        #msg m_rsidsk
+       rts
        .send bpartc
