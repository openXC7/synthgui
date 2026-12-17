# sonata_bramtest sources

`bramtest.v` and `rom64k_w1.hex` are copied unchanged from bytecode's `fpga/bramtest/` at commit c29b934 (clean tree) so that `projects/sonata_bramtest.json` runs without that repository.  The same `bram_case` as `vc707_bramtest`, whose copy matches.  `top.v` is new: the Sonata top, with the results on the LCD (`../sonata-lib/`) instead of the UART, and the shapes cut to fit the XC7A50T's 75 RAMB36 (see its header comment).

`lutram.v` is new as well: the same kind of test for the memories the mapper builds from LUTs (`--map-only-bram-threshold`, 512 words by default), one shape per path. D is a 512 x 8 RAM, built from RAM64X1D blocks behind a read mux. R is a 256 x 16 ROM and S a 512 x 8 single-port RAM, both RAM256X1S. B is a 256 x 32 RAM written a byte at a time, which checks that each byte keeps to its own write enable. They share the LCD's LUT line, one byte each.
