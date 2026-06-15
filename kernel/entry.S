.equ BASE,     0x80000000          # Kernel loaded here
.equ PLIC,     0x0c000000          # PLIC base address
.equ UART,     0x10000000          # UART base address
.equ UART_IRQ, 10                  # IRQ register #
.equ RBR,      0                   # Receive
.equ THR,      0                   # Transmit
.equ DLL,      0                   # Divisor latch LSB
.equ DLM,      1                   # Divisor latch MSB
.equ IER,      1                   # Interrupt enable
.equ IIR,      2                   # Interrupt identification
.equ FCR,      2                   # FIFO
.equ LCR,      3                   # Line control
.equ LSR,      5                   # Line control

.equ KBBUF_LEN,   32               # Length of keyboard buffer

.section .text
.global _start

# Entry point, loaded at BASE
_start:
    la sp, DSTACK
    la s0, RSTACK
    csrr t0, mhartid
    bne t0, zero, .hang

    la t0, UART                    # Enable UART
    mv t1, zero                    # Disable UART interrupts
    sb t1, IER(t0)

    li t1, (1 << 7)                # Prep to modify DLL and DLM
    sb t1, LCR(t0)

    mv t1, zero                    # Set bit rate to 38400 bps
    sb t1, DLM(t0)
    li t1, 0x03
    sb t1, DLL(t0)
    sb t1, LCR(t0)                 # Set size to 8 bits

    li t1, 0x07                    # Enable and clear FIFO
    sb t1, FCR(t0)

    li t1, 0x03                    # Enable UART interrupts
    sb t1, IER(t0)

    csrr t0, mstatus               # Enable interrupts
    ori t0, t0, 0x08
    csrw mstatus, t0

    li t0, (1 << 11)
    csrrs zero, mie, t0
    la t0, trap_handler            # Set trap handler
    csrw mtvec, t0
                                   # Configure the PLIC
    la t0, PLIC                    # PLIC setup
    li t1, 1                       # https://wiki.osdev.org/PLIC
    sw t1, (UART_IRQ * 4)(t0)      # Set priority level of UART to 1
    li t1, (1 << UART_IRQ)
    li t0, (PLIC + 0x2000)
    sw t1, 0(t0)                   # Enable UART
    li t0, (PLIC + 0x200000)
    sw zero, 0(t0)                 # Set priority threshold to 0

#########################################################
# FORTH machine                                         #
#                                                       #
# sp = data stack     s0 = return stack                 #
# a0 = current ptr    a1 = next ptr                     #
#                                                       #
# Interfacing with functions                            #
# a2 = return value                                     #
# a2+ = function args                                   #
# s1+ = saved registers                                 #
#                                                       #
# Forth word:                                           #
#                                                       #
# [ link (u64)  ]                                       #
# [ len  (u8)   ]                                       #
# [ name (u8[]) ]                                       #
# [   PADDING   ]                                       #
# [ code        ]                                       #
# [ data        ]                                       #
#                                                       #
#                                                       #
# link => points to previous dictionary entry           #
# len  =>                                               #
#     - 7th bit = is immediate?                         #
#     - 6th bit = is hidden?                            #
#     - 0-5 bits = length of name                       #
# name => name of the compiled word                     #
# code => stuff to be run                               #
# data => used by the code, could be other words        #
#                                                       #
# Interpreter:                                          #
#     get word                                          #
#       if word in dictionary                           #
#         if compile mode                               #
#           add code word address to dictionary         #
#         else                                          #
#           jmp to code word                            #
#       else                                            #
#         if number                                     #
#           if compile mode                             #
#             add code word 'literal' to dictionary     #
#             add number to dictionary                  #
#           else                                        #
#             push to data stack                        #
#         else                                          #
#           error                                       #
#                                                       #
#########################################################

.equ F_HID, 0x40
.equ F_IMM, 0x80

.macro PUSHD,reg
    addi sp, sp, -8
    sd \reg, 0(sp)
.endm

.macro POPD,reg
    ld \reg, 0(sp)
    addi sp, sp, 8
.endm

.macro RPUSHD,reg
    addi s0, s0, -8
    sd \reg, 0(s0)
.endm

.macro RPOPD,reg
    ld \reg, 0(s0)
    addi s0, s0, 8
.endm

fth_main:
    call pr_word
    mv s1, a2                      # s1 = word length
    call pr_find                   # a2 = execution token
    #call uart_dbg
    beq a2, zero, 2f

    mv s1, a2
    call pr_cwa

    lbu t0, 8(s1)
    andi t0, t0, F_IMM
    bne t0, zero, 1f

    la t0, state
    ld t0, 0(t0)
    beq t0, zero, 1f               # runtime mode

    la t0, here
    ld t1, 0(t0)
    sd a2, 0(t1)
    addi t1, t1, 8
    sd t1, 0(t0)
    j fth_main

1:
    la t0, retaddr
    la t1, fth_main
    sd t1, 0(t0)
    la a1, retptr
    mv a0, a2
    ld t0, 0(a0)
    jr t0

2:                                 # Execution token not found
    mv a2, s1                      # a2 = word length
    call pr_parse                  # a2 = number
    la t0, state
    ld t0, 0(t0)
    beq t0, zero, 3f

    la t0, LIT
    la t1, here
    ld t2, 0(t1)
    sd t0, 0(t2)
    sd a2, 8(t2)
    addi t2, t2, 16
    sd t2, 0(t1)
    j fth_main

3:
    PUSHD a2
    j fth_main

.hang:
    wfi
    j .hang

pr_getc:
    addi sp, sp, -8
    sd ra, 0(sp)

    la t0, pr_index
    ld t1, 0(t0)
    la t2, PREAMBLE
    add t2, t2, t1
    lbu a2, 0(t2)
    addi t1, t1, 1
    sd t1, 0(t0)

    ld ra, 0(sp)
    add sp, sp, 8
    ret

pr_word:
    addi sp, sp, -8
    sd ra, 0(sp)

    li s1, '!'
1:
    call pr_getc
    blt a2, s1, 1b

    la s2, wordscratch
2:
    sb a2, 0(s2)
    addi s2, s2, 1
    call pr_getc
    bge a2, s1, 2b

    la t0, wordscratch
    sub a2, s2, t0
    ld ra, 0(sp)
    add sp, sp, 8
    ret

# a2 = length of word scratch
pr_find:
    la a3, wordscratch             # a3 = wordscratch
    la a4, dictionary              # a4 = definition
    ld a4, 0(a4)
1:
    beq a4, zero, 3f
    ld t0, 0(a4)                   # t0 = next definition
    lbu t1, 8(a4)                  # t1 = length/flags of def name
    andi t2, t1, 0x3f              # t2 = length of def name
    bne t2, a2, 4f                 # if lengths not equal, continue
    andi t2, t1, F_HID
    bne t2, zero, 4f               # If hidden, continue
    addi t1, a4, 9                 # t1 = def name
    mv t2, a3                      # t2 = wordscratch
    mv t3, zero                    # t3 = counter
2:
    lb t4, 0(t1)                   # t4 = defname[counter]
    lb t5, 0(t2)                   # t5 = wordscratch[counter]
    bne t4, t5, 4f
    addi t1, t1, 1
    addi t2, t2, 1
    addi t3, t3, 1
    bne t3, a2, 2b
    mv a2, a4
    ret
3:
    mv a2, zero
    ret
4:
    mv a4, t0
    j 1b
    
# a2 = start of header
# returns address of code word.
pr_cwa:
    lbu t0, 8(a2)
    andi t0, t0, 0x3f
    add a2, a2, t0
    addi a2, a2, 12
    andi a2, a2, (~3)
    ret

# a2 = wordscratch length
pr_parse:
    la a3, wordscratch             # a3 = wordscratch
    mv a4, zero                    # a4 = counter
    mv a5, zero                    # a5 = accumulator
    li t0, '0'
    li t1, '9'
    li t2, 10
1:
    add t3, a3, a4                 # t3 = wordscratch + counter
    lbu t3, 0(t3)                  # t3 = byte
    blt t3, t0, 2f                 # t3 < '0'?
    bgt t3, t1, 2f                 # t3 > '9'?
    sub t3, t3, t0                 # a5 = (a5 * 10) + t3 - '0'
    mul a5, a5, t2
    add a5, a5, t3
    addi a4, a4, 1
    bne a2, a4, 1b                 # counter == length?
2:
    mv a2, a5
    ret

### NOTE
# I'm manually specifying the LINK address for hardcoded words,
# as GAS doesn't allow me to redefine constants and use them
# in .qaud directives (redefined symbol cannot be used on reloc)
#
# Some other people had issues with this:
#  - https://sourceforge.net/p/mspgcc/mailman/mspgcc-users/thread/54EAFDE3.8050803%40redhat.com/
#  - https://e2e.ti.com/support/tools/code-composer-studio-group/ccs/f/code-composer-studio-forum/417148/msp430-elf-as-reloc-errors
#
###

.equ LINK, 0
.macro NEXT
    ld a0, 0(a1)
    addi a1, a1, 8
    ld t0, 0(a0)
    jr t0
.endm

.macro header,label,name,len,flags,prev
.balign 4
.globl head_\label
.set LINK, .
head_\label:
    .quad \prev
    .byte (\flags | (\len & 0x3f))
    .ascii "\name"
    .balign 4
.endm

.macro code,label,name,len,flags,prev
header \label,\name,\len,\flags,\prev
.globl \label
\label:
    .quad code_\label

.globl code_\label
code_\label:
.endm

.macro word,label,name,len,flags,prev
header \label,\name,\len,\flags,\prev
.globl \label
\label:
    .quad INTERP

data_\label:
.endm

.balign 4
.globl INTERP
INTERP:
    RPUSHD a1
    addi a1, a0, 8
    ld a0, 0(a1)
    addi a1, a1, 8
    ld t0, 0(a0)
    jr t0

code HANG,"HANG",4,0,0
    j .

# DBG ( n1 -- n1 )
code DBG,"DBG",3,0,head_HANG
    ld a2, 0(sp)
    call uart_dbg
    NEXT

# EMIT ( n1 -- )
# n1 is of course the size of a cell, but only
# the lower 8-bits of it are actually sent to UART.
code EMIT,"EMIT",4,0,head_DBG
    POPD a2
    call uart_emit
    NEXT

# GETC ( -- n1 )
# Returns a char (in the size of a cell)
code GETC,"GETC",4,0,head_EMIT
    call uart_getc
    PUSHD a2
    NEXT

# EXIT ( -- )
# Pops back to the previous caller.
code EXIT,"EXIT",4,0,head_GETC
    RPOPD a1
    NEXT

# LIT ( -- n1 )
# Pushes the next cell in the dictionary to the stack.
code LIT,"LIT",3,F_IMM,head_EXIT
    ld t0, 0(a1)
    addi a1, a1, 8
    PUSHD t0
    NEXT

# DUP ( n1 -- n1 n1 )
code DUP,"DUP",3,0,head_LIT
    ld t0, 0(sp)
    PUSHD t0
    NEXT

# 2DUP ( n1 n2 -- n1 n2 n1 n2 )
code TDUP,"2DUP",4,0,head_DUP
    ld t0, 8(sp)
    ld t1, 0(sp)
    addi sp, sp, -16
    sd t0, 8(sp)
    sd t1, 0(sp)
    NEXT

# ROT ( n1 n2 n3 -- n2 n3 n1 )
code ROT,"ROT",3,0,head_TDUP
    ld t0, 16(sp)
    ld t1, 8(sp)
    ld t2, 0(sp)
    sd t0, 0(sp)
    sd t1, 16(sp)
    sd t2, 8(sp)
    NEXT
    

# SWAP ( n1 n2 -- n2 n1 )
code SWAP,"SWAP",4,0,head_ROT
    ld t0, 0(sp)
    ld t1, 8(sp)
    sd t0, 8(sp)
    sd t1, 0(sp)
    NEXT

# + ( n1 n2 -- n3 )
code ADD,"+",1,0,head_SWAP
    ld t0, 0(sp)
    ld t1, 8(sp)
    add t1, t1, t0
    sd t1, 8(sp)
    addi sp, sp, 8
    NEXT

# - ( n1 n2 -- n3 )
code SUB,"-",1,0,head_ADD
    ld t0, 0(sp)
    ld t1, 8(sp)
    sub t1, t1, t0
    sd t1, 8(sp)
    addi sp, sp, 8
    NEXT

# * ( n1 n2 -- n3 )
code MUL,"*",1,0,head_SUB
    ld t0, 0(sp)
    ld t1, 8(sp)
    mul t1, t1, t0
    sd t1, 8(sp)
    addi sp, sp, 8
    NEXT

# / ( n1 n2 -- n3 )
code DIV,"/",1,0,head_MUL
    ld t0, 0(sp)
    ld t1, 8(sp)
    div t1, t1, t0
    sd t1, 8(sp)
    addi sp, sp, 8
    NEXT

# % ( n1 n2 -- n3 )
code REM,"%",1,0,head_DIV
    ld t0, 0(sp)
    ld t1, 8(sp)
    rem t1, t1, t0
    sd t1, 8(sp)
    addi sp, sp, 8
    NEXT

# = ( n1 n2 -- n3)
code EQL,"=",1,0,head_REM
    ld t0, 0(sp)
    ld t1, 8(sp)
    sub t0, t0, t1
    seqz t0, t0
    sd t0, 8(sp)
    addi sp, sp, 8
    NEXT
    
# 0= ( n1 -- n2 )
code ZEQL,"0=",2,0,head_EQL
    ld t0, 0(sp)
    seqz t0, t0
    sd t0, 0(sp)
    NEXT

# < ( n1 n2 -- n3 )
code LT,"<",1,0,head_ZEQL
    ld t0, 0(sp)
    ld t1, 8(sp)
    slt t1, t1, t0
    sd t1, 8(sp)
    addi sp, sp, 8
    NEXT

# > ( n1 n2 -- n3 )
code GT,">",1,0,head_LT
    ld t0, 0(sp)
    ld t1, 8(sp)
    slt t1, t0, t1
    sd t1, 8(sp)
    addi sp, sp, 8
    NEXT

# <= ( n1 n2 -- n3 )
code LTE,"<=",2,0,head_GT
    ld t0, 0(sp)
    ld t1, 8(sp)
    sub t2, t1, t0
    seqz t2, t2
    slt t1, t1, t0
    or t1, t1, t2
    sd t1, 8(sp)
    addi sp, sp, 8

# <= ( n1 n2 -- n3 )
code GTE,">=",2,0,head_LTE
    ld t0, 0(sp)
    ld t1, 8(sp)
    sub t2, t1, t0
    seqz t2, t2
    slt t1, t0, t1
    or t1, t1, t2
    sd t1, 8(sp)
    addi sp, sp, 8

# <> ( n1 n2 -- n3 )
word NEQL,"<>",2,0,head_GTE
    .quad EQL
    .quad ZEQL
    .quad EXIT

# BRANCH ( -- )
# Adds the next compiled cell to a1.
code BRANCH,"BRANCH",6,0,head_NEQL
    ld t0, 0(a1)
    add a1, a1, t0
    NEXT

# BRANCH0 ( n1 -- )
# Adds the next compiled cell to a1, if n1 is zero
code BRANCH0,"BRANCH0",7,0,head_BRANCH
    POPD t0
    beq t0, zero, code_BRANCH
    addi a1, a1, 8
    NEXT

# \ ( -- )
# Single line comment that eats chars till it reaches a newline
# TODO: reimplement in words
code COMMENT,"\\",1,F_IMM,head_BRANCH0
    li s1, '\n'
1:
    call pr_getc
    bne a2, s1, 1b
    NEXT

# CELLS ( n1 -- n2 )
# n2 = n1 * sizeof(cell)
# sizeof(cell) = 8
code CELLS,"CELLS",5,0,head_COMMENT
    ld t0, 0(sp)
    slli t0, t0, 3
    sd t0, 0(sp)
    NEXT

# CELL ( -- n1 )
# Returns the size of 1 cell
word CELL,"CELL",4,0,head_CELLS
    .quad LIT
    .quad 8
    .quad EXIT

# >R ds: ( n1 -- )
#    rs: ( -- n1 )
# Moves value from data stack to return stack.
code TO_R,">R",2,0,head_CELL
    POPD t0
    RPUSHD t0
    NEXT

# R> ds: ( -- n1 )
#    rs: ( n1 -- )
# Moves value from return stack to data stack.
code R_FROM,"R>",2,0,head_TO_R
    RPOPD t0
    PUSHD t0
    NEXT

# ! ( n1 addr -- )
# Stores n1 in addr.
code STORE,"!",1,0,head_R_FROM
    ld t0, 0(sp)
    ld t1, 8(sp)
    sd t1, 0(t0)
    addi sp, sp, 16
    NEXT

# @ ( addr -- n1 )
# Fetches the value at addr.
code FETCH,"@",1,0,head_STORE
    ld t0, 0(sp)
    ld t0, 0(t0)
    sd t0, 0(sp)
    NEXT

# C! ( n1 addr -- )
code CSTORE,"C!",2,0,head_FETCH
    ld t0, 0(sp)
    ld t1, 8(sp)
    sb t1, 0(t0)
    addi sp, sp, 16
    NEXT

# C@ ( addr -- n1 )
code CFETCH,"C@",2,0,head_CSTORE
    ld t0, 0(sp)
    lbu t0, 0(t0)
    sd t0, 0(sp)
    NEXT

# HERE ( -- addr )
# Returns address of here, the data space marker.
# addr -> here -> ds marker
code HERE,"HERE",4,0,head_CFETCH
    la t0, here
    PUSHD t0
    NEXT

# ALIGN ( -- )
# Aligns here to 4 bytes.
code ALIGN,"ALIGN",5,0,head_HERE
    la t0, here
    ld t1, 0(t0)
    addi t1, t1, 3
    andi t1, t1, (~3)
    sd t1, 0(t0)
    NEXT

# ALLOTB ( n -- )
# Increases here by n bytes, but doesn't align.
word ALLOTB,"ALLOTB",5,0,head_ALIGN
    .quad HERE, FETCH, ADD
    .quad HERE, STORE
    .quad EXIT

# ALLOT ( n -- )
# Increases here by n bytes, and aligns to 4 byte boundary.
word ALLOT,"ALLOT",5,0,head_ALLOTB
    .quad ALLOTB, ALIGN
    .quad EXIT

# , ( n1 -- )
# Allocates 1 cell in the data space and stores n1 there.
word COMMA,"\x2c",1,0,head_ALLOT
    .quad HERE
    .quad FETCH
    .quad STORE
    .quad CELL, ALLOT
    .quad EXIT

# C, ( n1 -- )
# Allocates 1 byte in the data space and stores the lower byte of n1 there.
word CCOMMA,"C\x2c",2,0,head_COMMA
    .quad HERE, FETCH, CSTORE
    .quad LIT, 1, ALLOTB
    .quad EXIT

# WORD (...spaces"word" -- caddr n1 )
# Reads a word from the preamble, returns an address to wordscratch
# and n1 represents the length.
#
# Importantly, this doesn't read from UART. The preamble redefines
# this word later so that it does, but for now it must read from the
# preamble.
code WORD,"WORD",4,0,head_CCOMMA
    call pr_word
    #addi sp, sp, -16
    la t0, wordscratch
    PUSHD t0
    PUSHD a2

    #sd a2, 0(sp)
    NEXT

# MOVE ( addr1 addr2 n1 -- )
# Copies n1 bytes from addr1 to addr2.
code MOVE,"MOVE",4,0,head_WORD
    ld t0, 0(sp)
    ld t1, 8(sp)
    ld t2, 16(sp)
    addi sp, sp, -24
    mv t3, zero
1:
    lbu t4, 0(t2)
    sb t4, 0(t1)
    addi t1, t1, 1
    addi t2, t2, 1
    addi t3, t3, 1
    blt t3, t0, 1b
    NEXT

code LBRACK,"[",1,F_IMM,head_MOVE
    la t0, state
    sd zero, 0(t0)
    NEXT

code RBRACK,"]",1,0,head_LBRACK
    la t0, state
    li t1, 1
    sd t1, 0(t0)
    NEXT
    
# : CREATE
#       HERE @ dictionary DUP @
#       , ! 0 C, WORD HERE @ SWAP MOVE
#       ALIGN interp ,
word CREATE,"CREATE",6,0,head_RBRACK
    .quad HERE, FETCH
    .quad LIT, dictionary
    .quad DUP

    .quad FETCH

    .quad COMMA
    .quad STORE # dictionary = here now
    .quad WORD, DUP, CCOMMA, DUP
    .quad HERE, FETCH, DUP
    .quad ROT, ADD, HERE, STORE
    .quad SWAP, MOVE
    .quad ALIGN
    .quad EXIT

word COLON,"\x3a",1,0,head_CREATE
    .quad CREATE
    .quad LIT, INTERP, COMMA
    .quad RBRACK
    .quad EXIT

word SEMI,"\x3b",1,F_IMM,head_COLON
    .quad LIT, EXIT, COMMA
    .quad LBRACK
    .quad EXIT
    
.section .data
retaddr:     .quad 0
retptr:      .quad retaddr
state:       .quad 0
here:        .quad DSTART
dictionary:  .quad LINK

pr_index:    .quad 0
wordscratch: .zero (0x3f + 8)

#########################################################
# I/O                                                   #
# uart_dbg                                              #
#  - writes hex of a0 to serial out                     #
#                                                       #
# uart_emit                                             #
#  - waits until THR is empty, then writes to out       #
#                                                       #
# uart_getc                                             #
#  - gets next char from keyboard queue, blocks if none #
#########################################################

.section .text
uart_dbg:
    add sp, sp, -48                # Save temporaries, as we're debugging here
    sd t0, 0(sp)
    sd t1, 8(sp)
    sd t2, 16(sp)
    sd t3, 24(sp)
    sd t4, 32(sp)
    sd a2, 40(sp)

    li t0, UART
    li t1, 0xf000000000000000
    li t2, 16

1:
    beq t2, zero, 4f
    mv t3, a2
    and t3, t3, t1
    srli t3, t3, 60

    li t4, 9
    bgtu t3, t4, 2f
    addi t3, t3, '0'               # Get ASCII for 0-9
    j 3f

2:
    addi t3, t3, '7'               # t4 is >=10, '7'+10 = 'A'

3:
    sb t3, THR(t0)                 # TODO: wait for THR to be empty
    add t2, t2, -1
    slli a2, a2, 4
    j 1b

4:
    li t3, 0x0a
    sb t3, THR(t0)

    ld t0, 0(sp)
    ld t1, 8(sp)
    ld t2, 16(sp)
    ld t3, 24(sp)
    ld t4, 32(sp)
    ld a2, 40(sp)
    add sp, sp, 48
    ret

# TODO: fix sendbusy
# Problem: I tell FORTH to emit something...
# it emits it, but the next time it doens't until I press a key
# (presumably trigger a UART interrupt). I just wonder why it doesn't
# get an interrupt when THR is empty...
uart_emit:
#    la t0, sendbusy
#
#1:
#    lbu t1, 0(t0)
#    bne t1, zero, 1b               # Wait until sendbusy == 0
    la t2, UART
    sb a2, THR(t2)                 # Write byte
#    addi t1, t1, 1
#    sb t1, 0(t0)                   # Set sendbusy to 1
    ret

uart_getc:
    la t0, kbidx

1:
    lbu t1, 0(t0)
    beq t1, zero, 1b

    addi t1, t1, -1
    la t2, kbbuf
    add t2, t2, t1
    lbu a2, 0(t2)
    sb t1, 0(t0)
    ret

uart_handler:
    addi sp, sp, -8
    sd ra, 0(sp)

    li t0, UART
    lbu t1, IIR(t0)
    lbu t2, LSR(t0)
    andi t2, t2, (1 << 5)
    beq t2, zero, 1f
    la t1, sendbusy
    sb zero, 0(t1)

1:
    lbu t1, IER(t0)
    andi t1, t1, (1 << 0)
    beq t1, zero, 3f

    #lbu t1, IIR(t0)                # Save IIR, best to read once
    #andi t1, t1, 0b00001110        # Received data
    #li t2, 0b00000100
    #bne t1, t2, 3f

    la t2, kbidx
    li t4, KBBUF_LEN
2:
    lbu t1, RBR(t0)
    lbu t3, 0(t2)
    beq t3, t4, 3f                 # Overflowed keyboard buffer
    la t5, kbbuf
    add t5, t3, t5
    sb t1, 0(t5)
    addi t3, t3, 1
    sb t3, 0(t2)
    lbu t1, LSR(t0)
    andi t1, t1, 1
    bne t1, zero, 2b

3:
    ld ra, 0(sp)
    addi sp, sp, 8
    ret


#########################################################
# Trap handler                                          #
#  - UART interrupts                                    #
#########################################################

.balign 4
trap_handler:
    addi sp, sp, -224              # Save registers
    sd ra, 0(sp)
    sd s0, 8(sp)
    sd s1, 16(sp)
    sd t0, 24(sp)
    sd t1, 32(sp)
    sd t2, 40(sp)
    sd a0, 48(sp)
    sd a1, 56(sp)
    sd a2, 64(sp)
    sd a3, 72(sp)
    sd a4, 80(sp)
    sd a5, 88(sp)
    sd a6, 96(sp)
    sd a7, 104(sp)
    sd s2, 112(sp)
    sd s3, 120(sp)
    sd s4, 128(sp)
    sd s5, 136(sp)
    sd s6, 144(sp)
    sd s7, 152(sp)
    sd s8, 160(sp)
    sd s9, 168(sp)
    sd s10, 176(sp)
    sd s11, 184(sp)
    sd t3, 192(sp)
    sd t4, 200(sp)
    sd t5, 208(sp)
    sd t6, 216(sp)

    csrr t0, mcause
    li t1, 0x800000000000000b
    bne t0, t1, 1f                 # If not an interrupt, return

    li t0, (PLIC + 0x200004)       # Tell PLIC we claim the interrupt
    ld s0, 0(t0)

    li t2, UART_IRQ
    bne s0, t2, 1f
    call uart_handler

1:
    li t0, (PLIC + 0x200004)       # Tell PLIC we completed interrupt
    sw s0, 0(t0)

    ld ra, 0(sp)
    ld s0, 8(sp)
    ld s1, 16(sp)
    ld t0, 24(sp)
    ld t1, 32(sp)
    ld t2, 40(sp)
    ld a0, 48(sp)
    ld a1, 56(sp)
    ld a2, 64(sp)
    ld a3, 72(sp)
    ld a4, 80(sp)
    ld a5, 88(sp)
    ld a6, 96(sp)
    ld a7, 104(sp)
    ld s2, 112(sp)
    ld s3, 120(sp)
    ld s4, 128(sp)
    ld s5, 136(sp)
    ld s6, 144(sp)
    ld s7, 152(sp)
    ld s8, 160(sp)
    ld s9, 168(sp)
    ld s10, 176(sp)
    ld s11, 184(sp)
    ld t3, 192(sp)
    ld t4, 200(sp)
    ld t5, 208(sp)
    ld t6, 216(sp)
    addi sp, sp, 224

    mret

.section .data

kbbuf: .zero 32
kbidx: .byte 0
sendbusy: .byte 0

.section .rodata
PREAMBLE:
    .incbin "kernel/preamble.fth"
