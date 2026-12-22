----------------------------------------------------------------------------------
-- Module Name: corr_ct1_debug_ila - Behavioral
-- Description:
--   Debug ILAs for corner turn 1. Everything runs on one clock (the shared memory clock).
--   Instantiated from corr_ct1_top when the generic g_CT1_DEBUG_ILA is true.
--
--   Contains :
--     - corr_ct1_input_check : checks that the i_virtualChannel/i_packetCount/i_valid headers from the
--                              ingest follow the expected regular pattern.
--     - logic to diagnose "error_input_overflow" (i_valid while the input state machine is busy)
--     - two ILAs (ila_ct1_a, ila_ct1_b), each 16384 deep.
--       Both have the same 16 bit "probe0" containing the key trigger bits, so either ILA can be
--       used to trigger on any of them. Use the "trigger in/out" cross-trigger in the hardware manager
--       to capture both at the same time.
--
--   ILA A : input side
--       probe0 : key trigger bits (common to both ILAs, see below)
--       probe1 : input header stream, input state machine, buffer/frame, aw fifos  (114 bits)
--       probe2 : input pattern checker details (70 bits)
--       probe3 : error_input_overflow diagnostics (155 bits)
--   ILA B : memory and output side
--       probe0 : key trigger bits (common to both ILAs, see below)
--       probe1 : valid memory (88 bits)
--       probe2 : HBM aw and ar/r control signals (102 bits). The write response (b_valid, b_resp) is not included,
--                it is on a different clock.
--       probe3 : output of ct1 (o_valid, o_lastChannel, meta), readout flags, status counters (90 bits)
--
--   Each signal is wired directly to its own probe bit(s) (see the port maps at the end of the file), so the signal
--   names are what appear in the ILA probe file. Signals in probe0 are not repeated in the other probes.
--
--   All probes are registered inside this module, so they are all aligned in time with each other
--   (all signals are delayed by 1 clock).
--   The ILAs use the IP created in designs/correlator_v80/src_v80/ip/correlator.tcl
--   (widths in that file must match the widths used here)
--
--   probe0 trigger bits (same bit positions in both ILAs)
--     0  : pat_err         any pattern error in the input headers
--     1  : err_vc_jump     virtual channel did not increment by 1 within a packet count
--     2  : err_pc_jump     packet count changed by something other than +1
--     3  : err_group_start virtual channel after a packet count increment was not the first virtual channel
--     4  : err_group_len   number of virtual channels in the previous packet count was not the same as previous groups
--     5  : err_dup         header is an exact repeat of the previous header
--     6  : aw_overflow     the "error_input_overflow" register
--     7  : ovf_event       i_valid while the input state machine was not idle (This sets aw_overflow)
--     8  : dataMissing     readout reported missing data
--     9  : vm_rd_zero      the valid memory read returned 0 (i.e. data not valid) for a read by the readout
--     10 : readOverflow    readout overflow pulse
--     11 : sof             o_sof
--     12 : sofFull         o_sofFull
--     13 : i_valid         header valid
--     14 : vm_dup          valid memory reported a duplicate set
--     15 : data_rst        reset of the data path
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity corr_ct1_debug_ila is
    port (
        i_clk : in std_logic;
        -- resets
        i_rst        : in std_logic;  -- i_rst input to ct1
        i_data_rst   : in std_logic;  -- internal data path reset (registered version of i_rst)
        i_shared_rst : in std_logic;
        i_full_reset : in std_logic;  -- register config_rw.full_reset
        -- header bus from the ingest
        i_virtualChannel : in std_logic_vector(15 downto 0);
        i_packetCount    : in std_logic_vector(47 downto 0);
        i_valid          : in std_logic;
        -- input state machine
        i_input_fsm_dbg  : in std_logic_vector(4 downto 0);
        i_input_fsm_busy : in std_logic; -- input_fsm /= idle. (i_valid while this is high sets aw_overflow)
        i_aw_overflow    : in std_logic; -- the register "error_input_overflow"
        i_ct_buffer      : in std_logic_vector(1 downto 0);
        i_drop_packet    : in std_logic;
        i_ct_eq_current  : in std_logic;
        i_ct_eq_next     : in std_logic;
        i_ct_eq_previous : in std_logic;
        i_waiting_to_latch_on : in std_logic;
        i_running        : in std_logic;
        i_current_wr_buffer : in std_logic_vector(1 downto 0);
        i_current_rd_buffer : in std_logic_vector(1 downto 0);
        i_first_readout  : in std_logic;
        i_packet_count_in_buffer : in std_logic_vector(6 downto 0);
        i_wr_integration : in std_logic_vector(31 downto 0);
        i_rd_integration : in std_logic_vector(31 downto 0);
        i_trigger_readout : in std_logic;
        -- aw fifos
        i_awfifo_wrEn     : in std_logic;
        i_awfifo_empty    : in std_logic;
        i_awfifo2_empty   : in std_logic;
        i_awStop          : in std_logic;
        i_awfifo_wrDataCount  : in std_logic_vector(9 downto 0);
        i_awfifo2_wrDataCount : in std_logic_vector(9 downto 0);
        -- valid memory
        i_vm_set_en    : in std_logic;
        i_vm_set_addr  : in std_logic_vector(20 downto 0);
        i_vm_clr_en    : in std_logic;
        i_vm_clr_addr  : in std_logic_vector(20 downto 0);
        i_vm_rd_en     : in std_logic;    -- same clock as i_vm_rd_addr
        i_vm_rd_addr   : in std_logic_vector(20 downto 0);
        i_vm_rd_data   : in std_logic;    -- 5 clocks after i_vm_rd_addr
        i_vm_duplicate : in std_logic;
        i_vm_rstActive : in std_logic;
        i_vm_set_hwm   : in std_logic_vector(5 downto 0);
        i_vm_clear_hwm : in std_logic_vector(5 downto 0);
        i_vm_dbg       : in std_logic_vector(7 downto 0);
        -- HBM interface 1 (and 2)
        i_m01_aw_valid : in std_logic;
        i_m01_awready  : in std_logic;
        i_m01_aw_addr  : in std_logic_vector(39 downto 0);
        i_m01_ar_valid : in std_logic;
        i_m01_arready  : in std_logic;
        i_m01_ar_addr  : in std_logic_vector(39 downto 0);
        i_m01_ar_len   : in std_logic_vector(7 downto 0);
        i_m01_r_valid  : in std_logic;
        i_m01_r_last   : in std_logic;
        i_m01_r_resp   : in std_logic_vector(1 downto 0);
        i_m01_rready   : in std_logic;
        i_m01_rst_dbg  : in std_logic_vector(31 downto 0);
        i_m02_aw_valid : in std_logic;
        i_m02_awready  : in std_logic;
        i_m02_ar_valid : in std_logic;
        i_m02_arready  : in std_logic;
        i_m02_r_valid  : in std_logic;
        i_m02_r_last   : in std_logic;
        i_m02_r_resp   : in std_logic_vector(1 downto 0);
        i_m02_rready   : in std_logic;
        i_m02_rst_dbg  : in std_logic_vector(31 downto 0);
        -- output of ct1
        i_o_sof        : in std_logic;
        i_o_sofFull    : in std_logic;
        i_o_valid      : in std_logic;
        i_o_lastChannel : in std_logic;
        i_meta_virtualChannel : in std_logic_vector(11 downto 0);
        i_meta_ctFrame    : in std_logic_vector(1 downto 0);
        i_meta_integration : in std_logic_vector(31 downto 0);
        -- readout flags
        i_dataMissing     : in std_logic;
        i_dataMissingVC   : in std_logic_vector(3 downto 0);
        i_dataMissingPacket : in std_logic_vector(7 downto 0);
        i_readOverflow    : in std_logic;
        i_readOverflow_set : in std_logic;
        i_dFIFO_underflow : in std_logic_vector(11 downto 0);
        -- status counters
        i_missing_count      : in std_logic_vector(31 downto 0);
        i_duplicate_count    : in std_logic_vector(31 downto 0);
        i_early_or_late_count : in std_logic_vector(31 downto 0);
        i_pre_latch_on_count : in std_logic_vector(31 downto 0);
        i_input_packets      : in std_logic_vector(31 downto 0)
    );
end corr_ct1_debug_ila;

architecture Behavioral of corr_ct1_debug_ila is

    -- IP created in designs/correlator_v80/src_v80/ip/correlator.tcl
    COMPONENT ila_ct1_a
    PORT (
        clk    : IN STD_LOGIC;
        probe0 : IN STD_LOGIC_VECTOR(15 DOWNTO 0);
        probe1 : IN STD_LOGIC_VECTOR(113 DOWNTO 0);
        probe2 : IN STD_LOGIC_VECTOR(69 DOWNTO 0);
        probe3 : IN STD_LOGIC_VECTOR(154 DOWNTO 0)
    );
    END COMPONENT;

    COMPONENT ila_ct1_b
    PORT (
        clk    : IN STD_LOGIC;
        probe0 : IN STD_LOGIC_VECTOR(15 DOWNTO 0);
        probe1 : IN STD_LOGIC_VECTOR(87 DOWNTO 0);
        probe2 : IN STD_LOGIC_VECTOR(101 DOWNTO 0);
        probe3 : IN STD_LOGIC_VECTOR(89 DOWNTO 0)
    );
    END COMPONENT;

    -- input pattern checker outputs
    signal chk_err, chk_err_vc_jump, chk_err_pc_jump, chk_err_group_start, chk_err_group_len, chk_err_dup : std_logic;
    signal chk_err_sticky : std_logic_vector(4 downto 0);
    signal chk_err_count : std_logic_vector(15 downto 0);
    signal chk_delta_vc, chk_delta_pc : std_logic_vector(7 downto 0);
    signal chk_learned : std_logic;
    signal chk_vc_first, chk_vc_last : std_logic_vector(15 downto 0);
    signal chk_valid_width : std_logic_vector(3 downto 0);
    signal chk_multi_clk_valid : std_logic;
    signal chk_valid_gap, chk_valid_gap_min : std_logic_vector(15 downto 0);

    -- registered (delayed by 1 clock) copies of the inputs
    signal rst_d, data_rst_d, shared_rst_d, full_reset_d : std_logic;
    signal valid_d : std_logic;
    signal vc_d : std_logic_vector(15 downto 0);
    signal pc_d : std_logic_vector(47 downto 0);
    signal fsm_dbg_d : std_logic_vector(4 downto 0);
    signal aw_overflow_d : std_logic;
    signal ct_buffer_d : std_logic_vector(1 downto 0);
    signal drop_packet_d, ct_eq_current_d, ct_eq_next_d, ct_eq_previous_d : std_logic;
    signal waiting_to_latch_on_d, running_d : std_logic;
    signal current_wr_buffer_d, current_rd_buffer_d : std_logic_vector(1 downto 0);
    signal first_readout_d : std_logic;
    signal packet_count_in_buffer_d : std_logic_vector(6 downto 0);
    signal wr_integration_d, rd_integration_d : std_logic_vector(7 downto 0);
    signal trigger_readout_d : std_logic;
    signal awfifo_wrEn_d, awfifo_empty_d, awfifo2_empty_d, awStop_d : std_logic;
    signal awfifo_wrDataCount_d, awfifo2_wrDataCount_d : std_logic_vector(9 downto 0);

    signal vm_set_en_d, vm_clr_en_d, vm_rd_data_d, vm_dup_d, vm_rstActive_d : std_logic;
    signal vm_set_addr_d, vm_clr_addr_d : std_logic_vector(20 downto 0);
    signal vm_set_hwm_d, vm_clear_hwm_d : std_logic_vector(5 downto 0);
    signal vm_dbg_d : std_logic_vector(7 downto 0);
    -- read enable and address delayed to line up with the read data (5 clocks later, +1 for the debug register)
    type t_rd_addr_pipe is array(0 to 4) of std_logic_vector(20 downto 0);
    signal vm_rd_addr_pipe : t_rd_addr_pipe;
    signal vm_rd_en_pipe : std_logic_vector(4 downto 0);
    signal vm_rd_en_aligned : std_logic;                       -- read enable, aligned with vm_rd_data_d
    signal vm_rd_addr_aligned : std_logic_vector(20 downto 0); -- read address, aligned with vm_rd_data_d
    signal vm_rd_en_d : std_logic;
    signal vm_rd_zero_d : std_logic;

    signal m01_aw_valid_d, m01_awready_d, m01_ar_valid_d, m01_arready_d, m01_r_valid_d, m01_r_last_d, m01_rready_d : std_logic;
    signal m01_aw_addr_d : std_logic_vector(20 downto 0);
    signal m01_r_resp_d : std_logic_vector(1 downto 0);
    signal m01_ar_addr_d : std_logic_vector(23 downto 0);
    signal m01_ar_len_d : std_logic_vector(3 downto 0);
    signal m01_rst_dbg_d : std_logic_vector(31 downto 0);
    signal m02_aw_valid_d, m02_awready_d, m02_ar_valid_d, m02_arready_d, m02_r_valid_d, m02_r_last_d, m02_rready_d : std_logic;
    signal m02_r_resp_d : std_logic_vector(1 downto 0);
    signal m02_rst_dbg_d : std_logic_vector(2 downto 0);

    signal o_sof_d, o_sofFull_d, o_valid_d, o_lastChannel_d : std_logic;
    signal meta_virtualChannel_d : std_logic_vector(11 downto 0);
    signal meta_ctFrame_d : std_logic_vector(1 downto 0);
    signal meta_integration_d : std_logic_vector(7 downto 0);
    signal dataMissing_d, readOverflow_d, readOverflow_set_d : std_logic;
    signal dataMissingVC_d : std_logic_vector(3 downto 0);
    signal dataMissingPacket_d : std_logic_vector(7 downto 0);
    signal dFIFO_underflow_d : std_logic_vector(11 downto 0);
    signal missing_count_d, duplicate_count_d, early_or_late_count_d, pre_latch_on_count_d, input_packets_d : std_logic_vector(7 downto 0);

    -- error_input_overflow diagnostics
    signal ovf_event : std_logic := '0';
    signal ovf_count : std_logic_vector(15 downto 0) := (others => '0');
    signal since_rst : std_logic_vector(19 downto 0) := (others => '0');
    signal seen_data_rst : std_logic := '0';
    signal valid_before_rst_count : std_logic_vector(7 downto 0) := (others => '0');
    signal ovf_first_seen : std_logic := '0';
    signal ovf_first_fsm : std_logic_vector(4 downto 0) := (others => '0');
    signal ovf_first_since_rst : std_logic_vector(19 downto 0) := (others => '0');
    signal ovf_first_width : std_logic_vector(3 downto 0) := (others => '0');
    signal ovf_first_gap : std_logic_vector(15 downto 0) := (others => '0');
    signal ovf_first_seen_rst : std_logic := '0';
    signal ovf_first_rst_flags : std_logic_vector(2 downto 0) := (others => '0');
    signal ovf_first_waiting : std_logic := '0';
    signal ovf_first_vc : std_logic_vector(11 downto 0) := (others => '0');
    signal ovf_first_pc : std_logic_vector(6 downto 0) := (others => '0');


begin

    chk : entity work.corr_ct1_input_check
    port map (
        i_clk => i_clk,
        i_rst => i_data_rst,
        i_virtualChannel => i_virtualChannel,
        i_packetCount    => i_packetCount,
        i_valid          => i_valid,
        o_err => chk_err,
        o_err_vc_jump => chk_err_vc_jump,
        o_err_pc_jump => chk_err_pc_jump,
        o_err_group_start => chk_err_group_start,
        o_err_group_len => chk_err_group_len,
        o_err_dup => chk_err_dup,
        o_err_sticky => chk_err_sticky,
        o_err_count => chk_err_count,
        o_delta_vc => chk_delta_vc,
        o_delta_pc => chk_delta_pc,
        o_learned => chk_learned,
        o_vc_first => chk_vc_first,
        o_vc_last => chk_vc_last,
        o_valid_width => chk_valid_width,
        o_multi_clk_valid => chk_multi_clk_valid,
        o_valid_gap => chk_valid_gap,
        o_valid_gap_min => chk_valid_gap_min
    );

    ----------------------------------------------------------------------------
    -- error_input_overflow diagnostics.
    -- In corr_ct1_top :
    --      if (i_valid = '1' and input_fsm /= idle) then aw_overflow <= '1';   (not while data_rst is high)
    -- which is ovf_event.
    -- Things that could cause it :
    --   - i_valid high for more than one clock (the second clock of i_valid sees the state machine busy) : see width/multi_clk
    --   - headers arriving closer together than the state machine takes to process them : see valid_gap
    --   - headers arriving before the first reset, or while the reset is being released : see seen_data_rst, since_rst, rst flags
    --   - state machine stuck : see the state in ovf_first_fsm, and fsm_dbg in probe1.
    -- The "ovf_first_*" registers capture the state at the first event after the FPGA was configured,
    -- (they are NOT cleared by reset) so can be inspected whenever the ILA is armed, even if the event
    -- was long before.
    process(i_clk)
    begin
        if rising_edge(i_clk) then
            ovf_event <= i_valid and i_input_fsm_busy and (not i_data_rst);

            if i_data_rst = '1' then
                seen_data_rst <= '1';
                since_rst <= (others => '0');
                ovf_count <= (others => '0');
            else
                if since_rst /= x"FFFFF" then
                    since_rst <= std_logic_vector(unsigned(since_rst) + 1);
                end if;
                if ovf_event = '1' and ovf_count /= x"FFFF" then
                    ovf_count <= std_logic_vector(unsigned(ovf_count) + 1);
                end if;
            end if;

            if i_valid = '1' and seen_data_rst = '0' and valid_before_rst_count /= x"FF" then
                valid_before_rst_count <= std_logic_vector(unsigned(valid_before_rst_count) + 1);
            end if;

            -- ovf_event and the checker outputs are all 1 clock after i_valid, so the checker values
            -- (width, gap) correspond to the header that caused the event.
            if ovf_event = '1' and ovf_first_seen = '0' then
                ovf_first_seen <= '1';
                ovf_first_fsm <= fsm_dbg_d;
                ovf_first_since_rst <= since_rst;
                ovf_first_width <= chk_valid_width;
                ovf_first_gap <= chk_valid_gap;
                ovf_first_seen_rst <= seen_data_rst;
                ovf_first_rst_flags <= rst_d & data_rst_d & full_reset_d;
                ovf_first_waiting <= waiting_to_latch_on_d;
                ovf_first_vc <= vc_d(11 downto 0);
                ovf_first_pc <= pc_d(6 downto 0);
            end if;
        end if;
    end process;

    ----------------------------------------------------------------------------
    -- Register everything, so all the ILA probes have an identical, registered, one clock latency
    process(i_clk)
    begin
        if rising_edge(i_clk) then
            rst_d <= i_rst;
            data_rst_d <= i_data_rst;
            shared_rst_d <= i_shared_rst;
            full_reset_d <= i_full_reset;
            valid_d <= i_valid;
            vc_d <= i_virtualChannel;
            pc_d <= i_packetCount;
            fsm_dbg_d <= i_input_fsm_dbg;
            aw_overflow_d <= i_aw_overflow;
            ct_buffer_d <= i_ct_buffer;
            drop_packet_d <= i_drop_packet;
            ct_eq_current_d <= i_ct_eq_current;
            ct_eq_next_d <= i_ct_eq_next;
            ct_eq_previous_d <= i_ct_eq_previous;
            waiting_to_latch_on_d <= i_waiting_to_latch_on;
            running_d <= i_running;
            current_wr_buffer_d <= i_current_wr_buffer;
            current_rd_buffer_d <= i_current_rd_buffer;
            first_readout_d <= i_first_readout;
            packet_count_in_buffer_d <= i_packet_count_in_buffer;
            wr_integration_d <= i_wr_integration(7 downto 0);
            rd_integration_d <= i_rd_integration(7 downto 0);
            trigger_readout_d <= i_trigger_readout;
            awfifo_wrEn_d <= i_awfifo_wrEn;
            awfifo_empty_d <= i_awfifo_empty;
            awfifo2_empty_d <= i_awfifo2_empty;
            awStop_d <= i_awStop;
            awfifo_wrDataCount_d <= i_awfifo_wrDataCount;
            awfifo2_wrDataCount_d <= i_awfifo2_wrDataCount;

            vm_set_en_d <= i_vm_set_en;
            vm_set_addr_d <= i_vm_set_addr;
            vm_clr_en_d <= i_vm_clr_en;
            vm_clr_addr_d <= i_vm_clr_addr;
            vm_rd_data_d <= i_vm_rd_data;
            vm_dup_d <= i_vm_duplicate;
            vm_rstActive_d <= i_vm_rstActive;
            vm_set_hwm_d <= i_vm_set_hwm;
            vm_clear_hwm_d <= i_vm_clear_hwm;
            vm_dbg_d <= i_vm_dbg;
            vm_rd_en_d <= i_vm_rd_en;
            -- The read data arrives 5 clocks after the read address.
            -- vm_rd_data_d is 1 clock later again, so delay the address by 6 clocks in total.
            vm_rd_en_pipe(0) <= i_vm_rd_en;
            vm_rd_addr_pipe(0) <= i_vm_rd_addr;
            for i in 1 to 4 loop
                vm_rd_en_pipe(i) <= vm_rd_en_pipe(i-1);
                vm_rd_addr_pipe(i) <= vm_rd_addr_pipe(i-1);
            end loop;
            -- vm_rd_en_pipe(4) is the read enable 5 clocks after the address, i.e. aligned with i_vm_rd_data.
            vm_rd_zero_d <= vm_rd_en_pipe(4) and (not i_vm_rd_data);
            vm_rd_en_aligned <= vm_rd_en_pipe(4);
            vm_rd_addr_aligned <= vm_rd_addr_pipe(4);

            m01_aw_valid_d <= i_m01_aw_valid;
            m01_awready_d <= i_m01_awready;
            m01_aw_addr_d <= i_m01_aw_addr(32 downto 12);
            m01_ar_valid_d <= i_m01_ar_valid;
            m01_arready_d <= i_m01_arready;
            m01_ar_addr_d <= i_m01_ar_addr(32 downto 9);
            m01_ar_len_d <= i_m01_ar_len(3 downto 0);
            m01_r_valid_d <= i_m01_r_valid;
            m01_r_last_d <= i_m01_r_last;
            m01_r_resp_d <= i_m01_r_resp;
            m01_rready_d <= i_m01_rready;
            m01_rst_dbg_d <= i_m01_rst_dbg;
            m02_aw_valid_d <= i_m02_aw_valid;
            m02_awready_d <= i_m02_awready;
            m02_ar_valid_d <= i_m02_ar_valid;
            m02_arready_d <= i_m02_arready;
            m02_r_valid_d <= i_m02_r_valid;
            m02_r_last_d <= i_m02_r_last;
            m02_r_resp_d <= i_m02_r_resp;
            m02_rready_d <= i_m02_rready;
            m02_rst_dbg_d <= i_m02_rst_dbg(2 downto 0);

            o_sof_d <= i_o_sof;
            o_sofFull_d <= i_o_sofFull;
            o_valid_d <= i_o_valid;
            o_lastChannel_d <= i_o_lastChannel;
            meta_virtualChannel_d <= i_meta_virtualChannel;
            meta_ctFrame_d <= i_meta_ctFrame;
            meta_integration_d <= i_meta_integration(7 downto 0);
            dataMissing_d <= i_dataMissing;
            dataMissingVC_d <= i_dataMissingVC;
            dataMissingPacket_d <= i_dataMissingPacket;
            readOverflow_d <= i_readOverflow;
            readOverflow_set_d <= i_readOverflow_set;
            dFIFO_underflow_d <= i_dFIFO_underflow;
            missing_count_d <= i_missing_count(7 downto 0);
            duplicate_count_d <= i_duplicate_count(7 downto 0);
            early_or_late_count_d <= i_early_or_late_count(7 downto 0);
            pre_latch_on_count_d <= i_pre_latch_on_count(7 downto 0);
            input_packets_d <= i_input_packets(7 downto 0);

        end if;
    end process;

    -- Every signal is wired directly to its own bit(s) of an ILA probe (no intermediate vectors), so the
    -- signal names appear in the ILA probe file (.ltx) instead of probe1[114:0] etc.
    -- Bit 0 of each probe is the first signal listed.

    ila_a : ila_ct1_a
    port map (
        clk => i_clk,
        probe0(0) => chk_err,
        probe0(1) => chk_err_vc_jump,
        probe0(2) => chk_err_pc_jump,
        probe0(3) => chk_err_group_start,
        probe0(4) => chk_err_group_len,
        probe0(5) => chk_err_dup,
        probe0(6) => aw_overflow_d,
        probe0(7) => ovf_event,
        probe0(8) => dataMissing_d,
        probe0(9) => vm_rd_zero_d,
        probe0(10) => readOverflow_d,
        probe0(11) => o_sof_d,
        probe0(12) => o_sofFull_d,
        probe0(13) => valid_d,
        probe0(14) => vm_dup_d,
        probe0(15) => data_rst_d,
        probe1(15 downto 0) => vc_d,
        probe1(47 downto 16) => pc_d(31 downto 0),
        probe1(52 downto 48) => fsm_dbg_d,
        probe1(54 downto 53) => ct_buffer_d,
        probe1(55) => drop_packet_d,
        probe1(56) => ct_eq_current_d,
        probe1(57) => ct_eq_next_d,
        probe1(58) => ct_eq_previous_d,
        probe1(59) => waiting_to_latch_on_d,
        probe1(60) => running_d,
        probe1(62 downto 61) => current_wr_buffer_d,
        probe1(64 downto 63) => current_rd_buffer_d,
        probe1(65) => first_readout_d,
        probe1(72 downto 66) => packet_count_in_buffer_d,
        probe1(80 downto 73) => wr_integration_d,
        probe1(88 downto 81) => rd_integration_d,
        probe1(89) => trigger_readout_d,
        probe1(90) => awfifo_wrEn_d,
        probe1(91) => awfifo_empty_d,
        probe1(92) => awfifo2_empty_d,
        probe1(93) => awStop_d,
        probe1(103 downto 94) => awfifo_wrDataCount_d,
        probe1(113 downto 104) => awfifo2_wrDataCount_d,
        probe2(4 downto 0) => chk_err_sticky,
        probe2(20 downto 5) => chk_err_count,
        probe2(28 downto 21) => chk_delta_vc,
        probe2(36 downto 29) => chk_delta_pc,
        probe2(37) => chk_learned,
        probe2(53 downto 38) => chk_vc_first,
        probe2(69 downto 54) => chk_vc_last,
        probe3(3 downto 0) => chk_valid_width,
        probe3(4) => chk_multi_clk_valid,
        probe3(20 downto 5) => chk_valid_gap,
        probe3(36 downto 21) => chk_valid_gap_min,
        probe3(56 downto 37) => since_rst,
        probe3(72 downto 57) => ovf_count,
        probe3(73) => rst_d,
        probe3(74) => shared_rst_d,
        probe3(75) => full_reset_d,
        probe3(76) => seen_data_rst,
        probe3(84 downto 77) => valid_before_rst_count,
        probe3(85) => ovf_first_seen,
        probe3(90 downto 86) => ovf_first_fsm,
        probe3(110 downto 91) => ovf_first_since_rst,
        probe3(114 downto 111) => ovf_first_width,
        probe3(130 downto 115) => ovf_first_gap,
        probe3(131) => ovf_first_seen_rst,
        probe3(134 downto 132) => ovf_first_rst_flags,
        probe3(135) => ovf_first_waiting,
        probe3(147 downto 136) => ovf_first_vc,
        probe3(154 downto 148) => ovf_first_pc
    );

    ila_b : ila_ct1_b
    port map (
        clk => i_clk,
        probe0(0) => chk_err,
        probe0(1) => chk_err_vc_jump,
        probe0(2) => chk_err_pc_jump,
        probe0(3) => chk_err_group_start,
        probe0(4) => chk_err_group_len,
        probe0(5) => chk_err_dup,
        probe0(6) => aw_overflow_d,
        probe0(7) => ovf_event,
        probe0(8) => dataMissing_d,
        probe0(9) => vm_rd_zero_d,
        probe0(10) => readOverflow_d,
        probe0(11) => o_sof_d,
        probe0(12) => o_sofFull_d,
        probe0(13) => valid_d,
        probe0(14) => vm_dup_d,
        probe0(15) => data_rst_d,
        probe1(0) => vm_set_en_d,
        probe1(21 downto 1) => vm_set_addr_d,
        probe1(22) => vm_clr_en_d,
        probe1(43 downto 23) => vm_clr_addr_d,
        probe1(44) => vm_rd_en_aligned,
        probe1(65 downto 45) => vm_rd_addr_aligned,
        probe1(66) => vm_rd_data_d,
        probe1(67) => vm_rstActive_d,
        probe1(73 downto 68) => vm_set_hwm_d,
        probe1(79 downto 74) => vm_clear_hwm_d,
        probe1(87 downto 80) => vm_dbg_d,
        probe2(0) => m01_aw_valid_d,
        probe2(1) => m01_awready_d,
        probe2(22 downto 2) => m01_aw_addr_d,
        probe2(23) => m01_ar_valid_d,
        probe2(24) => m01_arready_d,
        probe2(48 downto 25) => m01_ar_addr_d,
        probe2(52 downto 49) => m01_ar_len_d,
        probe2(53) => m01_r_valid_d,
        probe2(54) => m01_r_last_d,
        probe2(56 downto 55) => m01_r_resp_d,
        probe2(57) => m01_rready_d,
        probe2(89 downto 58) => m01_rst_dbg_d,
        probe2(90) => m02_aw_valid_d,
        probe2(91) => m02_awready_d,
        probe2(92) => m02_ar_valid_d,
        probe2(93) => m02_arready_d,
        probe2(94) => m02_r_valid_d,
        probe2(95) => m02_r_last_d,
        probe2(97 downto 96) => m02_r_resp_d,
        probe2(98) => m02_rready_d,
        probe2(101 downto 99) => m02_rst_dbg_d,
        probe3(0) => o_valid_d,
        probe3(1) => o_lastChannel_d,
        probe3(13 downto 2) => meta_virtualChannel_d,
        probe3(15 downto 14) => meta_ctFrame_d,
        probe3(23 downto 16) => meta_integration_d,
        probe3(27 downto 24) => dataMissingVC_d,
        probe3(35 downto 28) => dataMissingPacket_d,
        probe3(36) => readOverflow_set_d,
        probe3(48 downto 37) => dFIFO_underflow_d,
        probe3(49) => vm_rd_en_d,
        probe3(57 downto 50) => missing_count_d,
        probe3(65 downto 58) => duplicate_count_d,
        probe3(73 downto 66) => early_or_late_count_d,
        probe3(81 downto 74) => pre_latch_on_count_d,
        probe3(89 downto 82) => input_packets_d
    );


end Behavioral;
