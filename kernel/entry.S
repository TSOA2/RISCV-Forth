.equ PLIC,     0x0c000000       # PLIC base address
.equ UART,     0x10000000       # UART base address
.equ UART_IRQ, 10               # IRQ register #
.equ RBR,      0                # Receive
.equ THR,      0                # Transmit
.equ DLL,      0                # Divisor latch LSB
.equ DLM,      1                # Divisor latch MSB
.equ IER,      1                # Interrupt enable
.equ IIR,      2                # Interrupt identification
.equ FCR,      2                # FIFO
.equ LCR,      3                # Line control
.equ LSR,      5                # Line control

.equ KBBUF_LEN,   32            # Length of keyboard buffer
.equ SENDBUF_LEN, 32            # Length of send buffer

.section .text
.global _start
_start:
    la sp, stack
    csrr t0, mhartid
    bne t0, zero, .hang

                                # Enable UART
    li t0, UART
    li t1, 0x00                 # Disable UART interrupts
    sb t1, IER(t0)

    li t1, (1 << 7)             # Prep to modify DLL and DLM
    sb t1, LCR(t0)

    li t1, 0x00                 # Set bit rate to 38400 bps
    sb t1, DLM(t0)
    li t1, 0x03
    sb t1, DLL(t0)
    sb t1, LCR(t0)

    li t1, 0x07                 # Enable and clear FIFO
    sb t1, FCR(t0)

    li t1, 0x03                 # Enable UART interrupts
    sb t1, IER(t0)

                                # Enable interrupts
    csrr t0, mstatus
    ori t0, t0, 0x08
    csrw mstatus, t0
    csrr t0, mie
    li t1, (1 << 11)
    or t0, t0, t1
    csrw mie, t0                # Enable external interrupts
    la t0, trap_handler         # Set trap handler
    csrw mtvec, t0

                                # Configure the PLIC
    li t0, PLIC                 # PLIC setup
    li t1, 1                    # https://wiki.osdev.org/PLIC
    sw t1, (UART_IRQ * 4)(t0)   # Set priority level of UART to 1
    li t1, (1 << UART_IRQ)
    li t0, (PLIC + 0x2000)
    sw t1, 0(t0)                # Enable UART
    li t0, (PLIC + 0x200000)
    sw zero, 0(t0)              # Set priority threshold to 0

main:
    call uart_getc
    call uart_emit
    j main

.hang:
    wfi
    j .hang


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
    add sp, sp, -40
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
    mv t3, a0
    and t3, t3, t1
    srli t3, t3, 60

    li t4, 9
    bgtu t3, t4, 2f
    addi t3, t3, '0'
    j 3f

2:
    addi t3, t3, '7'

3:
    sb t3, THR(t0)
    add t2, t2, -1
    slli a0, a0, 4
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
    bne t1, zero, 1b
    li t2, UART
    sb a0, THR(t2)
    addi t1, t1, 1
    sb t1, 0(t0)
    ret

uart_getc:
    la t0, kbidx

1:
    lbu t1, 0(t0)
    beq t1, zero, 1b

    addi t1, t1, -1
    la t2, kbbuf
    add t2, t2, t1
    lbu a0, 0(t2)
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
    lbu s1, IIR(t0)             # Save IIR, best to read once
    andi t1, s1, 0b00001110     # Received data
    li t2, 0b00000100
    bne t1, t2, 3f

    la t2, kbidx
    li t4, KBBUF_LEN
2:
    lbu t1, RBR(t0)
    lbu t3, 0(t2)
    beq t3, t4, 3f              # Overflowed keyboard buffer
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
    addi sp, sp, -120           # Save registers
    sd ra, 0(sp)
    sd t0, 8(sp)
    sd t1, 16(sp)
    sd t2, 24(sp)
    sd a0, 32(sp)
    sd a1, 40(sp)
    sd a2, 48(sp)
    sd a3, 56(sp)
    sd a4, 64(sp)
    sd a5, 72(sp)
    sd a6, 80(sp)
    sd a7, 88(sp)
    sd t3, 96(sp)
    sd t4, 96(sp)
    sd t5, 104(sp)
    sd t6, 112(sp)

    csrr t0, mcause
    li t1, 0x800000000000000b
    bne t0, t1, 1f              # If not an interrupt, return

    li t0, (PLIC + 0x200004)    # Tell PLIC we claim the interrupt
    ld s0, 0(t0)

    li t2, UART_IRQ
    bne s0, t2, 1f
    call uart_handler
    j 1f

1:
    li t0, (PLIC + 0x200004)    # Tell PLIC we completed interrupt
    sw s0, 0(t0)

    ld ra, 0(sp)                # Recall registers
    ld t0, 8(sp)
    ld t1, 16(sp)
    ld t2, 24(sp)
    ld a0, 32(sp)
    ld a1, 40(sp)
    ld a2, 48(sp)
    ld a3, 56(sp)
    ld a4, 64(sp)
    ld a5, 72(sp)
    ld a6, 80(sp)
    ld a7, 88(sp)
    ld t3, 96(sp)
    ld t4, 96(sp)
    ld t5, 104(sp)
    ld t6, 112(sp)
    addi sp, sp, 120

    mret

.section .data
.align 16
sstack: .zero 65536
stack:

kbbuf: .zero 32
kbidx: .byte 0

sendbusy: .byte 0
