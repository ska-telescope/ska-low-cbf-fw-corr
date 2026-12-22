----------------------------------------------------------------------------------
-- Testbench for corr_ct1_valid_v80
--
-- Self-checking. A bit-accurate reference model (a 1,310,720 element std_logic
-- vector) is held inside the stimulus process. Requests are issued, the design is
-- allowed to drain (each set/clear takes ~7 clocks to process, FIFOs are 32 deep),
-- and the contents are then read back through the read port and compared to the model.
--
-- Read port checking is cycle accurate : every read issued carries an expected value
-- ('0', '1' or '-' for don't care) and the value is compared C_RD_LAT clocks later.
--
-- Tests
--   T1  Reset, o_rstActive length, whole memory reads back as zero, hwm = 0
--   T2  Every bit of first/middle/last word, URAM block boundaries, set then clear
--   T3  Duplicate flag (o_duplicate) behaviour, clear of an unset bit
--   T4  Read latency, back-to-back reads with alternating data, random reads
--   T5  Bursts of sets, bursts of clears (including back-to-back), mixed set+clear bursts
--   T6  Set and clear on the same clock (different words, same word, same address)
--   T7  Random batches of set/clear/duplicate to a small group of words
--   T8  Reads running continuously while the same word is being modified
--   T9  FIFO high water marks, FIFO overflow
--   T10 Reset of dirty memory, reset while requests are in flight
--   T11 Single clock reset pulse
--   T12 Set issued while o_rstActive is high
--   T13 Ordering : clear then set of the same address while the FIFOs are backed up
--   T14 Request to visible-in-read latency
--
-- Checks that are hard errors increment "errors".
-- Behaviours that are legal for the current implementation but are potential hazards
-- for the user of the module are reported as OBSERVATIONs (don't fail the test, unless
-- c_FAIL_ON_OBSERVATION is set).
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use IEEE.MATH_REAL.ALL;

entity corr_ct1_valid_v80_tb is
end corr_ct1_valid_v80_tb;

architecture sim of corr_ct1_valid_v80_tb is

    constant CLK_PERIOD : time := 10 ns;
    constant C_NBITS    : integer := 1310720;   -- 5 * 4096 * 64
    constant C_NWORDS   : integer := 20480;
    constant C_RD_LAT   : integer := 5;         -- documented read latency
    constant C_OP_CLKS  : integer := 8;         -- Worst case clocks to process one set or clear (actual is 7)
    constant C_FAIL_ON_OBSERVATION : boolean := false;

    signal clk : std_logic := '0';
    signal rst : std_logic := '0';
    signal rstActive : std_logic;
    signal setAddr, clearAddr, readAddr : std_logic_vector(20 downto 0) := (others => '0');
    signal setValid, clearValid : std_logic := '0';
    signal dup : std_logic;
    signal readData : std_logic;
    signal set_hwm, clear_hwm : std_logic_vector(5 downto 0);

    signal dup_count : integer := 0;
    signal done : boolean := false;

    type int_array is array (natural range <>) of integer;

begin

    clk <= not clk after CLK_PERIOD/2 when not done else clk;

    dut : entity work.corr_ct1_valid_v80
    port map (
        i_clk => clk,
        i_rst => rst,
        o_rstActive => rstActive,
        i_setAddr => setAddr,
        i_setValid => setValid,
        o_duplicate => dup,
        i_clearAddr => clearAddr,
        i_clearValid => clearValid,
        i_readAddr => readAddr,
        o_readData => readData,
        o_set_hwm => set_hwm,
        o_clear_hwm => clear_hwm
    );

    -- count pulses on o_duplicate
    process(clk)
    begin
        if rising_edge(clk) then
            if dup = '1' then
                dup_count <= dup_count + 1;
            end if;
        end if;
    end process;

    stim : process
        variable model : std_logic_vector(0 to C_NBITS-1) := (others => '0');

        type slv_pipe_t is array (0 to C_RD_LAT) of std_logic;
        type int_pipe_t is array (0 to C_RD_LAT) of integer;
        variable exp_pipe  : slv_pipe_t := (others => '-');
        variable addr_pipe : int_pipe_t := (others => 0);

        variable errors       : integer := 0;
        variable observations : integer := 0;
        variable checks       : integer := 0;
        variable pending      : integer := 0;
        variable rd_sampled   : std_logic := '0';
        variable rst_drive    : std_logic := '0';
        variable dup_base     : integer := 0;
        variable last_active_clks : integer := 0;
        variable rb           : std_logic := '0';
        variable seed1        : positive := 12345;
        variable seed2        : positive := 6789;

        -- scratch
        variable a, a2, w, d0, n, k : integer;
        variable t_start, t_end : integer;

        ------------------------------------------------------------------
        procedure err(msg : string) is
        begin
            errors := errors + 1;
            if errors <= 50 then
                report "ERROR: " & msg severity error;
            end if;
        end procedure;

        procedure obs(msg : string) is
        begin
            observations := observations + 1;
            report "OBSERVATION: " & msg severity warning;
        end procedure;

        procedure info(msg : string) is
        begin
            report "INFO: " & msg severity note;
        end procedure;

        impure function rnd_int(nn : integer) return integer is
            variable r : real;
        begin
            uniform(seed1, seed2, r);
            return integer(floor(r * real(nn)));
        end function;

        ------------------------------------------------------------------
        -- One clock. Checks the read data from the read issued C_RD_LAT+1 edges earlier,
        -- then drives the new inputs for the next clock.
        procedure cyc(sv : std_logic; sa : integer; cv : std_logic; ca : integer; ra : integer; rexp : std_logic) is
        begin
            wait until rising_edge(clk);
            rd_sampled := readData;
            if exp_pipe(C_RD_LAT) = '0' or exp_pipe(C_RD_LAT) = '1' then
                checks := checks + 1;
                if readData /= exp_pipe(C_RD_LAT) then
                    err("read mismatch, addr " & integer'image(addr_pipe(C_RD_LAT)) & " (word " & integer'image(addr_pipe(C_RD_LAT)/64) &
                        " bit " & integer'image(addr_pipe(C_RD_LAT) mod 64) & ") expected " & std_logic'image(exp_pipe(C_RD_LAT)) &
                        " got " & std_logic'image(readData));
                end if;
            end if;
            for i in C_RD_LAT downto 1 loop
                exp_pipe(i)  := exp_pipe(i-1);
                addr_pipe(i) := addr_pipe(i-1);
            end loop;
            exp_pipe(0)  := rexp;
            addr_pipe(0) := ra;
            rst        <= rst_drive;
            setValid   <= sv;
            setAddr    <= std_logic_vector(to_unsigned(sa, 21));
            clearValid <= cv;
            clearAddr  <= std_logic_vector(to_unsigned(ca, 21));
            readAddr   <= std_logic_vector(to_unsigned(ra, 21));
        end procedure;

        procedure idle(nn : integer) is
        begin
            for i in 1 to nn loop
                cyc('0', 0, '0', 0, 0, '-');
            end loop;
        end procedure;

        procedure drain is
        begin
            idle(pending * C_OP_CLKS + 20);
            pending := 0;
        end procedure;

        -- set followed by one idle clock (as required by the interface comments)
        procedure do_set(aa : integer) is
        begin
            cyc('1', aa, '0', 0, 0, '-');
            cyc('0', 0, '0', 0, 0, '-');
            model(aa) := '1';
            pending := pending + 1;
        end procedure;

        procedure do_clear(aa : integer) is
        begin
            cyc('0', 0, '1', aa, 0, '-');
            cyc('0', 0, '0', 0, 0, '-');
            model(aa) := '0';
            pending := pending + 1;
        end procedure;

        -- set and clear on the same clock. Model assumes the set is processed first and then the clear
        -- (set has priority in the implementation), so the clear wins if the addresses are the same.
        procedure do_both(sa : integer; ca : integer) is
        begin
            cyc('1', sa, '1', ca, 0, '-');
            cyc('0', 0, '0', 0, 0, '-');
            model(sa) := '1';
            model(ca) := '0';
            pending := pending + 2;
        end procedure;

        -- read 'count' addresses back to back, starting at 'first', spaced by 'step', compare with the model
        procedure verify(first : integer; count : integer; step : integer) is
            variable aa : integer;
        begin
            for i in 0 to count-1 loop
                aa := first + i*step;
                cyc('0', 0, '0', 0, aa, model(aa));
            end loop;
            idle(C_RD_LAT + 2);
        end procedure;

        procedure verify_word(ww : integer) is
        begin
            verify(ww*64, 64, 1);
        end procedure;

        -- single read, returns the result in rb
        procedure read_bit(aa : integer) is
        begin
            cyc('0', 0, '0', 0, aa, '-');
            idle(C_RD_LAT);
            cyc('0', 0, '0', 0, 0, '-');
            rb := rd_sampled;
        end procedure;

        procedure sync_dup is
        begin
            dup_base := dup_count;
        end procedure;

        procedure chk_dup(expected : integer; what : string) is
        begin
            checks := checks + 1;
            if dup_count - dup_base /= expected then
                err("o_duplicate count wrong for " & what & ", expected " & integer'image(expected) & " got " & integer'image(dup_count - dup_base));
            end if;
            dup_base := dup_count;
        end procedure;

        -- Apply reset for 'width' clocks, then run until o_rstActive falls.
        -- If set_at >= 0 a set to address sa is issued 'set_at' clocks after reset is released.
        -- Result : last_active_clks = number of clocks o_rstActive was high after reset was released.
        procedure reset_sequence(width : integer; set_at : integer; sa : integer) is
            variable nn : integer := 0;
        begin
            rst_drive := '1';
            idle(width);
            rst_drive := '0';
            model := (others => '0');
            pending := 0;
            last_active_clks := 0;
            loop
                if nn = set_at then
                    cyc('1', sa, '0', 0, 0, '-');
                    model(sa) := '1';
                    pending := pending + 1;
                else
                    idle(1);
                end if;
                nn := nn + 1;
                if rstActive = '1' then
                    last_active_clks := last_active_clks + 1;
                elsif last_active_clks > 0 then
                    exit;
                end if;
                if nn > 30000 then
                    err("o_rstActive stuck high");
                    exit;
                end if;
            end loop;
        end procedure;

        constant C_BOUNDARY : int_array(0 to 13) := (0, 1, 63, 64, 65, 262143, 262144, 524287, 524288, 786431, 786432, 1048575, 1048576, 1310719);
        constant C_WORDS    : int_array(0 to 3)  := (0, 4096, 12345, 20479);

        variable do_s, do_c, prev_s, prev_c : boolean;
        variable n_s, n_c, n_used, nclk, kk : integer;
        variable used_a   : int_array(0 to 63);
        variable used_set : std_logic_vector(0 to 63);
        variable sa_v, ca_v, ra_v : integer;
        variable exp_dup : integer;
        variable found : boolean;
        variable rset : int_array(0 to 199);
        variable tb_bit, tb2_bit, base, rdcnt : integer;
        variable rexp_v : std_logic;
        variable n_lost : integer;
        variable first_seen : integer;

    begin
        -------------------------------------------------------------------
        report "Starting corr_ct1_valid_v80 testbench";
        rst_drive := '1';
        idle(20);
        rst_drive := '0';
        -------------------------------------------------------------------
        report "T1: reset, o_rstActive duration, whole memory reads as zero";
        last_active_clks := 0;
        loop
            idle(1);
            if rstActive = '1' then
                last_active_clks := last_active_clks + 1;
            elsif last_active_clks > 0 then
                exit;
            end if;
            if last_active_clks > 30000 then
                err("o_rstActive stuck high");
                exit;
            end if;
        end loop;
        info("o_rstActive high for " & integer'image(last_active_clks) & " clocks after reset released");
        if last_active_clks < C_NWORDS or last_active_clks > C_NWORDS + 10 then
            err("o_rstActive duration " & integer'image(last_active_clks) & " is not about 20480 clocks");
        end if;
        idle(20);
        if unsigned(set_hwm) /= 0 or unsigned(clear_hwm) /= 0 then
            err("hwm not zero after reset");
        end if;
        verify(0, C_NBITS, 1);

        -------------------------------------------------------------------
        report "T2: every bit position of selected words, URAM block boundaries";
        sync_dup;
        for wi in 0 to 3 loop
            w := C_WORDS(wi);
            for b in 0 to 63 loop
                a := w*64 + b;
                do_set(a);
                drain;
                chk_dup(0, "isolated set");
                verify_word(w);
                do_clear(a);
                drain;
                verify_word(w);
            end loop;
        end loop;
        -- boundaries : set them all, check, clear them all, check.
        for i in 0 to 13 loop
            do_set(C_BOUNDARY(i));
        end loop;
        drain;
        chk_dup(0, "boundary sets");
        for i in 0 to 13 loop
            verify_word(C_BOUNDARY(i)/64);
        end loop;
        verify(0, C_NBITS/64, 64);  -- bit 0 of every word
        for i in 0 to 13 loop
            do_clear(C_BOUNDARY(i));
        end loop;
        drain;
        for i in 0 to 13 loop
            verify_word(C_BOUNDARY(i)/64);
        end loop;

        -------------------------------------------------------------------
        report "T3: duplicates";
        a := 1000*64 + 3;
        sync_dup;
        do_set(a);   drain; chk_dup(0, "first set");
        do_set(a);   drain; chk_dup(1, "second set of same address");
        do_set(a);   drain; chk_dup(1, "third set of same address");
        do_set(a+1); drain; chk_dup(0, "set of neighbouring bit in same word");
        verify_word(1000);
        do_set(a+1); drain; chk_dup(1, "duplicate of neighbouring bit");
        do_clear(a); drain; chk_dup(0, "clear");
        verify_word(1000);
        do_clear(a); drain; chk_dup(0, "clear of an already clear bit");
        verify_word(1000);
        do_set(a);   drain; chk_dup(0, "set after clear");
        verify_word(1000);
        do_clear(a); do_clear(a+1); drain;
        verify_word(1000);
        -- two sets of the same new address back-to-back (with 1 idle) : second must be flagged
        do_set(a); do_set(a); drain; chk_dup(1, "two sets of same address, nothing in between");
        do_clear(a); drain; verify_word(1000);

        -------------------------------------------------------------------
        report "T4: read latency and back-to-back reads";
        do_set(777); drain;
        sync_dup;
        -- alternate between a set bit and a clear bit every clock. A latency error would give mismatches.
        for i in 0 to 79 loop
            if (i mod 2) = 0 then
                cyc('0', 0, '0', 0, 777, '1');
            else
                cyc('0', 0, '0', 0, 778, '0');
            end if;
        end loop;
        idle(10);
        -- also change every clock with a pattern that is not period 2
        for i in 0 to 79 loop
            if (i mod 3) = 0 then
                cyc('0', 0, '0', 0, 777, '1');
            else
                cyc('0', 0, '0', 0, 776 + (i mod 3)*2, '0');
            end if;
        end loop;
        idle(10);
        do_clear(777); drain;
        -- random bits all over the memory then random reads
        for i in 0 to 199 loop
            rset(i) := rnd_int(C_NBITS);
            do_set(rset(i));
            if (i mod 20) = 19 then
                drain;
            end if;
        end loop;
        drain;
        for i in 0 to 19999 loop
            if (i mod 2) = 0 then
                a := rset(rnd_int(200));
            else
                a := rnd_int(C_NBITS);
            end if;
            cyc('0', 0, '0', 0, a, model(a));
        end loop;
        idle(10);
        for i in 0 to 199 loop
            do_clear(rset(i));
            if (i mod 20) = 19 then
                drain;
            end if;
        end loop;
        drain;
        for i in 0 to 199 loop
            verify_word(rset(i)/64);
        end loop;

        -------------------------------------------------------------------
        report "T5: bursts";
        sync_dup;
        w := 100;
        -- (a) 24 sets, every second clock, different bits in the same word
        for i in 0 to 23 loop
            do_set(w*64 + i);
        end loop;
        drain; chk_dup(0, "burst of sets"); verify_word(w);
        for i in 0 to 23 loop
            do_clear(w*64 + i);
        end loop;
        drain; verify_word(w);
        -- (b) 24 sets back to back (consecutive clocks), 24 clears back to back
        for i in 0 to 23 loop
            cyc('1', w*64 + i, '0', 0, 0, '-');
            model(w*64 + i) := '1';
        end loop;
        pending := 24; idle(1);
        drain; chk_dup(0, "back to back sets"); verify_word(w);
        for i in 0 to 23 loop
            cyc('0', 0, '1', w*64 + i, 0, '-');
            model(w*64 + i) := '0';
        end loop;
        pending := 24; idle(1);
        drain; verify_word(w);
        -- (c) mixed : bits 32..55 pre-set. Burst sets of bits 0..23 and clears of bits 32..55 at the same time.
        for i in 32 to 55 loop
            do_set(w*64 + i);
        end loop;
        drain; chk_dup(0, "preset");
        for i in 0 to 23 loop
            do_both(w*64 + i, w*64 + 32 + i);
        end loop;
        drain; chk_dup(0, "mixed burst"); verify_word(w);
        -- (d) same, other way around (clears get issued first in time, sets later)
        for i in 0 to 23 loop
            do_both(w*64 + 32 + i, w*64 + i);
        end loop;
        drain; chk_dup(0, "mixed burst reversed"); verify_word(w);
        -- (e) bursts to different words (each RMW touches a different word)
        for i in 0 to 23 loop
            do_set((200+i)*64 + (i*5 mod 64));
        end loop;
        drain; chk_dup(0, "burst to 24 words");
        for i in 0 to 23 loop
            verify_word(200+i);
        end loop;
        for i in 0 to 23 loop
            do_clear((200+i)*64 + (i*5 mod 64));
        end loop;
        drain;
        for i in 0 to 23 loop
            verify_word(200+i);
        end loop;
        do_clear(w*64 + 32); -- tidy up : clear whole word 100
        for i in 0 to 63 loop
            if model(w*64+i) = '1' then
                do_clear(w*64+i);
            end if;
            if (i mod 20) = 19 then drain; end if;
        end loop;
        drain; verify_word(w);

        -------------------------------------------------------------------
        report "T6: set and clear on the same clock";
        sync_dup;
        -- (a) different words
        do_set(300*64 + 7); drain;
        do_both(301*64 + 5, 300*64 + 7); drain;
        chk_dup(0, "same clock, different words");
        verify_word(300); verify_word(301);
        -- (b) same word, different bits
        do_set(300*64 + 9); drain; chk_dup(0, "preset");
        do_both(300*64 + 8, 300*64 + 9); drain;
        chk_dup(0, "same clock, same word, different bits");
        verify_word(300);
        -- (c) same address, bit initially 0 : set processed first, clear second -> 0, no duplicate
        do_both(302*64 + 1, 302*64 + 1); drain;
        chk_dup(0, "same clock same address, bit was clear");
        verify_word(302);
        -- (d) same address, bit initially 1 -> duplicate flagged, final state 0
        do_set(302*64 + 1); drain; chk_dup(0, "preset");
        do_both(302*64 + 1, 302*64 + 1); drain;
        chk_dup(1, "same clock same address, bit was set");
        verify_word(302);
        -- (e) 20 pairs, alternating bits within one word
        for i in 0 to 19 loop
            do_set(303*64 + 20 + i);
        end loop;
        drain; chk_dup(0, "preset");
        for i in 0 to 19 loop
            do_both(303*64 + i, 303*64 + 20 + i);
        end loop;
        drain; chk_dup(0, "20 pairs");
        verify_word(303);
        for i in 0 to 19 loop
            do_clear(303*64 + i);
        end loop;
        drain;
        verify_word(303);
        do_clear(300*64+5); do_clear(301*64 + 5); do_clear(300*64+8); drain;
        verify_word(300); verify_word(301);

        -------------------------------------------------------------------
        report "T7: random batches";
        sync_dup;
        for b in 0 to 99 loop
            nclk := 20 + rnd_int(20);
            n_s := 0; n_c := 0; n_used := 0; exp_dup := 0;
            prev_s := false; prev_c := false;
            for c in 1 to nclk loop
                do_s := (not prev_s) and (rnd_int(2) = 0) and n_s < 20;
                do_c := (not prev_c) and (rnd_int(2) = 0) and n_c < 20;
                sa_v := 0; ca_v := 0;
                if do_s then
                    sa_v := C_WORDS(rnd_int(4))*64 + rnd_int(64);
                    found := false;
                    for u in 0 to n_used-1 loop
                        if used_a(u) = sa_v then
                            found := true;
                            if used_set(u) = '0' then do_s := false; end if;  -- this address is being cleared in this batch
                        end if;
                    end loop;
                    if do_s and not found then
                        used_a(n_used) := sa_v; used_set(n_used) := '1'; n_used := n_used + 1;
                    end if;
                end if;
                if do_c then
                    ca_v := C_WORDS(rnd_int(4))*64 + rnd_int(64);
                    found := false;
                    for u in 0 to n_used-1 loop
                        if used_a(u) = ca_v then
                            found := true;
                            if used_set(u) = '1' then do_c := false; end if;  -- this address is being set in this batch
                        end if;
                    end loop;
                    if do_c and not found then
                        used_a(n_used) := ca_v; used_set(n_used) := '0'; n_used := n_used + 1;
                    end if;
                end if;
                if do_s then
                    if model(sa_v) = '1' then exp_dup := exp_dup + 1; end if;
                    model(sa_v) := '1';
                    n_s := n_s + 1;
                end if;
                if do_c then
                    model(ca_v) := '0';
                    n_c := n_c + 1;
                end if;
                if do_s and do_c then
                    cyc('1', sa_v, '1', ca_v, 0, '-');
                elsif do_s then
                    cyc('1', sa_v, '0', 0, 0, '-');
                elsif do_c then
                    cyc('0', 0, '1', ca_v, 0, '-');
                else
                    cyc('0', 0, '0', 0, 0, '-');
                end if;
                prev_s := do_s; prev_c := do_c;
            end loop;
            pending := n_s + n_c;
            drain;
            chk_dup(exp_dup, "random batch " & integer'image(b));
            for wi in 0 to 3 loop
                verify_word(C_WORDS(wi));
            end loop;
        end loop;
        -- tidy up
        for wi in 0 to 3 loop
            for i in 0 to 63 loop
                if model(C_WORDS(wi)*64 + i) = '1' then
                    do_clear(C_WORDS(wi)*64 + i);
                    if pending >= 20 then drain; end if;
                end if;
            end loop;
        end loop;
        drain;
        for wi in 0 to 3 loop
            verify_word(C_WORDS(wi));
        end loop;

        -------------------------------------------------------------------
        report "T8: reads running continuously while the word is being modified";
        sync_dup;
        w := 5000; base := w*64; tb_bit := 17; tb2_bit := 41;
        for i in 0 to 63 loop
            if i /= tb_bit then
                do_set(base + i);
                if pending >= 20 then drain; end if;
            end if;
        end loop;
        drain; chk_dup(0, "T8 preset");
        verify_word(w);
        rdcnt := 0;
        for it in 1 to 100 loop
            for c in 0 to 39 loop
                -- read all 64 bits of the word being modified, and the words either side
                kk := rdcnt mod 66;
                if kk < 64 then
                    ra_v := base + kk;
                    if kk = tb_bit or kk = tb2_bit then
                        rexp_v := '-';
                    else
                        rexp_v := model(ra_v);
                    end if;
                elsif kk = 64 then
                    ra_v := base - 1; rexp_v := '0';
                else
                    ra_v := base + 64; rexp_v := '0';
                end if;
                rdcnt := rdcnt + 1;
                if c = 2 then
                    -- set tb, clear tb2 on the same clock. (tb2 is set at this point, tb is clear)
                    cyc('1', base + tb_bit, '1', base + tb2_bit, ra_v, rexp_v);
                elsif c = 22 then
                    cyc('1', base + tb2_bit, '1', base + tb_bit, ra_v, rexp_v);
                else
                    cyc('0', 0, '0', 0, ra_v, rexp_v);
                end if;
            end loop;
        end loop;
        pending := 0;
        model(base + tb_bit)  := '0';
        model(base + tb2_bit) := '1';
        idle(200);
        chk_dup(0, "T8 toggling");
        verify_word(w);
        verify_word(w-1);
        verify_word(w+1);
        info("T8 checked " & integer'image(rdcnt) & " reads during modification");
        for i in 0 to 63 loop
            if model(base + i) = '1' then
                do_clear(base + i);
                if pending >= 20 then drain; end if;
            end if;
        end loop;
        drain;
        verify_word(w);

        -------------------------------------------------------------------
        report "T9: FIFO high water marks and FIFO overflow";
        reset_sequence(10, -1, 0);
        idle(20);
        if unsigned(set_hwm) /= 0 or unsigned(clear_hwm) /= 0 then
            err("hwm not zero after reset");
        end if;
        sync_dup;
        -- 20 back to back sets
        for i in 0 to 19 loop
            cyc('1', 50*64 + i, '0', 0, 0, '-');
            model(50*64 + i) := '1';
        end loop;
        pending := 20; idle(1); drain;
        info("set_hwm after 20 back-to-back sets = " & integer'image(to_integer(unsigned(set_hwm))) &
             ", clear_hwm = " & integer'image(to_integer(unsigned(clear_hwm))));
        if to_integer(unsigned(set_hwm)) < 10 or to_integer(unsigned(set_hwm)) > 20 then
            err("set_hwm unexpected after 20 back to back sets : " & integer'image(to_integer(unsigned(set_hwm))));
        end if;
        if unsigned(clear_hwm) /= 0 then
            err("clear_hwm changed with no clears");
        end if;
        verify_word(50);
        for i in 0 to 19 loop
            cyc('0', 0, '1', 50*64 + i, 0, '-');
            model(50*64 + i) := '0';
        end loop;
        pending := 20; idle(1); drain;
        info("clear_hwm after 20 back-to-back clears = " & integer'image(to_integer(unsigned(clear_hwm))));
        if to_integer(unsigned(clear_hwm)) < 10 or to_integer(unsigned(clear_hwm)) > 20 then
            err("clear_hwm unexpected after 20 back to back clears : " & integer'image(to_integer(unsigned(clear_hwm))));
        end if;
        verify_word(50);
        -- overflow : 64 back to back sets, to the 64 different bits of one word. The FIFO is 32 deep.
        for i in 0 to 63 loop
            cyc('1', 300*64 + i, '0', 0, 0, '-');
            model(300*64 + i) := '1';
        end loop;
        pending := 64; idle(1); drain;
        n_lost := 0;
        for i in 0 to 63 loop
            read_bit(300*64 + i);
            if rb = '0' then n_lost := n_lost + 1; end if;
        end loop;
        info("set_hwm after 64 back-to-back sets = " & integer'image(to_integer(unsigned(set_hwm))));
        if n_lost > 0 then
            obs("set FIFO overflow silently drops requests : " & integer'image(n_lost) & " of 64 back-to-back sets were lost (no overflow flag). Sustained set rate must be below 1 per " &
                integer'image(C_OP_CLKS) & " clocks, or bursts must be < 32 deep.");
        else
            info("no sets lost in 64 back-to-back burst");
        end if;
        -- make sure the clear FIFO behaves the same
        for i in 0 to 63 loop
            cyc('0', 0, '1', 300*64 + i, 0, '-');
        end loop;
        idle(1);
        pending := 64; drain;
        n_lost := 0;
        for i in 0 to 63 loop
            read_bit(300*64 + i);
            if rb = '1' then n_lost := n_lost + 1; end if;
        end loop;
        if n_lost > 0 then
            obs("clear FIFO overflow silently drops requests : " & integer'image(n_lost) & " of 64 back-to-back clears were lost.");
        end if;

        -------------------------------------------------------------------
        report "T10: reset of dirty memory, reset with requests in flight";
        -- memory is dirty here (T9 leftovers). Add some at the extremes.
        for i in 0 to 13 loop
            do_set(C_BOUNDARY(i));
        end loop;
        drain;
        for i in 0 to 13 loop
            verify_word(C_BOUNDARY(i)/64);
        end loop;
        -- in flight : 5 sets and 5 clears issued, reset hits while they are still being processed
        for i in 0 to 4 loop
            do_both(600*64 + i, 601*64 + i);
        end loop;
        reset_sequence(10, -1, 0);
        info("o_rstActive high for " & integer'image(last_active_clks) & " clocks after reset released (dirty memory)");
        idle(20);
        if unsigned(set_hwm) /= 0 or unsigned(clear_hwm) /= 0 then
            err("hwm not zero after reset");
        end if;
        verify(0, C_NBITS, 1);           -- everything must now be zero
        idle(300);
        verify_word(600); verify_word(601);  -- and nothing from the FIFOs may have turned up late
        sync_dup;
        -- first request straight after o_rstActive falls
        do_set(20479*64 + 63); do_set(0); drain;
        chk_dup(0, "post reset sets");
        verify_word(20479); verify_word(0);

        -------------------------------------------------------------------
        report "T11: single clock reset pulse";
        reset_sequence(1, -1, 0);
        idle(20);
        n := 0;
        for i in 0 to 13 loop
            read_bit(C_BOUNDARY(i));
            if rb = '1' then n := n + 1; end if;
        end loop;
        if n > 0 then
            obs("a 1 clock wide reset pulse did not clear everything (" & integer'image(n) & " bits remain). Reset should be held for several clocks.");
        else
            info("1 clock reset pulse OK");
        end if;
        -- bring back to known state
        reset_sequence(10, -1, 0);
        idle(20);
        verify_word(0); verify_word(20479);

        -------------------------------------------------------------------
        report "T12: set issued while o_rstActive is high";
        sync_dup;
        do_set(20479*64 + 1); do_set(20479*64 + 62); drain;
        reset_sequence(10, 100, 20479*64 + 2);
        a := 20479*64 + 2;
        model(a) := '0';
        read_bit(20479*64 + 1);
        if rb /= '0' then err("T12 : stale bit in last word not cleared by reset"); end if;
        read_bit(20479*64 + 62);
        if rb /= '0' then err("T12 : stale bit in last word not cleared by reset"); end if;
        read_bit(a);
        if rb = '0' then
            obs("set request issued while o_rstActive was high (100 clocks into the reset clearing) was LOST. Upstream must not send requests until o_rstActive is low.");
        else
            info("set request issued during o_rstActive survived");
        end if;
        reset_sequence(10, -1, 0);
        idle(20);

        -------------------------------------------------------------------
        report "T13: order of operations - clear then set of the same address with backed up FIFOs";
        sync_dup;
        a := 400*64 + 5;
        do_set(a); drain; chk_dup(0, "preset");
        -- Keep the FSM busy with unrelated sets
        for i in 0 to 19 loop
            cyc('1', 401*64 + i, '0', 0, 0, '-');
            cyc('0', 0, '0', 0, 0, '-');
            if i = 4 then
                -- the clearing of the old data (in program order this is first) ...
                cyc('0', 0, '1', a, 0, '-');
                cyc('0', 0, '0', 0, 0, '-');
            end if;
            if i = 5 then
                -- ... followed by the new data being marked valid
                cyc('1', a, '0', 0, 0, '-');
                cyc('0', 0, '0', 0, 0, '-');
            end if;
        end loop;
        pending := 24;
        drain;
        read_bit(a);
        -- Program order was : set (old), clear, set  => bit should be 1, with no duplicate.
        if rb = '0' then
            obs("ordering hazard : requests were clear(A) then set(A) but the final state is CLEAR - set FIFO has priority over clear FIFO so the set was applied before the older clear. " &
                "o_duplicate pulses seen : " & integer'image(dup_count - dup_base));
        else
            info("clear(A) then set(A) kept the order");
        end if;
        if dup_count - dup_base /= 0 then
            obs("ordering hazard : spurious duplicate flagged (" & integer'image(dup_count - dup_base) & ") for clear(A) then set(A), the set overtook the clear.");
        end if;
        sync_dup;
        reset_sequence(10, -1, 0);
        idle(20);

        -------------------------------------------------------------------
        report "T14: latency from request to visible in the read port";
        a := 700*64 + 11;
        first_seen := -1;
        for i in 0 to 59 loop
            if i = 0 then
                cyc('1', a, '0', 0, a, '-');
            else
                cyc('0', 0, '0', 0, a, '-');
            end if;
            if i >= C_RD_LAT+1 and first_seen < 0 and rd_sampled = '1' then
                first_seen := i - (C_RD_LAT+1);
            end if;
        end loop;
        model(a) := '1';
        info("set : first read that returns the new value was issued " & integer'image(first_seen) & " clocks after the set request");
        idle(20);
        first_seen := -1;
        for i in 0 to 59 loop
            if i = 0 then
                cyc('0', 0, '1', a, a, '-');
            else
                cyc('0', 0, '0', 0, a, '-');
            end if;
            if i >= C_RD_LAT+1 and first_seen < 0 and rd_sampled = '0' then
                first_seen := i - (C_RD_LAT+1);
            end if;
        end loop;
        model(a) := '0';
        info("clear : first read that returns the new value was issued " & integer'image(first_seen) & " clocks after the clear request");
        idle(20);
        verify_word(700);

        -------------------------------------------------------------------
        report "SUMMARY: " & integer'image(checks) & " read checks, " & integer'image(errors) & " errors, " & integer'image(observations) & " observations";
        if errors = 0 and (observations = 0 or not C_FAIL_ON_OBSERVATION) then
            report "TEST PASSED" severity note;
        else
            report "TEST FAILED" severity error;
        end if;
        done <= true;
        wait;
    end process;

end sim;
