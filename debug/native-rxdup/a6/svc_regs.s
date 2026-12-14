// svc_regs.s: after read/poll/write via svc #0x80, are x3..x15 and x17 unchanged? exit 0 = yes, 1 = clobbered.
.globl _main
.p2align 2
_main:
  stp x29,x30,[sp,#-16]!
  adrp x0, path@PAGE
  add x0, x0, path@PAGEOFF
  mov x1, #0
  mov x16, #5
  svc #0x80
  mov x21, x0
  mov x22, #0
  mov x23, #0
  mov x24, #0x86a0
  movk x24, #1, lsl #16
loop:
  mov x3,#3
  mov x4,#4
  mov x5,#5
  mov x6,#6
  mov x7,#7
  mov x8,#8
  mov x9,#9
  mov x10,#10
  mov x11,#11
  mov x12,#12
  mov x13,#13
  mov x14,#14
  mov x15,#15
  mov x17,#17
  mov x0, x21
  adrp x1, buf@PAGE
  add x1, x1, buf@PAGEOFF
  mov x2, #0
  mov x16, #3
  svc #0x80
  bl chk
  mov x3,#3
  mov x4,#4
  mov x5,#5
  mov x6,#6
  mov x7,#7
  mov x8,#8
  mov x9,#9
  mov x10,#10
  mov x11,#11
  mov x12,#12
  mov x13,#13
  mov x14,#14
  mov x15,#15
  mov x17,#17
  adrp x0, pfd@PAGE
  add x0, x0, pfd@PAGEOFF
  mov x1,#1
  mov x2,#0
  mov x16,#230
  svc #0x80
  bl chk
  mov x3,#3
  mov x4,#4
  mov x5,#5
  mov x6,#6
  mov x7,#7
  mov x8,#8
  mov x9,#9
  mov x10,#10
  mov x11,#11
  mov x12,#12
  mov x13,#13
  mov x14,#14
  mov x15,#15
  mov x17,#17
  mov x0,#1
  adrp x1, buf@PAGE
  add x1, x1, buf@PAGEOFF
  mov x2,#0
  mov x16,#4
  svc #0x80
  bl chk
  add x23,x23,#1
  cmp x23,x24
  b.lt loop
  cmp x22,#0
  cset x0, ne
  ldp x29,x30,[sp],#16
  ret
chk:
  cmp x3,#3
  b.eq 1f
  mov x22,#1
1:
  cmp x4,#4
  b.eq 1f
  mov x22,#1
1:
  cmp x5,#5
  b.eq 1f
  mov x22,#1
1:
  cmp x6,#6
  b.eq 1f
  mov x22,#1
1:
  cmp x7,#7
  b.eq 1f
  mov x22,#1
1:
  cmp x8,#8
  b.eq 1f
  mov x22,#1
1:
  cmp x9,#9
  b.eq 1f
  mov x22,#1
1:
  cmp x10,#10
  b.eq 1f
  mov x22,#1
1:
  cmp x11,#11
  b.eq 1f
  mov x22,#1
1:
  cmp x12,#12
  b.eq 1f
  mov x22,#1
1:
  cmp x13,#13
  b.eq 1f
  mov x22,#1
1:
  cmp x14,#14
  b.eq 1f
  mov x22,#1
1:
  cmp x15,#15
  b.eq 1f
  mov x22,#1
1:
  cmp x17,#17
  b.eq 1f
  mov x22,#1
1:
  ret
.data
path: .asciz "/dev/null"
.p2align 3
pfd: .word 1, 0x1
buf: .space 16
