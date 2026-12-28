create_clock -period 16.667 -name cpu_clk [get_ports clk]
set_false_path -from [get_ports {reset_btn {sw[*]}}]
set_false_path -to [get_ports {led[*]}]
