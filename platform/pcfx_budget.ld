/* Weapon pattern decode/SAT state is deliberately near the top of RAM.  Catch
 * resident-image growth at link time instead of silently wrapping VDC state past
 * 0x200000.  6 KiB is the minimum proven stack gap for the current bare-metal
 * call graph.  (Hot-code placement is platform/icache.ld, see `make icache`.) */
ASSERT(__end <= (__stack - 0x1800),
       "PC-FX RAM overflow: less than 6 KiB remains below the stack (if the compiler changed: make icache, or ICACHE_LD= to link without the layout)")
