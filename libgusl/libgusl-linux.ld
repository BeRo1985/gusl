/* FPC emits VMT and RTTI pointers in .rodata.n_* sections. GNU ld places
   them in RELRO so the loader can relocate them before making them read-only. */
SECTIONS
{
  .data.rel.ro : { *(.data.rel.ro .data.rel.ro.*) *(.rodata.n_*) }
}
INSERT BEFORE .dynamic;
