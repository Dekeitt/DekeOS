/* Experimental EL1 reference. Identity-map code and data with the same
 * normal WB/WA and shareability attributes as NanoOS. IRQs stay masked.
 * QEMU virt starts at EL1 with MMU/caches off. No scheduler or kernel. */
.section .text.boot,"ax"
.global _start
_start:
    msr daifset, #0xf
    msr spsel, #1
    ldr x0, =__stack_top
    mov sp, x0

    /* Clear both tables explicitly; do not rely on the ELF loader. */
    ldr x0, =root_table
    ldr x1, =ram_table
    mov x2, #512
1:  str xzr, [x0], #8
    str xzr, [x1], #8
    subs x2, x2, #1
    b.ne 1b

    ldr x0, =root_table
    ldr x1, =ram_table
    /* L1[0]: device nGnRnE, outer-shareable, XN (UART at 0x09000000). */
    ldr x2, =0x0060000000000601
    str x2, [x0]
    orr x2, x1, #3
    str x2, [x0, #8]
    /* L2[0]: 0x40000000..0x401fffff, inner-shareable normal, RO/X EL1. */
    ldr x2, =0x0040000040000785
    str x2, [x1]
    /* L2[1]: 0x40200000..0x403fffff, normal RW/NX. */
    ldr x2, =0x0060000040200705
    str x2, [x1, #8]

    mrs x3, cpacr_el1
    orr x3, x3, #(3 << 20)
    msr cpacr_el1, x3
    dsb sy
    mov x1, #0xff00
    msr mair_el1, x1
    ldr x1, =0xb5993519
    msr tcr_el1, x1
    msr ttbr0_el1, x0
    msr ttbr1_el1, xzr
    isb
    tlbi vmalle1
    dsb sy
    isb
    ic iallu
    dsb sy
    isb
    mrs x3, sctlr_el1
    orr x3, x3, #1
    orr x3, x3, #4
    orr x3, x3, #0x1000
    orr x3, x3, #0x80000
    msr sctlr_el1, x3
    isb
    bl bench_main
2:  wfi
    b 2b

.section .bss.tables,"aw",%nobits
.balign 4096
root_table: .skip 4096
ram_table:  .skip 4096
