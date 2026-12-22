----------------------------------------------------------------------------------
-- Company: CSIRO
-- Engineer: David Humphrey (dave.humphrey@csiro.au) & Norbert Abel
-- 
-- Create Date: 13.03.2020 09:47:34
-- Module Name: ct_atomic_pst_in - Behavioral
-- Description: 
--  First stage corner turn (between LFAA ingest and the filterbanks) 
--  The corner turn takes data for all channels for some number of stations, buffers the data, 
--  and outputs data in bursts for each channel. Burst length is programmable via MACE.
-- 
-- INPUT DATA [x1]:
-- for time = ... (forever)
--    for coarse_group = 1:384/8-1  (order of the coarse groups may vary)
--       for coarse = 1:8
--          for time = 1:2:2048
--             [[ts0, pol0], [ts0, pol1], [ts1, pol0], [ts1, pol1]]
--
-- OUTPUT DATA:
-- Output <BURST LENGTH> and <PRELOAD LENGTH> is configurable via MACE.
-- for coarse = <order defined by a table, programmed via MACE>
--    for time = 1:(<BURST LENGTH> + <PRELOAD LENGTH>)x4096
--       if station_group == 1: [station0, pol0], [station0, pol1]
--
----------------------------------------------------------------------------------
-- Structure
-- ---------
-- This is the top level of the corner turn; it contains :
--  + Timing controls; i.e. when to start reading data out of the buffer.
--  + Registers
--  + Logic to write data to the HBM.
--  + corner turn readout.
--
-----------------------------------------------------------------------------------
-- For the U55c version (C_TARGET_DEVICE = "U55") :
--  The corner turn supports up to 1024 virtual channels. It is agnostic about what the virtual channels represent, e.g.
--    - 512 stations * 2 coarse channels
--    - 8 stations * 128 coarse channels
--
--  The corner turn uses 3 buffers of 1 Gbyte each.
--  
--  Within a 1 Gbyte buffer: 
--   * 1 GByte/1024 channels = 1 Mbyte per channel
--     - Each SPS packet is 8192 bytes, so 1 Mbyte = 128 LFAA packets
--     - Each SPS packet is 2.21184ms, so 128 LFAA packets = 283.115 ms
--   * Address of a packet within the buffer = (virtual_channel) * 1 Mbyte + packet_count
--     - i.e. byte address within a buffer has 
--          - bits 12:0 = byte within an LFAA packet (LFAA packets are 8192 bytes)
--          - bits 19:13 = packet count within the buffer (up to 128 LFAA packets per buffer)
--          - bits 29:20 = virtual channel
--     - New data ordering to reduce read-write clashes in 512 MByte HBM banks
--          - bits 12:0 = byte within an LFAA packet (LFAA packets are 8192 bytes)
--          - bits 22:13 = Virtual Channel
--          - bits 29:23 = packet count within the buffer (up to 128 LFAA packets per buffer)
--   * The total number of LFAA packets per buffer is configurable via a generic, up to a maximum of 128.
--   
--  A shadow memory keeps track of which LFAA packets have been written to the memory.
--  (1 Gbyte)/(8192 bytes) = 2^30/2^13 = 2^17 = 131072 blocks.
--  1 ultraRAM = 32 kbytes = 262144 bits. So 2 ultraRAMs are used as the shadow memory.
--  
-- -----------------------------------------------------------------------------------
-- For the v80 version (C_TARGET_DEVICE = "V80") :
--  The corner turn supports up to 3072 virtual channels. It is agnostic about what the virtual channels represent, e.g.
--    - 512 stations * 6 coarse channels
--    - 24 stations * 128 coarse channels
--
--  The corner turn uses 3 buffers of 3 Gbyte each.
--  
--  Within a 3 Gbyte buffer (byte address 0x0_0000_0000, 0x0_C000_0000, 0x1_8000_0000): 
--   * 3 GByte/3072 channels = 1 Mbyte per channel
--     - Each SPS packet is 8192 bytes, so 1 Mbyte = 128 LFAA packets
--     - Each SPS packet is 2.21184ms, so 128 LFAA packets = 283.115 ms
--   * Each SPS packet is split into 2 halves, with each 64 bytes split into 2 blocks of 32 bytes.
--   * Byte address of the first half of each packet within the buffer :
--     - For 1st 32 of 64 bytes packet half = 4096 * ((virtual_channel) * (512 Kbyte) + packet_count)
--     - For 2nd 32 of 64 bytes packet half = 1.5 Gbyte + 4096 * ((virtual_channel) * (512 Kbyte) + packet_count)
--     - i.e. :
--          - bits 11:0 = byte within half an SPS packet (0 to 4095)
--          - bits 18:12 = packet count within the buffer (0 to 127; up to 128 SPS packets per buffer)
--          - bits 31:19 = 13 bits : 1st 32/64 bytes = Virtual channel, 0 to 3071 = x0 to x0BFF
--                                 : 2nd 32/64 bytes = Virtual channel + 3072, 3072 to 6143 = 0x0C00 to x17FF
--   * The total number of LFAA packets per buffer is configurable via a generic, up to a maximum of 128.
--   
--  A shadow memory keeps track of which LFAA packets have been written to the memory.
--  (9 Gbyte)/(8192 bytes) = 9*2^30/2^13 = 9*2^17 = 1179648 blocks.
--  1 ultraRAM = 32 kbytes = 262144 bits. 1179648/262144 = 4.5. So 5 ultraRAMs are used as the shadow memory.
----------------------------------------------------------------------------------
-- Sequencing
--  On reset, the fsm uses the packet count for the first packet received (on "i_packetCount")
--  to determine which packets to expect. Thereafter, it follows the fastest advancing
--  packet count, providing it doesn't skip ahead multiple frames.
--  
--
----------------------------------------------------------------------------------
-- Default Numbers:
--  LFAA time samples = 1080 ns
--  LFAA bandwidth/coarse channel = 1/1080ns = 925.925 KHz
--  LFAA input blocks = 2048 time samples = 2.21184 ms
--  
-- Correlator filterbank output:
--   Output is in 4096 sample blocks. 
--
--   For g_LFAA_BLOCKS_PER_FRAME = 32 LFAA blocks:    <-- This case requires a higher clock rate due to the higher filterbank preload overhead.
--     32 LFAA blocks = 32 * 2.2ms = 70.4 ms
--     32 LFAA blocks = 16 output blocks
--     Preload samples = 4096 * 11 = 11 output blocks
--     4096 sample output blocks per second = (1024 channels) * (16+11) / 70.77888 ms  = 390625 (4096 sample blocks/second)
--     Used clock cycles on the output bus (4 dual-pol channels per cycle) = (390625/4) * 4096 = 400,000,000 (used clock cycles per second)
--
--   For g_LFAA_BLOCKS_PER_FRAME = 128 LFAA blocks:
--     128 LFAA blocks = 128 * 2.2ms = 283.115520 ms
--     128 LFAA blocks = 64 output blocks
--     Preload samples = 4096 * 11 = 11 output blocks
--     4096 sample output blocks per second = (1024 channels) * (64+11) / 283.11552 ms  = 271270 (4096 sample blocks/second)
--     Used clock cycles on the output bus (4 dual-pol channels per cycle) = (271270/4) * 4096 = 277,777,777 (used clock cycles per second)   
--
--
--   So for correlator filterbanks running at 300 MHz
--     - Packets/second = 271270  (note 4096 time samples/packet)
--     - Clocks/second = 300,000,000
--     - Clocks/packet = 4423  (maximum allowed)
--
----------------------------------------------------------------------------------
-- Delays
--   Delays are specified by polynomial coefficients:
--
--  163840 Bytes (=160kBytes) total, first 80 kBytes are the first buffer, second 80 kBytes are the second buffer
--  Within that memory :
--    words 0 to 9 : Config for virtual channel 0, buffer 0 (see below for specification of contents)
--    words 10 to 19 : Config for virtual channel 1, buffer 0
--    ...
--    words 10230 to 10239 : Config for virtual channel 1023, first buffer
--    words 10240 to 20479 : Config for all 1024 virtual channels, second buffer
--  See comments in the "poly_eval.vhd" module for the definition of the 80 bytes for each virtual channel and buffer.
--
--
----------------------------------------------------------------------------------

library IEEE, ct_lib, common_lib, xpm, correlator_lib;
library DSP_top_lib, axi4_lib, noc_lib, signal_processing_common;

use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use DSP_top_lib.DSP_top_pkg.all;
use ct_lib.corr_ct1_reg_pkg.ALL;
use common_lib.common_pkg.ALL;
use xpm.vcomponents.all;
use signal_processing_common.target_fpga_pkg.ALL;
use axi4_lib.axi4_lite_pkg.ALL;
use axi4_lib.axi4_full_pkg.all;

entity corr_ct1_top is
    generic (
        g_GENERATE_ILA        : BOOLEAN := FALSE;
        -- Debug ILAs (V80 only). ILA A (input side) and ILA B (valid memory, HBM, output) are 16384 deep, see corr_ct1_debug_ila.vhd
        -- The IP (ila_ct1_a, ila_ct1_b) are created in designs/correlator_v80/src_v80/ip/correlator.tcl
        g_CT1_DEBUG_ILA       : BOOLEAN := FALSE;
        g_INCLUDE_SPS_MONITOR : boolean := TRUE; -- if true, removes the HBM ILA (to avoid using an extra HBM interface)
        -- The v80 version :
        --  - Has 2 HBM interfaces
        --  - Each SPEAD packet is split across the two interfaces
        --  - Total of 9GBytes of space for the corner turn 1 memory (3 x 3GByte buffers, where each 3Gbyte buffer is sufficient for 283 ms of 3072 virtual channels)
        --  - Sends data for 12 filterbanks simulataneously
        -- The non-v80 version :
        --  - Has a single HBM interface
        --  - 3 x 1Gbyte buffers
        --  - Sends data for 4 virtual channel simultaneously
        g_V80_SIMULATION : boolean := FALSE  -- if true, don't instantiate the ARGs NOC component, use the addr/data inputs instead
    );
    port (
        -- shared memory interface clock (300 MHz)
        i_shared_clk     : in std_logic;
        i_shared_clkx2   : in std_logic;
        i_shared_rst     : in std_logic;
        -- Registers (uses the shared memory clock)
        i_saxi_mosi       : in  t_axi4_lite_mosi; -- MACE IN
        o_saxi_miso       : out t_axi4_lite_miso; -- MACE OUT
        i_poly_full_axi_mosi : in  t_axi4_full_mosi; -- => mc_full_mosi(c_corr_ct1_full_index),
        o_poly_full_axi_miso : out t_axi4_full_miso; -- => mc_full_miso(c_corr_ct1_full_index),
        -- other config (comes from LFAA ingest module).
        -- This should be valid before coming out of reset.
        i_totalChannelsTable0 : in std_logic_vector(11 downto 0); -- total virtual channels in table 0
        i_totalChannelsTable1 : in std_logic_vector(11 downto 0); -- total virtual channels in table 1
        i_rst               : in std_logic;   -- While in reset, process nothing.
        o_rst               : out std_logic;  -- Reset is now driven from the LFAA ingest module.
        --o_validMemRstActive : out std_logic;  -- reset is in progress, don't send data; Only used in the testbench. Reset takes about 20us.
        -- Headers for each valid packet received by the LFAA ingest.
        -- LFAA packets are about 8300 bytes long, so at 100Gbps each LFAA packet is about 660 ns long. This is about 200 of the interface clocks (@300MHz)
        -- These signals use i_shared_clk
        i_virtualChannel : in std_logic_vector(15 downto 0); -- Single number which incorporates both the channel and station; this module supports values in the range 0 to 1023, or 0 to 3071 if v80 is selected by the generic.
        i_packetCount    : in std_logic_vector(47 downto 0);
        i_valid          : in std_logic;
        -- select the table to use in LFAA Ingest. Changes to the configuration tables to be used (in ingest, ct1, and ct2) are sequenced from within corner turn 1
        o_vct_table_select : out std_logic;
        -- Notify the packetiser that a table swap is in progress
        -- This will go high for a while, but will go low prior to the first notification to the packetiser of 
        -- data to be sent using the new tables. 
        -- o_packetiser_table_select is the new table that will soon be selected. 
        -- The packetiser should hold its switch active bit high from when it sees a rising edge on 
        -- o_table_swap_in_progress through to when it gets notification of a packet to be sent using o_packetiser_table_select 
        o_table_swap_in_progress  : out std_logic;
        o_packetiser_table_select : out std_logic;
        o_table_add_remove        : out std_logic;
        ------------------------------------------------------------------------------------
        -- Data output, to go to the filterbanks.
        -- Data bus output to the Filterbanks
        -- 24 Outputs, each complex data, 16 bit real, 16 bit imaginary.
        o_sof     : out std_logic;   -- Start of frame, occurs for every new set of channels.
        o_sofFull : out std_logic; -- Start of a full frame, i.e. 128 LFAA packets worth for all virtual channels.
        o_data    : out t_slv_32_arr(23 downto 0);  -- each 32-bit value has real in bits 15:0, imaginary in bits 31:16 
        o_meta_delays         : out t_CT1_META_delays_arr(11 downto 0); -- defined in DSP_top_pkg.vhd; fields are : HDeltaP(31:0), VDeltaP(31:0), HOffsetP(31:0), VOffsetP(31:0), bad_poly, poly_exists (std_logic)
        o_meta_RFIThresholds  : out t_slv_32_arr(11 downto 0);
        o_meta_integration    : out std_logic_vector(31 downto 0);
        o_meta_ctFrame        : out std_logic_vector(1 downto 0);
        o_meta_virtualChannel : out std_logic_vector(11 downto 0); -- first virtual channel output, remaining 3 (U55c) or 11 (V80) are o_meta_VC+1, +2, etc.
        o_meta_valid          : out std_logic_vector(11 downto 0); -- Total number of virtual channels need not be a multiple of 12, so individual valid signals here.
        o_lastChannel : out std_logic; -- aligns with meta data, indicates this is the last group of channels to be processed in this frame.
        o_scaling     : out std_logic_vector(4 downto 0);  -- scale factor applied in the filterbanks
        -- o_demap_table_select will change just prior to the start of reading out of a new integration frame.
        -- So it should be registered on the first output of a new integration frame in corner turn 2.
        o_demap_table_select : out std_logic;
        o_valid : out std_logic;
        -------------------------------------------------------------
        i_axi_dbg  : in std_logic_vector(127 downto 0); -- 128 bits
        i_axi_dbg_valid : in std_logic;
        -------------------------------------------------------------
        -- AXI bus to the shared memory. 
        -- This has the aw, b, ar and r buses (the w bus is on the output of the LFAA decode module)
        -- w bus - write data
        o_m01_axi_aw : out t_axi4_full_addr; -- write address bus : out t_axi4_full_addr (.valid, .addr(39:0), .len(7:0))
        i_m01_axi_awready : in std_logic;
        -- b bus - write response
        i_m01_axi_b  : in t_axi4_full_b;   -- (.valid, .resp); resp of "00" or "01" means ok, "10" or "11" means the write failed.
        -- ar bus - read address
        o_m01_axi_ar      : out t_axi4_full_addr; -- read address bus : out t_axi4_full_addr (.valid, .addr(39:0), .len(7:0))
        i_m01_axi_arready : in std_logic;
        -- r bus - read data
        i_m01_axi_r       : in  t_axi4_full_data;
        o_m01_axi_rready  : out std_logic;
        i_m01_axi_rst_dbg : in std_logic_vector(31 downto 0); -- in (31:0)
        -------------------------------------------------------------
        -- Second HBM bus, used for the second half of each 64-byte word in the v80 version.
        -- Unused for the u55c version 
        o_m02_axi_aw : out t_axi4_full_addr; -- write address bus : out t_axi4_full_addr (.valid, .addr(39:0), .len(7:0))
        i_m02_axi_awready : in std_logic;
        -- b bus - write response
        i_m02_axi_b  : in t_axi4_full_b;   -- (.valid, .resp); resp of "00" or "01" means ok, "10" or "11" means the write failed.
        -- ar bus - read address
        o_m02_axi_ar      : out t_axi4_full_addr; -- read address bus : out t_axi4_full_addr (.valid, .addr(39:0), .len(7:0))
        i_m02_axi_arready : in std_logic;
        -- r bus - read data
        i_m02_axi_r       : in  t_axi4_full_data;
        o_m02_axi_rready  : out std_logic;
        i_m02_axi_rst_dbg : in std_logic_vector(31 downto 0); -- in (31:0)
        -------------------------------------------------------------
        -- debug data dump to HBM
        o_m06_axi_aw      : out t_axi4_full_addr; -- write address bus : out t_axi4_full_addr (.valid, .addr(39:0), .len(7:0))
        i_m06_axi_awready : in std_logic;
        -- b bus - write response
        o_m06_axi_w       : out t_axi4_full_data; -- (.valid, .data , .last, .resp(1:0))
        i_m06_axi_wready  : in std_logic;
        i_m06_axi_b       : in t_axi4_full_b;  -- (.valid, .resp); resp of "00" or "01" means ok, "10" or "11" means the write failed.
        -- ar bus - read address
        o_m06_axi_ar      : out t_axi4_full_addr; -- (.valid, .addr(39:0), .len(7:0))
        i_m06_axi_arready : in std_logic;
        -- r bus - read data
        i_m06_axi_r       : in t_axi4_full_data; -- (.valid, .data(511:0), .last, .resp(1:0));
        o_m06_axi_rready  : out std_logic;
        --
        i_m06_axi_rst_dbg : in std_logic_vector(31 downto 0); -- in (31:0)
        -------------------------------------------------------------------
        -- addr/data ARGS interface used for simulation to avoid the NOC component
        i_noc_wren_tb : in std_logic;
        i_noc_rden_tb : in std_logic;
        i_noc_wr_adr_tb : in std_logic_vector(17 downto 0);
        i_noc_wr_dat_tb : in std_logic_vector(31 downto 0);
        i_noc_rd_adr_tb : in std_logic_vector(17 downto 0);
        o_noc_rd_dat_tb : out std_logic_vector(31 downto 0)
    );
    
    -- prevent optimisation across module boundaries.
    attribute keep_hierarchy : string;
    attribute keep_hierarchy of corr_ct1_top : entity is "yes";    
    
end corr_ct1_top;

architecture Behavioral of corr_ct1_top is
    
    -- register interface
    signal config_rw : t_config_rw;
    signal config_ro : t_config_ro;
    
    signal validMemWriteAddr : std_logic_vector(20 downto 0);
    signal validMemWrEn : std_logic;
    signal validMemReadAddr : std_logic_vector(20 downto 0);
    signal validMemReadData : std_logic;
    signal validMemRdEn : std_logic;  -- debug, high in the same clock as validMemReadAddr when it is a real read (V80 only)
    signal validMem_dbg : std_logic_vector(7 downto 0); -- debug (V80 only)
    signal lastChannel_int : std_logic;
    signal input_fsm_busy_dbg, aw_valid_dbg, aw2_valid_dbg : std_logic;
    signal aw_addr_dbg : std_logic_vector(39 downto 0);
    signal meta_ctFrame_int : std_logic_vector(1 downto 0);
    signal meta_integration_int : std_logic_vector(31 downto 0);
    
    signal output_count_in  : t_config_correlator_output_count_ram_in;
    signal output_count_out : t_config_correlator_output_count_ram_out;
    
    type input_fsm_type is (idle, start_divider, wait_divider, check_range_calc,
        check_range, dump_pre_latch_on, packet_early_or_late, check_awfifo_space, 
        generate_aw, check_advance_buffer, start_readout_calc0, start_readout_calc1, 
        start_readout_calc2, start_readout);
    signal input_fsm : input_fsm_type;
    
    signal AWFIFO_dout, AWFIFO2_dout : std_logic_vector(35 downto 0);
    signal AWFIFO_empty, AWFIFO2_empty : std_logic;
    signal AWFIFO_full, AWFIFO2_full : std_logic;
    signal AWFIFO_RdDataCount, AWFIFO2_RdDataCount : std_logic_vector(9 downto 0);
    signal AWFIFO_WrDataCount, AWFIFO2_WrDataCount : std_logic_vector(9 downto 0);
    signal AWFIFO_din, AWFIFO2_din : std_logic_vector(35 downto 0);
    signal AWFIFO_rst : std_logic;
    signal AWFIFO_wrEn : std_logic;
    signal awStop : std_logic := '0';
    signal awCount : std_logic_vector(3 downto 0) := "0000";
    signal sps_addr : std_logic_vector(35 downto 0) := (others => '0');
    
    signal validMemSetWrAddr : std_logic_vector(20 downto 0);
    signal validMemSetWrEn : std_logic;
    signal duplicate : std_logic;
    signal dataMissing : std_logic;
    signal missing_count, duplicate_count, early_or_late_count : std_logic_vector(31 downto 0) := (others => '0');
    signal NChannels : std_logic_vector(11 downto 0) := x"400";
    signal clocksPerPacket : std_logic_vector(15 downto 0);
    signal running : std_logic := '0';
    signal chan0, chan1, chan2, chan3 : std_logic_vector(9 downto 0);
    signal ok0, ok1, ok2, ok3 : std_logic := '0';
    signal validOut : std_logic;

    attribute max_fanout : integer;
    attribute max_fanout of validOut : signal is 250;

    signal validOutDel : std_logic;
    signal outputCountAddr : std_logic_vector(9 downto 0);
    signal outputCountWrData : std_logic_vector(31 downto 0);
    signal outputCountRdDat : std_logic_vector(31 downto 0);
    signal outputCountWrEn : std_logic;
    type validBlocks_fsm_type is (idle, clear_all_start, clear_all_run, readChan0, readChan0Wait0, readChan0Wait1, 
        readChan0Wait2, writeChan0, readChan1, readChan1Wait0, readChan1Wait1, readChan1Wait2, writeChan1, 
        readChan2, readChan2Wait0, readChan2Wait1, readChan2Wait2, writeChan2,
        readChan3, readChan3Wait0, readChan3Wait1, readChan3Wait2, writeChan3);
    signal validBlocks_fsm : validBlocks_fsm_type := idle;
    signal meta01, meta23, meta45, meta67 : t_CT1_META_out;
    signal data0, data1, data2, data3, data4, data5, data6, data7 : t_slv_16_arr(1 downto 0);
    signal data8, data9, data10, data11, data12, data13, data14, data15 : t_slv_16_arr(1 downto 0);
    signal data16, data17, data18, data19, data20, data21, data22, data23 : t_slv_16_arr(1 downto 0);
    signal FBClk_rst : std_logic;
    signal validMemRstActive : std_logic;
    signal AWFIFO_rst_del2, AWFIFO_rst_del1 : std_logic;
    
    component ila_beamData
    port (
        clk : in std_logic;
        probe0 : in std_logic_vector(119 downto 0)); 
    end component;
    
    signal valid_del1 : std_logic;
    signal input_packets : std_logic_vector(31 downto 0) := x"00000000";
    
    signal div_remainder : std_logic_vector(1 downto 0);    
    signal div_quotient, ct_integration : std_logic_vector(41 downto 0);
    signal div_valid, do_division : std_logic;
    signal ct_frame_count : std_logic_vector(40 downto 0);
    signal data_rst : std_logic;
    signal status : std_logic_vector(31 downto 0);
    signal pre_latch_on_count : std_logic_vector(31 downto 0);
    signal wr_integration, rd_integration, next_buffer_integration, previous_buffer_integration : std_logic_vector(31 downto 0);
    signal input_fsm_dbg : std_logic_vector(4 downto 0);
    signal current_wr_buffer, current_rd_buffer : std_logic_vector(1 downto 0);
    signal waiting_to_latch_on, first_readout : std_logic;
    signal packet_count_in_buffer : std_logic_vector(6 downto 0);
    signal ct_buffer, next_wr_buffer, previous_wr_buffer : std_logic_vector(1 downto 0);
    signal ct_eq_current, ct_eq_next, ct_eq_previous : std_logic;
    signal framecount_start : std_logic_vector(6 downto 0);
    signal aw_overflow : std_logic;
    signal awfifo_hwm : std_logic_vector(9 downto 0);
    signal trigger_readout : std_logic;
    signal drop_packet : std_logic := '0';
    signal readoverflow, readOverflow_set : std_logic := '0';
    signal buffers_sent_count : std_logic_vector(31 downto 0);
    signal poly_addr : std_logic_vector(15 downto 0); 
    signal poly_rddata : std_logic_vector(63 downto 0);
    
    signal poly_dbg_wrEn, poly_wr_occurred : std_logic;
    signal poly_dbg_wrAddr, poly_wr_addr : std_logic_vector(14 downto 0);
    signal dbg_vec_final : std_logic_vector(255 downto 0);
    signal dbg_vec_valid : std_logic;
    signal dbg_vec : std_logic_vector(255 downto 0);
    signal hbm_ila_addr : std_logic_vector(31 downto 0);
    signal m06_axi_aw : t_axi4_full_addr;
    signal m06_axi_w : t_axi4_full_data;
    signal sof_int,  sofFull_int : std_logic;
    signal m01_axi_rready, m02_axi_rready : std_logic;
    
    component ila_120_16k
    port (
        clk : in std_logic;
        probe0 : in std_logic_vector(119 downto 0)); 
    end component;
    
    signal m01_axi_ar, m02_axi_ar :  t_axi4_full_addr;
    signal dbg_input_fsm_dbg : std_logic_vector(4 downto 0);
    signal dbg_running : std_logic;
    signal dbg_wr_buffer : std_logic_vector(1 downto 0);
    signal dbg_first_readout : std_logic;
    signal dbg_waiting_to_latch_on : std_logic;
    signal dbg_readOverflow_set : std_logic;
    signal dbg_readoverflow : std_logic;
    signal dbg_chan0 : std_logic_vector(9 downto 0);
    signal dbg_integration : std_logic_vector(31 downto 0);
    signal dbg_ctFrame : std_logic_vector(1 downto 0);
    signal dbg_o_valid : std_logic;
    signal dbg_sof_int : std_logic;
    signal dbg_sofFull_int : std_logic;
    signal time_since_sofFull : std_logic_vector(31 downto 0);
    signal dbg_hbm_aw_valid : std_logic;
    signal dbg_hbm_aw_ready : std_logic;
    signal dbg_hbm_r_ready : std_logic;
    signal dbg_hbm_ar_addr : std_logic_vector(31 downto 0);
    signal dbg_hbm_ar_valid : std_logic;
    signal dbg_hbm_ar_ready : std_logic;
    signal dbg_hbm_r_valid : std_logic;
    
    signal dbg_rd_tracker_bad : std_logic; --  <= i_hbm_rst_dbg(1)(0);
    signal dbg_wr_tracker_bad : std_logic; -- <= i_hbm_rst_dbg(1)(1);
    signal dbg_wr_tracker : std_logic_vector(11 downto 0);
    signal dbg_hbm_reset_fsm : std_logic_vector(3 downto 0);
    signal dbg_hbm_reset : std_logic;

    signal uptime : std_logic_vector(39 downto 0);
    signal time_since_sof, time_since_data_rst, time_since_ivalid, time_since_hbm_rst : std_logic_vector(31 downto 0);
    signal dbg_vec2 : std_logic_vector(255 downto 0);
    signal dbg_vec2_valid : std_logic;
    signal vct_table_in_use, ct2_tables_in_use : std_logic;
    signal readoutData : t_slv_32_arr(11 downto 0);
    signal validOut_final : std_logic;
    signal m01_axi_rst_dbg : std_logic_vector(31 downto 0);
    signal clks_between_readouts, recent_clks_between_readouts, min_clks_between_readouts : std_logic_vector(31 downto 0) := (others => '1');
    
    signal RFI_rd_addr : std_logic_vector(11 downto 0);
    signal RFI_rd_data : std_logic_vector(31 downto 0);

    signal last_wr_in_SPS_packet : std_logic;
    constant c_1p5GBYTE : std_logic_vector(35 downto 0) := x"060000000";
    constant c_3GBYTE   : std_logic_vector(35 downto 0) := x"0C0000000";
    constant c_6GBYTE   : std_logic_vector(35 downto 0) := x"180000000";
    -- Address to write to when we want to discard a packet.
    -- Discards go to time sample 65 in the next corner turn frame, since this guarantees they will be overwritten with legitimate data in the future (should it exist).
    constant c_DEV_NULL_V80 : std_logic_vector(35 downto 0) := x"000041000";
    signal m02_axi_rst_dbg : std_logic_vector(31 downto 0);
    signal dbgCheckData : t_slv_32_arr(11 downto 0);
    signal dbgBadData : t_slv_32_arr(11 downto 0);
    ----------------------------------------------------------------------
    -- ARGs mappings.
    signal args_reg_wren            : STD_LOGIC;
    signal args_rd_data             : STD_LOGIC_VECTOR(31 downto 0);

    signal args_poly_wren           : STD_LOGIC;
    signal args_poly_rd_data        : STD_LOGIC_VECTOR(31 downto 0);
    
    signal noc_wren                 : STD_LOGIC;
    signal noc_rden                 : STD_LOGIC;
    signal noc_wr_adr               : STD_LOGIC_VECTOR(17 DOWNTO 0);
    signal noc_wr_dat               : STD_LOGIC_VECTOR(31 DOWNTO 0);
    signal noc_rd_adr               : STD_LOGIC_VECTOR(17 DOWNTO 0);
    signal noc_rd_dat               : STD_LOGIC_VECTOR(31 DOWNTO 0);
    signal noc_rd_dat_mux           : STD_LOGIC_VECTOR(31 DOWNTO 0);
    signal bram_addr_d1             : STD_LOGIC_VECTOR(17 DOWNTO 0);
    signal bram_addr_d2             : STD_LOGIC_VECTOR(17 DOWNTO 0);

    signal awfifo_addr_4k : std_logic_vector(20 downto 0);
    signal status2 : std_logic_vector(31 downto 0);
    signal ar_fsm_dbg : std_logic_vector(4 downto 0);
    signal poly_dbg0, poly_dbg1 : std_logic_vector(31 downto 0);
    
    signal meta_delays_v80_int : t_CT1_META_delays_arr(11 downto 0);
    -- U55 equivalent of meta_delays_v80_int; needed because the output port o_meta_delays cannot be read back.
    signal meta_delays_u55_int : t_CT1_META_delays_arr(3 downto 0);
    signal meta_virtualChannel_int : std_logic_Vector(11 downto 0);
    signal validOut_del1 : std_logic := '0';
    signal sof_hold, sof_int_del1 : std_logic := '0';
    
    signal total_channels_in_frame, total_poly_exists, total_bad_poly : std_logic_vector(15 downto 0) := (others => '0');
    signal poly_count : std_logic_vector(3 downto 0) := "0000";
    signal poly_exists, bad_poly : std_logic_vector(11 downto 0) := x"000";
    signal missing_history : std_logic_vector(31 downto 0);
    signal dataMissingVC : std_logic_vector(3 downto 0);  -- which of the 12 VCs being processed was missing
    signal dataMissingPacket : std_logic_vector(7 downto 0);
    signal set_hwm, clear_hwm : std_logic_vector(5 downto 0);
    
begin
    
    ------------------------------------------------------------------------------------
    -- CONFIG (TO/FROM MACE)
    ------------------------------------------------------------------------------------
    -- ARGS U55
    gen_u55_args : IF (C_TARGET_DEVICE = "U55") GENERATE
        E_TOP_CONFIG : entity ct_lib.corr_ct1_reg
        port map (
            MM_CLK  => i_shared_clk, -- in std_logic;
            MM_RST  => i_shared_rst, -- in std_logic;
    
            SLA_IN  => i_saxi_mosi,  -- IN    t_axi4_lite_mosi;
            SLA_OUT => o_saxi_miso,  -- OUT   t_axi4_lite_miso;
    
            CONFIG_FIELDS_RW   => config_rw, -- OUT t_config_rw;
            CONFIG_FIELDS_RO   => config_ro, -- IN  t_config_ro;
            
            CONFIG_CORRELATOR_OUTPUT_COUNT_IN => output_count_in,   -- IN  t_config_psspst_output_count_ram_in;
            CONFIG_CORRELATOR_OUTPUT_COUNT_OUT => output_count_out  -- OUT t_config_psspst_output_count_ram_out
        );
    END GENERATE;
    
    
    -- ARGS Gaskets for V80
    gen_v80_args : IF (C_TARGET_DEVICE = "V80") GENERATE
    
        v80_nosim_geni : if (not g_V80_SIMULATION) generate
            i_ct1_noc : entity noc_lib.args_noc
            generic map (
                G_DEBUG => FALSE
            )
            port map ( 
                i_clk       => i_shared_clk,
                i_rst       => i_shared_rst,
            
                noc_wren    => noc_wren,
                noc_rden    => noc_rden,
                noc_wr_adr  => noc_wr_adr,
                noc_wr_dat  => noc_wr_dat,
                noc_rd_adr  => noc_rd_adr,
                noc_rd_dat  => noc_rd_dat_mux
            );
            o_noc_rd_dat_tb <= (others => '0');
        end generate;
        v80_simgeni : if (g_V80_SIMULATION) generate
            noc_wren <= i_noc_wren_tb;
            noc_rden <= i_noc_rden_tb;
            noc_wr_adr <= i_noc_wr_adr_tb;
            noc_wr_dat <= i_noc_wr_dat_tb;
            noc_rd_adr <= i_noc_rd_adr_tb;
            o_noc_rd_dat_tb <= noc_rd_dat_mux;
        end generate;
    
        E_TOP_CONFIG : entity ct_lib.corr_ct1_versal
        port map (
            MM_CLK              => i_shared_clk,
            MM_RST              => i_shared_rst, 
    
            noc_wren           => args_reg_wren,
            noc_rden           => noc_rden,
            noc_wr_adr         => noc_wr_adr,
            noc_wr_dat         => noc_wr_dat,
            noc_rd_adr         => noc_rd_adr,
            noc_rd_dat         => args_rd_data,
    
            CONFIG_FIELDS_RW   => config_rw, -- OUT t_config_rw;
            CONFIG_FIELDS_RO   => config_ro, -- IN  t_config_ro;
            
            CONFIG_CORRELATOR_OUTPUT_COUNT_IN => output_count_in,   -- IN  t_config_psspst_output_count_ram_in;
            CONFIG_CORRELATOR_OUTPUT_COUNT_OUT => output_count_out  -- OUT t_config_psspst_output_count_ram_out
        );
        
        -- For the V80, 128KWords (word = 4 bytes) in the poly memory
        -- then registers in the next 128 kWords
        args_reg_wren   <= noc_wren when noc_wr_adr(17) = '1' else '0';
        args_poly_wren  <= noc_wren when noc_wr_adr(17) = '0' else '0';
        
        noc_rd_dat_mux <= 
            args_rd_data  when bram_addr_d2(17) = '1' else  -- 128kword = 512KByte boundary between sub-peripherals
            args_poly_rd_data;
    
        bram_return_data_proc : process(i_shared_clk)
        begin
            if rising_edge(i_shared_clk) then
                bram_addr_d1    <= noc_wr_adr;
                bram_addr_d2    <= bram_addr_d1;
            end if;
        end process;
                            
    END GENERATE;
    
    -----------------------------------------------------------------------
    -- Full AXI interface - write to the ultraRAM 
    -- Full axi to bram
    
    gen_u55_memory : IF (C_TARGET_DEVICE = "U55") GENERATE
        poly_axi_bram_inst : entity ct_lib.poly_axi_bram_wrapper
        port map ( 
            i_clk  => i_shared_clk,
            i_rst  => i_shared_rst,
            -------------------------------------------------------
            -------------------------------------------------------
            -- Block ram interface for access by the rest of the module
            -- Memory is 18432 x 8 byte words
            -- read latency 3 clocks
            i_bram_addr    => poly_addr(14 downto 0),   -- in (14:0); 
            o_bram_rddata  => poly_rddata, -- out (63:0);
            -- 1024 x 4-byte words for the RFI threshold
            i_RFI_bram_addr   => RFI_rd_addr(9 downto 0), -- in  std_logic_vector(9 downto 0);
            o_RFI_bram_rddata => RFI_rd_data, -- out std_logic_vector(31 downto 0);
            ------------------------------------------------------
            noc_wren            => args_poly_wren,
            noc_wr_adr          => noc_wr_adr,
            noc_wr_dat          => noc_wr_dat,
            noc_rd_dat          => args_poly_rd_data,
            ------------------------------------------------------
            -- ARGs axi interface
            i_vd_full_axi_mosi => i_poly_full_axi_mosi, -- in  t_axi4_full_mosi
            o_vd_full_axi_miso => o_poly_full_axi_miso, -- out t_axi4_full_miso
            --
            o_dbg_wrEn   => poly_dbg_wrEn,  -- out std_logic;
            o_dbg_wrAddr => poly_dbg_wrAddr -- out std_logic_vector(14 downto 0)
        );
	end generate;
	
	gen_v80_memory : IF (C_TARGET_DEVICE = "V80") GENERATE
        poly_axi_bram_v80_inst : entity ct_lib.poly_axi_bram_wrapper_v80
        port map (
            i_clk  => i_shared_clk,
            i_rst  => i_shared_rst,
            -------------------------------------------------------
            -------------------------------------------------------
            -- Block ram interface for access by the rest of the module
            -- Memory is 18432 x 8 byte words
            -- read latency 3 clocks
            i_bram_addr    => poly_addr,   -- in (15:0);  16 bit address of 8-byte words (= 19 bit byte address)
            o_bram_rddata  => poly_rddata, -- out (63:0);
            -- 1024 x 4-byte words for the RFI threshold
            i_RFI_bram_addr   => RFI_rd_addr, -- in  (11:0);
            o_RFI_bram_rddata => RFI_rd_data, -- out (31:0);
            ------------------------------------------------------
            noc_wren   => args_poly_wren,  -- in std_logic;
            noc_wr_adr => noc_wr_adr,      -- in (17:0)
            noc_wr_dat => noc_wr_dat,      -- in (31:0)
            noc_rd_dat => args_poly_rd_data, -- out (31:0)
            ------------------------------------------------------
            -- debug only
            o_dbg_wrEn   => poly_dbg_wrEn, --  out std_logic;
            o_dbg_wrAddr => poly_dbg_wrAddr --  out std_logic_vector(14 downto 0)
        );
    end generate;
    
    -- Three buffers in the HBM. 
    --           integration_count : 
    -- 
    -- Buffer 0 stores framecounts : 0, 3, 6, 9,  12, 15 ...
    -- Buffer 1 stores framecounts : 1, 4, 7, 10, 13, 16 ...
    -- Buffer 2 stores framecounts : 2, 5, 8, 11, 14, 17 ...
    -- which integration are we up to. i.e. framecount in buffer 0 is 3x this value.
    -- This is for writing to the buffer. Equivalent count for reading would be behind by one.
    config_ro.integration_count <= wr_integration(31 downto 0);
    -- 32 bit status counters
    config_ro.early_or_late_count <= early_or_late_count;
    config_ro.pre_latch_on_count <= pre_latch_on_count;
    config_ro.duplicates_count <= duplicate_count;
    config_ro.missing_count <= missing_count(31 downto 0); 
    config_ro.input_packets <= input_packets;
    
    config_ro.buffers_sent_count <= buffers_sent_count;
    -- registers to note if something terrible happened.
    config_ro.error_input_overflow <= aw_overflow; -- std_logic;
    config_ro.error_read_overflow <= readOverflow_set; -- std_logic;
    
    -- This is the virtual channel table that is currently in use
    config_ro.table_in_use(0) <= vct_table_in_use;
    config_ro.table_in_use(1) <= ct2_tables_in_use;

    o_vct_table_select <= vct_table_in_use;
    o_demap_table_select <= ct2_tables_in_use;
    --o_totalChannels <= NChannels;
    
    o_rst   <= config_rw.full_reset;
    
    process(i_shared_clk)
    begin
        if rising_edge(i_shared_clk) then
            if data_rst = '1' then
                early_or_late_count <= (others => '0');
                pre_latch_on_count <= (others => '0');
                duplicate_count <= (others => '0');
                missing_count <= (others => '0');
                input_packets <= (others => '0');
                buffers_sent_count <= (others => '0');
            else
                if valid_del1 = '1' then
                    input_packets <= std_logic_vector(unsigned(input_packets) + 1);
                end if;
                if input_fsm = packet_early_or_late then
                    early_or_late_count <= std_logic_vector(unsigned(early_or_late_count) + 1);
                end if;
                if input_fsm = dump_pre_latch_on then
                    pre_latch_on_count <= std_logic_vector(unsigned(pre_latch_on_count) + 1);
                end if;
                if duplicate = '1' then
                    duplicate_count <= std_logic_vector(unsigned(duplicate_count) + 1);
                end if;
                if dataMissing = '1' then
                    missing_count <= std_logic_vector(unsigned(missing_count) + 1);
                end if;
                if (trigger_readout = '1') then
                    buffers_sent_count <= std_logic_vector(unsigned(buffers_sent_count) + 1);
                end if;
            end if;
            
            status(4 downto 0) <= input_fsm_dbg;
            status(5) <= running;
            status(7 downto 6) <= current_wr_buffer;
            status(8) <= first_readout;
            status(9) <= waiting_to_latch_on;
            status(10) <= aw_overflow;
            status(20 downto 11) <= awfifo_hwm;
            status(21) <= '0';
            status(22) <= readOverflow_set;
            status(23) <= m01_axi_ar.valid;
            status(24) <= i_m01_axi_arready;
            status(25) <= m02_axi_ar.valid;
            status(26) <= i_m02_axi_arready;
            status(27) <= m01_axi_rready;
            status(28) <= m02_axi_rready;
            status(29) <= i_m01_axi_r.valid;
            status(30) <= i_m02_axi_r.valid;
            status(31) <= '0';
            
            status2 <= m01_axi_ar.addr(39 downto 8);
            
            config_ro.status <= status;
            config_ro.status2(31 downto 5) <= status2(31 downto 5);
            config_ro.status2(4 downto 0) <= ar_fsm_dbg;
            config_ro.status3(5 downto 0) <= set_hwm;
            config_ro.status3(15 downto 6) <= (others => '0');
            config_ro.status3(21 downto 16) <= clear_hwm;
            config_ro.status3(31 downto 22) <= (others => '0');
            config_ro.status4 <= poly_dbg1;
            
            if data_rst = '1' then
                aw_overflow <= '0';
                awfifo_hwm <= (others => '0'); -- high water mark for the aw fifo
                readOverflow_set <= '0';
            else
                if (i_valid = '1' and input_fsm /= idle) then
                    aw_overflow <= '1';
                end if;
                if (unsigned(awfifo_wrDataCount) > unsigned(awfifo_hwm)) then
                    awfifo_hwm <= awfifo_wrDataCount;
                elsif (unsigned(awfifo2_wrDataCount) > unsigned(awfifo_hwm)) then
                    awfifo_hwm <= awfifo2_wrDataCount;
                end if;
                if readoverflow = '1' then
                    readOverflow_set <= '1';
                end if;
            end if;
            if waiting_to_latch_on = '0' and data_rst = '0' then
                running <= '1';
            else
                running <= '0';
            end if;
            
            framecount_start <= config_rw.framecount_start(6 downto 0);
            
            o_scaling <= config_rw.scaling(4 downto 0);
            
        end if;
    end process;
    
    -----------------------------------------------------------------------------------------------------
    -- Processing of input headers (i_virtualChannel, i_packetCount, i_valid) to generate write addresses
    -----------------------------------------------------------------------------------------------------
    
    -- i_packet_count determines the location to write to in the HBM
    -- This repeats every 384 packets : 0-127 -> HBM buffer 0, 128-255 -> HBM buffer 1, 256-383 -> HBM buffer 2
    -- To find which buffer the packet should go to, divide by 384
    -- Division by 128 is done by shifting, this divides by 3.
    div3i : entity ct_lib.corr_div3
    port map (
        i_clk  => i_shared_clk,
        -- Input
        i_din   => ct_frame_count, -- in (40:0); 
        i_valid => do_division, -- in std_logic;
        -- Output - XX clock latency
        o_quotient  => div_quotient,  -- out (41:0); Integration this packet is part of
        o_remainder => div_remainder, -- out (1:0); Selects which HBM buffer this packet should go to.
        o_valid     => div_valid      -- out std_logic, about 12 clocks after i_valid
    );
    
    do_division <= '1' when input_fsm = start_divider else '0';
    
    process(i_shared_clk)
    begin
        if rising_edge(i_shared_clk) then
            
            valid_del1 <= i_valid;
            
            -- The data path reset puts everything back to the default state,
            -- and causes the state machine to latch on to the incoming data stream
            -- when it is released.
            -- data_rst also clears all the status registers.
            data_rst <= i_rst;
            
            if data_rst = '1' then
                o_table_swap_in_progress <= '0'; 
            elsif vct_table_in_use /= config_rw.table_select(1) or ct2_tables_in_use /= config_rw.table_select(1) then
                o_table_swap_in_progress <= '1';
            else 
                o_table_swap_in_progress <= '0';
            end if;
            o_packetiser_table_select <= config_rw.table_select(1);
            
            o_table_add_remove        <= config_rw.table_select(0); 
            
            --------------------------------------------------------------
            if trigger_readout = '1' then
                clks_between_readouts <= (others => '0');
            elsif clks_between_readouts(31) = '0' then
                clks_between_readouts <= std_logic_vector(unsigned(clks_between_readouts) + 1);
            end if;
            
            if data_rst = '1' then
                recent_clks_between_readouts <= (others => '1');
                min_clks_between_readouts <= (others => '1');
            elsif trigger_readout = '1' then
                recent_clks_between_readouts <= clks_between_readouts;
                if unsigned(clks_between_readouts) < unsigned(min_clks_between_readouts) then
                    min_clks_between_readouts <= clks_between_readouts;
                end if;
            end if;
            
            m01_axi_rst_dbg <= i_m01_axi_rst_dbg;
            m02_axi_rst_dbg <= i_m02_axi_rst_dbg;
            
            config_ro.recent_readout_gap <= recent_clks_between_readouts;
            config_ro.minimum_readout_gap <= min_clks_between_readouts;
            config_ro.hbm_status <= m01_axi_rst_dbg;
            config_ro.hbm2_status <= m02_axi_rst_dbg;
            --------------------------------------------------------------
            
            if data_rst = '1' then
                input_fsm <= idle;
                -- After coming out of reset, always start writing in buffer 2,
                -- so we have preload data for buffer 0.
                --
                --                 first writes 
                --                 after reset
                --                   |
                -- ... buf0   buf1   buf2   buf0  buf1 ...
                --                          |
                --                      Start of frame
                --                      will be read  
                --                      from here.
                --
                current_wr_buffer <= "10";
                current_rd_buffer <= "00";
                -- When "waiting_to_latch_on" packets are discarded until they
                -- fall into the correct window.
                waiting_to_latch_on <= '1';
                -- Hold off reading out anything until we are reading out 
                -- buffer 0 (i.e. the first buffer in the integration frame).
                first_readout <= '1';
                wr_integration <= (others => '0');
                rd_integration <= (others => '0');
                drop_packet <= '0';
                -- 
                input_fsm_dbg <= "00000";
                if config_rw.table_select(1) = '0' then
                    NChannels <= i_totalChannelsTable0;
                else
                    NChannels <= i_totalChannelsTable1;
                end if;
                clocksPerPacket <= config_rw.output_cycles;
                -- Four options for table_select : 
                --  0 = Use Table 0, switchover for removing subarrays
                --  1 = Use Table 0, switchover for adding subarrays
                --  2 = Use Table 1, switchover for removing subarrays
                --  3 = Use Table 1, switchover for adding subarrays
                vct_table_in_use <= config_rw.table_select(1);
                ct2_tables_in_use <= config_rw.table_select(1);
                
            else
                case input_fsm is
                    when idle =>
                        input_fsm_dbg <= "00001";
                        trigger_readout <= '0';
                        if i_valid = '1' then
                            if (C_TARGET_DEVICE = "V80") then
                                -- Base address for the first 32 of every 64 bytes in the packet 
                                sps_addr(35 downto 31) <= "00000";
                                sps_addr(30 downto 19) <= i_virtualChannel(11 downto 0);
                                sps_addr(18 downto 12) <= i_packetCount(6 downto 0);
                                sps_addr(11 downto 0) <= (others => '0');
                            else
                                -- old scheme
                                --sps_addr(29 downto 20) <= i_virtualChannel(9 downto 0);
                                ---- which packet out of 128 SPS packets per corner turn frame.
                                --sps_addr(19 downto 13) <= i_packetCount(6 downto 0);
                                -- New scheme:
                                sps_addr(22 downto 13) <= i_virtualChannel(9 downto 0);
                                -- which packet out of 128 SPS packets per corner turn frame.
                                sps_addr(29 downto 23) <= i_packetCount(6 downto 0);
                                
                                -- low 13 bits are zero, sps packets are 8192 byte aligned in HBM. 
                                sps_addr(12 downto 0) <= (others => '0');
                                -- top 2 bits select the HBM buffer (put in later).
                                sps_addr(31 downto 30) <= "00";
                                -- high 4 bits are unused
                                sps_addr(35 downto 32) <= "0000";
                            end if;
                            -- 128 packets per buffer (per virtual channel).
                            -- So low 7 bits is where in the buffer this packet will be.
                            packet_count_in_buffer <= i_packetCount(6 downto 0);
                            
                            -- There are 128 SPS packets per corner turn frame.
                            -- High bits are divided by 3 to select which integration it is part of,
                            -- and which of the 3 buffers the packet will go to.
                            ct_frame_count <= i_packetCount(47 downto 7);
                            -- divider finds ct_frame_count/3.
                            -- floor(ct_frame_count/3) is the integration frame, 
                            -- mod(ct_frame_count,3) is the HBM buffer the packet is written to.
                            input_fsm <= start_divider;
                        end if;
                        awCount <= "0000";
                        AWFIFO_wrEn <= '0';
                    
                    when start_divider =>
                        input_fsm_dbg <= "00010";
                        trigger_readout <= '0';
                        AWFIFO_wrEn <= '0';
                        -- Divide ct_frame_count by 3, to get which of the 3 corner turn buffers
                        -- the packet should go into, and which integration it is part of.
                        input_fsm <= wait_divider;
                        
                    when wait_divider =>
                        input_fsm_dbg <= "00011";
                        trigger_readout <= '0';
                        AWFIFO_wrEn <= '0';
                        if div_valid = '1' then
                            -- which HBM buffer does the packet go to (2 bits)
                            ct_buffer <= div_remainder;
                            -- which integration is this packet a part of (42 bits)
                            ct_integration <= div_quotient;
                            input_fsm <= check_range_calc;
                        end if;
                    
                    when check_range_calc =>
                        input_fsm_dbg <= "00100";
                        trigger_readout <= '0';
                        AWFIFO_wrEn <= '0';
                        input_fsm <= check_range;
                    
                    when check_range =>
                        input_fsm_dbg <= "00101";
                        AWFIFO_wrEn <= '0';
                        trigger_readout <= '0';
                        if (C_TARGET_DEVICE = "V80") then
                            if ct_buffer = "01" then
                                sps_addr <= std_logic_vector(unsigned(sps_addr) + unsigned(c_3GBYTE));
                            elsif ct_buffer = "10" then
                                sps_addr <= std_logic_vector(unsigned(sps_addr) + unsigned(c_6GBYTE));
                            end if;
                        else
                            sps_addr(31 downto 30) <= ct_buffer;
                        end if;
                        
                        if waiting_to_latch_on = '1' or validMemRstActive = '1' then
                            -- if we are waiting to latch onto the data stream,
                            -- then check that the packet is close to the preload packets used in buffer 2
                            -- when reading buffer 0.
                            -- 13 preload packets used, will have to clear a few extra in the readout to cope with
                            -- both +ve and -ve delays.
                            if (validMemRstActive = '0' and ct_buffer = "10" and unsigned(packet_count_in_buffer) > (128-14)) then
                                waiting_to_latch_on <= '0';
                                -- current integration is the index of the integration that
                                -- we are currently writing data into the HBM for.
                                -- The index is relative to the SPS epoch (either monthly
                                -- updates, or J2000, depending on the ICD version)
                                wr_integration <= ct_integration(31 downto 0);
                                input_fsm <= generate_aw;
                                drop_packet <= '0';
                            else
                                -- dump the packet
                                input_fsm <= dump_pre_latch_on;
                                drop_packet <= '1';
                            end if;
                        else
                            -- check the packet count is not too early or too late
                            -- !! OLD window for valid writes !!
                            -- Suppose current_wr_buffer = 1
                            -- Then
                            --                                       |       current_wr_buffer        |
                            --    |0                              127|0                            127|0                            127|    <-- sps packet count within the buffer
                            --    |        buf 0                     |             buf 1              |              buf 2             |
                            --                               |<----------------------valid writes------------------------>|
                            --                              112                                                          63 
                            --    |------------------------------------->|                                                          |<-|    <-- buf 0 being read out; preload from buf2, postload from buf 1 as shown
                            --                                          12                                                        116
                            --                                                                             |
                            --                                                                       framecount_start (default value of 16) <-- Point at which the write buffer steps from buf 1 to buf 2 (and read is triggered for buf 1)
                            --
                            --if ((ct_buffer = current_wr_buffer and ct_eq_current = '1') or
                            --    (ct_buffer = next_wr_buffer and ct_eq_next = '1' and (unsigned(packet_count_in_buffer) < 64)) or
                            --    (ct_buffer = previous_wr_buffer and ct_eq_previous = '1' and (unsigned(packet_count_in_buffer) > 112))) then
                          
                            -- Revised Scheme
                            -- Window for valid writes : 
                            -- Suppose current_wr_buffer = 1
                            -- Then
                            --                                       |       current_wr_buffer        |
                            --    |0                              127|0                            127|0                            127|    <-- sps packet count within the buffer
                            --    |        buf 0                     |             buf 1              |              buf 2             |
                            --                                       |<----------------------valid writes------------------------>|
                            --                                                                                                   111 
                            --                                                                                          |
                            --                                                                                         64                   <-- Point at which the write buffer steps from buf 1 to buf 2, and read is triggered for buf 1
                            --
                            if ((ct_buffer = current_wr_buffer and ct_eq_current = '1') or
                                (ct_buffer = next_wr_buffer and ct_eq_next = '1' and (unsigned(packet_count_in_buffer) < 112))) then
                                -- just write the packet into the buffer
                                input_fsm <= generate_aw;
                                drop_packet <= '0';
                            else
                                -- packet is too far into the future or the past, drop it.
                                input_fsm <= packet_early_or_late;
                                drop_packet <= '1';
                            end if;
                        end if;
                    
                    when dump_pre_latch_on =>
                        input_fsm_dbg <= "00110";
                        AWFIFO_wrEn <= '0';
                        trigger_readout <= '0';
                        input_fsm <= generate_aw; 
                        -- Still need to generate write addresses even if we are discarding the packet.
                        -- Otherwise it will mess up the axi bus, since wdata bus is in the LFAA ingest module.
                        -- Write to a point just past the end of the write window, where it will get overwritten
                        -- later when the real packet turns up.
                        if (C_TARGET_DEVICE = "V80") then
                            if next_wr_buffer = "00" then
                                sps_addr <= c_DEV_NULL_V80;
                            elsif next_wr_buffer = "01" then
                                sps_addr <= std_logic_vector(unsigned(c_DEV_NULL_V80) + unsigned(c_3GBYTE));
                            else -- next_wr_buffer = "10"
                                sps_addr <= std_logic_vector(unsigned(c_DEV_NULL_V80) + unsigned(c_6GBYTE));
                            end if;
                        else
                            -- old address bit ordering
                            --sps_addr(31 downto 30) <= next_wr_buffer;
                            --sps_addr(29 downto 20) <= (others => '0');
                            --sps_addr(19 downto 13) <= "1000001"; -- position 65, just beyond the point where packets can be written to. 
                            --sps_addr(12 downto 0) <= (others => '0');
                            
                            -- New Address bit ordering :
                            sps_addr(31 downto 30) <= next_wr_buffer;
                            sps_addr(22 downto 13) <= (others => '0');
                            sps_addr(29 downto 23) <= "1110000"; -- position 112, beyond the point where packets can be written to. 
                            sps_addr(12 downto 0) <= (others => '0');
                        end if;
                    
                    when packet_early_or_late =>
                        input_fsm_dbg <= "00111";
                        -- signal an error - packet was too early or too late.
                        AWFIFO_wrEn <= '0';
                        trigger_readout <= '0';
                        input_fsm <= generate_aw; 
                        -- Still need to generate write addresses even if we are discarding the packet.
                        -- Otherwise it will mess up the axi bus, since wdata bus is in the LFAA ingest module.
                        -- Write to a point just past the end of the write window, where it will get overwritten
                        -- later when the real packet turns up.
                        if (C_TARGET_DEVICE = "V80") then
                            if next_wr_buffer = "00" then
                                sps_addr <= c_DEV_NULL_V80;
                            elsif next_wr_buffer = "01" then
                                sps_addr <= std_logic_vector(unsigned(c_DEV_NULL_V80) + unsigned(c_3GBYTE));
                            else -- next_wr_buffer = "10"
                                sps_addr <= std_logic_vector(unsigned(c_DEV_NULL_V80) + unsigned(c_6GBYTE));
                            end if;
                        else
                            -- Old address bit ordering :
                            --sps_addr(31 downto 30) <= next_wr_buffer;
                            --sps_addr(29 downto 20) <= (others => '0');
                            --sps_addr(19 downto 13) <= "1000001"; -- position 65, just beyond the point where packets can be written to. 
                            --sps_Addr(12 downto 0) <= (others => '0');
                            
                            -- New Address bit ordering :
                            sps_addr(31 downto 30) <= next_wr_buffer;
                            sps_addr(22 downto 13) <= (others => '0');
                            sps_addr(29 downto 23) <= "1110000"; -- position 112, beyond the point where packets can be written to. 
                            sps_addr(12 downto 0) <= (others => '0');
                        end if;
                    
                    when check_awfifo_space =>
                        -- check there is space in the FIFO for 16 aw transactions.
                        input_fsm_dbg <= "01000";
                        trigger_readout <= '0';
                        if awStop = '0' then
                            input_fsm <= generate_aw;
                        end if;
                    
                    when generate_aw =>
                        input_fsm_dbg <= "01001";
                        trigger_readout <= '0';
                        -- Put the write addresses into the FIFO
                        if (C_TARGET_DEVICE = "V80") then
                            -- Generate the write address
                            -- 128 beats x 32 bytes wide x 2 interfaces
                            awFIFO_din(35 downto 1) <= sps_addr(35 downto 1);
                            awFIFO_din(0) <= drop_packet;
                            awFIFO2_din <= std_logic_vector(unsigned(sps_addr) + unsigned(c_1p5GBYTE));
                            awFIFO2_din(0) <= drop_packet;
                            AWFIFO_wrEn <= '1';
                            input_fsm <= check_advance_buffer;
                        else -- U55c Version
                            -- Generates 2 write addresses, each 64 beats.
                            -- 2 writes * 64 beats * 64 bytes/beat = 8192 bytes
                            awFIFO_din(35 downto 32) <= "0000";
                            awFIFO_din(31 downto 13) <= sps_addr(31 downto 13);
                            awFIFO_din(12)           <= awCount(0);
                            awFIFO_din(11 downto 1)  <= (others => '0');  -- each burst is 64 beats * 64 bytes = 4096 bytes.
                            awFIFO_din(0) <= drop_packet; -- not used for the axi transaction, just used to avoid writing to the valid memory
                            awCount <= std_logic_vector(unsigned(awCount) + 1);
                            AWFIFO_wrEn <= '1';
                            if awCount = "0001" then
                                input_fsm <= check_advance_buffer;
                            end if;
                        end if;
                    
                    when check_advance_buffer =>
                        -- Do we need to move to the next buffer
                        input_fsm_dbg <= "01010";
                        AWFIFO_wrEn <= '0';
                        trigger_readout <= '0';
                        
                        -- Old version - see comments above about the window for valid writes
                        --if (ct_buffer = next_wr_buffer and ct_eq_next = '1' and 
                        --    (unsigned(packet_count_in_buffer) < 64) and 
                        --    (unsigned(packet_count_in_buffer) > unsigned(framecount_start))) then
                        -- New version - always start the readout when we get to halfway through the next buffer
                        if (ct_buffer = next_wr_buffer and ct_eq_next = '1' and (unsigned(packet_count_in_buffer) >= 64)) then
                        
                            -- update current buffer to the next buffer, trigger readout 
                            current_wr_buffer <= next_wr_buffer;
                            -- next integration only increments if we were up to buffer 2. 
                            -- Otherwise, this is still the same integration.
                            wr_integration <= next_buffer_integration;
                            if ((first_readout = '0') or
                                (first_readout = '1' and current_wr_buffer = "00")) then
                                -- The first readout after a reset always starts in buffer 0
                                current_rd_buffer <= current_wr_buffer;
                                -- When we switch to a new read buffer, check if we need to switch to a new set of tables.
                                -- Note vct switchover has the constraint :
                                --  - For removal of a subarray(s), ct2 switchover has to occur first
                                --  - For addition of a subarray(s), vct switchover has to occur first
                                if (current_wr_buffer = "01") then
                                    -- If "current_wr_buffer" is "01", but we are switching, then we are actually currently writing to buffer "10".
                                    -- This is where we can switch over the virtual channel table to the new value.
                                    if config_rw.table_select(0) = '0' then
                                        -- table_select(0) = '0' => Switch to remove a subarray, so ct2_tables_in_use has to switch first
                                        if (ct2_tables_in_use = config_rw.table_select(1)) then
                                            -- ct2_tables_in_use already matches, so go ahead and switch vct_table_in_use
                                            vct_table_in_use <= config_rw.table_select(1);
                                        end if;
                                    else
                                        -- Switch to add a subarray, so vct_table_in_use has to switch first
                                        vct_table_in_use <= config_rw.table_select(1);
                                    end if;
                                end if;
                                
                                if current_wr_buffer = "00" then
                                    -- We are about to start reading the first buffer (i.e. buffer "00")
                                    -- This is where we switch over the ct2 tables, so that the new tables are used for 
                                    -- an entire integration interval (849 ms).
                                    if config_rw.table_select(0) = '0' then
                                        -- table_select(0) = '0' => switch to remove a subarray, so ct2_tables_in_use has to switch first
                                        ct2_tables_in_use <= config_rw.table_select(1);
                                    else
                                        -- table_select(0) = '1' => switch to add a subarray, so vct_table_in_use has to switch first
                                        if vct_table_in_use = config_rw.table_select(1) then
                                            ct2_tables_in_use <= config_rw.table_select(1);
                                        end if;
                                    end if;
                                end if;
                                --
                                rd_integration <= wr_integration;
                                first_readout <= '0';
                                input_fsm <= start_readout_calc0;
                            else
                                input_fsm <= idle;
                            end if;
                        else
                            input_fsm <= idle;
                        end if;
                    
                    when start_readout_calc0 =>
                        input_fsm_dbg <= "01011";
                        AWFIFO_wrEn <= '0';
                        trigger_readout <= '0';
                        if current_rd_buffer = "00" then
                            -- clocksPerPacket and NChannels are used in the readout, 
                            -- only update them at the start of an integration.
                            -- Use the number of channels for the table that is being used
                            if (ct2_tables_in_use = '0') then
                                NChannels <= i_totalChannelsTable0;
                            else
                                NChannels <= i_totalChannelsTable1;
                            end if;
                            clocksPerPacket <= config_rw.output_cycles;
                        end if;
                        
                        -- select which delay buffer to use for the readout
                        input_fsm <= start_readout_calc1;
                        
                    when start_readout_calc1 =>
                        input_fsm_dbg <= "01100";
                        AWFIFO_wrEn <= '0';
                        trigger_readout <= '0';
                        input_fsm <= start_readout_calc2;
                        
                    when start_readout_calc2 =>
                        input_fsm_dbg <= "01101";
                        AWFIFO_wrEn <= '0';
                        trigger_readout <= '0';
                        input_fsm <= start_readout;
                        
                    when start_readout =>
                        input_fsm_dbg <= "01110";
                        AWFIFO_wrEn <= '0';
                        trigger_readout <= '1';
                        input_fsm <= idle;
                        
                    when others =>
                        input_fsm_dbg <= "11111";
                        trigger_readout <= '0';
                        AWFIFO_wrEn <= '0';
                        input_fsm <= idle;
                end case;
            end if;
            
            case current_wr_buffer is
                when "00" =>
                    next_wr_buffer <= "01";
                    previous_wr_buffer <= "10";
                    next_buffer_integration <= wr_integration;
                    previous_buffer_integration <= std_logic_vector(unsigned(wr_integration) - 1);
                when "01" =>
                    next_wr_buffer <= "10";
                    previous_wr_buffer <= "00";
                    next_buffer_integration <= wr_integration;
                    previous_buffer_integration <= wr_integration;
                when others => -- "10"
                    next_wr_buffer <= "00";
                    previous_wr_buffer <= "01";
                    next_buffer_integration <= std_logic_vector(unsigned(wr_integration) + 1);
                    previous_buffer_integration <= wr_integration;
            end case;
            
            -- pipeline calculations to improve timing
            -- input_fsm state "check_range_calc" exists to allow a cycle for these calculations to finish.
            if ct_integration(31 downto 0) = next_buffer_integration(31 downto 0) then
                ct_eq_next <= '1';
            else
                ct_eq_next <= '0';
            end if;
            if ct_integration(31 downto 0) = wr_integration(31 downto 0) then
                ct_eq_current <= '1';
            else
                ct_eq_current <= '0';
            end if;
            if ct_integration(31 downto 0) = previous_buffer_integration(31 downto 0) then
                ct_eq_previous <= '1';
            else
                ct_eq_previous <= '0';
            end if;

            if (unsigned(AWFIFO_WrDataCount) > 255) or (unsigned(AWFIFO2_WrDataCount) > 255) then
                awStop <= '1';
            else
                awStop <= '0';
            end if;
            
            ---------------------------------------------------
            AWFIFO_rst <= data_rst;
            
        end if;
    end process;
    
    -- FIFO for write addresses 
    -- Input to the fifo comes from "input_fsm". It is read as fast as addresses are accepted by the shared memory bus.
    nogen_v80_correlatori : if C_TARGET_DEVICE = "U55" generate
        fifo_aw_inst : xpm_fifo_sync
        generic map (
            DOUT_RESET_VALUE => "0",    -- String
            ECC_MODE => "no_ecc",       -- String
            FIFO_MEMORY_TYPE => "auto", -- String
            FIFO_READ_LATENCY => 1,     -- DECIMAL
            FIFO_WRITE_DEPTH => 512,    -- DECIMAL; We need to allow for at least 32 outstanding write requests.
            FULL_RESET_VALUE => 0,      -- DECIMAL
            PROG_EMPTY_THRESH => 10,    -- DECIMAL
            PROG_FULL_THRESH => 10,     -- DECIMAL
            RD_DATA_COUNT_WIDTH => 10,  -- DECIMAL
            READ_DATA_WIDTH => 36,      -- DECIMAL
            READ_MODE => "fwft",        -- String
            SIM_ASSERT_CHK => 0,        -- DECIMAL; 0=disable simulation messages, 1=enable simulation messages
            USE_ADV_FEATURES => "0404", -- String  -- bit 2 and bit 10 enables write data count and read data count
            WAKEUP_TIME => 0,           -- DECIMAL
            WRITE_DATA_WIDTH => 36,     -- DECIMAL
            WR_DATA_COUNT_WIDTH => 10   -- DECIMAL
        )
        port map (
            almost_empty => open,     -- 1-bit output: Almost Empty : When asserted, this signal indicates that only one more read can be performed before the FIFO goes to empty.
            almost_full => open,      -- 1-bit output: Almost Full: When asserted, this signal indicates that only one more write can be performed before the FIFO is full.
            data_valid => open,       -- Need to set bit 12 of "USE_ADV_FEATURES" to enable this output. 1-bit output: Read Data Valid: When asserted, this signal indicates that valid data is available on the output bus (dout).
            dbiterr => open,          -- 1-bit output: Double Bit Error: Indicates that the ECC decoder detected a double-bit error and data in the FIFO core is corrupted.
            dout => AWFIFO_dout,      -- READ_DATA_WIDTH-bit output: Read Data: The output data bus is driven when reading the FIFO.
            empty => AWFIFO_empty,    -- 1-bit output: Empty Flag: When asserted, this signal indicates that- the FIFO is empty.
            full => AWFIFO_full,      -- 1-bit output: Full Flag: When asserted, this signal indicates that the FIFO is full.
            overflow => open,         -- 1-bit output: Overflow: This signal indicates that a write request (wren) during the prior clock cycle was rejected, because the FIFO is full
            prog_empty => open,       -- 1-bit output: Programmable Empty: This signal is asserted when the number of words in the FIFO is less than or equal to the programmable empty threshold value.
            prog_full => open,        -- 1-bit output: Programmable Full: This signal is asserted when the number of words in the FIFO is greater than or equal to the programmable full threshold value.
            rd_data_count => AWFIFO_RdDataCount, -- RD_DATA_COUNT_WIDTH-bit output: Read Data Count: This bus indicates the number of words read from the FIFO.
            rd_rst_busy => open,      -- 1-bit output: Read Reset Busy: Active-High indicator that the FIFO read domain is currently in a reset state.
            sbiterr => open,          -- 1-bit output: Single Bit Error: Indicates that the ECC decoder detected and fixed a single-bit error.
            underflow => open,        -- 1-bit output: Underflow: Indicates that the read request (rd_en) during the previous clock cycle was rejected because the FIFO is empty.
            wr_ack => open,           -- 1-bit output: Write Acknowledge: This signal indicates that a write request (wr_en) during the prior clock cycle is succeeded.
            wr_data_count => AWFIFO_WrDataCount, -- WR_DATA_COUNT_WIDTH-bit output: Write Data Count: This bus indicates the number of words written into the FIFO.
            wr_rst_busy => open,      -- 1-bit output: Write Reset Busy: Active-High indicator that the FIFO write domain is currently in a reset state.
            din => AWFIFO_din,        -- WRITE_DATA_WIDTH-bit input: Write Data: The input data bus used when writing the FIFO.
            injectdbiterr => '0',     -- 1-bit input: Double Bit Error Injection
            injectsbiterr => '0',     -- 1-bit input: Single Bit Error Injection: 
            rd_en => i_m01_axi_awready, -- 1-bit input: Read Enable: If the FIFO is not empty, asserting this signal causes data (on dout) to be read from the FIFO. 
            rst => AWFIFO_rst,        -- 1-bit input: Reset: Must be synchronous to wr_clk.
            sleep => '0',             -- 1-bit input: Dynamic power saving- If sleep is High, the memory/fifo block is in power saving mode.
            wr_clk => i_shared_clk,   -- 1-bit input: Write clock: Used for write operation. wr_clk must be a free running clock.
            wr_en => AWFIFO_wrEn      -- 1-bit input: Write Enable: 
        );
        
        o_m01_axi_aw.valid <= not AWFIFO_empty; --  out std_logic;
        o_m01_axi_aw.addr  <= x"0" & AWFIFO_dout(35 downto 1) & '0';
        -- Number of beats in a burst -1; 
        -- 64 beats * 64 byte wide bus = 4096 bytes per burst, 2 bursts for a full LFAA packet of 8192 bytes
        -- Warning : The "wlast" signal generated in the LFAA ingest module (in "LFAAProcess100G.vhd") assumes that this value is 63 (= 64 beats per burst)
        o_m01_axi_aw.len   <= x"3F";
        
        -- Second interface is unused for the u55c version
        o_m02_axi_aw.valid <= '0'; --  out std_logic;
        o_m02_axi_aw.addr  <= (others => '0');
        o_m02_axi_aw.len   <= x"00";
        AWFIFO2_WrDataCount <= (others => '0');
        
        -- bit 0 of AWFIFO_dout indicates that the packet is being dropped
        last_wr_in_SPS_packet <= '1' when (AWFIFO_empty = '0') and (i_m01_axi_awready = '1') and (AWFIFO_dout(12) = '1') and (AWFIFO_dout(0) = '0') else '0';
        
    end generate;
    
    gen_v80_correlatori : if  C_TARGET_DEVICE = "V80" generate
        fifo_aw_inst : xpm_fifo_sync
        generic map (
            DOUT_RESET_VALUE => "0",    -- String
            ECC_MODE => "no_ecc",       -- String
            FIFO_MEMORY_TYPE => "auto", -- String
            FIFO_READ_LATENCY => 1,     -- DECIMAL
            FIFO_WRITE_DEPTH => 512,    -- DECIMAL; We need to allow for at least 32 outstanding write requests.
            FULL_RESET_VALUE => 0,      -- DECIMAL
            PROG_EMPTY_THRESH => 10,    -- DECIMAL
            PROG_FULL_THRESH => 10,     -- DECIMAL
            RD_DATA_COUNT_WIDTH => 10,  -- DECIMAL
            READ_DATA_WIDTH => 36,      -- DECIMAL
            READ_MODE => "fwft",        -- String
            SIM_ASSERT_CHK => 0,        -- DECIMAL; 0=disable simulation messages, 1=enable simulation messages
            USE_ADV_FEATURES => "0404", -- String  -- bit 2 and bit 10 enables write data count and read data count
            WAKEUP_TIME => 0,           -- DECIMAL
            WRITE_DATA_WIDTH => 36,     -- DECIMAL
            WR_DATA_COUNT_WIDTH => 10   -- DECIMAL
        )
        port map (
            almost_empty => open,     -- 1-bit output: Almost Empty : When asserted, this signal indicates that only one more read can be performed before the FIFO goes to empty.
            almost_full => open,      -- 1-bit output: Almost Full: When asserted, this signal indicates that only one more write can be performed before the FIFO is full.
            data_valid => open,       -- Need to set bit 12 of "USE_ADV_FEATURES" to enable this output. 1-bit output: Read Data Valid: When asserted, this signal indicates that valid data is available on the output bus (dout).
            dbiterr => open,          -- 1-bit output: Double Bit Error: Indicates that the ECC decoder detected a double-bit error and data in the FIFO core is corrupted.
            dout => AWFIFO_dout,      -- READ_DATA_WIDTH-bit output: Read Data: The output data bus is driven when reading the FIFO.
            empty => AWFIFO_empty,    -- 1-bit output: Empty Flag: When asserted, this signal indicates that- the FIFO is empty.
            full => AWFIFO_full,      -- 1-bit output: Full Flag: When asserted, this signal indicates that the FIFO is full.
            overflow => open,         -- 1-bit output: Overflow: This signal indicates that a write request (wren) during the prior clock cycle was rejected, because the FIFO is full
            prog_empty => open,       -- 1-bit output: Programmable Empty: This signal is asserted when the number of words in the FIFO is less than or equal to the programmable empty threshold value.
            prog_full => open,        -- 1-bit output: Programmable Full: This signal is asserted when the number of words in the FIFO is greater than or equal to the programmable full threshold value.
            rd_data_count => AWFIFO_RdDataCount, -- RD_DATA_COUNT_WIDTH-bit output: Read Data Count: This bus indicates the number of words read from the FIFO.
            rd_rst_busy => open,      -- 1-bit output: Read Reset Busy: Active-High indicator that the FIFO read domain is currently in a reset state.
            sbiterr => open,          -- 1-bit output: Single Bit Error: Indicates that the ECC decoder detected and fixed a single-bit error.
            underflow => open,        -- 1-bit output: Underflow: Indicates that the read request (rd_en) during the previous clock cycle was rejected because the FIFO is empty.
            wr_ack => open,           -- 1-bit output: Write Acknowledge: This signal indicates that a write request (wr_en) during the prior clock cycle is succeeded.
            wr_data_count => AWFIFO_WrDataCount, -- WR_DATA_COUNT_WIDTH-bit output: Write Data Count: This bus indicates the number of words written into the FIFO.
            wr_rst_busy => open,      -- 1-bit output: Write Reset Busy: Active-High indicator that the FIFO write domain is currently in a reset state.
            din => AWFIFO_din,        -- WRITE_DATA_WIDTH-bit input: Write Data: The input data bus used when writing the FIFO.
            injectdbiterr => '0',     -- 1-bit input: Double Bit Error Injection
            injectsbiterr => '0',     -- 1-bit input: Single Bit Error Injection: 
            rd_en => i_m01_axi_awready, -- 1-bit input: Read Enable: If the FIFO is not empty, asserting this signal causes data (on dout) to be read from the FIFO. 
            rst => AWFIFO_rst,        -- 1-bit input: Reset: Must be synchronous to wr_clk.
            sleep => '0',             -- 1-bit input: Dynamic power saving- If sleep is High, the memory/fifo block is in power saving mode.
            wr_clk => i_shared_clk,   -- 1-bit input: Write clock: Used for write operation. wr_clk must be a free running clock.
            wr_en => AWFIFO_wrEn      -- 1-bit input: Write Enable: 
        );
        
        o_m01_axi_aw.valid <= not AWFIFO_empty; --  out std_logic;
        o_m01_axi_aw.addr  <= x"0" & AWFIFO_dout(35 downto 1) & '0';
        -- Number of beats in a burst -1; 
        -- 128 beats * 32 byte wide bus = 4096 bytes per burst; SPS packets (8192 bytes of data) are spread across two HBM interfaces with 4096 bytes going to each.
        -- Warning : The "wlast" signal generated in the LFAA ingest module (in "LFAAProcess100G.vhd") assumes that this value is 63 (= 64 beats per burst)
        o_m01_axi_aw.len   <= x"7F";
        
        -- only one write per SPS packet in each FIFO for v80 version.
        -- bit 0 of AWFIFO_dout indicates that the packet is being dropped.
        last_wr_in_SPS_packet <= '1' when (AWFIFO_empty = '0') and (i_m01_axi_awready = '1') and (AWFIFO_dout(0) = '0') else '0';
        
        fifo2_aw_inst : xpm_fifo_sync
        generic map (
            DOUT_RESET_VALUE => "0",    -- String
            ECC_MODE => "no_ecc",       -- String
            FIFO_MEMORY_TYPE => "auto", -- String
            FIFO_READ_LATENCY => 1,     -- DECIMAL
            FIFO_WRITE_DEPTH => 512,     -- DECIMAL; we need to allow for at least 32 outstanding write requests.
            FULL_RESET_VALUE => 0,      -- DECIMAL
            PROG_EMPTY_THRESH => 10,    -- DECIMAL
            PROG_FULL_THRESH => 10,     -- DECIMAL
            RD_DATA_COUNT_WIDTH => 10,  -- DECIMAL
            READ_DATA_WIDTH => 36,      -- DECIMAL
            READ_MODE => "fwft",        -- String
            SIM_ASSERT_CHK => 0,        -- DECIMAL; 0=disable simulation messages, 1=enable simulation messages
            USE_ADV_FEATURES => "0404", -- String  -- bit 2 and bit 10 enables write data count and read data count
            WAKEUP_TIME => 0,           -- DECIMAL
            WRITE_DATA_WIDTH => 36,     -- DECIMAL
            WR_DATA_COUNT_WIDTH => 10   -- DECIMAL
        )
        port map (
            almost_empty => open,     -- 1-bit output: Almost Empty : When asserted, this signal indicates that only one more read can be performed before the FIFO goes to empty.
            almost_full => open,      -- 1-bit output: Almost Full: When asserted, this signal indicates that only one more write can be performed before the FIFO is full.
            data_valid => open,       -- Need to set bit 12 of "USE_ADV_FEATURES" to enable this output. 1-bit output: Read Data Valid: When asserted, this signal indicates that valid data is available on the output bus (dout).
            dbiterr => open,          -- 1-bit output: Double Bit Error: Indicates that the ECC decoder detected a double-bit error and data in the FIFO core is corrupted.
            dout => AWFIFO2_dout,      -- READ_DATA_WIDTH-bit output: Read Data: The output data bus is driven when reading the FIFO.
            empty => AWFIFO2_empty,    -- 1-bit output: Empty Flag: When asserted, this signal indicates that- the FIFO is empty.
            full => AWFIFO2_full,      -- 1-bit output: Full Flag: When asserted, this signal indicates that the FIFO is full.
            overflow => open,         -- 1-bit output: Overflow: This signal indicates that a write request (wren) during the prior clock cycle was rejected, because the FIFO is full
            prog_empty => open,       -- 1-bit output: Programmable Empty: This signal is asserted when the number of words in the FIFO is less than or equal to the programmable empty threshold value.
            prog_full => open,        -- 1-bit output: Programmable Full: This signal is asserted when the number of words in the FIFO is greater than or equal to the programmable full threshold value.
            rd_data_count => AWFIFO2_RdDataCount, -- RD_DATA_COUNT_WIDTH-bit output: Read Data Count: This bus indicates the number of words read from the FIFO.
            rd_rst_busy => open,      -- 1-bit output: Read Reset Busy: Active-High indicator that the FIFO read domain is currently in a reset state.
            sbiterr => open,          -- 1-bit output: Single Bit Error: Indicates that the ECC decoder detected and fixed a single-bit error.
            underflow => open,        -- 1-bit output: Underflow: Indicates that the read request (rd_en) during the previous clock cycle was rejected because the FIFO is empty.
            wr_ack => open,           -- 1-bit output: Write Acknowledge: This signal indicates that a write request (wr_en) during the prior clock cycle is succeeded.
            wr_data_count => AWFIFO2_WrDataCount, -- WR_DATA_COUNT_WIDTH-bit output: Write Data Count: This bus indicates the number of words written into the FIFO.
            wr_rst_busy => open,      -- 1-bit output: Write Reset Busy: Active-High indicator that the FIFO write domain is currently in a reset state.
            din => AWFIFO2_din,        -- WRITE_DATA_WIDTH-bit input: Write Data: The input data bus used when writing the FIFO.
            injectdbiterr => '0',     -- 1-bit input: Double Bit Error Injection
            injectsbiterr => '0',     -- 1-bit input: Single Bit Error Injection: 
            rd_en => i_m02_axi_awready, -- 1-bit input: Read Enable: If the FIFO is not empty, asserting this signal causes data (on dout) to be read from the FIFO. 
            rst => AWFIFO_rst,        -- 1-bit input: Reset: Must be synchronous to wr_clk.
            sleep => '0',             -- 1-bit input: Dynamic power saving- If sleep is High, the memory/fifo block is in power saving mode.
            wr_clk => i_shared_clk,   -- 1-bit input: Write clock: Used for write operation. wr_clk must be a free running clock.
            wr_en => AWFIFO_wrEn      -- 1-bit input: Write Enable: 
        );
        
        o_m02_axi_aw.valid <= not AWFIFO2_empty; --  out std_logic;
        o_m02_axi_aw.addr  <= x"0" & AWFIFO2_dout(35 downto 1) & '0';
        -- Number of beats in a burst -1; 
        -- 128 beats * 32 byte wide bus = 4096 bytes per burst; SPS packets (8192 bytes of data) are spread across two HBM interfaces with 4096 bytes going to each.
        -- Warning : The "wlast" signal generated in the LFAA ingest module (in "LFAAProcess100G.vhd") assumes that this value is 63 (= 64 beats per burst)
        o_m02_axi_aw.len   <= x"7F";
        
    end generate;
    
    
    -----------------------------------------------------------------------------------------------
    -- readout of a frame
    u55genroi : IF (C_TARGET_DEVICE = "U55") GENERATE
    
    
        -----------------------------------------------------------------------------------------------
        -- Valid memory keeps track of whether data has been written to each 8192 byte block in the shared memory.
        -- One valid bit for every 8192 bytes.
        -- 1Gbyte/8192 bytes = 2^30/2^13 = 2^17 bits
        -- 3 GBytes for U55c
        
        -- When the last write address goes for an LFAA packet, then we assume we are done writing and can set the bit in the valid memory.
        process(i_shared_clk)
        begin
            if rising_edge(i_shared_clk) then
                if last_wr_in_SPS_packet = '1' then
                    validMemSetWrEn <= '1';
                    validMemSetWrAddr <= "00" & AWFIFO_dout(31 downto 13);
                else
                    validMemSetWrEn <= '0';
                end if;
            end if;
        end process;

        validmemInst : entity ct_lib.corr_ct1_valid
        port map (
            i_clk => i_shared_clk,
            i_rst => AWFIFO_rst,
            o_rstActive => validMemRstActive,
            -- Set valid
            i_setAddr   => validMemSetWrAddr(18 downto 0),  -- in(18:0)
            i_setValid  => validMemSetWrEn,    -- in std_logic;
            o_duplicate => duplicate,          -- out std_logic;
            -- clear valid
            i_clearAddr => validMemWriteAddr(18 downto 0),  -- in(18:0)
            i_clearValid => validMemWrEn,      -- in std_logic;
            -- Read contents
            i_readAddr => validMemReadAddr(18 downto 0),    -- in(18:0)
            o_readData => validMemReadData     -- out std_logic;
        );
    
        readout : entity ct_lib.corr_ct1_readout
        generic map (
            g_GENERATE_ILA          => g_GENERATE_ILA,
            g_SPS_PACKETS_PER_FRAME => 128,
            -- 24 preload + 24 postload for the 49 tap ripple filter
            g_RIPPLE_PRELOAD  => 24, -- integer := 15;
            g_RIPPLE_POSTLOAD => 24  -- integer := 15
        ) port map (
            shared_clk => i_shared_clk, -- in std_logic; Shared memory clock
            i_rst      => AWFIFO_rst,
            -- input signals to trigger reading of a buffer
            i_currentBuffer => current_rd_buffer, -- in(1:0);
            i_readStart => trigger_readout,       -- in std_logic; Pulse to start readout from i_currentBuffer
            i_integration => rd_integration,      -- in(31:0)
            i_Nchannels => NChannels,             -- in(11:0); -- Total number of virtual channels to read out,
            i_clocksPerPacket => clocksPerPacket, -- in(15:0)
            -- Reading polynomial info from the registers
            -- 2 buffers, 10 words per buffer
            --  - U55c version 1024 virtual channels = 20480 words; 
            --  - V80 version 3072 virtual channels, 61440 words;
            o_delayTableAddr => poly_addr,   -- out (15:0);
            i_delayTableData => poly_rdData, -- in (63:0); Data from the delay table with 3 cycle latency. 
            -- RFI threshold for this channel.
            o_RFI_rd_addr => RFI_rd_addr(9 downto 0),  -- out (9:0);
            i_RFI_rd_data => RFI_rd_data,              -- in (31:0);
            -- Read and write to the valid memory, to check the place we are reading from in the HBM has valid data
            o_validMemReadAddr => validMemReadAddr(18 downto 0), -- out (18:0);  8192 bytes per LFAA packet, 1 GByte of memory, so 1Gbyte/8192 bytes = 2^30/2^13 = 2^17
            i_validMemReadData => validMemReadData, -- in std_logic; read data returned 3 clocks later.
            o_validMemWriteAddr => validMemWriteAddr(18 downto 0), -- out (18:0);  write always clear the memory (mark the block as invalid).
            o_validMemWrEn      => validMemWrEn,      -- out std_logic;
            -----------------------------------------------------------------------
            -- Data output to the filterbanks
            -- FB_clk  => FB_clk,  -- in std_logic; Interface runs off shared_clk
            o_sof   => sof_int,   -- out std_logic; start of frame.
            o_sofFull => sofFull_int, -- out std_logic; -- start of a full frame, i.e. 283 ms of data.
            o_readoutData => readoutData(3 downto 0), -- t_slv_32_arr(11 downto 0);
            -- No need to delay the meta data to align with o_data0, o_valid
            -- The delay through the flattening filter means that o_metaXX will change before o_valid by up to about 30 clocks.
            -- But o_metaXX is only sampled by the filterbank at the start of a packet (i.e. once every 4096 clocks)
            -- So it is ok for it to change ~30 clocks earlier.
            o_meta_delays         => meta_delays_u55_int, -- out t_CT1_META_delays_arr(3 downto 0); -- defined in DSP_top_pkg.vhd; fields are : HDeltaP(31:0), VDeltaP(31:0), HOffsetP(31:0), VOffsetP(31:0), bad_poly, poly_exists (std_logic)
            o_meta_RFIThresholds  => o_meta_RFIThresholds(3 downto 0),  -- out t_slv_32_arr(3 downto 0);
            o_meta_integration    => o_meta_integration,        -- out (31:0);
            o_meta_ctFrame        => o_meta_ctFrame,            -- out (1:0); 
            o_meta_virtualChannel => o_meta_virtualChannel,     -- out (11:0); First virtual channel output, remaining 3 (U55c) or 11 (V80) are o_meta_VC+1, +2, etc.
            o_meta_valid          => o_meta_valid(3 downto 0),  -- out (3:0);  Total number of virtual channels need not be a multiple of 12, so individual valid signals here.
            o_lastChannel => o_lastChannel, -- out std_logic; Aligns with o_metaX
            o_valid       => validOut, -- out std_logic;
            ------------------------------------------------------------------------
            -- AXI read address and data input buses
            -- ar bus - read address
            o_axi_ar      => m01_axi_ar,         -- out t_axi4_full_addr; read address bus (.valid, .addr(39:0), .len(7:0))
            i_axi_arready => i_m01_axi_arready,  -- in std_logic;
            -- r bus - read data
            i_axi_r       => i_m01_axi_r,        -- in  t_axi4_full_data;
            o_axi_rready  => m01_axi_rready,     -- out std_logic;
            ------------------------------------------------------------------------
            -- errors and debug
            -- Flag an error; we were asked to start reading but we haven't finished reading the previous frame.
            o_readOverflow => readOverflow,       -- out std_logic -- pulses high in the shared_clk domain.
            o_Unexpected_rdata => open,   -- out std_logic -- data was returned from the HBM that we didn't expect (i.e. no read request was put in for it)
            o_dataMissing => dataMissing, -- out std_logic -- Pulses once per SPS packet per virtual channel that was read out with no data in the HBM. Only pulses for virtual channels that have a polynomial programmed.
            o_dbg_vec   => dbg_vec,       -- out std_logic_vector(255 downto 0);
            o_dbg_valid => dbg_vec_valid,  -- out std_logic
            o_dFIFO_underflow => config_ro.dFIFO_underflow(3 downto 0), -- out (3:0); Read of output fifos but they were empty
            -- mismatch between output and expected when sending debug data inserted in lfaaIngest
            o_dbgCheckData0 => config_ro.dbgCheckData0, -- out (31:0);
            o_dbgCheckData1 => config_ro.dbgCheckData1, -- out (31:0);
            o_dbgCheckData2 => config_ro.dbgCheckData2, -- out (31:0);
            o_dbgCheckData3 => config_ro.dbgCheckData3, -- out (31:0);
            o_dbgBadData0 => config_ro.dbgBadData0,     -- out (31:0);
            o_dbgBadData1 => config_ro.dbgBadData1,     -- out (31:0);
            o_dbgBadData2 => config_ro.dbgBadData2,     -- out (31:0);
            o_dbgBadData3 => config_ro.dbgBadData3,     -- out (31:0);
            o_mismatch_set => config_ro.mismatch_set(3 downto 0),   -- out (3:0);
            i_reset_mismatch => config_rw.reset_mismatch -- in std_logic        
        );
        
        process(i_shared_clk)
        begin
            if rising_edge(i_shared_clk) then
                validOut_del1 <= validOut;
                
                sof_int_del1 <= sof_int; -- del 1 clock so it aligns with sofFull_int
                if sof_int_del1 = '1' then
                    sof_hold <= '1';
                    if sofFull_int = '1' then
                        total_channels_in_frame <= (others => '0');
                        total_poly_exists <= (others => '0');
                        total_bad_poly <= (others => '0');
                        config_ro.total_channels_readout <= total_channels_in_frame; -- count of virtual channels sent to the filterbank in the previous frame (always a multiple of 4)
                        config_ro.total_poly_exists <= total_poly_exists; -- count of poly existed in the previous frame
                        config_ro.total_bad_poly <= total_bad_poly;  -- count of poly existed but was bad in the previous frame
                    end if;
                    poly_count <= "0000";
                elsif validOut = '1' and validOut_del1 = '0' and sof_hold = '1' then
                    sof_hold <= '0';
                    total_channels_in_frame <= std_logic_vector(unsigned(total_channels_in_frame) + 4);
                    for i in 0 to 3 loop
                        poly_exists(i) <= meta_delays_u55_int(i).poly_exists;
                        bad_poly(i) <= meta_delays_u55_int(i).bad_poly;
                    end loop;
                    poly_count <= "0100";  -- count through the 4 bits in poly_exists, 
                elsif poly_count /= "0000" then
                    poly_count <= std_logic_vector(unsigned(poly_count) - 1);
                    poly_exists(3 downto 0) <= '0' & poly_exists(3 downto 1);
                    bad_poly(3 downto 0) <= '0' & bad_poly(3 downto 1);
                    if poly_exists(0) = '1' then
                        total_poly_exists <= std_logic_vector(unsigned(total_poly_exists) + 1);
                    end if;
                    if poly_exists(0) = '1' and bad_poly(0) = '1' then
                        total_bad_poly <= std_logic_vector(unsigned(total_bad_poly) + 1);
                    end if;
                end if;
                
            end if;
        end process;        
        
        o_meta_delays(3 downto 0) <= meta_delays_u55_int;
        config_ro.mismatch_set(11 downto 4) <= (others => '0');
        readoutData(11 downto 4) <= (others => (others => '0'));
        -- Second interface, only used for the v80 version
        m02_axi_ar.valid <= '0';
        m02_axi_ar.addr <= (others => '0');
        m02_axi_ar.len <= (others => '0');
        m02_axi_rready <= '1';
        -- Outputs 11:4 are only used in the v80 version        
        o_meta_delays(11 downto 4) <= (others => (HDeltaP => (others => '0'), VDeltaP => (others => '0'), HoffsetP => (others => '0'), VOffsetP => (others => '0'), bad_poly => '0', poly_exists => '0'));
        o_meta_RFIThresholds(11 downto 4) <= (others => (others => '0'));
        o_meta_valid(11 downto 4) <= (others => '0');
        
    end generate;
    
    
    v80gen_roi : IF (C_TARGET_DEVICE = "V80") GENERATE
    
        -----------------------------------------------------------------------------------------------
        -- Valid memory keeps track of whether data has been written to each 8192 byte block in the shared memory.
        -- One valid bit for every 8192 bytes.
        -- 1Gbyte/8192 bytes = 2^30/2^13 = 2^17 bits
        -- 3 GBytes for U55c, 9 GByte for the V80
        -- When the write address goes for an LFAA packet, then we are done writing and can set the bit in the valid memory.
        
        -- Address of 4 KByte blocks 
        --  [Note : 3 GByte buffers, first 4 KByte of every packet goes to first 1.5 GByte of each buffer]
        -- There are (3072 virtual channels) * (128 [4096 sample blocks]) = 393216 of these per buffer.
        -- So for the first buffer : awfifo_addr_4k runs from 0       to 393215  [0x0,     0x60000)   ==> validMemSetWrAddr is 0 to 393215
        --           second buffer : awfifo_addr_4k runs from 786432  to 1179647 [0xC0000, 0x120000)  ==> validMemSetWrAddr is 393216 to 786431
        --            third buffer : awfifo_addr_4k runs from 1572864 to 1966079 [0x180000, 0x1E0000) ==> validMemSetWrAddr is 786432 to 1179647
        awfifo_addr_4k <= AWFIFO_dout(32 downto 12);
        
        process(i_shared_clk)
        begin
            if rising_edge(i_shared_clk) then
                if last_wr_in_SPS_packet = '1' then
                    validMemSetWrEn <= '1';
                    -- 4k block in 1.5 Gbyte, so
                    --  - First buffer is 1.5 GBytes selected via bits 30:12
                    --  - Second buffer is 1.5 GBytes from 3 to 4.5 GByte
                    --  - Third buffer is 1.5 Gbytes from 6 to 7.5 GByte
                    --  (see also comments above)
                    if unsigned(awfifo_addr_4k) < 393216 then
                        validMemSetWrAddr <= awfifo_addr_4k;
                    elsif unsigned(awfifo_addr_4k) < 1179648 then
                        validMemSetWrAddr <= std_logic_vector(unsigned(awfifo_addr_4k) - 393216);
                    else
                        validMemSetWrAddr <= std_logic_vector(unsigned(awfifo_addr_4k) - 786432);
                    end if;
                else
                    validMemSetWrEn <= '0';
                end if;
            end if;
        end process;    
        
        validmemInst : entity ct_lib.corr_ct1_valid_v80
        port map (
            i_clk => i_shared_clk,
            i_rst => AWFIFO_rst,
            o_rstActive => validMemRstActive,
            -- Set valid
            i_setAddr   => validMemSetWrAddr(20 downto 0),  -- in(20:0)
            i_setValid  => validMemSetWrEn,    -- in std_logic;
            o_duplicate => duplicate,          -- out std_logic;
            -- clear valid
            i_clearAddr => validMemWriteAddr(20 downto 0),  -- in(20:0)
            i_clearValid => validMemWrEn,      -- in std_logic;
            -- Read contents
            i_readAddr => validMemReadAddr(20 downto 0),    -- in(20:0)
            o_readData => validMemReadData,     -- out std_logic;
            -- status - high water mark for the set and clear fifos; fifos are 32 deep.
            o_set_hwm   => set_hwm, -- : out std_logic_vector(5 downto 0);
            o_clear_hwm => clear_hwm, --: out std_logic_vector(5 downto 0)
            o_dbg       => validMem_dbg -- out (7:0); debug for the ILA
        );

        readout : entity ct_lib.corr_ct1_readout_v80
        generic map (
            g_GENERATE_ILA          => g_GENERATE_ILA,
            g_SPS_PACKETS_PER_FRAME => 128,
            -- 24 preload + 24 postload for the 49 tap ripple filter
            g_RIPPLE_PRELOAD  => 24, -- integer := 15;
            g_RIPPLE_POSTLOAD => 24  -- integer := 15
        ) port map (
            shared_clk => i_shared_clk, -- in std_logic; Shared memory clock
            i_rst      => AWFIFO_rst,
            -- input signals to trigger reading of a buffer
            i_currentBuffer => current_rd_buffer, -- in(1:0);
            i_readStart => trigger_readout,       -- in std_logic; Pulse to start readout from i_currentBuffer
            i_integration => rd_integration,      -- in(31:0)
            i_Nchannels => NChannels,             -- in(11:0); -- Total number of virtual channels to read out,
            i_clocksPerPacket => clocksPerPacket, -- in(15:0)
            -- Reading polynomial info from the registers
            -- 2 buffers, 10 words per buffer
            --  - U55c version 1024 virtual channels = 20480 words; 
            --  - V80 version 3072 virtual channels, 61440 words;
            o_delayTableAddr => poly_addr,   -- out (15:0);
            i_delayTableData => poly_rdData, -- in (63:0); -- Data from the delay table with 3 cycle latency. 
            -- RFI threshold for this channel.
            o_RFI_rd_addr => RFI_rd_addr,    -- out (11:0);
            i_RFI_rd_data => RFI_rd_data,    -- in (31:0);
            -- Read and write to the valid memory, to check the place we are reading from in the HBM has valid data
            o_validMemReadAddr => validMemReadAddr,   -- out (20:0);   8192 bytes per LFAA packet, 1 GByte of memory, so 1Gbyte/8192 bytes = 2^30/2^13 = 2^17
            o_validMemRdEn     => validMemRdEn,       -- out std_logic; debug, aligned with o_validMemReadAddr
            i_validMemReadData => validMemReadData,   -- in std_logic; read data returned 3 clocks later.
            o_validMemWriteAddr => validMemWriteAddr, -- out (20:0); write always clear the memory (mark the block as invalid).
            o_validMemWrEn      => validMemWrEn,      -- out std_logic;
            -----------------------------------------------------------------------
            -- Data output to the filterbanks
            -- FB_clk  => FB_clk,  -- in std_logic; Interface runs off shared_clk
            o_sof   => sof_int,   -- out std_logic; start of frame.
            o_sofFull => sofFull_int, -- out std_logic; -- start of a full frame, i.e. 283 ms of data. One clock behind o_sof
            o_readoutData => readoutData, -- t_slv_32_arr(11 downto 0);
            -- No need to delay the meta data to align with o_data0, o_valid
            -- The delay through the flattening filter means that o_metaXX will change before o_valid by up to about 30 clocks.
            -- But o_metaXX is only sampled by the filterbank at the start of a packet (i.e. once every 4096 clocks)
            -- So it is ok for it to change ~30 clocks earlier.
            o_meta_delays         => meta_delays_v80_int,         -- out t_CT1_META_delays_arr(11 downto 0); -- defined in DSP_top_pkg.vhd; fields are : HDeltaP(31:0), VDeltaP(31:0), HOffsetP(31:0), VOffsetP(31:0), bad_poly, poly_exists (std_logic)
            o_meta_RFIThresholds  => o_meta_RFIThresholds,  -- out t_slv_32_arr(11 downto 0);
            o_meta_integration    => meta_integration_int,  -- out std_logic_vector(31 downto 0);
            o_meta_ctFrame        => meta_ctFrame_int,      -- out std_logic_vector(1 downto 0); 
            o_meta_virtualChannel => meta_virtualChannel_int, -- out std_logic_vector(11 downto 0); -- first virtual channel output, remaining 3 (U55c) or 11 (V80) are o_meta_VC+1, +2, etc.
            o_meta_valid          => o_meta_valid,          -- out std_logic_vector(11 downto 0); -- Total number of virtual channels need not be a multiple of 12, so individual valid signals here.
            o_lastChannel => lastChannel_int, -- out std_logic; Aligns with o_metaX
            o_valid => validOut, -- out std_logic;
            ------------------------------------------------------------------------
            -- AXI read address and data input buses
            -- ar bus - read address
            o_axi_ar      => m01_axi_ar,         -- out t_axi4_full_addr; read address bus (.valid, .addr(39:0), .len(7:0))
            i_axi_arready => i_m01_axi_arready,  -- in std_logic;
            -- r bus - read data
            i_axi_r       => i_m01_axi_r,        -- in  t_axi4_full_data;
            o_axi_rready  => m01_axi_rready,     -- out std_logic;
            -- Second interface, only used for the v80 version
            o_axi2_ar      => m02_axi_ar,        -- out t_axi4_full_addr; (.valid, .addr(39:0), .len(7:0))
            i_axi2_arready => i_m02_axi_arready, -- in std_logic;
            -- r bus - read data
            i_axi2_r       => i_m02_axi_r,       -- in  t_axi4_full_data;
            o_axi2_rready  => m02_axi_rready,    -- out std_logic;
            ------------------------------------------------------------------------
            -- errors and debug
            -- Flag an error; we were asked to start reading but we haven't finished reading the previous frame.
            o_readOverflow => readOverflow,       -- out std_logic -- pulses high in the shared_clk domain.
            o_Unexpected_rdata => open,   -- out std_logic -- data was returned from the HBM that we didn't expect (i.e. no read request was put in for it)
            o_dataMissing => dataMissing, -- out std_logic -- Pulses once per SPS packet per virtual channel that was read out with no data in the HBM. Only pulses for virtual channels that have a polynomial programmed.
            o_dataMissingVC     => dataMissingVC,     --  out std_logic_vector(3 downto 0);  -- which of the 12 VCs being processed was missing
            o_dataMissingPacket => dataMissingPacket, -- out std_logic_vector(7 downto 0); -- Which packet we are up to reading out, counts from 0x4b downto 0.
            o_dbg_vec   => dbg_vec,       -- out std_logic_vector(255 downto 0);
            o_dbg_valid => dbg_vec_valid,  -- out std_logic
            o_dFIFO_underflow => config_ro.dFIFO_underflow, --  out (11:0); Read of output fifos but they were empty
            -- mismatch between output and expected when sending debug data inserted in lfaaIngest
            o_dbgCheckData => dbgCheckData,  -- out t_slv_32_arr(11:0)
            o_dbgBadData   => dbgBadData,     -- out t_slv_32_arr(11:0)
            o_mismatch_set => config_ro.mismatch_set(11 downto 0),  -- out 11:0;
            i_reset_mismatch => config_rw.reset_mismatch  -- in std_logic
            --o_ar_fsm_dbg => ar_fsm_dbg, --  out std_logic_vector(4 downto 0)
            --o_poly_dbg0 => poly_dbg0, -- out std_logic_vector(31 downto 0);
            --o_poly_dbg1 => poly_dbg1  -- out std_logic_vector(31 downto 0)
        );
        o_meta_delays <= meta_delays_v80_int;
        o_meta_virtualChannel <= meta_virtualChannel_int;
        o_meta_integration <= meta_integration_int;
        o_meta_ctFrame <= meta_ctFrame_int;
        o_lastChannel <= lastChannel_int;
        config_ro.dbgCheckData0 <= dbgCheckData(0);
        config_ro.dbgCheckData1 <= dbgCheckData(1);
        config_ro.dbgCheckData2 <= dbgCheckData(2);
        config_ro.dbgCheckData3 <= dbgCheckData(3);
        config_ro.dbgBadData0 <= dbgBadData(0);
        config_ro.dbgBadData1 <= dbgBadData(1);
        config_ro.dbgBadData2 <= dbgBadData(2);
        config_ro.dbgBadData3 <= dbgBadData(3);
        
        process(i_shared_clk)
        begin
            if rising_edge(i_shared_clk) then
                validOut_del1 <= validOut;
                if validOut = '1' and validOut_del1 = '0' and (unsigned(meta_virtualChannel_int) = 0) then
                    config_ro.vc0_delay <= meta_delays_v80_int(0).HDeltaP;
                    config_ro.vc1_delay <= meta_delays_v80_int(1).HDeltaP;
                    config_ro.vc2_delay <= meta_delays_v80_int(2).HDeltaP;
                    config_ro.vc3_delay <= meta_delays_v80_int(3).HDeltaP;
                    config_ro.vc4_delay <= meta_delays_v80_int(4).HDeltaP;
                    config_ro.vc5_delay <= meta_delays_v80_int(5).HDeltaP;
                    config_ro.vc6_delay <= meta_delays_v80_int(6).HDeltaP;
                    config_ro.vc7_delay <= meta_delays_v80_int(7).HDeltaP;
                    config_ro.vc8_delay <= meta_delays_v80_int(8).HDeltaP;
                    config_ro.vc9_delay <= meta_delays_v80_int(9).HDeltaP;
                    config_ro.vc10_delay <= meta_delays_v80_int(10).HDeltaP;
                    config_ro.vc11_delay <= meta_delays_v80_int(11).HDeltaP;
                end if;
                
                if dataMissing = '1' then
                    missing_history(15 downto 12) <= "0000";
                    missing_history(11 downto 8) <= dataMissingVC;
                    missing_history(7 downto 0) <= dataMissingPacket;
                    missing_history(31 downto 16) <= missing_history(15 downto 0);
                end if;
                config_ro.missing_history <= missing_history;
                
                sof_int_del1 <= sof_int; -- del 1 clock so it aligns with sofFull_int
                if sof_int_del1 = '1' then
                    sof_hold <= '1';
                    if sofFull_int = '1' then
                        total_channels_in_frame <= (others => '0');
                        total_poly_exists <= (others => '0');
                        total_bad_poly <= (others => '0');
                        config_ro.total_channels_readout <= total_channels_in_frame; -- count of virtual channels sent to the filterbank in the previous frame (always a multiple of 12)
                        config_ro.total_poly_exists <= total_poly_exists; -- count of poly existed in the previous frame
                        config_ro.total_bad_poly <= total_bad_poly;  -- count of poly existed but was bad in the previous frame
                    end if;
                    poly_count <= "0000";
                elsif validOut = '1' and validOut_del1 = '0' and sof_hold = '1' then
                    sof_hold <= '0';
                    total_channels_in_frame <= std_logic_vector(unsigned(total_channels_in_frame) + 12);
                    for i in 0 to 11 loop
                        poly_exists(i) <= meta_delays_v80_int(i).poly_exists;
                        bad_poly(i) <= meta_delays_v80_int(i).bad_poly;
                    end loop;
                    poly_count <= "1100";  -- count through the 12 bits in poly_exists, 
                elsif poly_count /= "0000" then
                    poly_count <= std_logic_vector(unsigned(poly_count) - 1);
                    poly_exists(11 downto 0) <= '0' & poly_exists(11 downto 1);
                    bad_poly(11 downto 0) <= '0' & bad_poly(11 downto 1);
                    if poly_exists(0) = '1' then
                        total_poly_exists <= std_logic_vector(unsigned(total_poly_exists) + 1);
                    end if;
                    if poly_exists(0) = '1' and bad_poly(0) = '1' then
                        total_bad_poly <= std_logic_vector(unsigned(total_bad_poly) + 1);
                    end if;
                end if;
                
            end if;
        end process;
        
        ---------------------------------------------------------------------------------------------------
        -- Debug ILAs : input header pattern checker, valid memory, HBM control signals, ct1 output. 
        debug_ila_gen : if g_CT1_DEBUG_ILA generate
            dbg_ila : entity ct_lib.corr_ct1_debug_ila
            port map (
                i_clk        => i_shared_clk,
                i_rst        => i_rst,
                i_data_rst   => data_rst,
                i_shared_rst => i_shared_rst,
                i_full_reset => config_rw.full_reset,
                -- header bus from the ingest
                i_virtualChannel => i_virtualChannel,
                i_packetCount    => i_packetCount,
                i_valid          => i_valid,
                -- input state machine
                i_input_fsm_dbg  => input_fsm_dbg,
                i_input_fsm_busy => input_fsm_busy_dbg,
                i_aw_overflow    => aw_overflow,
                i_ct_buffer      => ct_buffer,
                i_drop_packet    => drop_packet,
                i_ct_eq_current  => ct_eq_current,
                i_ct_eq_next     => ct_eq_next,
                i_ct_eq_previous => ct_eq_previous,
                i_waiting_to_latch_on => waiting_to_latch_on,
                i_running        => running,
                i_current_wr_buffer => current_wr_buffer,
                i_current_rd_buffer => current_rd_buffer,
                i_first_readout  => first_readout,
                i_packet_count_in_buffer => packet_count_in_buffer,
                i_wr_integration => wr_integration,
                i_rd_integration => rd_integration,
                i_trigger_readout => trigger_readout,
                -- aw fifos
                i_awfifo_wrEn     => AWFIFO_wrEn,
                i_awfifo_empty    => AWFIFO_empty,
                i_awfifo2_empty   => AWFIFO2_empty,
                i_awStop          => awStop,
                i_awfifo_wrDataCount  => AWFIFO_WrDataCount,
                i_awfifo2_wrDataCount => AWFIFO2_WrDataCount,
                -- valid memory
                i_vm_set_en    => validMemSetWrEn,
                i_vm_set_addr  => validMemSetWrAddr(20 downto 0),
                i_vm_clr_en    => validMemWrEn,
                i_vm_clr_addr  => validMemWriteAddr(20 downto 0),
                i_vm_rd_en     => validMemRdEn,
                i_vm_rd_addr   => validMemReadAddr(20 downto 0),
                i_vm_rd_data   => validMemReadData,
                i_vm_duplicate => duplicate,
                i_vm_rstActive => validMemRstActive,
                i_vm_set_hwm   => set_hwm,
                i_vm_clear_hwm => clear_hwm,
                i_vm_dbg       => validMem_dbg,
                -- HBM interfaces. 
                -- The aw valid and address are what the aw fifo drives onto o_m01_axi_aw, o_m02_axi_aw (see the aw fifo generates above)
                i_m01_aw_valid => aw_valid_dbg,
                i_m01_awready  => i_m01_axi_awready,
                i_m01_aw_addr  => aw_addr_dbg,
                i_m01_b_valid  => i_m01_axi_b.valid,
                i_m01_b_resp   => i_m01_axi_b.resp,
                i_m01_ar_valid => m01_axi_ar.valid,
                i_m01_arready  => i_m01_axi_arready,
                i_m01_ar_addr  => m01_axi_ar.addr,
                i_m01_ar_len   => m01_axi_ar.len,
                i_m01_r_valid  => i_m01_axi_r.valid,
                i_m01_r_last   => i_m01_axi_r.last,
                i_m01_r_resp   => i_m01_axi_r.resp,
                i_m01_rready   => m01_axi_rready,
                i_m01_rst_dbg  => m01_axi_rst_dbg,
                i_m02_aw_valid => aw2_valid_dbg,
                i_m02_awready  => i_m02_axi_awready,
                i_m02_b_valid  => i_m02_axi_b.valid,
                i_m02_b_resp   => i_m02_axi_b.resp,
                i_m02_ar_valid => m02_axi_ar.valid,
                i_m02_arready  => i_m02_axi_arready,
                i_m02_r_valid  => i_m02_axi_r.valid,
                i_m02_r_last   => i_m02_axi_r.last,
                i_m02_r_resp   => i_m02_axi_r.resp,
                i_m02_rready   => m02_axi_rready,
                i_m02_rst_dbg  => m02_axi_rst_dbg,
                -- output of ct1
                i_o_sof        => sof_int,
                i_o_sofFull    => sofFull_int,
                i_o_valid      => validOut,
                i_o_lastChannel => lastChannel_int,
                i_meta_virtualChannel => meta_virtualChannel_int,
                i_meta_ctFrame     => meta_ctFrame_int,
                i_meta_integration => meta_integration_int,
                -- readout flags
                i_dataMissing     => dataMissing,
                i_dataMissingVC   => dataMissingVC,
                i_dataMissingPacket => dataMissingPacket,
                i_readOverflow    => readoverflow,
                i_readOverflow_set => readOverflow_set,
                i_dFIFO_underflow => config_ro.dFIFO_underflow,
                -- status counters
                i_missing_count      => missing_count,
                i_duplicate_count    => duplicate_count,
                i_early_or_late_count => early_or_late_count,
                i_pre_latch_on_count => pre_latch_on_count,
                i_input_packets      => input_packets
            );
            input_fsm_busy_dbg <= '0' when input_fsm = idle else '1';
            aw_valid_dbg  <= not AWFIFO_empty;
            aw2_valid_dbg <= not AWFIFO2_empty;
            aw_addr_dbg <= x"0" & AWFIFO_dout(35 downto 1) & '0';
        end generate;
        
    end generate;
    ----------------------------------------------------------------------------
    
    flati : entity ct_lib.flattening_wrapper
    port map (
        clk => i_shared_clk,
        clkx2 => i_shared_clkx2,
        -----------------------------------------------------------
        -- Data in
        i_sof     => sof_int,     -- in std_logic;
        i_sofFull => sofFull_int, -- in std_logic;
        i_data    => readoutData(3 downto 0), -- in t_slv_32_arr(3 downto 0);
        i_valid   => validOut,    -- in std_logic;
        i_flatten_select => config_rw.ripple_select, -- in (1:0); -- 0 = identity, "01" = TPM 16d, "10" = TPM 18a
        -----------------------------------------------------------
        -- Data out
        o_HPol0   => data0, -- out t_slv_16_arr(1 downto 0);
        o_VPol0   => data1, -- out t_slv_16_arr(1 downto 0);
        o_HPol1   => data2, -- out t_slv_16_arr(1 downto 0);
        o_VPol1   => data3, -- out t_slv_16_arr(1 downto 0);
        o_HPol2   => data4, -- out t_slv_16_arr(1 downto 0);
        o_VPol2   => data5, -- out t_slv_16_arr(1 downto 0);
        o_HPol3   => data6, -- out t_slv_16_arr(1 downto 0);
        o_Vpol3   => data7, -- out t_slv_16_arr(1 downto 0);
        o_valid   => validOut_final, --  out std_logic
        -- sof and sofFull need to be delayed by the latency of the flattening filter (27 clocks), so they don't overlap with 
        -- the end of the data from the previous frame
        -- The 27 clock latency is dependent on the xilinx FIR IP block, and is just the latency from valid in going high to
        -- valid out going high from that block. Latency for the first frame is higher because it includes loading the preload data.
        o_sof     => o_sof,
        o_sofFUll => o_sofFull
    );
    
    v80flatgen : if (C_TARGET_DEVICE = "V80") generate
        flat2i : entity ct_lib.flattening_wrapper
        port map (
            clk => i_shared_clk,
            clkx2 => i_shared_clkx2,
            -----------------------------------------------------------
            -- Data in
            i_sof     => sof_int,     -- in std_logic;
            i_sofFull => sofFull_int, -- in std_logic;
            i_data    => readoutData(7 downto 4), -- in t_slv_32_arr(3 downto 0);
            i_valid   => validOut,    -- in std_logic;
            i_flatten_select => config_rw.ripple_select, -- in (1:0); -- 0 = identity, "01" = TPM 16d, "10" = TPM 18a
            -----------------------------------------------------------
            -- Data out
            o_HPol0   => data8, -- out t_slv_16_arr(1 downto 0);
            o_VPol0   => data9, -- out t_slv_16_arr(1 downto 0);
            o_HPol1   => data10, -- out t_slv_16_arr(1 downto 0);
            o_VPol1   => data11, -- out t_slv_16_arr(1 downto 0);
            o_HPol2   => data12, -- out t_slv_16_arr(1 downto 0);
            o_VPol2   => data13, -- out t_slv_16_arr(1 downto 0);
            o_HPol3   => data14, -- out t_slv_16_arr(1 downto 0);
            o_Vpol3   => data15, -- out t_slv_16_arr(1 downto 0);
            o_valid   => open, --  out std_logic
            -- sof and sofFull need to be delayed by the latency of the flattening filter (27 clocks), so they don't overlap with 
            -- the end of the data from the previous frame
            -- The 27 clock latency is dependent on the xilinx FIR IP block, and is just the latency from valid in going high to
            -- valid out going high from that block. Latency for the first frame is higher because it includes loading the preload data.
            o_sof     => open,
            o_sofFUll => open
        );

        flat3i : entity ct_lib.flattening_wrapper
        port map (
            clk => i_shared_clk,
            clkx2 => i_shared_clkx2,
            -----------------------------------------------------------
            -- Data in
            i_sof     => sof_int,     -- in std_logic;
            i_sofFull => sofFull_int, -- in std_logic;
            i_data    => readoutData(11 downto 8), -- in t_slv_32_arr(3 downto 0);
            i_valid   => validOut,    -- in std_logic;
            i_flatten_select => config_rw.ripple_select, -- in (1:0); -- 0 = identity, "01" = TPM 16d, "10" = TPM 18a
            -----------------------------------------------------------
            -- Data out
            o_HPol0   => data16, -- out t_slv_16_arr(1 downto 0);
            o_VPol0   => data17, -- out t_slv_16_arr(1 downto 0);
            o_HPol1   => data18, -- out t_slv_16_arr(1 downto 0);
            o_VPol1   => data19, -- out t_slv_16_arr(1 downto 0);
            o_HPol2   => data20, -- out t_slv_16_arr(1 downto 0);
            o_VPol2   => data21, -- out t_slv_16_arr(1 downto 0);
            o_HPol3   => data22, -- out t_slv_16_arr(1 downto 0);
            o_Vpol3   => data23, -- out t_slv_16_arr(1 downto 0);
            o_valid   => open, --  out std_logic
            -- sof and sofFull need to be delayed by the latency of the flattening filter (27 clocks), so they don't overlap with 
            -- the end of the data from the previous frame
            -- The 27 clock latency is dependent on the xilinx FIR IP block, and is just the latency from valid in going high to
            -- valid out going high from that block. Latency for the first frame is higher because it includes loading the preload data.
            o_sof     => open,
            o_sofFUll => open
        );        
        
    end generate;
    
    u55cflatgen : if (C_TARGET_DEVICE = "U55") generate
        data8 <= (others => (others => '0'));
        data9 <= (others => (others => '0'));
        data10 <= (others => (others => '0'));
        data11 <= (others => (others => '0'));
        data12 <= (others => (others => '0'));
        data13 <= (others => (others => '0'));
        data14 <= (others => (others => '0'));
        data15 <= (others => (others => '0'));
        data16 <= (others => (others => '0'));
        data17 <= (others => (others => '0'));
        data18 <= (others => (others => '0'));
        data19 <= (others => (others => '0'));
        data20 <= (others => (others => '0'));
        data21 <= (others => (others => '0'));
        data22 <= (others => (others => '0'));
        data23 <= (others => (others => '0'));
    end generate;
    
    o_data(0) <= data0(1) & data0(0);
    o_data(1) <= data1(1) & data1(0);
    o_data(2) <= data2(1) & data2(0);
    o_data(3) <= data3(1) & data3(0);
    o_data(4) <= data4(1) & data4(0);
    o_data(5) <= data5(1) & data5(0);
    o_data(6) <= data6(1) & data6(0);
    o_data(7) <= data7(1) & data7(0);
    o_data(8) <= data8(1) & data8(0);
    o_data(9) <= data9(1) & data9(0);
    o_data(10) <= data10(1) & data10(0);
    o_data(11) <= data11(1) & data11(0);
    o_data(12) <= data12(1) & data12(0);
    o_data(13) <= data13(1) & data13(0);
    o_data(14) <= data14(1) & data14(0);
    o_data(15) <= data15(1) & data15(0);
    o_data(16) <= data16(1) & data16(0);
    o_data(17) <= data17(1) & data17(0);
    o_data(18) <= data18(1) & data18(0);
    o_data(19) <= data19(1) & data19(0);
    o_data(20) <= data20(1) & data20(0);
    o_data(21) <= data21(1) & data21(0);
    o_data(22) <= data22(1) & data22(0);
    o_data(23) <= data23(1) & data23(0);
    
    o_valid <= validOut_final;
    
    o_m01_axi_rready <= m01_axi_rready;
    o_m01_axi_ar <= m01_axi_ar;
    o_m02_axi_rready <= m02_axi_rready;
    o_m02_axi_ar <= m02_axi_ar;
    
    o_m02_axi_rready <= m02_axi_rready;
    o_m02_axi_ar <= m02_axi_ar;
    
    -- Everything on the same clock domain;
    process(i_shared_clk)
    begin
        if rising_edge(i_shared_clk) then
            AWFIFO_rst_del1 <= AWFIFO_rst;
            AWFIFO_rst_del2 <= AWFIFO_rst_del1;
            FBClk_rst <= AWFIFO_rst_del1 and (not AWFIFO_rst_del2);
        end if;
    end process;
    
    -- Count valid blocks output to the filterbanks for each channel
    process(i_shared_clk)
    begin
        if rising_edge(i_shared_clk) then
            validOutdel <= validOut;
            
            outputCountRdDat <= output_count_out.rd_dat;
            
            -- fsm to go through and do read-modify-write for each of the output channels to count valid packets.
            if FBClk_rst = '1' then
                validBlocks_fsm <= clear_all_start;
            else
                case validBlocks_fsm is
                    when idle =>
                        if validOut = '1' and validOutdel = '0' then
                            chan0 <= meta01.virtualChannel(9 downto 0);
                            chan1 <= meta23.virtualChannel(9 downto 0);
                            chan2 <= meta45.virtualChannel(9 downto 0);
                            chan3 <= meta67.virtualChannel(9 downto 0);
                            if readoutData(0)(7 downto 0) = "10000000" then
                                -- first sample in the packet is flagged,
                                -- either data was missing or it is RFI
                                ok0 <= '0';
                            else
                                ok0 <= '1';
                            end if;
                            if readoutData(1)(7 downto 0) = "10000000" then
                                ok1 <= '0';
                            else
                                ok1 <= '1';
                            end if;
                            if readoutData(2)(7 downto 0) = "10000000" then
                                ok2 <= '0';
                            else
                                ok2 <= '1';
                            end if;
                            if readoutData(3)(7 downto 0) = "10000000" then
                                ok3 <= '0';
                            else
                                ok3 <= '1';
                            end if;
                            validBlocks_fsm <= readChan0;
                        end if;
                        outputCountWrEn <= '0';
                        
                    when clear_all_start =>
                        outputCountAddr <= (others => '0');
                        outputCountWrData <= (others => '0');
                        outputCountWrEn <= '1';
                        validBlocks_fsm <= clear_all_run;
                        
                    when clear_all_run => 
                        outputCountAddr <= std_logic_vector(unsigned(outputCountAddr) + 1);
                        if outputCountAddr = "1111111111" then
                            validBlocks_fsm <= idle;
                            outputCountWrEn <= '0';
                        end if;
                        
                    when readChan0 =>
                        validBlocks_fsm <= readChan0Wait0;
                        outputCountAddr <= chan0;
                        outputCountWrEn <= '0';
                    
                    when readChan0Wait0 =>  -- address to the memory is correct for chan0 in this state
                        validBlocks_fsm <= readChan0Wait1;
                        outputCountWrEn <= '0';
                    
                    when readChan0Wait1 =>
                        validBlocks_fsm <= readChan0Wait2;
                        outputCountWrEn <= '0';
                    
                    when readChan0Wait2 =>
                        validBlocks_fsm <= writeChan0;
                        outputCountWrEn <= '0';
                    
                    when writeChan0 =>   -- read data for chan0 is valid in this state.
                        validBlocks_fsm <= readChan1;
                        outputCountWrData <= std_logic_vector(unsigned(outputCountRdDat) + 1);
                        outputCountWrEn <= ok0;
                        
                    when readChan1 =>
                        validBlocks_fsm <= readChan1Wait0;
                        outputCountWrEn <= '0';
                        outputCountAddr <= chan1;
                    
                    when readChan1Wait0 =>
                        validBlocks_fsm <= readChan1Wait1;
                        outputCountWrEn <= '0';
                    
                    when readChan1Wait1 =>
                        validBlocks_fsm <= readChan1Wait2;
                        outputCountWrEn <= '0';
                    
                    when readChan1Wait2 =>
                        validBlocks_fsm <= writeChan1;
                        outputCountWrEn <= '0';
                        
                    when writeChan1 =>
                        validBlocks_fsm <= readChan2;
                        outputCountWrData <= std_logic_vector(unsigned(outputCountRdDat) + 1);
                        outputCountWrEn <= ok1;
                    
                    when readChan2 =>
                        validBlocks_fsm <= readChan2Wait0;
                        outputCountWrEn <= '0';
                        outputCountAddr <= chan2;
                    
                    when readChan2Wait0 =>
                        validBlocks_fsm <= readChan2Wait1;
                        outputCountWrEn <= '0';
                    
                    when readChan2Wait1 =>
                        validBlocks_fsm <= readChan2Wait2;
                        outputCountWrEn <= '0';
                    
                    when readChan2Wait2 =>
                        validBlocks_fsm <= writeChan2;
                        outputCountWrEn <= '0';
                    
                    when writeChan2 =>
                        validBlocks_fsm <= readChan3;
                        outputCountWrData <= std_logic_vector(unsigned(outputCountRdDat) + 1);
                        outputCountWrEn <= ok2;
                    
                    when readChan3 =>
                        validBlocks_fsm <= readChan3Wait0;
                        outputCountWrEn <= '0';
                        outputCountAddr <= chan3;
                    
                    when readChan3Wait0 =>
                        validBlocks_fsm <= readChan3Wait1;
                        outputCountWrEn <= '0';
                    
                    when readChan3Wait1 =>
                        validBlocks_fsm <= readChan3Wait2;
                        outputCountWrEn <= '0';
                    
                    when readChan3Wait2 =>
                        validBlocks_fsm <= writeChan3;
                        outputCountWrEn <= '0';
                    
                    when writeChan3 =>
                        validBlocks_fsm <= idle;
                        outputCountWrData <= std_logic_vector(unsigned(outputCountRdDat) + 1);
                        outputCountWrEn <= ok3;
                        
                    when others =>
                        validBlocks_fsm <= idle;
                end case;
            end if;
        end if;
    end process;
    
    output_count_in.adr <= outputCountAddr;
    output_count_in.wr_dat <= outputCountWrData;
    output_count_in.wr_en <= outputCountWrEn;
    output_count_in.rd_en <= '1';
    output_count_in.clk <= i_shared_clk;
    output_count_in.rst <= '0';

    -------------------------------------------------------------------------
    -- debug data dump to the HBM
    process(i_shared_clk)
    begin
        if rising_edge(i_shared_clk) then
            if poly_dbg_wrEn = '1' then
                poly_wr_occurred <= '1';
                poly_wr_addr <= poly_dbg_wraddr;
            elsif dbg_vec_valid = '1' then
                poly_wr_occurred <= '0';
            end if;
            
        end if;
    end process;
    
    dbg_vec_final(175 downto 0)   <= dbg_vec(175 downto 0);
    dbg_vec_final(191 downto 176) <= poly_wr_occurred & poly_wr_addr;
    dbg_vec_final(255 downto 192) <= dbg_vec(255 downto 192);
    
    
    -- Alternate set of signals for the HBM ILA
    process(i_shared_clk)
    begin
        if rising_edge(i_shared_clk) then
            uptime <= std_logic_vector(unsigned(uptime) + 1);
            
            if sof_int = '1' then
                time_since_sof <= (others => '0');
            else
                time_since_sof <= std_logic_vector(unsigned(time_since_sof) + 1);
            end if;
            
            if soffull_int = '1' then
                time_since_sofFull <= (others => '0');
            else
                time_since_sofFull <= std_logic_vector(unsigned(time_since_sofFull) + 1);
            end if;
            
            if data_Rst = '1' then
                time_since_data_rst <= (others => '0');
            elsif time_since_data_rst /= x"ffffffff" then
                time_since_data_rst <= std_logic_vector(unsigned(time_since_data_rst) + 1);
            end if;
            
            if dbg_hbm_reset = '1' then
                time_since_hbm_rst <= (others => '0');
            elsif time_since_hbm_rst /= x"ffffffff" then
                time_since_hbm_rst <= std_logic_vector(unsigned(time_since_hbm_rst) + 1);
            end if;
            
            if i_valid = '1' then
                time_since_ivalid <= (others => '0');
            elsif time_since_ivalid /= x"ffffffff" then
                time_since_ivalid <= std_logic_vector(unsigned(time_since_ivalid) + 1);
            end if;
            
--            if validOut = '1' and validOutdel = '0' then
--                dbg_vec2(15 downto 0) <= meta01.virtualChannel(15 downto 0);
--                dbg_vec2(31 downto 16) <= meta01.integration(15 downto 0);
--                dbg_vec2(33 downto 32) <= meta01.ctframe;
--                dbg_vec2(34) <= dbg_rd_tracker_bad;
--                dbg_vec2(35) <= dbg_wr_tracker_bad;
--                dbg_vec2(36) <= waiting_to_latch_on;
--                dbg_vec2(37) <= running;
--                dbg_vec2(38) <= readOverflow_set;
--                dbg_vec2(39) <= readoverflow;
--                dbg_vec2(51 downto 40) <= dbg_wr_tracker;
--                dbg_vec2(55 downto 52) <= "0000";
--                dbg_vec2(103 downto 64) <= uptime;
--                dbg_vec2(127 downto 104) <= time_since_sof(23 downto 0);
--                dbg_vec2(159 downto 128) <= time_since_sofFull(31 downto 0);
--                dbg_vec2(191 downto 160) <= time_since_data_rst(31 downto 0);
--                dbg_vec2(223 downto 192) <= time_since_hbm_rst(31 downto 0);
--                dbg_vec2(227 downto 224) <= dbg_hbm_reset_fsm;
--                dbg_vec2(228) <= '1';
--                dbg_vec2(231 downto 229) <= "000";
--                dbg_vec2(255 downto 232) <= time_since_ivalid(31 downto 8);
--                dbg_vec2_valid <= '1';
--            elsif validOut = '0' and validOutDel = '1' then
--                -- Falling edge of validOut
--                dbg_vec2(34) <= dbg_rd_tracker_bad;
--                dbg_vec2(35) <= dbg_wr_tracker_bad;
--                dbg_vec2(36) <= waiting_to_latch_on;
--                dbg_vec2(37) <= running;
--                dbg_vec2(38) <= readOverflow_set;
--                dbg_vec2(39) <= readoverflow;
--                dbg_vec2(51 downto 40) <= dbg_wr_tracker;
--                dbg_vec2(55 downto 52) <= "0000";
--                dbg_vec2(103 downto 64) <= uptime;
--                dbg_vec2(127 downto 104) <= time_since_sof(23 downto 0);
--                dbg_vec2(159 downto 128) <= time_since_sofFull(31 downto 0);
--                dbg_vec2(191 downto 160) <= time_since_data_rst(31 downto 0);
--                dbg_vec2(223 downto 192) <= time_since_hbm_rst(31 downto 0);
--                dbg_vec2(227 downto 224) <= dbg_hbm_reset_fsm;
--                dbg_vec2(228) <= '0';
--                dbg_vec2(231 downto 229) <= "000";
--                dbg_vec2(255 downto 232) <= time_since_ivalid(31 downto 8);
--                dbg_vec2_valid <= '1';
--            else
--                dbg_vec2_valid <= '0';
--            end if;
            
            if ((validOut = '1' and validOutdel = '0') or i_axi_dbg_valid = '1') then
                dbg_vec2(15 downto 0) <= meta01.virtualChannel(15 downto 0);
                dbg_vec2(31 downto 16) <= meta01.integration(15 downto 0);
                dbg_vec2(33 downto 32) <= meta01.ctframe;
                dbg_vec2(34) <= dbg_rd_tracker_bad;
                dbg_vec2(35) <= dbg_wr_tracker_bad;
                dbg_vec2(36) <= waiting_to_latch_on;
                dbg_vec2(37) <= running;
                dbg_vec2(38) <= readOverflow_set;
                dbg_vec2(39) <= readoverflow;
                dbg_vec2(51 downto 40) <= dbg_wr_tracker;
                dbg_vec2(52) <= validOut;
                dbg_vec2(53) <= validOutDel;
                dbg_vec2(54) <= i_axi_dbg_valid;
                dbg_vec2(55) <= '0';
                dbg_vec2(103 downto 64) <= uptime;
                dbg_vec2(127 downto 104) <= time_since_sof(23 downto 0);
                dbg_vec2(255 downto 128) <= i_axi_dbg;
                dbg_vec2_valid <= '1';
            elsif ((validOut = '0' and validOutDel = '1') or i_axi_dbg_valid = '1') then
                -- Falling edge of validOut
                dbg_vec2(31 downto 0) <= time_since_data_rst(31 downto 0);
                dbg_vec2(34) <= dbg_rd_tracker_bad;
                dbg_vec2(35) <= dbg_wr_tracker_bad;
                dbg_vec2(36) <= waiting_to_latch_on;
                dbg_vec2(37) <= running;
                dbg_vec2(38) <= readOverflow_set;
                dbg_vec2(39) <= readoverflow;
                dbg_vec2(51 downto 40) <= dbg_wr_tracker;
                dbg_vec2(52) <= validOut;
                dbg_vec2(53) <= validOutDel;
                dbg_vec2(54) <= i_axi_dbg_valid;
                dbg_vec2(55) <= '0';
                dbg_vec2(103 downto 64) <= uptime;
                dbg_vec2(127 downto 104) <= time_since_sofFull(23 downto 0);
                dbg_vec2(255 downto 128) <= i_axi_dbg;
                dbg_vec2_valid <= '1';
            else
                dbg_vec2_valid <= '0';
            end if;            
            
            
        end if;
    end process;
    
    
    
    hbm_ila_geni : if (not g_INCLUDE_SPS_MONITOR) generate
        hbm_ilai : entity ct_lib.hbm_ila
        port map (
            dsp_clk    => i_shared_clk, -- : in std_logic;
            -- 16 bytes of debug data, and valid.
            i_ila_data       => dbg_vec2, -- dbg_vec_final, -- in std_logic_vector(255 downto 0);
            i_ila_data_valid => dbg_vec2_valid, -- dbg_vec_valid, -- in std_logic;
            o_hbm_addr       => hbm_ila_addr, -- out std_logic_vector(31 downto 0); -- Address we are up to in the HBM.
            -- Write out to the HBM
            -- write address buses : out t_axi4_full_addr(.valid, .addr(39:0), .len(7:0))
            axi_clk  => i_shared_clk, -- in std_logic;
            axi_rst  => i_shared_rst, -- in std_logic;
            o_HBM_axi_aw      => m06_axi_aw,      -- out t_axi4_full_addr;
            i_HBM_axi_awready => i_m06_axi_awready, -- in std_logic;
            -- w data buses : out t_axi4_full_data(.valid, .data(511:0), .last, .resp(1:0))
            o_HBM_axi_w       => m06_axi_w, -- out t_axi4_full_data;
            i_HBM_axi_wready  => i_m06_axi_wready  -- in std_logic  -- in std_logic;
        );
        
        o_m06_axi_aw <= m06_axi_aw;
        o_m06_axi_w <= m06_axi_w;
    end generate;
    
    hbm_no_ila_geni : if (g_INCLUDE_SPS_MONITOR) generate
        -- If sps monitor is included, then hbm ila is not, so just tie off the HBM interface signals.
        o_m06_axi_aw.valid <= '0';
        o_m06_axi_aw.addr <= (others => '0');
        o_m06_axi_aw.len <= (others => '0');
        o_m06_axi_w.valid <= '0';
        o_m06_axi_w.data <= (others => '0');
        o_m06_axi_w.last <= '0';
        o_m06_axi_w.resp <= (others => '0');
    end generate;
    
    -- never read the debug memory
    o_m06_axi_ar.valid <= '0';
    o_m06_axi_ar.addr <= (others => '0');
    o_m06_axi_ar.len <= (others => '0');
    o_m06_axi_rready <= '1';
    
--    HBM_ila_ila : ila_beamData
--    port map (
--        clk => i_shared_clk,   -- IN STD_LOGIC;
--        probe0(31 downto 0) => dbg_vec_final(31 downto 0), --  IN STD_LOGIC_VECTOR(119 DOWNTO 0)
--        probe0(63 downto 32) => m06_axi_w.data(31 downto 0),
--        probe0(95 downto 64) => hbm_ila_addr(31 downto 0),
--        probe0(96) => dbg_vec_valid,
--        probe0(97) => i_m06_axi_awready,
--        probe0(98) => i_m06_axi_wready,
--        probe0(99) => m06_axi_aw.valid,
--        probe0(100) => m06_axi_w.valid,
--        probe0(119 downto 101) => m06_axi_aw.addr(18 downto 0)
--    );
    
    ---------------------------------------------------------------------------
    -- debug ILA
    process(i_shared_clk)
    begin
        if rising_edge(i_shared_clk) then
            
            dbg_input_fsm_dbg <= input_fsm_dbg;
            dbg_running <= running;
            dbg_wr_buffer <= current_wr_buffer;
            dbg_first_readout <= first_readout;
            dbg_waiting_to_latch_on <= waiting_to_latch_on;
            dbg_readOverflow_set <= readOverflow_set;
            dbg_readoverflow <= readoverflow;
            dbg_chan0 <= meta01.virtualChannel(9 downto 0);
            dbg_integration <= wr_integration; -- (31:0); integration in units of 849ms relative to the epoch.
            --dbg_ctFrame <= FBctFrame; -- 2 bits
            dbg_o_valid <= validOut;
            dbg_sof_int <= sof_int;
            dbg_sofFull_int <= sofFull_int;
            
            dbg_hbm_aw_valid <= not AWFIFO_empty;
            dbg_hbm_aw_ready <= i_m01_axi_awready;
            
            dbg_hbm_r_valid <= i_m01_axi_r.valid;
            dbg_hbm_r_ready <= m01_axi_rready; -- out std_logic;
            
            dbg_hbm_ar_addr <= m01_axi_ar.addr(31 downto 0);
            dbg_hbm_ar_valid <= m01_axi_ar.valid;
            dbg_hbm_ar_ready <= i_m01_axi_arready;
            
            dbg_rd_tracker_bad <= i_m01_axi_rst_dbg(0);
            dbg_wr_tracker_bad <= i_m01_axi_rst_dbg(1);
            dbg_wr_tracker <= i_m01_axi_rst_dbg(27 downto 16);
            
            dbg_hbm_reset <= i_m01_axi_rst_dbg(2);
            dbg_hbm_reset_fsm <= i_m01_axi_rst_dbg(31 downto 28);
            
        end if;
    end process;
    
--debug_ila_gen : if g_GENERATE_ILA GENERATE    
--    ct2_ila : ila_120_16k
--    port map (
--       clk => i_shared_clk,
--       probe0(0) => data_rst,
--       probe0(5 downto 1) => dbg_input_fsm_dbg,
--       probe0(6) => dbg_running,
--       probe0(8 downto 7) => dbg_wr_buffer,
--       probe0(9) => dbg_first_readout,
--       probe0(10) => dbg_waiting_to_latch_on,
--       probe0(11) => dbg_readOverflow_set,
--       probe0(12) => dbg_readoverflow,
--       probe0(22 downto 13) => dbg_chan0,
--       probe0(35 downto 23) => dbg_integration(12 downto 0),
       
--       probe0(39 downto 36) => dbg_hbm_reset_fsm,
--       probe0(40) => dbg_hbm_reset,
--       probe0(41) => dbg_rd_tracker_bad,
--       probe0(42) => dbg_wr_tracker_bad,
--       probe0(54 downto 43) => dbg_wr_tracker,
       
--       probe0(56 downto 55) => "00",
--       probe0(57) => dbg_o_valid,
--       probe0(58) => dbg_sof_int,
--       probe0(59) => dbg_sofFull_int,
--       probe0(91 downto 60) => time_since_sofFull,
--       probe0(92) => dbg_hbm_aw_valid,
--       probe0(93) => dbg_hbm_aw_ready,
--       probe0(94) => dbg_hbm_r_valid,
--       probe0(95) => dbg_hbm_r_ready,
--       probe0(96) => dbg_hbm_ar_valid,
--       probe0(97) => dbg_hbm_ar_ready,
--       probe0(119 downto 98) => dbg_hbm_ar_addr(31 downto 10)
--    );
--END GENERATE;    
    
end Behavioral;
