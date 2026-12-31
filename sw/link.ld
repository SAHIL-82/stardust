/* Memory layout for the C programs: everything sits in the 1 MiB SRAM.
 *
 *   0x80000000   code, starting with _start from crt0.S
 *                constants
 *                tohost, data, .bss
 *                (free)
 *   0x80100000   top of the stack, which grows down
 */

OUTPUT_ARCH(riscv)
ENTRY(_start)

MEMORY { ram (rwx) : ORIGIN = 0x80000000, LENGTH = 1M }

/* Listed by hand so that the ELF header is not loaded: it would land below RAM. */
PHDRS
{
  text PT_LOAD FLAGS(5);   /* read, execute */
  data PT_LOAD FLAGS(6);   /* read, write */
}

SECTIONS
{
  .text   : { *(.text.init) *(.text .text.*) } > ram :text
  .rodata : { *(.rodata .rodata.* .srodata .srodata.*) } > ram :text

  /* Spike looks for the symbols "tohost" and "fromhost". */
  .tohost ALIGN(4096) : { *(.tohost) } > ram :data
  .data : { *(.data .data.* .sdata .sdata.*) } > ram :data

  /* crt0.S clears this one word at a time, so both ends are word-aligned. */
  .bss ALIGN(4) (NOLOAD) : {
    __bss_start = .;
    *(.sbss .sbss.* .bss .bss.* COMMON)
    . = ALIGN(4);
    __bss_end = .;
  } > ram :data

  __stack_top = ORIGIN(ram) + LENGTH(ram);
}
