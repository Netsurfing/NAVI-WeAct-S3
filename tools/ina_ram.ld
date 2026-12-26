ENTRY(probe)
SECTIONS {
 . = 0x40378000;
 .text : { *(.literal*) *(.text*) }
}
