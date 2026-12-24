# Timing constraints for async_fifo (Vivado). Works for async_fifo or async_fifo_common_rst as top.
# Edit the two periods and ADDR_WIDTH to match your design.
#
# Do NOT add set_clock_groups -asynchronous or a clock-to-clock set_false_path between wclk
# and rclk: they take priority over set_max_delay and would switch these limits off.

set wclk_period 10.000
set rclk_period 14.000
set min_period  10.000   ;# the smaller of the two
set msb         4        ;# ADDR_WIDTH

create_clock -name wclk -period $wclk_period [get_ports wclk]
create_clock -name rclk -period $rclk_period [get_ports rclk]

# 1. Every path between the domains must settle within the shorter clock period.
#    Covers the gray pointers and the memory read path (written on wclk, read on rclk).
#    One source clock period is the usual limit for gray pointers. The shorter period is used
#    so that, after a short reset pulse, old pointer bits are gone before either side restarts.
set_max_delay -datapath_only -from [get_clocks wclk] -to [get_clocks rclk] $min_period
set_max_delay -datapath_only -from [get_clocks rclk] -to [get_clocks wclk] $min_period

# 2. Bits of one gray pointer must arrive close together, so the receiver never sees two
#    pointer steps mixed. The top gray bit equals the top binary bit, and synthesis may merge
#    those two registers, so wbin/rbin MSB is listed as a possible source too.
set_bus_skew -from [get_cells -hier -filter "NAME =~ *u_wptr_full/wptr_reg\[*\] || NAME =~ *u_wptr_full/wbin_reg\[$msb\]"] \
             -to   [get_cells -hier -filter {NAME =~ *u_sync_w2r/ff1_reg[*]}] $min_period
set_bus_skew -from [get_cells -hier -filter "NAME =~ *u_rptr_empty/rptr_reg\[*\] || NAME =~ *u_rptr_empty/rbin_reg\[$msb\]"] \
             -to   [get_cells -hier -filter {NAME =~ *u_sync_r2w/ff1_reg[*]}] $min_period

# 3. The reset input is asynchronous by design (rst_n, or wrst_n and rrst_n).
set_false_path -from [get_ports -quiet {rst_n wrst_n rrst_n}]
