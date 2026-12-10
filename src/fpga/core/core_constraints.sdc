#
# user core constraints
#
# put your clock groups in here as well as any net assignments
#
# The bridge/housekeeping clocks are genuinely asynchronous to the core.
# The three active PLL outputs (24.576 game, 6.144 pixel, 6.144 pixel@90) share
# one VCO and stay in a single group so cross-domain paths between them are
# analyzed rather than false-pathed.
#
# The whole game runs on the 24.576 MHz output: its CPU, pixel and sound rates
# are clock enables, not clocks divided in the fabric, so every path in it is
# timed against that one clock. Its video crosses to the 6.144 MHz output in
# core_top's resample register, a same-PLL crossing timed the same way.

set_clock_groups -asynchronous \
 -group { bridge_spiclk } \
 -group { clk_74a } \
 -group { clk_74b } \
 -group { ic|mp1|mf_pllbase_inst|altera_pll_i|general[2].gpll~PLL_OUTPUT_COUNTER|divclk \
          ic|mp1|mf_pllbase_inst|altera_pll_i|general[3].gpll~PLL_OUTPUT_COUNTER|divclk \
          ic|mp1|mf_pllbase_inst|altera_pll_i|general[4].gpll~PLL_OUTPUT_COUNTER|divclk }
