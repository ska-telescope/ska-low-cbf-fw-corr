----------------------------------------------------------------------------------
-- Testbench for corr_ct1_input_check
--   Self checking, prints "TEST PASSED" / "TEST FAILED".
--   Header pattern : within a packetCount virtualChannel counts up by one (g_NVC values per packetCount), 
--   then packetCount increments by one.
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity corr_ct1_input_check_tb is
end corr_ct1_input_check_tb;

architecture sim of corr_ct1_input_check_tb is

    signal clk : std_logic := '0';
    signal done : boolean := false;
    signal rst : std_logic := '0';
    signal vc : std_logic_vector(15 downto 0) := (others => '0');
    signal pc : std_logic_vector(47 downto 0) := (others => '0');
    signal valid : std_logic := '0';
    signal err, err_vc, err_pc, err_gs, err_gl, err_dup, multi : std_logic;
    signal sticky : std_logic_vector(4 downto 0);
    signal err_count : std_logic_vector(15 downto 0);
    signal delta_vc, delta_pc : std_logic_vector(7 downto 0);
    signal learned : std_logic;
    signal vc_first, vc_last, gap, gap_min : std_logic_vector(15 downto 0);
    signal width : std_logic_vector(3 downto 0);
    
    -- counts of pulses
    signal n_err, n_vc, n_pc, n_gs, n_gl, n_dup, n_multi : integer := 0;
    signal last_delta_vc, last_delta_pc : integer := 0;
    
begin
    
    clk <= not clk after 5 ns when not done else clk;
    
    dut : entity work.corr_ct1_input_check
    port map (
        i_clk => clk, i_rst => rst,
        i_virtualChannel => vc, i_packetCount => pc, i_valid => valid,
        o_err => err, o_err_vc_jump => err_vc, o_err_pc_jump => err_pc, o_err_group_start => err_gs, 
        o_err_group_len => err_gl, o_err_dup => err_dup,
        o_err_sticky => sticky, o_err_count => err_count,
        o_delta_vc => delta_vc, o_delta_pc => delta_pc,
        o_learned => learned, o_vc_first => vc_first, o_vc_last => vc_last,
        o_valid_width => width, o_multi_clk_valid => multi, o_valid_gap => gap, o_valid_gap_min => gap_min
    );
    
    process(clk)
    begin
        if rising_edge(clk) then
            if err = '1' then n_err <= n_err + 1; end if;
            if err_vc = '1' then n_vc <= n_vc + 1; last_delta_vc <= to_integer(signed(delta_vc)); end if;
            if err_pc = '1' then n_pc <= n_pc + 1; last_delta_pc <= to_integer(signed(delta_pc)); end if;
            if err_gs = '1' then n_gs <= n_gs + 1; end if;
            if err_gl = '1' then n_gl <= n_gl + 1; end if;
            if err_dup = '1' then n_dup <= n_dup + 1; end if;
            if multi = '1' then n_multi <= n_multi + 1; end if;
            -- any individual error means err must be set at the same time
            if (err_vc or err_pc or err_gs or err_gl or err_dup) = '1' and err = '0' then
                report "ERROR: err not set along with specific error" severity error;
            end if;
        end if;
    end process;
    
    stim : process
        variable failures : integer := 0;
        
        procedure check(cond : boolean; msg : string) is
        begin
            if not cond then
                failures := failures + 1;
                report "FAIL: " & msg severity error;
            end if;
        end procedure;
        
        procedure clocks(n : integer) is
        begin
            for i in 1 to n loop
                wait until rising_edge(clk);
            end loop;
        end procedure;
        
        -- send one header, then wait "gap" clocks (total spacing between the valid pulses = spacing)
        procedure hdr(v : integer; p : integer; spacing : integer) is
        begin
            wait until rising_edge(clk);
            vc <= std_logic_vector(to_unsigned(v, 16));
            pc <= std_logic_vector(to_unsigned(p, 48));
            valid <= '1';
            wait until rising_edge(clk);
            valid <= '0';
            clocks(spacing - 2);
        end procedure;
        
        -- a group of headers for one packetCount : vc from v0 to v1 inclusive.
        procedure send_group(v0 : integer; v1 : integer; p : integer) is
        begin
            for v in v0 to v1 loop
                hdr(v, p, 20);
            end loop;
        end procedure;
        
        procedure do_reset is
        begin
            wait until rising_edge(clk);
            rst <= '1';
            clocks(3);
            rst <= '0';
            clocks(3);
        end procedure;
        
        -- snapshot of counters, so that each test just checks the difference
        variable b_err, b_vc, b_pc, b_gs, b_gl, b_dup, b_multi : integer;
        procedure snap is
        begin
            clocks(3);
            b_err := n_err; b_vc := n_vc; b_pc := n_pc; b_gs := n_gs; b_gl := n_gl; b_dup := n_dup; b_multi := n_multi;
        end procedure;
        procedure expect(e_vc : integer; e_pc : integer; e_gs : integer; e_gl : integer; e_dup : integer; what : string) is
        begin
            clocks(5);
            check(n_vc - b_vc = e_vc, what & " : vc_jump count " & integer'image(n_vc - b_vc) & " expected " & integer'image(e_vc));
            check(n_pc - b_pc = e_pc, what & " : pc_jump count " & integer'image(n_pc - b_pc) & " expected " & integer'image(e_pc));
            check(n_gs - b_gs = e_gs, what & " : group_start count " & integer'image(n_gs - b_gs) & " expected " & integer'image(e_gs));
            check(n_gl - b_gl = e_gl, what & " : group_len count " & integer'image(n_gl - b_gl) & " expected " & integer'image(e_gl));
            check(n_dup - b_dup = e_dup, what & " : dup count " & integer'image(n_dup - b_dup) & " expected " & integer'image(e_dup));
            check(n_err - b_err = e_vc + e_pc + e_gs + e_gl + e_dup, what & " : total error count (each header gives at most one err pulse)");
        end procedure;
    begin
        rst <= '1';
        clocks(5);
        rst <= '0';
        clocks(5);
        
        ------------------------------------------------------------------
        report "Test 1 : perfectly regular, 10 VCs (3..12) per packetCount, 20 packetCounts";
        snap;
        for p in 1000 to 1019 loop
            send_group(3, 12, p);
        end loop;
        expect(0, 0, 0, 0, 0, "regular");
        check(learned = '1', "pattern learned");
        check(unsigned(vc_first) = 3 and unsigned(vc_last) = 12, "learned vc_first/vc_last");
        check(unsigned(gap) = 20, "valid gap = 20, got " & integer'image(to_integer(unsigned(gap))));
        check(unsigned(gap_min) = 20, "valid gap min = 20, got " & integer'image(to_integer(unsigned(gap_min))));
        check(unsigned(err_count) = 0 and sticky = "00000", "no sticky errors");
        
        ------------------------------------------------------------------
        report "Test 2 : reset in the middle of a group, first group is partial";
        do_reset;
        snap;
        send_group(7, 12, 2000);   -- partial first group
        for p in 2001 to 2010 loop
            send_group(3, 12, p);
        end loop;
        expect(0, 0, 0, 0, 0, "partial first group");
        check(unsigned(vc_first) = 3 and unsigned(vc_last) = 12, "learned vc_first/vc_last after partial first group");
        
        ------------------------------------------------------------------
        report "Test 3 : virtual channel skips one value (6 -> 8)";
        do_reset;
        send_group(3, 12, 3000);
        send_group(3, 12, 3001);
        snap;
        send_group(3, 6, 3002);
        send_group(8, 12, 3002);
        send_group(3, 12, 3003);
        expect(1, 0, 0, 0, 0, "vc skip");
        check(last_delta_vc = 1, "delta_vc for skip of 1, got " & integer'image(last_delta_vc));
        check(sticky(0) = '1', "sticky vc_jump");
        
        ------------------------------------------------------------------
        report "Test 4 : virtual channel goes backwards (7 -> 5)";
        snap;
        send_group(3, 7, 3004);
        send_group(5, 12, 3004);
        send_group(3, 12, 3005);
        expect(1, 0, 0, 0, 0, "vc backwards");
        check(last_delta_vc = -3, "delta_vc for backwards, got " & integer'image(last_delta_vc));
        
        ------------------------------------------------------------------
        report "Test 5 : repeated header";
        snap;
        send_group(3, 7, 3006);
        send_group(7, 12, 3006);
        send_group(3, 12, 3007);
        expect(0, 0, 0, 0, 1, "duplicate");
        
        ------------------------------------------------------------------
        report "Test 6 : packetCount jumps by 2";
        snap;
        send_group(3, 12, 3008);
        send_group(3, 12, 3010);   -- skipped 3009
        send_group(3, 12, 3011);
        expect(0, 1, 0, 0, 0, "pc +2");
        check(last_delta_pc = 1, "delta_pc for jump of +2, got " & integer'image(last_delta_pc));
        
        report "Test 7 : packetCount goes backwards";
        snap;
        send_group(3, 12, 3012);
        send_group(3, 12, 3011);
        send_group(3, 12, 3012);
        send_group(3, 12, 3013);
        expect(0, 1, 0, 0, 0, "pc backwards");   -- going back is one jump, going forward again by 1 from there is fine
        
        ------------------------------------------------------------------
        report "Test 8 : short group (last virtual channel missing)";
        snap;
        send_group(3, 12, 3014);
        send_group(3, 11, 3015);   -- 12 is missing 
        send_group(3, 12, 3016);
        expect(0, 0, 0, 1, 0, "short group");
        
        report "Test 9 : group starts with the wrong virtual channel";
        snap;
        send_group(3, 12, 3017);
        send_group(4, 12, 3018);   -- 3 is missing from the start of the group 
        send_group(3, 12, 3019);
        expect(0, 0, 1, 0, 0, "group start");
        
        report "Test 10 : whole group missing";
        snap;
        send_group(3, 12, 3020);
        send_group(3, 12, 3022);
        expect(0, 1, 0, 0, 0, "group missing");
        
        ------------------------------------------------------------------
        report "Test 11 : i_valid held high for two clocks";
        do_reset;
        send_group(3, 12, 4000);
        send_group(3, 12, 4001);
        snap;
        wait until rising_edge(clk);
        vc <= std_logic_vector(to_unsigned(3, 16));
        pc <= std_logic_vector(to_unsigned(4002, 48));
        valid <= '1';
        wait until rising_edge(clk);
        wait until rising_edge(clk);
        valid <= '0';
        clocks(30);
        check(n_multi - b_multi = 1, "multi clock valid pulse count " & integer'image(n_multi - b_multi));
        check(n_dup - b_dup = 1, "multi clock valid with the same data flags a duplicate");
        
        ------------------------------------------------------------------
        report "Test 12 : i_valid pulse spacing tracked";
        do_reset;
        snap;
        for p in 5000 to 5002 loop
            for v in 0 to 4 loop
                hdr(v, p, 7);
            end loop;
        end loop;
        clocks(10);
        check(unsigned(gap) = 7, "gap 7, got " & integer'image(to_integer(unsigned(gap))));
        check(unsigned(gap_min) = 7, "gap_min 7, got " & integer'image(to_integer(unsigned(gap_min))));
        hdr(0, 5003, 5);
        hdr(1, 5003, 20);
        clocks(5);
        check(unsigned(gap_min) = 5, "gap_min 5 after a closer pair, got " & integer'image(to_integer(unsigned(gap_min))));
        
        ------------------------------------------------------------------
        report "Test 13 : reset clears sticky bits and the count";
        do_reset;
        check(sticky = "00000" and unsigned(err_count) = 0 and learned = '0', "reset clears sticky, error count and learned");
        
        clocks(10);
        if failures = 0 then
            report "TEST PASSED" severity note;
        else
            report "TEST FAILED : " & integer'image(failures) & " failures" severity error;
        end if;
        done <= true;
        wait;
    end process;
    
end sim;
