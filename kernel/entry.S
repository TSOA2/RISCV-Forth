.equ BASE,      0x80000000         # Kernel loaded here
.equ DSTACK,    (BASE + 0x4000000) # Data stack = 32mb
.equ RSTACK,    (BASE + 0x2000000) # Return stack = 32mb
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
.equ SENDBUF_LEN, 32               # Length of send buffer

.section .text
.global _start

# Entry point, loaded at BASE
_start:
    li sp, DSTACK
    li s0, RSTACK
    csrr t0, mhartid
    bne t0, zero, .hang

    li t0, UART                    # Enable UART
    li t1, 0x00                    # Disable UART interrupts
    sb t1, IER(t0)

    li t1, (1 << 7)                # Prep to modify DLL and DLM
    sb t1, LCR(t0)

    li t1, 0x00                    # Set bit rate to 38400 bps
    sb t1, DLM(t0)
    li t1, 0x03
    sb t1, DLL(t0)
    sb t1, LCR(t0)

    li t1, 0x07                    # Enable and clear FIFO
    sb t1, FCR(t0)

    li t1, 0x03                    # Enable UART interrupts
    sb t1, IER(t0)

    csrr t0, mstatus               # Enable interrupts
    ori t0, t0, 0x08
    csrw mstatus, t0
    csrr t0, mie
    li t1, (1 << 11)
    or t0, t0, t1
    csrw mie, t0                   # Enable external interrupts
    la t0, trap_handler            # Set trap handler
    csrw mtvec, t0

                                   # Configure the PLIC
    li t0, PLIC                    # PLIC setup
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

.section .text
fth_main:
    la t0, dictionary
    la t1, head_find
    sd t1, 0(t0)

1:
    call uart_getc
    call uart_emit
    j 1b
    # get word
    # if word in dictionary
        # if compile mode
            # add code word address to dictionary
        # else
            # jmp to code word
    # else
        # if number
            # if compile mode
                # add code word 'literal' to dictionary
                # add number to dictionary
            # else
                # push to data stack
        # else
            # error
.hang:
    wfi
    j .hang

.macro PUSHD,reg
    addi sp, sp, -8
    sd \reg, 0(sp)
.endm

.macro POPD,reg
    ld \reg, 0(sp)
    addi sp, sp, 8
.endm

.macro PUSHB,reg
    addi sp, sp, -1
    sb \reg, 0(sp)
.endm

.macro POPB,reg
    lb \reg, 0(sp)
    addi sp, sp, 1
.endm

.macro NEXT
    ld a0, 0(a1)
    addi a1, a1, 8
    ld t0, 0(a0)
    jr t0
.endm

### NOTE
# I'm manually specifying the LINK address for hardcoded words,
# as GAS doesn't allow me to redefine constants and use them
# in .int directives (redefined symbol cannot be used on reloc)
#
# Some other people had issues with this:
#  - https://sourceforge.net/p/mspgcc/mailman/mspgcc-users/thread/54EAFDE3.8050803%40redhat.com/
#  - https://e2e.ti.com/support/tools/code-composer-studio-group/ccs/f/code-composer-studio-forum/417148/msp430-elf-as-reloc-errors
#
###

.macro code,label,name,len,imm,prev
.globl head_\label
head_\label:
    .int \prev
    .byte ((\imm << 7) | (\len & 0x3f))
    .ascii "\name"
    .align 4
    .globl \label
\label:
    .int code_\label
    .globl code_\label
code_\label:
.endm

# Debug
# Print out a2 in hex
code dbg,"DBG",3,0,0
    li a2, ~0
    call uart_dbg
    NEXT

# Get execution token 
code gca,"GXT",3,0,head_dbg
    POPD t0
    addi t0, t0, 8
    lbu t1, 0(t0)
    andi t1, t1, 0x3f
    add t0, t0, t1
    addi t0, t0, 4                 # +1 skip over len byte
    andi t0, t0, (~3)              # align to 4 bytes
    PUSHD t0
    NEXT

# Word
# Get word from serial input
code word,"WORD",4,0,head_gxt
    mv s1, zero
1:
    call uart_getc
    li t0, '!'
    blt a2, t0, 2f
    PUSHB a2
    addi s1, s1, 1
    j 1b
2:
    PUSHD s1
    NEXT

# Find
# Pushes address of word in dictionary, else null
code find,"FIND",4,0,head_word
    POPD s1                        # s1 = length of name
    addi s2, s1, -1
    add s2, sp, s2                 # s2 = start of chars
    la t0, dictionary
    ld s3, 0(t0)                   # s3 = link
1:
    beq s3, zero, 3f
    ld t0, 0(s3)                   # t0 = Next link
    lbu t1, 8(s3)                  # t1 = Length of dict name
    andi t1, t1, 0x3f
    bne s1, t1, 4f                 # If s1 != t1, continue

    addi t1, s3, 9                 # t1 = start of dict name
    mv t2, s2                      # t2 = start of name
    mv t3, zero                    # t3 = counter

2:
    add t4, t2, t3                 # t4 = left char
    add t5, t1, t3                 # t5 = right char
    bne t4, t5, 4f                 # If t4 != t5, continue
    addi t3, t3, 1                 # Increment counter (t3)
    bne t3, s1, 2b                 # If t3 != s1, check next char

3:
    mv sp, s2
    addi sp, sp, 1
    PUSHD s3
    NEXT

4:
    mv s3, t0
    j 1b

.section .data
dictionary: .int 0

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

uart_dbg:
    add sp, sp, -40                # Save temporaries, as we're debugging here
    sd t0, 0(sp)
    sd t1, 8(sp)
    sd t2, 16(sp)
    sd t3, 24(sp)
    sd t4, 32(sp)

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
    add sp, sp, 40
    ret

uart_emit:
    la t0, sendbusy
    lbu t1, 0(t0)

1:
    bne t1, zero, 1b               # Wait until sendbusy == 0
    li t2, UART
    sb a2, THR(t2)                 # Write byte
    addi t1, t1, 1
    sb t1, 0(t0)                   # Set sendbusy to 1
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
    lbu t2, LSR(t0)
    andi t2, t2, 0b00100000
    beq t2, zero, 1f
    la t1, sendbusy
    sb zero, 0(t1)

1:
    lbu s1, IIR(t0)                # Save IIR, best to read once
    andi t1, s1, 0b00001110        # Received data
    li t2, 0b00000100
    bne t1, t2, 3f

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

.align 4
trap_handler:
    addi sp, sp, -136              # Save registers
    sd ra, 0(sp)
    sd s0, 8(sp)
    sd t0, 16(sp)
    sd t1, 24(sp)
    sd t2, 32(sp)
    sd a0, 40(sp)
    sd a1, 48(sp)
    sd a2, 56(sp)
    sd a3, 64(sp)
    sd a4, 72(sp)
    sd a5, 80(sp)
    sd a6, 88(sp)
    sd a7, 96(sp)
    sd t3, 104(sp)
    sd t4, 112(sp)
    sd t5, 120(sp)
    sd t6, 128(sp)

    csrr t0, mcause
    li t1, 0x800000000000000b
    bne t0, t1, 1f                 # If not an interrupt, return

    li t0, (PLIC + 0x200004)       # Tell PLIC we claim the interrupt
    ld s0, 0(t0)

    li t2, UART_IRQ
    bne s0, t2, 1f
    call uart_handler
    j 1f

1:
    li t0, (PLIC + 0x200004)       # Tell PLIC we completed interrupt
    sw s0, 0(t0)

    ld ra, 0(sp)                   # Recall registers
    ld s0, 8(sp)
    ld t0, 16(sp)
    ld t1, 24(sp)
    ld t2, 32(sp)
    ld a0, 40(sp)
    ld a1, 48(sp)
    ld a2, 56(sp)
    ld a3, 64(sp)
    ld a4, 72(sp)
    ld a5, 80(sp)
    ld a6, 88(sp)
    ld a7, 96(sp)
    ld t3, 104(sp)
    ld t4, 112(sp)
    ld t5, 120(sp)
    ld t6, 128(sp)
    addi sp, sp, 136

    mret

.section .data

kbbuf: .zero 32
kbidx: .byte 0
sendbusy: .byte 0
