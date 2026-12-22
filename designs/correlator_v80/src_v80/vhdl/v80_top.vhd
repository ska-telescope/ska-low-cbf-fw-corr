-------------------------------------------------------------------------------
--
-- File Name: v80_top.vhd
-- Contributing Authors: Giles Babich
-- Template Rev: 1.0
--
-------------------------------------------------------------------------------

LIBRARY IEEE, UNISIM, common_lib, axi4_lib, technology_lib, util_lib, dsp_top_lib, correlator_lib;
LIBRARY LFAADecode_lib, timingcontrol_lib, capture128bit_lib, versal_dcmac_lib, noc_lib, axi4_lib, xpm;
USE IEEE.STD_LOGIC_1164.ALL;
USE IEEE.NUMERIC_STD.ALL;
USE common_lib.common_pkg.ALL;
--USE common_lib.common_mem_pkg.ALL;
USE axi4_lib.axi4_lite_pkg.ALL;
--USE axi4_lib.axi4_stream_pkg.ALL;
USE axi4_lib.axi4_full_pkg.ALL;
--USE technology_lib.tech_mac_100g_pkg.ALL;
--USE technology_lib.technology_pkg.ALL;
--USE technology_lib.technology_select_pkg.all;
USE correlator_lib.version_pkg.all;
USE versal_dcmac_lib.versal_dcmac_pkg.ALL;

USE UNISIM.vcomponents.all;
USE xpm.vcomponents.all;

-------------------------------------------------------------------------------
ENTITY v80_top IS
    generic (
        -- GLOBAL GENERICS for PERENTIE LOGIC
        G_UPPER_PCIBRACKET_PORT     : BOOLEAN := TRUE;     -- applies to 200G only.
        G_200G_DCMAC                : BOOLEAN := FALSE;     -- True will instantiate top QSFP at 100G.
        g_DEBUG_ILA                 : BOOLEAN := FALSE
    );
    PORT (
        CH0_DDR4_0_0_act_n : out STD_LOGIC_VECTOR ( 0 to 0 );
        CH0_DDR4_0_0_adr : out STD_LOGIC_VECTOR ( 16 downto 0 );
        CH0_DDR4_0_0_ba : out STD_LOGIC_VECTOR ( 1 downto 0 );
        CH0_DDR4_0_0_bg : out STD_LOGIC_VECTOR ( 0 to 0 );
        CH0_DDR4_0_0_ck_c : out STD_LOGIC_VECTOR ( 0 to 0 );
        CH0_DDR4_0_0_ck_t : out STD_LOGIC_VECTOR ( 0 to 0 );
        CH0_DDR4_0_0_cke : out STD_LOGIC_VECTOR ( 0 to 0 );
        CH0_DDR4_0_0_cs_n : out STD_LOGIC_VECTOR ( 0 to 0 );
        CH0_DDR4_0_0_dm_n : inout STD_LOGIC_VECTOR ( 8 downto 0 );
        CH0_DDR4_0_0_dq : inout STD_LOGIC_VECTOR ( 71 downto 0 );
        CH0_DDR4_0_0_dqs_c : inout STD_LOGIC_VECTOR ( 8 downto 0 );
        CH0_DDR4_0_0_dqs_t : inout STD_LOGIC_VECTOR ( 8 downto 0 );
        CH0_DDR4_0_0_odt : out STD_LOGIC_VECTOR ( 0 to 0 );
        CH0_DDR4_0_0_reset_n : out STD_LOGIC_VECTOR ( 0 to 0 );
        CH0_DDR4_0_1_act_n : out STD_LOGIC_VECTOR ( 0 to 0 );
        CH0_DDR4_0_1_adr : out STD_LOGIC_VECTOR ( 17 downto 0 );
        CH0_DDR4_0_1_alert_n : in STD_LOGIC_VECTOR ( 0 to 0 );
        CH0_DDR4_0_1_ba : out STD_LOGIC_VECTOR ( 1 downto 0 );
        CH0_DDR4_0_1_bg : out STD_LOGIC_VECTOR ( 1 downto 0 );
        CH0_DDR4_0_1_ck_c : out STD_LOGIC_VECTOR ( 0 to 0 );
        CH0_DDR4_0_1_ck_t : out STD_LOGIC_VECTOR ( 0 to 0 );
        CH0_DDR4_0_1_cke : out STD_LOGIC_VECTOR ( 0 to 0 );
        CH0_DDR4_0_1_cs_n : out STD_LOGIC_VECTOR ( 0 to 0 );
        CH0_DDR4_0_1_dq : inout STD_LOGIC_VECTOR ( 71 downto 0 );
        CH0_DDR4_0_1_dqs_c : inout STD_LOGIC_VECTOR ( 17 downto 0 );
        CH0_DDR4_0_1_dqs_t : inout STD_LOGIC_VECTOR ( 17 downto 0 );
        CH0_DDR4_0_1_odt : out STD_LOGIC_VECTOR ( 0 to 0 );
        CH0_DDR4_0_1_par : out STD_LOGIC_VECTOR ( 0 to 0 );
        CH0_DDR4_0_1_reset_n : out STD_LOGIC_VECTOR ( 0 to 0 );

        gt_pcie_refclk_clk_n : in STD_LOGIC;
        gt_pcie_refclk_clk_p : in STD_LOGIC;
        gt_pciea1_grx_n : in STD_LOGIC_VECTOR ( 7 downto 0 );
        gt_pciea1_grx_p : in STD_LOGIC_VECTOR ( 7 downto 0 );
        gt_pciea1_gtx_n : out STD_LOGIC_VECTOR ( 7 downto 0 );
        gt_pciea1_gtx_p : out STD_LOGIC_VECTOR ( 7 downto 0 );
        
        hbm_ref_clk_0_clk_n : in STD_LOGIC_VECTOR ( 0 to 0 );
        hbm_ref_clk_0_clk_p : in STD_LOGIC_VECTOR ( 0 to 0 );
        hbm_ref_clk_1_clk_n : in STD_LOGIC_VECTOR ( 0 to 0 );
        hbm_ref_clk_1_clk_p : in STD_LOGIC_VECTOR ( 0 to 0 );
        
        smbus_0_scl_io          : inout STD_LOGIC;
        smbus_0_sda_io          : inout STD_LOGIC;
        
        sys_clk0_0_clk_n        : in STD_LOGIC_VECTOR ( 0 to 0 );
        sys_clk0_0_clk_p        : in STD_LOGIC_VECTOR ( 0 to 0 );
        sys_clk0_1_clk_n        : in STD_LOGIC_VECTOR ( 0 to 0 );
        sys_clk0_1_clk_p        : in STD_LOGIC_VECTOR ( 0 to 0 );
        
        -- 100 MHz connected to GTY GTREF pin.
        mcio0_100mhz_clk_p      : in STD_LOGIC;
        mcio0_100mhz_clk_n      : in STD_LOGIC;
        
        mcio1_100mhz_clk_p      : in STD_LOGIC;
        mcio1_100mhz_clk_n      : in STD_LOGIC;
        
        mcio2_100mhz_clk_p      : in STD_LOGIC;
        mcio2_100mhz_clk_n      : in STD_LOGIC;
        
        ---------------------------------------------------------
        -- qsfp0_322mhz_clk_p      : in STD_LOGIC;
        -- qsfp0_322mhz_clk_n      : in STD_LOGIC;
        
        -- qsfp0_4x_grx_p          : in STD_LOGIC_VECTOR(3 downto 0);
        -- qsfp0_4x_grx_n          : in STD_LOGIC_VECTOR(3 downto 0);
        
        -- qsfp0_4x_gtx_p          : out STD_LOGIC_VECTOR(3 downto 0);
        -- qsfp0_4x_gtx_n          : out STD_LOGIC_VECTOR(3 downto 0);

        -- qsfp1_4x_grx_p          : in STD_LOGIC_VECTOR(3 downto 0);
        -- qsfp1_4x_grx_n          : in STD_LOGIC_VECTOR(3 downto 0);
        
        -- qsfp1_4x_gtx_p          : out STD_LOGIC_VECTOR(3 downto 0);
        -- qsfp1_4x_gtx_n          : out STD_LOGIC_VECTOR(3 downto 0);
        
        qsfp2_322mhz_clk_p      : in STD_LOGIC;
        qsfp2_322mhz_clk_n      : in STD_LOGIC;

        qsfp2_4x_grx_p          : in STD_LOGIC_VECTOR(3 downto 0);
        qsfp2_4x_grx_n          : in STD_LOGIC_VECTOR(3 downto 0);
        
        qsfp2_4x_gtx_p          : out STD_LOGIC_VECTOR(3 downto 0);
        qsfp2_4x_gtx_n          : out STD_LOGIC_VECTOR(3 downto 0);

        qsfp3_4x_grx_p          : in STD_LOGIC_VECTOR(3 downto 0);
        qsfp3_4x_grx_n          : in STD_LOGIC_VECTOR(3 downto 0);
        
        qsfp3_4x_gtx_p          : out STD_LOGIC_VECTOR(3 downto 0);
        qsfp3_4x_gtx_n          : out STD_LOGIC_VECTOR(3 downto 0)  
    );
END v80_top;

ARCHITECTURE structure OF v80_top IS
    
    COMPONENT clk_system_base
    Port ( 
        clk_in_100      : in STD_LOGIC;
        clk_out_600     : out std_logic);
    END COMPONENT;
    
    component clk_mmcm_400 is
    Port ( 
        clk_in1 : in STD_LOGIC;
        clk_out1 : out STD_LOGIC);
    end component;
    
    component ila_0 is
    Port ( 
        clk : in STD_LOGIC;
        probe0 : in STD_LOGIC_VECTOR(127 downto 0));
    end component;
    
    ---------------------------------------------------------------------------------------
    
    signal rx_axis_tdata : std_logic_vector(511 downto 0);
    signal rx_axis_tkeep : std_logic_vector(63 downto 0);
    signal rx_axis_tlast : std_logic;
    signal rx_axis_tready : std_logic;
    signal rx_axis_tuser : std_logic_vector(79 downto 0);
    signal rx_axis_tvalid : std_logic;
    signal PTP_time_ARGs_clk : std_logic_vector(79 downto 0);
    
    signal tx_axis_tdata : std_logic_vector(511 downto 0); -- 64 bytes of data, 1st byte in the packet is in bits 7:0.
    signal tx_axis_tkeep : std_logic_vector(63 downto 0);  -- one bit per byte in i_axi_tdata
    signal tx_axis_tlast : std_logic;
    signal tx_axis_tuser : std_logic;
    signal tx_axis_tvalid : std_logic;
    signal tx_axis_tready : std_logic;
    
    signal eth100_reset_final : std_logic;
    signal fec_enable_322m : std_logic;
    signal eth100g_clk     : std_logic;
    signal eth100g_locked  : std_logic;
    
    signal system_stats_vec     : t_slv_32_arr(3 downto 0);
    
    signal Clock_100            : std_logic;
    signal Clock_100_resetn     : std_logic;
    
    signal Clock_100_GTY        : std_logic;
    signal Clock_100_GTY_buf    : std_logic;
    
    signal clock_300_rst        : std_logic := '1';
    signal clock_300_rst_cnt    : unsigned(31 downto 0) := x"00001000";
    signal clock_300, clock_600 : std_logic;
    
    signal dcmac_clk            : std_logic;
    signal dcmac_locked         : std_logic_vector(1 downto 0);
    signal dcmac_locked_300m    : std_logic;
    
    signal dcmac_rx_data_0      : seg_streaming_axi;
    signal dcmac_rx_data_1      : seg_streaming_axi;
    
    signal dcmac_tx_data_0      : seg_streaming_axi;
    signal dcmac_tx_data_1      : seg_streaming_axi;
    
    signal dcmac_tx_ready_0     : std_logic;
    
    signal dcmac_reset_sys_peripheral   : std_logic;
    signal clock_600_no_buffer : std_logic;

    signal vlan_stats           : t_slv_32_arr(2 downto 0);
    
    signal clk_data_input       : std_logic;
    signal clk_data_input_rst   : std_logic;

begin

----------------------------------------------------------------
-- Clock from GTY GTREF

    MCIO_0_IBUFDS_GTE5_inst : IBUFDS_GTE5
    generic map (
        REFCLK_EN_TX_PATH     => '0',
        REFCLK_HROW_CK_SEL    => 0,      
        REFCLK_ICNTL_RX       => 0                                      
    )
    port map (
        O         => open,
        ODIV2     => Clock_100_GTY,
        CEB       => '0',             -- Zero = on
                      
        I         => mcio1_100mhz_clk_p,
        IB        => mcio1_100mhz_clk_n
    );
  
    BUFG_GT_inst : BUFG_GT
    generic map (
        SIM_DEVICE  => "VERSAL_HBM"
    )
    port map (
        CLR     => '0',
        CLRMASK => '0',
        CE      => '1',
        CEMASK  => '0',
        DIV     => "000",

        I       => Clock_100_GTY,
        O       => Clock_100_GTY_buf
    );

----------------------------------------------------------------
-- MMCM 
    i_system_clock : clk_system_base
    Port map( 
        clk_in_100      => Clock_100_GTY_buf,
        clk_out_600     => clock_600_no_buffer
    );
    
    -- The mbuf clock buffer generates the divided clock at the leaf clock nodes,
    -- to create low-skew synchronous clocks.
    MBUFGCE_inst : MBUFGCE
    generic map (
        CE_TYPE => "SYNC",     -- ASYNC, HARDSYNC, SYNC
        IS_CE_INVERTED => '0', -- Programmable inversion on CE
        IS_I_INVERTED => '0',  -- Programmable inversion on I
        MODE => "PERFORMANCE"  -- For PERFORMANCE MODE, the outputs are generated as follows:  O1 = I O2 = I/2 O3 = I/4 O4 = I/8 <br/>
    ) port map (
        O1 => clock_600,          -- 1-bit output: Buffer
        O2 => clock_300,          -- 1-bit output: Buffer
        O3 => open,               -- 1-bit output: Buffer
        O4 => open,               -- 1-bit output: Buffer
        CE => '1',                -- 1-bit input: Buffer enable
        CLRB_LEAF => '1',         -- 1-bit input: Active low clear
        I => clock_600_no_buffer  -- 1-bit input: Buffer
    );
    
    reset_300_proc : process(clock_300)
    begin
        if rising_edge(clock_300) then
            if clock_300_rst_cnt = 1 then
                clock_300_rst       <= '0';
            else
                clock_300_rst_cnt   <= clock_300_rst_cnt - 1;
                clock_300_rst       <= '1';
            end if;
        end if;
    end process;
    
----------------------------------------------------------------
-- gen_100G : IF (NOT G_200G_DCMAC) GENERATE
--    i_dcmac_wrapper : entity versal_dcmac_lib.dcmac_wrapper
--    Generic map (
--        G_STATS_NSU             => FALSE,
--        G_DEBUG_ILA             => FALSE
--    )
--    Port map ( 
--        i_clk                   => Clock_100_GTY_buf,
--        i_reset                 => Clock_100_resetn,
        
--        i_host_clk              => clock_300,
--        i_host_clk_rst          => clock_300_rst,
        
--        ------------------------
        
--        o_system_stats_vec      => system_stats_vec,
        
--        ------------------------
   
--        qsfp0_322mhz_clk_p      => qsfp0_322mhz_clk_p,
--        qsfp0_322mhz_clk_n      => qsfp0_322mhz_clk_n,
        
--        qsfp0_4x_grx_p          => qsfp0_4x_grx_p,
--        qsfp0_4x_grx_n          => qsfp0_4x_grx_n,
        
--        qsfp0_4x_gtx_p          => qsfp0_4x_gtx_p,
--        qsfp0_4x_gtx_n          => qsfp0_4x_gtx_n,

--        qsfp1_4x_grx_p          => qsfp1_4x_grx_p,
--        qsfp1_4x_grx_n          => qsfp1_4x_grx_n,
        
--        qsfp1_4x_gtx_p          => qsfp1_4x_gtx_p,
--        qsfp1_4x_gtx_n          => qsfp1_4x_gtx_n,
        
--        ------------------------
--        o_dcmac_clk             => open, --dcmac_clk,
        
--        i_dcmac_rst_trigger     => '0', --dcmac_reset_sys_peripheral,
        
--        o_port_0_rx_bus         => open, --dcmac_rx_data_0,
--        o_port_1_rx_bus         => open, --dcmac_rx_data_1,

--        o_port_0_tx_bus         => null_seg_streaming_axi, --dcmac_tx_data_0,
--        o_port_0_tx_ready       => open, --dcmac_tx_ready_0,
--        o_port_1_tx_bus         => null_seg_streaming_axi, --dcmac_tx_data_1,

--        o_port_0_locked         => open, --dcmac_locked(0),
--        o_port_1_locked         => open --dcmac_locked(1)
--    );
-- END GENERATE;
-- ----------------------------------------------------------------
-- gen_200G : IF (G_200G_DCMAC) GENERATE
--     gen_upper_qsfp_cages : IF (G_UPPER_PCIBRACKET_PORT) GENERATE
--         i_200g_upper_dcmac_wrapper : entity versal_dcmac_lib.dcmac_200g_wrapper
--         Generic map (
--             G_UPPER_PCIBRACKET_PORT => G_UPPER_PCIBRACKET_PORT,
--             G_DEBUG_ILA             => FALSE
--         )
--         Port map ( 
--             i_clk                   => Clock_100_GTY_buf,
--             i_reset                 => Clock_100_resetn,
            
--             i_host_clk              => clock_300,
--             i_host_clk_rst          => clock_300_rst,

--             ------------------------
            
--             o_system_stats_vec      => system_stats_vec,
            
--             ------------------------
    
--             qsfp0_322mhz_clk_p      => qsfp0_322mhz_clk_p,
--             qsfp0_322mhz_clk_n      => qsfp0_322mhz_clk_n,
            
--             qsfp0_4x_grx_p          => qsfp0_4x_grx_p,
--             qsfp0_4x_grx_n          => qsfp0_4x_grx_n,
            
--             qsfp0_4x_gtx_p          => qsfp0_4x_gtx_p,
--             qsfp0_4x_gtx_n          => qsfp0_4x_gtx_n,

--             qsfp1_4x_grx_p          => qsfp1_4x_grx_p,
--             qsfp1_4x_grx_n          => qsfp1_4x_grx_n,
            
--             qsfp1_4x_gtx_p          => qsfp1_4x_gtx_p,
--             qsfp1_4x_gtx_n          => qsfp1_4x_gtx_n,
            
--             ------------------------------------------------
            
--             o_dcmac_clk             => dcmac_clk,
            
--             i_dcmac_rst_trigger     => dcmac_reset_sys_peripheral,
            
--             o_port_0_rx_bus         => dcmac_rx_data_0,
--             o_port_1_rx_bus         => dcmac_rx_data_1,

--             o_port_0_tx_bus         => dcmac_tx_data_0,
--             o_port_0_tx_ready       => dcmac_tx_ready_0,
--             o_port_1_tx_bus         => dcmac_tx_data_1,

--             o_port_0_locked         => dcmac_locked(0),
--             o_port_1_locked         => dcmac_locked(1)
--         );
--     END GENERATE;

    i_dcmac_wrapper : entity versal_dcmac_lib.dcmac_200g_wrapper
    Generic map (
        G_UPPER_PCIBRACKET_PORT => FALSE,
        G_DEBUG_ILA             => FALSE
    )
    Port map ( 
        i_clk                   => Clock_100_GTY_buf,
        i_reset                 => Clock_100_resetn,
        
        i_host_clk              => clock_300,
        i_host_clk_rst          => clock_300_rst,
        
        ------------------------
        
        o_system_stats_vec      => system_stats_vec,
        
        ------------------------
        
        qsfp0_322mhz_clk_p      => qsfp2_322mhz_clk_p,
        qsfp0_322mhz_clk_n      => qsfp2_322mhz_clk_n,
        
        qsfp0_4x_grx_p          => qsfp3_4x_grx_p,
        qsfp0_4x_grx_n          => qsfp3_4x_grx_n,
        
        qsfp0_4x_gtx_p          => qsfp3_4x_gtx_p,
        qsfp0_4x_gtx_n          => qsfp3_4x_gtx_n,
        
        qsfp1_4x_grx_p          => qsfp2_4x_grx_p,
        qsfp1_4x_grx_n          => qsfp2_4x_grx_n,
        
        qsfp1_4x_gtx_p          => qsfp2_4x_gtx_p,
        qsfp1_4x_gtx_n          => qsfp2_4x_gtx_n,
        
        ------------------------------------------------
        
        o_dcmac_clk             => dcmac_clk,
        
        i_dcmac_rst_trigger     => '0', --dcmac_reset_sys_peripheral,
        
        o_port_0_rx_bus         => dcmac_rx_data_0,
        o_port_1_rx_bus         => dcmac_rx_data_1,
        
        i_port_0_tx_bus         => dcmac_tx_data_0,
        o_port_0_tx_ready       => dcmac_tx_ready_0,
        i_port_1_tx_bus         => dcmac_tx_data_1,
        
        o_port_0_locked         => dcmac_locked(0),
        o_port_1_locked         => dcmac_locked(1)
    );

----------------------------------------------------------------
    i_v80_board : entity work.top_wrapper
    port map (

        gt_pcie_refclk_clk_n    => gt_pcie_refclk_clk_n,
        gt_pcie_refclk_clk_p    => gt_pcie_refclk_clk_p,
        gt_pciea1_grx_n         => gt_pciea1_grx_n,
        gt_pciea1_grx_p         => gt_pciea1_grx_p,
        gt_pciea1_gtx_n         => gt_pciea1_gtx_n,
        gt_pciea1_gtx_p         => gt_pciea1_gtx_p,
        
        CIPS_clk_100            => Clock_100,
               
        hbm_ref_clk_0_clk_n     => hbm_ref_clk_0_clk_n,
        hbm_ref_clk_0_clk_p     => hbm_ref_clk_0_clk_p,
        hbm_ref_clk_1_clk_n     => hbm_ref_clk_1_clk_n,
        hbm_ref_clk_1_clk_p     => hbm_ref_clk_1_clk_p,
        
        smbus_0_scl_io          => smbus_0_scl_io,
        smbus_0_sda_io          => smbus_0_sda_io,

        sys_clk0_0_clk_p        => sys_clk0_0_clk_p,
        sys_clk0_0_clk_n        => sys_clk0_0_clk_n,
        sys_clk0_1_clk_p        => sys_clk0_1_clk_p,
        sys_clk0_1_clk_n        => sys_clk0_1_clk_n,
        
        CH0_DDR4_0_0_dq         => CH0_DDR4_0_0_dq,
        CH0_DDR4_0_0_dqs_t      => CH0_DDR4_0_0_dqs_t,
        CH0_DDR4_0_0_dqs_c      => CH0_DDR4_0_0_dqs_c,
        CH0_DDR4_0_0_adr        => CH0_DDR4_0_0_adr,
        CH0_DDR4_0_0_ba         => CH0_DDR4_0_0_ba,
        CH0_DDR4_0_0_bg         => CH0_DDR4_0_0_bg,
        CH0_DDR4_0_0_act_n      => CH0_DDR4_0_0_act_n,
        CH0_DDR4_0_0_reset_n    => CH0_DDR4_0_0_reset_n,
        CH0_DDR4_0_0_ck_t       => CH0_DDR4_0_0_ck_t,
        CH0_DDR4_0_0_ck_c       => CH0_DDR4_0_0_ck_c,
        CH0_DDR4_0_0_cke        => CH0_DDR4_0_0_cke,
        CH0_DDR4_0_0_cs_n       => CH0_DDR4_0_0_cs_n,
        CH0_DDR4_0_0_dm_n       => CH0_DDR4_0_0_dm_n,
        CH0_DDR4_0_0_odt        => CH0_DDR4_0_0_odt,
        CH0_DDR4_0_1_dq         => CH0_DDR4_0_1_dq,
        CH0_DDR4_0_1_dqs_t      => CH0_DDR4_0_1_dqs_t,
        CH0_DDR4_0_1_dqs_c      => CH0_DDR4_0_1_dqs_c,
        CH0_DDR4_0_1_adr        => CH0_DDR4_0_1_adr,
        CH0_DDR4_0_1_ba         => CH0_DDR4_0_1_ba,
        CH0_DDR4_0_1_bg         => CH0_DDR4_0_1_bg,
        CH0_DDR4_0_1_act_n      => CH0_DDR4_0_1_act_n,
        CH0_DDR4_0_1_reset_n    => CH0_DDR4_0_1_reset_n,
        CH0_DDR4_0_1_ck_t       => CH0_DDR4_0_1_ck_t,
        CH0_DDR4_0_1_ck_c       => CH0_DDR4_0_1_ck_c,
        CH0_DDR4_0_1_cke        => CH0_DDR4_0_1_cke,
        CH0_DDR4_0_1_cs_n       => CH0_DDR4_0_1_cs_n,
        CH0_DDR4_0_1_odt        => CH0_DDR4_0_1_odt,
        CH0_DDR4_0_1_par        => CH0_DDR4_0_1_par,
        CH0_DDR4_0_1_alert_n    => CH0_DDR4_0_1_alert_n
    
      );
----------------------------------------------------------------    

i_dcmac_to_cmac : entity versal_dcmac_lib.segment_to_saxi 
    Port Map ( 
        -- Data in from the DCMAC
        i_MAC_clk               => dcmac_clk,
        i_MAC_rst               => NOT dcmac_locked(0),
        
        i_dcmac_data_clk        => clk_data_input,
        i_dcmac_data_rst        => clk_data_input_rst,
        
        i_clk_args_domain       => clock_300,
        i_clk_args_domain_rst   => '0',

        -- Streaming AXI interface - compatible with CMAC S_AXI
        -- RX
        o_rx_axis_tdata         => rx_axis_tdata,
        o_rx_axis_tkeep         => rx_axis_tkeep,
        o_rx_axis_tlast         => rx_axis_tlast,
        i_rx_axis_tready        => rx_axis_tready,
        o_rx_axis_tuser         => rx_axis_tuser,
        o_rx_axis_tvalid        => rx_axis_tvalid,
        
        o_dcmac_locked          => open,
        
        o_vlan_stats            => vlan_stats,

        -- Segmented Streaming AXI, 512
        i_data_to_receive       => dcmac_rx_data_0

    );

debug_gen : if g_DEBUG_ILA GENERATE
    debug_v80_top : ila_0 
    Port map ( 
        clk                     => clock_300,
        probe0(31 downto 0)     => std_logic_vector(clock_300_rst_cnt),
        probe0(32)              => clock_300_rst,
        probe0(127 downto 33)   => (others => '0')
    );
end generate;

i_correlator_core : entity correlator_lib.correlator_core
    generic map (
        -- GENERICS for use in the testbench 
        g_SIMULATION                => FALSE,  -- when true, the 100GE core is disabled and instead the lbus comes from the top level pins
        g_USE_META                  => FALSE,    -- Put meta data into the memory in place of the actual data, to make it easier to find bugs in the corner turn.
        -- GLOBAL GENERICS for PERENTIE LOGIC
        g_DEBUG_ILA                 => FALSE,  -- the ila_0 IP is 128 bits wide, but the ila_0 components in correlator_core and packet_player are 192 bits wide, so leave this FALSE
        g_CT1_DEBUG_ILA             => TRUE,   -- corner turn 1 debug ILAs (ila_ct1_a, ila_ct1_b)

        g_FIRMWARE_MAJOR_VERSION    => C_FIRMWARE_MAJOR_VERSION,
        g_FIRMWARE_MINOR_VERSION    => C_FIRMWARE_MINOR_VERSION,
        g_FIRMWARE_PATCH_VERSION    => C_FIRMWARE_PATCH_VERSION
    )
    port map (
        clk_100         => Clock_100_GTY_buf,
        clk_100_rst     => '0',
        
        clk_300             => clock_300,
        clk_600             => clock_600,
        clk_300_rst         => clock_300_rst,
               
        o_clk_data_input        => clk_data_input,
        o_clk_data_input_rst    => clk_data_input_rst,
        
        -- Received data from 100GE
        i_axis_tdata        => rx_axis_tdata,
        i_axis_tkeep        => rx_axis_tkeep,
        i_axis_tlast        => rx_axis_tlast,
        i_axis_tuser        => rx_axis_tuser,
        i_axis_tvalid       => rx_axis_tvalid,
        
        -- Data to be transmitted on 100GE
        o_dcmac_tx_data_0   => dcmac_tx_data_0,
        i_dcmac_tx_ready_0  => dcmac_tx_ready_0,
        
        i_dcmac_clk         => dcmac_clk,
        i_dcmac_locked      => dcmac_locked(0),
        
        i_vlan_stats        => vlan_stats,
        -- reset of the valid memory is in progress.
        o_validMemRstActive => open,
        
        -- Other signals to/from the timeslave 
        i_PTP_time_ARGs_clk     => (others => '0'),
        o_dcmac_reset           => dcmac_reset_sys_peripheral,
        
        i_eth100G_rx_total_packets  => system_stats_vec(0),
        i_eth100G_rx_bad_fcs        => system_stats_vec(1),
        i_eth100G_rx_bad_code       => system_stats_vec(2),
        i_eth100G_tx_total_packets  => system_stats_vec(3),
        
        
        -- trigger readout of the second corner turn data without waiting for the rest of the signal chain.
        -- used in testing with pre-load of the second corner turn HBM data
        i_ct2_readout_start         => '0',
        i_ct2_readout_buffer        => '0',
        i_ct2_readout_frameCount    => (others => '0'),
        
        i_input_HBM_reset           => '0'
    );

    
END structure;
