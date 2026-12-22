----------------------------------------------------------------------------------
-- Module Name: corr_ct1_input_check - Behavioral
-- Description:
--   Debug module. Checks the stream of packet headers (i_virtualChannel, i_packetCount, i_valid)
--   coming from the LFAA ingest module against the expected very regular pattern :
--     - i_virtualChannel counts up by one for every header, for a single value of i_packetCount.
--     - Then i_packetCount increments by one, and i_virtualChannel goes back to the first value.
--     - Every packetCount has the same number of virtual channels.
--   The first value of i_virtualChannel and the last value of i_virtualChannel in a packetCount
--   are learned from the first packetCount increment after i_rst, so the first (possibly partial)
--   group of headers after a reset is not checked for group length or start.
--
--   Errors are reported as one clock pulses, one clock after the i_valid that caused them.
--   (i.e. aligned with a copy of the inputs that has been delayed by one clock).
--
--   Also measures the width of the i_valid pulse and the time between i_valid pulses, which are
--   useful for diagnosing "overflow" (i_valid while the ct1 input state machine is busy).
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity corr_ct1_input_check is
    port (
        i_clk : in std_logic;
        i_rst : in std_logic; -- clears the learned pattern, and counters
        -- header bus from the LFAA ingest
        i_virtualChannel : in std_logic_vector(15 downto 0);
        i_packetCount    : in std_logic_vector(47 downto 0);
        i_valid          : in std_logic;
        -- One clock pulses, 1 clock after i_valid.
        o_err : out std_logic;             -- any of the following
        o_err_vc_jump : out std_logic;     -- same packetCount, but virtualChannel was not the previous one + 1
        o_err_pc_jump : out std_logic;     -- packetCount changed by something other than +1 (including going backwards)
        o_err_group_start : out std_logic; -- packetCount incremented, but virtualChannel is not the first virtualChannel of the group
        o_err_group_len : out std_logic;   -- packetCount incremented, but the last virtualChannel of the previous group was not the same as for earlier groups
        o_err_dup : out std_logic;         -- exact repeat of the previous header (same packetCount and virtualChannel)
        -- Sticky versions of the above, cleared by i_rst.
        o_err_sticky : out std_logic_vector(4 downto 0); -- (0) vc_jump, (1) pc_jump, (2) group_start, (3) group_len, (4) dup
        o_err_count  : out std_logic_vector(15 downto 0); -- number of header errors since reset, saturates
        -- Size of the jump. Updated for every header (0 if as expected).
        o_delta_vc : out std_logic_vector(7 downto 0); -- virtualChannel - expected virtualChannel (low 8 bits of a 16 bit signed difference)
        o_delta_pc : out std_logic_vector(7 downto 0); -- packetCount - expected packetCount (low 8 bits of a signed difference)
        -- Learned pattern
        o_learned    : out std_logic;
        o_vc_first   : out std_logic_vector(15 downto 0);
        o_vc_last    : out std_logic_vector(15 downto 0);
        -- i_valid timing
        o_valid_width   : out std_logic_vector(3 downto 0);  -- number of consecutive clocks i_valid has been high (saturates at 15). Updated every clock.
        o_multi_clk_valid : out std_logic;                    -- pulse : i_valid was high for the second (or later) consecutive clock
        o_valid_gap     : out std_logic_vector(15 downto 0); -- clocks between the previous i_valid and the most recent i_valid (saturates). Updated at every i_valid.
        o_valid_gap_min : out std_logic_vector(15 downto 0)  -- minimum of o_valid_gap since reset (only counts gaps > 1 clock, i.e. the gap between separate i_valid pulses)
    );
end corr_ct1_input_check;

architecture Behavioral of corr_ct1_input_check is

    signal have_prev : std_logic := '0';
    signal learned : std_logic := '0';
    signal prev_vc, vc_first, vc_last : std_logic_vector(15 downto 0) := (others => '0');
    signal prev_pc : std_logic_vector(47 downto 0) := (others => '0');
    signal valid_prev : std_logic := '0';
    signal width : unsigned(3 downto 0) := (others => '0');
    signal since_valid : unsigned(15 downto 0) := (others => '1');
    signal gap_min : unsigned(15 downto 0) := (others => '1');
    signal err_count : unsigned(15 downto 0) := (others => '0');
    signal sticky : std_logic_vector(4 downto 0) := (others => '0');

begin

    o_err_sticky <= sticky;
    o_err_count <= std_logic_vector(err_count);
    o_learned <= learned;
    o_vc_first <= vc_first;
    o_vc_last <= vc_last;
    o_valid_width <= std_logic_vector(width);
    o_valid_gap_min <= std_logic_vector(gap_min);

    process(i_clk)
        variable e_vc, e_pc, e_gs, e_gl, e_dup : std_logic;
        variable exp_vc : unsigned(15 downto 0);
        variable exp_pc : unsigned(47 downto 0);
        variable d_vc : unsigned(15 downto 0);
        variable d_pc : unsigned(47 downto 0);
    begin
        if rising_edge(i_clk) then
            valid_prev <= i_valid;

            -- defaults, 1 clock pulses
            o_err <= '0';
            o_err_vc_jump <= '0';
            o_err_pc_jump <= '0';
            o_err_group_start <= '0';
            o_err_group_len <= '0';
            o_err_dup <= '0';
            o_multi_clk_valid <= '0';

            if i_rst = '1' then
                have_prev <= '0';
                learned <= '0';
                sticky <= (others => '0');
                err_count <= (others => '0');
                width <= (others => '0');
                since_valid <= (others => '1');
                gap_min <= (others => '1');
                o_delta_vc <= (others => '0');
                o_delta_pc <= (others => '0');
                o_valid_gap <= (others => '1');
            else
                -- i_valid width and spacing
                if i_valid = '1' then
                    if width /= x"F" then
                        width <= width + 1;
                    end if;
                    if valid_prev = '1' then
                        o_multi_clk_valid <= '1';
                    end if;
                else
                    width <= (others => '0');
                end if;

                if i_valid = '1' then
                    since_valid <= to_unsigned(1, 16);
                    o_valid_gap <= std_logic_vector(since_valid);
                    -- since_valid counts clocks since the last i_valid, so is 1 for a back to back valid.
                    if valid_prev = '0' and have_prev = '1' and since_valid < gap_min then
                        gap_min <= since_valid;
                    end if;
                elsif since_valid /= x"FFFF" then
                    since_valid <= since_valid + 1;
                end if;

                -- Header pattern checks
                e_vc := '0'; e_pc := '0'; e_gs := '0'; e_gl := '0'; e_dup := '0';
                if i_valid = '1' then
                    prev_vc <= i_virtualChannel;
                    prev_pc <= i_packetCount;
                    have_prev <= '1';
                    o_delta_vc <= (others => '0');
                    o_delta_pc <= (others => '0');

                    if have_prev = '1' then
                        exp_vc := unsigned(prev_vc) + 1;
                        exp_pc := unsigned(prev_pc) + 1;
                        if i_packetCount = prev_pc then
                            -- Same packet count, virtual channel should have incremented
                            d_vc := unsigned(i_virtualChannel) - exp_vc;
                            o_delta_vc <= std_logic_vector(d_vc(7 downto 0));
                            if i_virtualChannel = prev_vc then
                                e_dup := '1';
                            elsif i_virtualChannel /= std_logic_vector(exp_vc) then
                                e_vc := '1';
                            end if;
                        elsif unsigned(i_packetCount) = exp_pc then
                            -- Packet count incremented; end of a group of virtual channels
                            if learned = '0' then
                                -- First increment since reset; learn the pattern.
                                learned <= '1';
                                vc_first <= i_virtualChannel;
                                vc_last <= prev_vc;
                            else
                                d_vc := unsigned(i_virtualChannel) - unsigned(vc_first);
                                o_delta_vc <= std_logic_vector(d_vc(7 downto 0));
                                if i_virtualChannel /= vc_first then
                                    e_gs := '1';
                                end if;
                                if prev_vc /= vc_last then
                                    e_gl := '1';
                                end if;
                            end if;
                        else
                            -- packet count jumped
                            d_pc := unsigned(i_packetCount) - exp_pc;
                            o_delta_pc <= std_logic_vector(d_pc(7 downto 0));
                            d_vc := unsigned(i_virtualChannel) - exp_vc;
                            o_delta_vc <= std_logic_vector(d_vc(7 downto 0));
                            e_pc := '1';
                        end if;
                    end if;

                    if (e_vc or e_pc or e_gs or e_gl or e_dup) = '1' then
                        o_err <= '1';
                        if err_count /= x"FFFF" then
                            err_count <= err_count + 1;
                        end if;
                    end if;
                    o_err_vc_jump <= e_vc;
                    o_err_pc_jump <= e_pc;
                    o_err_group_start <= e_gs;
                    o_err_group_len <= e_gl;
                    o_err_dup <= e_dup;
                    sticky(0) <= sticky(0) or e_vc;
                    sticky(1) <= sticky(1) or e_pc;
                    sticky(2) <= sticky(2) or e_gs;
                    sticky(3) <= sticky(3) or e_gl;
                    sticky(4) <= sticky(4) or e_dup;
                end if;
            end if;
        end if;
    end process;

end Behavioral;
