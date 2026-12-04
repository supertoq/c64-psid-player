; =====================================================================
;  sp_pledit.asm  -  playlist editing: remove, swap, clear
;  Part of sp_playlist.asm, placed in part C ($C000) for space reasons.
;  Memory layout: see sp_playlist.asm.
; =====================================================================

; Move mvl bytes from ms to md in chunks of PLCHUNK bytes; IRQs are
; enabled between chunks (music keeps playing).
; mvdn: md below ms (copy forward)
mvdn    lda mvl
        ora mvl+1
        beq mv_rt
        jsr mvlen
        jsr pl_in
        ldy #0
-       lda (ms),y
        sta (md),y
        iny
        cpy mvn
        bne -
        jsr pl_out
        lda ms
        clc
        adc mvn
        sta ms
        bcc +
        inc ms+1
+       lda md
        clc
        adc mvn
        sta md
        bcc +
        inc md+1
+       jsr mvsub
        jmp mvdn
mv_rt   rts
; mvup: md above ms (copy backward, from the end)
mvup    lda ms
        clc
        adc mvl
        sta ms
        lda ms+1
        adc mvl+1
        sta ms+1
        lda md
        clc
        adc mvl
        sta md
        lda md+1
        adc mvl+1
        sta md+1
mu_lp   lda mvl
        ora mvl+1
        beq mv_rt
        jsr mvlen
        lda ms
        sec
        sbc mvn
        sta ms
        bcs +
        dec ms+1
+       lda md
        sec
        sbc mvn
        sta md
        bcs +
        dec md+1
+       jsr pl_in
        ldy mvn
-       dey
        lda (ms),y
        sta (md),y
        cpy #0
        bne -
        jsr pl_out
        jsr mvsub
        jmp mu_lp
; chunk: mvn = min(mvl, PLCHUNK)
mvlen   lda mvl+1
        bne +
        lda mvl
        cmp #PLCHUNK
        bcc ++
+       lda #PLCHUNK
+       sta mvn
        rts
; mvl = mvl - mvn
mvsub   lda mvl
        sec
        sbc mvn
        sta mvl
        bcs +
        dec mvl+1
+       rts

; Remove entry A; the following entries move up
pl_del  sta plidx
        jsr plget               ; prec, plcp = address
        lda prec
        sta plf
        lda prec+1              ; entry length
        clc
        adc #4
        sta plk
        lda plcp                ; md = entry, ms = behind it
        sta md
        clc
        adc plk
        sta ms
        lda plcp+1
        sta md+1
        adc #0
        sta ms+1
        sec                     ; mvl = end - ms
        lda pleend
        sbc ms
        sta mvl
        lda pleend+1
        sbc ms+1
        sta mvl+1
        jsr mvdn
        sec
        lda pleend
        sbc plk
        sta pleend
        bcs +
        dec pleend+1
+       dec plcount
        jsr plcres
        lda plcur               ; adjust the playing entry
        cmp #$ff
        beq pd_gc
        cmp plidx
        bcc pd_gc
        bne +
        lda #0                  ; the playing entry was removed
        sta plon
+       dec plcur
pd_gc   jsr pl_in                 ; folder still in use?
        lda #<PLBASE
        sta q
        lda #>PLBASE
        sta q+1
        ldx plcount
-       beq pd_free
        ldy #0
        lda (q),y
        cmp plf
        beq pd_used
        iny
        lda (q),y
        clc
        adc #4
        adc q
        sta q
        bcc +
        inc q+1
+       dex
        jmp -
pd_used jmp pl_out
pd_free ldx plf                 ; no: free the folder
        jsr pl_fid
        bcs pd_used
        ldy #0
        lda (q),y
        clc
        adc #2
        sta plk                 ; folder length
        jsr pl_out
        lda plflo               ; ms = plflo, md = plflo + plk
        sta ms
        clc
        adc plk
        sta md
        lda plflo+1
        sta ms+1
        adc #0
        sta md+1
        sec                     ; mvl = q - plflo
        lda q
        sbc plflo
        sta mvl
        lda q+1
        sbc plflo+1
        sta mvl+1
        jsr mvup
        lda plflo
        clc
        adc plk
        sta plflo
        bcc +
        inc plflo+1
+       rts

; Swap adjacent entries X and Y
pl_swap stx pli
        sty plj
        cpx plj                 ; plk = the first one
        bcc +
        tya
        tax
+       stx plk
        txa
        jsr plget               ; first entry to prec2
        ldx #PLREC-1
-       lda prec,x
        sta prec2,x
        dex
        bpl -
        lda plcp                ; its address
        sta md
        lda plcp+1
        sta md+1
        ldx plk
        inx
        txa
        jsr plget               ; second one to prec
        jsr pl_in
        ldx prec+1              ; write the second one first
        inx
        inx
        inx
        inx
        stx plk2
        ldy #0
-       lda prec,y
        sta (md),y
        iny
        cpy plk2
        bne -
        lda prec2+1             ; then the first one
        clc
        adc #4
        sta plk2
        ldx #0
-       lda prec2,x
        sta (md),y
        iny
        inx
        cpx plk2
        bne -
        jsr pl_out
        jsr plcres
        lda plcur
        cmp pli
        bne +
        lda plj
        sta plcur
        rts
+       cmp plj
        bne +
        lda pli
        sta plcur
+       rts

; Clear the playlist
pl_clear
        lda #0
        sta plcount
        sta plon
        sta pvsel
        sta pvtop
        lda #$ff
        sta plcur
        lda #<PLBASE
        sta pleend
        lda #>PLBASE
        sta pleend+1
        lda #<PLEND
        sta plflo
        lda #>PLEND
        sta plflo+1
        jmp plcres

