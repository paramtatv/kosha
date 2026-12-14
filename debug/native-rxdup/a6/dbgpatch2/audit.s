// KOSHA-RXDUP dbgpatch2: runtime audit blocks for the v1.2.2 aarch64-macos socket runtime (runtime_sock_a64).
// Three routines, each position-independent (no relocations): they are spliced into the translator's runtime by
// dbgpatch2.py as byte literals. Frame area used: [sp+0x53800, sp+0x54000) (above the RX log line buffer, which
// ends at sp+0x53753); B0 = sp+0x53000, so the slots are B0+0x800..:
//   +0x800 nexts   NEXT stores executed (every outcome: pop, EMPTY, END)
//   +0x808 rx      RX loads executed (the guest's load of 0x1000_0114)
//   +0x810 pend    1 after a NEXT, 0 after an RX load
//   +0x818 anom    RX loads with no NEXT since the previous RX load (counted; the first 16 are listed)
//   +0x820 anomaly list: 8 x {guest pc offset, octets popped so far, guest pc offset of the last NEXT store, NEXTs so far}
//   +0xb20 guest pc offset of the last NEXT store that reached the pop code (set by _hn)
//   +0xb28 octets popped at that NEXT (head before the pop)
//   +0xb30 dumped flag (the dump runs once, whichever exit path calls it first)
//   +0x920 ring of the last 32 RX loads: slot (rx & 31) x {guest pc offset, octets popped so far}
//   +0xb40 line buffer (1 KB), +0xf00 digit scratch, +0xff0 saved lr (dump), +0xff8 saved x17 (rx hook)
// guest pc offset = [sp+0x2b0] (the cold stub stores it before the call): guest pc = image base + offset
// (Kosha: 0x80000000 + offset). octets popped = head [sp+0xc80] (only NEXT writes it).
        .text
        .globl _hn, _hr, _hd
// hook after a NEXT store reached the pop code (value 0): x30 = return, x15/x17 free
_hn:
        add     x15, sp, #0x53, lsl #12
        ldr     x17, [x15, #0x800]
        add     x17, x17, #1
        str     x17, [x15, #0x800]
        mov     x17, #1
        str     x17, [x15, #0x810]
        ldr     x17, [sp, #0x2b0]
        str     x17, [x15, #0xb20]
        ldr     x17, [sp, #0xc80]
        str     x17, [x15, #0xb28]
        ret
// hook before the RX load returns its address: x17 = the caller's lr (restored by the caller), x15/x16 free
_hr:
        add     x15, sp, #0x53, lsl #12
        ldr     x16, [x15, #0x808]
        add     x16, x16, #1
        str     x16, [x15, #0x808]
        and     x16, x16, #31
        add     x16, x15, x16, lsl #4
        str     x17, [x15, #0xff8]
        ldr     x17, [sp, #0x2b0]
        str     x17, [x16, #0x920]
        ldr     x17, [sp, #0xc80]
        str     x17, [x16, #0x928]
        ldr     x17, [x15, #0x810]
        cbnz    x17, 1f
        ldr     x17, [x15, #0x800]
        cbz     x17, 1f
        ldr     x17, [x15, #0x818]
        add     x17, x17, #1
        str     x17, [x15, #0x818]
        cmp     x17, #8
        b.hi    1f
        sub     x17, x17, #1
        add     x16, x15, x17, lsl #5
        ldr     x17, [sp, #0x2b0]
        str     x17, [x16, #0x820]
        ldr     x17, [sp, #0xc80]
        str     x17, [x16, #0x828]
        ldr     x17, [x15, #0xb20]
        str     x17, [x16, #0x830]
        ldr     x17, [x15, #0x800]
        str     x17, [x16, #0x838]
1:      str     xzr, [x15, #0x810]
        ldr     x17, [x15, #0xff8]
        ret
// dump at session end (called with bl from the end of the socket report): stderr lines "rxaudit: ..."
// x1 cursor, x2 line start, x15 = B0; clobbers x0-x13, x16, x17; returns to x30 as given
_hd:
        add     x15, sp, #0x53, lsl #12
        ldr     x16, [x15, #0xb30]
        cbnz    x16, hd_done
        mov     x16, #1
        str     x16, [x15, #0xb30]
        str     x30, [x15, #0xff0]
        adr     x3, s_hdr
        bl      begin
        ldr     x0, [x15, #0x800]
        bl      putd
        adr     x3, s_rx
        bl      puts
        ldr     x0, [x15, #0x808]
        bl      putd
        adr     x3, s_pop
        bl      puts
        ldr     x0, [sp, #0xc80]
        bl      putd
        adr     x3, s_an
        bl      puts
        ldr     x0, [x15, #0x818]
        bl      putd
        adr     x3, s_lnp
        bl      puts
        ldr     x0, [x15, #0xb20]
        bl      putx
        adr     x3, s_lnh
        bl      puts
        ldr     x0, [x15, #0xb28]
        bl      putd
        bl      endl
        // anomalies
        ldr     x9, [x15, #0x818]
        cmp     x9, #8
        mov     x10, #8
        csel    x9, x9, x10, ls
        mov     x8, #0
2:      cmp     x8, x9
        b.hs    3f
        adr     x3, s_anl
        bl      begin
        add     x11, x15, x8, lsl #5
        ldr     x0, [x11, #0x820]
        bl      putx
        adr     x3, s_pop2
        bl      puts
        add     x11, x15, x8, lsl #5
        ldr     x0, [x11, #0x828]
        bl      putd
        adr     x3, s_lnp
        bl      puts
        add     x11, x15, x8, lsl #5
        ldr     x0, [x11, #0x830]
        bl      putx
        adr     x3, s_nx
        bl      puts
        add     x11, x15, x8, lsl #5
        ldr     x0, [x11, #0x838]
        bl      putd
        bl      endl
        add     x8, x8, #1
        b       2b
3:      // ring: rx loads k = max(1, rx-31) .. rx
        ldr     x9, [x15, #0x808]
        subs    x8, x9, #31
        mov     x10, #1
        csel    x8, x8, x10, hi
4:      cmp     x8, x9
        b.hi    5f
        adr     x3, s_rl
        bl      begin
        mov     x0, x8
        bl      putd
        adr     x3, s_pc
        bl      puts
        and     x11, x8, #31
        add     x11, x15, x11, lsl #4
        ldr     x0, [x11, #0x920]
        bl      putx
        adr     x3, s_pop2
        bl      puts
        and     x11, x8, #31
        add     x11, x15, x11, lsl #4
        ldr     x0, [x11, #0x928]
        bl      putd
        bl      endl
        add     x8, x8, #1
        b       4b
5:      ldr     x30, [x15, #0xff0]
hd_done: ret
// begin: cursor = line buffer, then puts(x3)
begin:  add     x1, x15, #0xb40
        mov     x2, x1
puts:   ldrb    w4, [x3], #1
        cbz     w4, 6f
        strb    w4, [x1], #1
        b       puts
6:      ret
// putd: append x0 in decimal
putd:   add     x5, x15, #0xf30
        mov     x10, #10
7:      udiv    x6, x0, x10
        msub    x7, x6, x10, x0
        add     x7, x7, #'0'
        strb    w7, [x5, #-1]!
        mov     x0, x6
        cbnz    x0, 7b
        add     x6, x15, #0xf30
8:      ldrb    w7, [x5], #1
        strb    w7, [x1], #1
        cmp     x5, x6
        b.lo    8b
        ret
// putx: append x0 as 8 hex digits
putx:   mov     x5, #28
9:      lsr     x6, x0, x5
        and     x6, x6, #0xf
        cmp     x6, #10
        add     x7, x6, #'0'
        add     x6, x6, #('a' - 10)
        csel    x6, x6, x7, hs
        strb    w6, [x1], #1
        subs    x5, x5, #4
        b.ge    9b
        ret
// endl: newline, write(2, line, len), via the Darwin syscall gate (x16 = 4, svc #0x80)
endl:   mov     w4, #10
        strb    w4, [x1], #1
        sub     x2, x1, x2
        add     x1, x15, #0xb40
        mov     x0, #2
        mov     x16, #4
        svc     #0x80
        ret
s_hdr:  .asciz  "rxaudit: nexts="
s_rx:   .asciz  " rx="
s_pop:  .asciz  " popped="
s_an:   .asciz  " anomalies="
s_anl:  .asciz  "rxaudit: ANOMALY (RX load with no NEXT since the previous RX) pcoff=0x"
s_pop2: .asciz  " popped="
s_rl:   .asciz  "rxaudit: rx#"
s_pc:   .asciz  " pcoff=0x"
s_lnp:  .asciz  " lastnextpcoff=0x"
s_lnh:  .asciz  " lastnext_popped="
s_nx:   .asciz  " nexts="
        .balign 4
