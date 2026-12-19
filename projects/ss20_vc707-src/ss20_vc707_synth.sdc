# The clocks for the mapper's timing passes (verilator --map-only-sdc).
# Written by vc707/synthgui/make_project.py; do not edit.
create_clock -name sysclk -period 5.000 [get_ports SYSCLK_P]
create_clock -name eth_refclk -period 8.000 [get_ports SGMIICLK_Q0_P]
create_clock -name clk_vid -period 15.417 [get_pins u_mmcm/CLKOUT0]
create_clock -name clk_sys -period 33.333 [get_pins u_mmcm/CLKOUT1]
create_clock -name eth_txout -period 16.000 [get_pins u_phy_GTXE2_CHANNEL/TXOUTCLK]
create_clock -name eth_rxout -period 16.000 [get_pins u_phy_GTXE2_CHANNEL/RXOUTCLK]
