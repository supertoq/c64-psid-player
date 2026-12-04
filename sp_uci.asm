; =====================================================================
;  sp_uci.asm  -  UCI part of the PSID player
;  Copy of the file browser module (fb_uci.asm), reduced:
;  no path search (ucicd), no drive number.
;  Ultimate Command Interface, DOS target 1.
; =====================================================================

; ---------------------------------------------------------------------
;  Command: bytes to UCI_CMD, then bit 0 in UCI_CTRL.
;  Response: state in UCI_CTRL (bits 4-5), data from UCI_DATA (bit 7),
;  status text from UCI_STAT (bit 6), acknowledge with bit 1 in UCI_CTRL.
; ---------------------------------------------------------------------
; Detect the UCI: ID $C9 readable several times and IDENTIFY answers,
; then change to the start folder (m_uhome)
ucidet  lda #0
        sta ucion
        ldx #16
-       lda UCI_CMD             ; ID: $C9 (or $49 with IRQ)
        and #$7f
        cmp #$49
        bne ud_rt
        nop
        nop
        dex
        bne -
        lda #$01                ; IDENTIFY
        jsr ucmd
        jsr ucirun
        bcs ud_rt               ; no response
        jsr uciok
        bcs ud_rt
        lda #1
        sta ucion
        lda #$11                ; CHANGE_DIR start folder (m_uhome)
        jsr ucmd
        ldx #0
-       lda m_uhome,x
        beq +
        jsr uaddb
        inx
        bne -
+       jsr ucirun
ud_rt   rts

; Is the interface mapped in?  ID $C9 (or $49 with IRQ)
; Carry set: no
ucihere lda UCI_CMD
        and #$7f
        cmp #$49
        bne +
        clc
        rts
+       sec
        rts

; Start a command: target DOS (1), command byte in A.
; Response data is discarded unless set otherwise (ucbv = cb_none)
ucmd    pha
        lda #$01
        sta UCBUF
        pla
        sta UCBUF+1
        lda #2
        sta ucl
        lda #0
        sta ucl+1
        lda #<cb_none
        sta ucbv
        lda #>cb_none
        sta ucbv+1
        rts

; Append byte A to the command (A and X preserved)
uaddb   sta ubt
        clc
        lda #<UCBUF
        adc ucl
        sta ux
        lda #>UCBUF
        adc ucl+1
        sta ux+1
        lda ubt
        ldy #0
        sta (ux),y
        inc ucl
        bne +
        inc ucl+1
+       rts

; Send the command and process the response.
; Each response block (data in URBUF, length url) goes to the routine
; in ucbv; it returns carry set to abort.
; The status text is then in USTAT (0-terminated), length ustl.
; Carry set: no response (timeout), USTAT holds a message
ucirun  lda #0
        sta ustl
        jsr ucihere             ; interface still mapped in?
        bcc +
        jmp ur_gone
+       jsr uciidle
        bcs ur_to
        lda #<UCBUF              ; write the command
        sta ux
        lda #>UCBUF
        sta ux+1
        ldy #0
        ldx ucl+1
        beq ur_rest
-       lda (ux),y              ; full 256-byte pages
        sta UCI_CMD
        iny
        bne -
        inc ux+1
        dex
        bne -
ur_rest ldx ucl
        beq ur_push
-       lda (ux),y
        sta UCI_CMD
        iny
        dex
        bne -
ur_push lda #$01                ; send the command
        sta UCI_CTRL
ur_blk  jsr uciwait              ; wait for a valid response
        bcs ur_to
        sta ust                 ; 2 = last block, 3 = more
        jsr ucirdat             ; read data and status
        jsr ucicb               ; process the block
        bcs ur_ab
        jsr uciack              ; acknowledge
        bcs ur_to
        lda ust
        cmp #3
        beq ur_blk              ; more blocks follow
ur_ab   jsr uciabrt             ; done or aborted: UCI to idle
ur_end  ldx ustl
        lda #0
        sta USTAT,x
        clc
        rts
ur_gone lda #0                  ; interface missing
        sta ucion
        lda #<m_unact
        ldy #>m_unact
        jmp ustset
ur_to   lda UCI_CTRL            ; status register for diagnostics
        sta ustreg
        jsr uciabrt             ; timeout: abort, message
        ldx #0
-       lda m_uto,x
        sta USTAT,x
        beq +
        inx
        bne -
+       lda #' '                ; diagnostics: command, location, status
        sta USTAT,x
        inx
        lda UCBUF+1             ; command byte
        jsr uhex
        lda #' '
        sta USTAT,x
        inx
        lda #'W'
        sta USTAT,x
        inx
        lda uwhere
        clc
        adc #'0'
        sta USTAT,x
        inx
        lda #' '
        sta USTAT,x
        inx
        lda #'$'
        sta USTAT,x
        inx
        lda ustreg
        jsr uhex
        lda #0
        sta USTAT,x
        stx ustl
        sec
        rts

; Write byte A as two hex digits to USTAT,x
uhex    pha
        lsr
        lsr
        lsr
        lsr
        jsr uh_d
        pla
        and #$0f
uh_d    cmp #10
        bcc +
        adc #6                  ; A-F (carry is set)
+       adc #'0'
        sta USTAT,x
        inx
        rts

ucicb   lda ucbv                ; jump via ucbv (no JMP (ind), which
        sec                     ; reads the wrong address at $xxFF)
        sbc #1
        tax
        lda ucbv+1
        sbc #0
        pha
        txa
        pha
        rts
cb_none clc
        rts

; Read data (to URBUF, length url) and status (to USTAT)
ucirdat lda #<URBUF
        sta ur
        lda #>URBUF
        sta ur+1
        lda #0
        sta url
        sta url+1
        ldy #0
rd_lp   lda UCI_CTRL
        bpl rd_st               ; no more data
        lda UCI_DATA
        ldx url+1
        cpx #4                  ; store at most 1024 bytes
        bcs rd_lp
        sta (ur),y
        inc ur
        bne +
        inc ur+1
+       inc url
        bne rd_lp
        inc url+1
        jmp rd_lp
rd_st   lda UCI_CTRL
        and #$40
        beq rd_rt               ; no more status
        lda UCI_STAT
        ldx ustl
        cpx #79
        bcs rd_st
        sta USTAT,x
        inc ustl
        jmp rd_st
rd_rt   rts

; Wait while the UCI is busy.
; A = state afterwards: 0 idle, 2 last data, 3 more data
; Carry set: no response (after about 6 seconds)
uciwait lda #2                  ; location for diagnostics
        sta uwhere
        jsr utoset
uw_lp   lda UCI_CTRL
        tax
        and #$08                ; error bit: command not accepted
        bne uw_er
        txa
        and #$20                ; bit 5: response available
        bne uw_ok
        jsr utodec
        bcc uw_lp
        rts
uw_er   lda #4                  ; diagnostics: location 4 = error bit
        sta uwhere
        sec
        rts
uw_ok   txa
        and #$30
        lsr
        lsr
        lsr
        lsr
        clc
        rts

; Acknowledge data and wait until the Ultimate confirms.
; Carry set: no response
uciack  lda #3                  ; location for diagnostics
        sta uwhere
        lda #$02
        sta UCI_CTRL
        jsr utoset
-       lda UCI_CTRL
        and #$02
        beq +
        jsr utodec
        bcc -
        rts
+       clc
        rts

; Abort and wait until the UCI is idle again
uciabrt lda #$04
        sta UCI_CTRL
        jsr utoset
-       lda UCI_CTRL
        and #$34                ; abort done and idle?
        beq +
        jsr utodec
        bcc -
+       rts

; Before a command the UCI must be idle (state bits 0).  Clear the
; error bit; acknowledge pending data; abort only if it hangs.
; Carry set: no response
uciidle lda #1                  ; location for diagnostics
        sta uwhere
        lda UCI_CTRL
        and #$08
        beq +
        lda #$08                ; clear the error bit
        sta UCI_CTRL
+       jsr utoset
ui_lp   lda UCI_CTRL
        and #$34                ; idle, no pending abort
        beq ui_ok
        and #$30
        beq +                   ; only an abort pending: wait
        cmp #$10
        beq +                   ; busy: wait
        lda UCI_CTRL            ; data pending: acknowledge
        and #$02
        bne +
        lda #$02
        sta UCI_CTRL
+       jsr utodec
        bcc ui_lp
        jsr uciabrt             ; hangs: abort
        lda UCI_CTRL
        and #$30
        beq ui_ok
        sec
        rts
ui_ok   clc
        rts

; Set and count down the timeout (carry set: expired)
utoset  lda #0
        sta uto
        sta uto+1
        lda #4
        sta uto+2
        rts
utodec  lda uto
        bne ++
        lda uto+1
        bne +
        lda uto+2
        beq ut_end
        dec uto+2
+       dec uto+1
+       dec uto
        clc
        rts
ut_end  sec
        rts

; Check the status text: empty or "00..." = OK.
; Carry set: error
uciok   lda ustl
        beq +
        lda USTAT
        cmp #'0'
        bne uo_err
        lda USTAT+1
        cmp #'0'
        bne uo_err
+       clc
        rts
uo_err  sec
        rts

; Copy the UCI status text to msgbuf (empty = 00,OK)
ukeep   ldx #0
        lda ustl
        bne +
-       lda m_uok,x             ; empty: "00,OK"
        sta msgbuf,x
        beq uk_rt
        inx
        bne -
+
-       lda USTAT,x
        sta msgbuf,x
        beq uk_rt
        inx
        cpx #39                 ; at most 39 characters
        bcc -
        lda #0
        sta msgbuf,x
uk_rt   rts

; Show the UCI status text in the status line
ushow   jsr ukeep
        jsr stclear
        jmp showdrv

; Convert a-z to A-Z (ASCII)
upcase  cmp #'a'
        bcc +
        cmp #'z'+1
        bcs +
        and #$df
+       rts

; Show message (A = low, Y = high) as UCI status.  Carry set
ushow_m jsr ustset
        jsr ushow
        sec
        rts
; Store message (A = low, Y = high) as UCI status.  Carry set
ustset  tax
        jsr tfix
        stx q
        sty q+1
        ldy #0
-       lda (q),y
        sta USTAT,y
        beq +
        iny
        bne -
+       sty ustl
        sec
        rts
