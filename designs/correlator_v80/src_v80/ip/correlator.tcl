# Vivado 2026.2 can no longer create clk_wizard 1.0 - use 2.0 there (same CONFIG names)
if {[package vcompare [version -short] 2026.2] >= 0} { set clk_wizard_ver 2.0 } else { set clk_wizard_ver 1.0 }

create_ip -name axis_ila -vendor xilinx.com -library ip -version 1.3 -module_name ila_0
set_property -dict [list CONFIG.C_PROBE0_WIDTH {128} CONFIG.C_DATA_DEPTH {4096}] [get_ips ila_0]
create_ip_run [get_ips ila_0]

create_ip -name axis_ila -vendor xilinx.com -library ip -version 1.3 -module_name ila_8k
set_property -dict [list CONFIG.C_PROBE0_WIDTH {192} CONFIG.C_DATA_DEPTH {8192}] [get_ips ila_8k]
create_ip_run [get_ips ila_8k]

create_ip -name axis_ila -vendor xilinx.com -library ip -version 1.3 -module_name ila_beamData
set_property -dict [list CONFIG.C_PROBE0_WIDTH {120} CONFIG.C_DATA_DEPTH {8192}] [get_ips ila_beamData]
create_ip_run [get_ips ila_beamData]

create_ip -name axis_ila -vendor xilinx.com -library ip -version 1.3 -module_name ila_120_16k
set_property -dict [list CONFIG.C_PROBE0_WIDTH {120} CONFIG.C_DATA_DEPTH {16384}] [get_ips ila_120_16k]
create_ip_run [get_ips ila_120_16k]

# Corner turn 1 debug ILAs (see libraries/signalProcessing/cornerturn1/corr_ct1_debug_ila.vhd)
# Probe widths must match the component declarations in corr_ct1_debug_ila.vhd
# probe0 = 16 bit trigger bits common to both ILAs
create_ip -name axis_ila -vendor xilinx.com -library ip -version 1.3 -module_name ila_ct1_a
set_property -dict [list CONFIG.C_NUM_OF_PROBES {4} CONFIG.C_PROBE0_WIDTH {16} CONFIG.C_PROBE1_WIDTH {115} CONFIG.C_PROBE2_WIDTH {70} CONFIG.C_PROBE3_WIDTH {158} CONFIG.C_DATA_DEPTH {16384}] [get_ips ila_ct1_a]
create_ip_run [get_ips ila_ct1_a]

create_ip -name axis_ila -vendor xilinx.com -library ip -version 1.3 -module_name ila_ct1_b
set_property -dict [list CONFIG.C_NUM_OF_PROBES {4} CONFIG.C_PROBE0_WIDTH {16} CONFIG.C_PROBE1_WIDTH {90} CONFIG.C_PROBE2_WIDTH {108} CONFIG.C_PROBE3_WIDTH {94} CONFIG.C_DATA_DEPTH {16384}] [get_ips ila_ct1_b]
create_ip_run [get_ips ila_ct1_b]

create_ip -name axis_ila -vendor xilinx.com -library ip -version 1.3 -module_name ila_64_64k
set_property -dict [list CONFIG.C_PROBE0_WIDTH {64} CONFIG.C_DATA_DEPTH {65536}  CONFIG.C_MEMORY_TYPE {1}] [get_ips ila_64_64k]
create_ip_run [get_ips ila_64_64k]

create_ip -name axis_ila -vendor xilinx.com -library ip -version 1.3 -module_name ila_128_16k
set_property -dict [list CONFIG.C_PROBE0_WIDTH {128} CONFIG.C_DATA_DEPTH {16384}  CONFIG.C_MEMORY_TYPE {1}] [get_ips ila_128_16k]
create_ip_run [get_ips ila_128_16k]

create_ip -name clk_wizard -vendor xilinx.com -library ip -version $clk_wizard_ver -module_name clk_mmcm_425
set_property -dict [list \
  CONFIG.CLKOUT_DRIVES {BUFG,BUFG,BUFG,BUFG,BUFG,BUFG,BUFG} \
  CONFIG.CLKOUT_DYN_PS {None,None,None,None,None,None,None} \
  CONFIG.CLKOUT_GROUPING {Auto,Auto,Auto,Auto,Auto,Auto,Auto} \
  CONFIG.CLKOUT_MATCHED_ROUTING {false,false,false,false,false,false,false} \
  CONFIG.CLKOUT_PORT {clk_out1,clk_out2,clk_out3,clk_out4,clk_out5,clk_out6,clk_out7} \
  CONFIG.CLKOUT_REQUESTED_DUTY_CYCLE {50.000,50.000,50.000,50.000,50.000,50.000,50.000} \
  CONFIG.CLKOUT_REQUESTED_OUT_FREQUENCY {425.00,400,100.000,100.000,100.000,100.000,100.000} \
  CONFIG.CLKOUT_REQUESTED_PHASE {0.000,0.000,0.000,0.000,0.000,0.000,0.000} \
  CONFIG.CLKOUT_USED {true,false,false,false,false,false,false} \
  CONFIG.PRIM_SOURCE {Global_buffer} \
] [get_ips clk_mmcm_425]
create_ip_run [get_ips clk_mmcm_425]

create_ip -name clk_wizard -vendor xilinx.com -library ip -version $clk_wizard_ver -module_name clk_mmcm_400
set_property -dict [list \
  CONFIG.CLKOUT_DRIVES {BUFG,BUFG,BUFG,BUFG,BUFG,BUFG,BUFG} \
  CONFIG.CLKOUT_DYN_PS {None,None,None,None,None,None,None} \
  CONFIG.CLKOUT_GROUPING {Auto,Auto,Auto,Auto,Auto,Auto,Auto} \
  CONFIG.CLKOUT_MATCHED_ROUTING {false,false,false,false,false,false,false} \
  CONFIG.CLKOUT_PORT {clk_out1,clk_out2,clk_out3,clk_out4,clk_out5,clk_out6,clk_out7} \
  CONFIG.CLKOUT_REQUESTED_DUTY_CYCLE {50.000,50.000,50.000,50.000,50.000,50.000,50.000} \
  CONFIG.CLKOUT_REQUESTED_OUT_FREQUENCY {400.00,100.000,100.000,100.000,100.000,100.000,100.000} \
  CONFIG.CLKOUT_REQUESTED_PHASE {0.000,0.000,0.000,0.000,0.000,0.000,0.000} \
  CONFIG.CLKOUT_USED {true,false,false,false,false,false,false} \
  CONFIG.PRIM_SOURCE {Global_buffer} \
] [get_ips clk_mmcm_400]
create_ip_run [get_ips clk_mmcm_400]

create_ip -name clk_wizard -vendor xilinx.com -library ip -version $clk_wizard_ver -module_name clk_mmcm_450
set_property -dict [list \
  CONFIG.CLKOUT_DRIVES {BUFG,BUFG,BUFG,BUFG,BUFG,BUFG,BUFG} \
  CONFIG.CLKOUT_DYN_PS {None,None,None,None,None,None,None} \
  CONFIG.CLKOUT_GROUPING {Auto,Auto,Auto,Auto,Auto,Auto,Auto} \
  CONFIG.CLKOUT_MATCHED_ROUTING {false,false,false,false,false,false,false} \
  CONFIG.CLKOUT_PORT {clk_out1,clk_out2,clk_out3,clk_out4,clk_out5,clk_out6,clk_out7} \
  CONFIG.CLKOUT_REQUESTED_DUTY_CYCLE {50.000,50.000,50.000,50.000,50.000,50.000,50.000} \
  CONFIG.CLKOUT_REQUESTED_OUT_FREQUENCY {450.00,100.000,100.000,100.000,100.000,100.000,100.000} \
  CONFIG.CLKOUT_REQUESTED_PHASE {0.000,0.000,0.000,0.000,0.000,0.000,0.000} \
  CONFIG.CLKOUT_USED {true,false,false,false,false,false,false} \
  CONFIG.PRIM_SOURCE {Global_buffer} \
] [get_ips clk_mmcm_450]
create_ip_run [get_ips clk_mmcm_450]

create_ip -name axis_ila -vendor xilinx.com -library ip -version 1.3 -module_name ila_twoby256_4k
set_property -dict [list \
  CONFIG.C_DATA_DEPTH {4096} \
  CONFIG.C_NUM_OF_PROBES {2} \
  CONFIG.C_PROBE0_WIDTH {256} \
  CONFIG.C_PROBE1_WIDTH {256} \
] [get_ips ila_twoby256_4k]
create_ip_run [get_ips ila_twoby256_4k]

create_ip -name clk_wizard -vendor xilinx.com -library ip -version $clk_wizard_ver -module_name clk_system_base
set_property -dict [list \
  CONFIG.CLKOUT_DRIVES {No_buffer,BUFG,BUFG,BUFG,BUFG,BUFG,BUFG} \
  CONFIG.CLKOUT_DYN_PS {None,None,None,None,None,None,None} \
  CONFIG.CLKOUT_GROUPING {Auto,Auto,Auto,Auto,Auto,Auto,Auto} \
  CONFIG.CLKOUT_MATCHED_ROUTING {false,false,false,false,false,false,false} \
  CONFIG.CLKOUT_PORT {clk_out_600,clk_out2,clk_out3,clk_out4,clk_out5,clk_out6,clk_out7} \
  CONFIG.CLKOUT_REQUESTED_DUTY_CYCLE {50.000,50.000,50.000,50.000,50.000,50.000,50.000} \
  CONFIG.CLKOUT_REQUESTED_OUT_FREQUENCY {600.000,100.000,100.000,100.000,100.000,100.000,100.000} \
  CONFIG.CLKOUT_REQUESTED_PHASE {0.000,0.000,0.000,0.000,0.000,0.000,0.000} \
  CONFIG.CLKOUT_USED {true,false,false,false,false,false,false} \
  CONFIG.PRIMARY_PORT {clk_in_100} \
  CONFIG.PRIM_SOURCE {Global_buffer} \
] [get_ips clk_system_base]
create_ip_run [get_ips clk_system_base]
