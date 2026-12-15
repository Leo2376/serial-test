// FPGA top for Digilent Nexys4 DDR (xc7a100tcsg324-1).
// Clock plan:
//   clk100 (board osc) -> PLL -> clk_sys 50 MHz (CPU/peripherals/slink1)
//   clk_link2_i = MIG ui_clk (~75 MHz): serial link #2's link clock AND the
//   DDR AXI domain -> axi_dwc (32<->128 AXI width converter) -> MIG S_AXI, in the
//   ui_clk domain, so no extra clock-conversion IP is needed. The slink's own
//   APB CDC crosses 0x6004_xxxx register accesses from clk_sys.
// The two serial_link instances share no clock: only their 36 IF wires and
// the forwarded ddr_rcv_clk cross between them, exactly as in the validated
// simulation (tb/tb_serial_test.sv).
module top_n4ddr
    import soc_axi_pkg::*;
(
    input  logic        clk100,
    input  logic        cpu_resetn,   // active-low push button (Arduino header)

    input  logic        uart_rx_i,
    output logic        uart_tx_o,

    output logic [3:0]  led,

    // DDR2 physical interface (MIG; pin constraints from the MIG XDC)
    inout  wire [15:0] ddr2_dq,
    inout  wire [1:0]  ddr2_dqs_n,
    inout  wire [1:0]  ddr2_dqs_p,
    output wire [12:0] ddr2_addr,   // DDR2 MT47H64M16: 13-bit row address
    output wire [2:0]  ddr2_ba,
    output wire        ddr2_ras_n,
    output wire        ddr2_cas_n,
    output wire        ddr2_we_n,
    output wire [0:0]  ddr2_ck_p,
    output wire [0:0]  ddr2_ck_n,
    output wire [0:0]  ddr2_cke,
    output wire [0:0]  ddr2_cs_n,
    output wire [1:0]  ddr2_dm,
    output wire        ddr2_odt
);

    logic        clk_sys, locked;
    logic        clkfb;            // MMCM feedback loop
    logic        clk_ref200;       // 200 MHz MIG iodelay reference clock
    logic        rst_sys_n, rst_link2_n;
    logic        mig_ui_clk;       // MIG user interface clock (~75 MHz)
    logic        mig_mmcm_locked;  // MIG-internal MMCM lock status
    logic        mig_ui_rst;       // active high, ui_clk domain
    logic        calib_done;

    // ------------------------------------------------------------------
    // 50 MHz system clock from the 100 MHz board oscillator
    // ------------------------------------------------------------------
    MMCME2_BASE #(
        .BANDWIDTH          ("OPTIMIZED"),
        .CLKIN1_PERIOD      (10.000),
        .CLKFBOUT_MULT_F    (10.000),  // 100 -> 1000 MHz VCO
        .DIVCLK_DIVIDE      (1),
        .CLKOUT0_DIVIDE_F   (20.000),  // -> 50 MHz
        .CLKOUT1_DIVIDE     (5),       // -> 200 MHz (MIG clk_ref)
        .CLKFBOUT_PHASE     (0.0)
    ) pll_sys (
        .CLKFBOUT   (clkfb),     // feedback loop: without it the MMCM
                                 // never locks and the CPU stays in reset
        .CLKOUT0    (clk_sys),
        .CLKOUT1    (clk_ref200),
        .CLKOUT2    (),
        .CLKOUT3    (),
        .CLKOUT4    (),
        .CLKOUT5    (),
        .CLKOUT6    (),
        .LOCKED     (locked),
        .CLKIN1     (clk100),
        .PWRDWN     (1'b0),
        .RST        (1'b0),
        .CLKFBIN    (clkfb)
    );

    // reset synchronizer for clk_sys
    logic [2:0] rst_ff;
    // Active-low release: hold at 0 while unlocked, shift in 1s after lock.
    // (Was inverted: released while unlocking, then stuck in reset forever.)
    always_ff @(posedge clk_sys or negedge locked) begin
        if (!locked)
            rst_ff <= 3'b000;
        else
            rst_ff <= {1'b1, rst_ff[2:1]};
    end
    assign rst_sys_n = rst_ff[0];

    // ------------------------------------------------------------------
    // SoC
    // ------------------------------------------------------------------
    axi_req_t  ddr_req;
    axi_resp_t ddr_rsp;

    serial_test_soc u_soc (
        .clk_sys_i    (clk_sys),
        .rst_sys_ni   (rst_sys_n),
        .clk_link2_i  (mig_ui_clk),
        .rst_link2_ni (rst_link2_n),
        .ddr_req_o    (ddr_req),
        .ddr_rsp_i    (ddr_rsp),
        .uart_rx_i    (uart_rx_i),
        .uart_tx_o    (uart_tx_o),
        .uart_irq_o   (),
        .mtime_o      (),
        .dbg_alive_led  (),
        .dbg_banner_led ()
    );

    // ------------------------------------------------------------------
    // 32-bit PULP struct AXI -> classic AXI4 interface, then widen 32->128
    // ------------------------------------------------------------------
    axi_interface ddr32_if();

    axi_struct_to_if u_ddr_adapt (
        .req_i  (ddr_req),
        .rsp_o  (ddr_rsp),
        .axi_if (ddr32_if)
    );

    // ------------------------------------------------------------------
    // AXI data width converter: 32-bit SoC AXI4 <-> 128-bit MIG native AXI4 (DDR2)
    // (both sides in the ui_clk domain; slave-side ID width 4)
    // Note: in this configuration the DWC has no master-side ID ports --
    // it tracks outstanding transactions internally; the MIG sees ID 0.
    // ------------------------------------------------------------------
    logic [127:0] mig_rdata;
    logic [31:0]  mig_awaddr, mig_araddr;
    logic [7:0]   mig_awlen, mig_arlen;
    logic [2:0]   mig_awsize, mig_arsize;
    logic [1:0]   mig_awburst, mig_arburst, mig_bresp, mig_rresp;
    logic [0:0]   mig_awlock, mig_arlock;
    logic [3:0]   mig_awcache, mig_arcache;
    logic [2:0]   mig_awprot, mig_arprot;
    logic [3:0]   mig_awqos, mig_arqos;
    logic         mig_awvalid, mig_awready, mig_wvalid, mig_wready;
    logic         mig_bvalid, mig_bready, mig_arvalid, mig_arready;
    logic         mig_rvalid, mig_rready, mig_wlast, mig_rlast;
    logic [127:0] mig_wdata;
    logic [15:0]  mig_wstrb;

    axi_dwc u_dwc (
        .s_axi_aclk     (mig_ui_clk),
        .s_axi_aresetn  (~mig_ui_rst),
        .s_axi_awid     (ddr32_if.awid[3:0]),
        .s_axi_awaddr   (ddr32_if.awaddr),
        .s_axi_awlen    (ddr32_if.awlen),
        .s_axi_awsize   (ddr32_if.awsize),
        .s_axi_awburst  (ddr32_if.awburst),
        .s_axi_awlock   ({{1'b0}, ddr32_if.awlock}),
        .s_axi_awcache  (ddr32_if.awcache),
        .s_axi_awprot   (3'b000),
        .s_axi_awregion (4'b0000),
        .s_axi_awqos    (4'b0000),
        .s_axi_awvalid  (ddr32_if.awvalid),
        .s_axi_awready  (ddr32_if.awready),
        .s_axi_wdata    (ddr32_if.wdata),
        .s_axi_wstrb    (ddr32_if.wstrb),
        .s_axi_wlast    (ddr32_if.wlast),
        .s_axi_wvalid   (ddr32_if.wvalid),
        .s_axi_wready   (ddr32_if.wready),
        .s_axi_bid      (ddr32_if.bid[3:0]),
        .s_axi_bresp    (ddr32_if.bresp),
        .s_axi_bvalid   (ddr32_if.bvalid),
        .s_axi_bready   (ddr32_if.bready),
        .s_axi_arid     (ddr32_if.arid[3:0]),
        .s_axi_araddr   (ddr32_if.araddr),
        .s_axi_arlen    (ddr32_if.arlen),
        .s_axi_arsize   (ddr32_if.arsize),
        .s_axi_arburst  (ddr32_if.arburst),
        .s_axi_arlock   ({{1'b0}, ddr32_if.arlock}),
        .s_axi_arcache  (ddr32_if.arcache),
        .s_axi_arprot   (3'b000),
        .s_axi_arregion (4'b0000),
        .s_axi_arqos    (4'b0000),
        .s_axi_arvalid  (ddr32_if.arvalid),
        .s_axi_arready  (ddr32_if.arready),
        .s_axi_rid      (ddr32_if.rid[3:0]),
        .s_axi_rdata    (ddr32_if.rdata),
        .s_axi_rresp    (ddr32_if.rresp),
        .s_axi_rlast    (ddr32_if.rlast),
        .s_axi_rvalid   (ddr32_if.rvalid),
        .s_axi_rready   (ddr32_if.rready),
        .m_axi_awaddr   (mig_awaddr),
        .m_axi_awlen    (mig_awlen),
        .m_axi_awsize   (mig_awsize),
        .m_axi_awburst  (mig_awburst),
        .m_axi_awlock   (mig_awlock),
        .m_axi_awcache  (mig_awcache),
        .m_axi_awprot   (mig_awprot),
        .m_axi_awregion (),
        .m_axi_awqos    (mig_awqos),
        .m_axi_awvalid  (mig_awvalid),
        .m_axi_awready  (mig_awready),
        .m_axi_wdata    (mig_wdata),
        .m_axi_wstrb    (mig_wstrb),
        .m_axi_wlast    (mig_wlast),
        .m_axi_wvalid   (mig_wvalid),
        .m_axi_wready   (mig_wready),
        .m_axi_bresp    (mig_bresp),
        .m_axi_bvalid   (mig_bvalid),
        .m_axi_bready   (mig_bready),
        .m_axi_araddr   (mig_araddr),
        .m_axi_arlen    (mig_arlen),
        .m_axi_arsize   (mig_arsize),
        .m_axi_arburst  (mig_arburst),
        .m_axi_arlock   (mig_arlock),
        .m_axi_arcache  (mig_arcache),
        .m_axi_arprot   (mig_arprot),
        .m_axi_arregion (),
        .m_axi_arqos    (mig_arqos),
        .m_axi_arvalid  (mig_arvalid),
        .m_axi_arready  (mig_arready),
        .m_axi_rdata    (mig_rdata),
        .m_axi_rresp    (mig_rresp),
        .m_axi_rlast    (mig_rlast),
        .m_axi_rvalid   (mig_rvalid),
        .m_axi_rready   (mig_rready)
    );

    // The DWC returns 4-bit IDs; the SoC's axi_interface carries 6-bit IDs.
    // CVA5's axi_adapter only indexes with rid[2:0]/bid[2:0] (its arid/awid
    // upper bits are already '0), so tie the unused upper bits off explicitly
    // to avoid X-propagation in sim and undriven nets in synthesis.
    assign ddr32_if.rid[5:4] = '0;
    assign ddr32_if.bid[5:4] = '0;

    ddr2_mig u_ddr2 (
        .ddr2_dq        (ddr2_dq),
        .ddr2_dqs_n     (ddr2_dqs_n),
        .ddr2_dqs_p     (ddr2_dqs_p),
        .ddr2_addr      (ddr2_addr),
        .ddr2_ba        (ddr2_ba),
        .ddr2_ras_n     (ddr2_ras_n),
        .ddr2_cas_n     (ddr2_cas_n),
        .ddr2_we_n      (ddr2_we_n),
        .ddr2_ck_p      (ddr2_ck_p),
        .ddr2_ck_n      (ddr2_ck_n),
        .ddr2_cke       (ddr2_cke),
        .ddr2_cs_n      (ddr2_cs_n),
        .ddr2_dm        (ddr2_dm),
        .ddr2_odt       (ddr2_odt),

        .sys_clk_i      (clk100),
        .clk_ref_i      (clk_ref200),
        .sys_rst        (cpu_resetn),   // MIG sys_rst is ACTIVE LOW (SysResetPolarity)

        .ui_clk         (mig_ui_clk),
        .ui_clk_sync_rst(mig_ui_rst),
        .aresetn        (~mig_ui_rst),
        .init_calib_complete(calib_done),

        // 128-bit AXI4 from the width converter
        .s_axi_awid     (4'b0),
        .s_axi_awaddr   (mig_awaddr),
        .s_axi_awlen    (mig_awlen),
        .s_axi_awsize   (mig_awsize),
        .s_axi_awburst  (mig_awburst),
        .s_axi_awlock   (mig_awlock),
        .s_axi_awcache  (mig_awcache),
        .s_axi_awprot   (mig_awprot),
        .s_axi_awqos    (mig_awqos),
        .s_axi_awvalid  (mig_awvalid),
        .s_axi_awready  (mig_awready),
        .s_axi_wdata    (mig_wdata),
        .s_axi_wstrb    (mig_wstrb),
        .s_axi_wlast    (mig_wlast),
        .s_axi_wvalid   (mig_wvalid),
        .s_axi_wready   (mig_wready),
        .s_axi_bid      (),
        .s_axi_bresp    (mig_bresp),
        .s_axi_bvalid   (mig_bvalid),
        .s_axi_bready   (mig_bready),
        .s_axi_arid     (4'b0),
        .s_axi_araddr   (mig_araddr),
        .s_axi_arlen    (mig_arlen),
        .s_axi_arsize   (mig_arsize),
        .s_axi_arburst  (mig_arburst),
        .s_axi_arlock   (mig_arlock),
        .s_axi_arcache  (mig_arcache),
        .s_axi_arprot   (mig_arprot),
        .s_axi_arqos    (mig_arqos),
        .s_axi_arvalid  (mig_arvalid),
        .s_axi_arready  (mig_arready),
        .s_axi_rid      (),
        .s_axi_rdata    (mig_rdata),
        .s_axi_rresp    (mig_rresp),
        .s_axi_rlast    (mig_rlast),
        .s_axi_rvalid   (mig_rvalid),
        .s_axi_rready   (mig_rready),
        // unused ancillary
        .mmcm_locked    (mig_mmcm_locked),
        .app_sr_req     (1'b0),
        .app_ref_req    (1'b0),
        .app_zq_req     (1'b0),
        .app_sr_active  (),
        .app_ref_ack    (),
        .app_zq_ack     ()
        // no device_temp port: the DDR2 MIG config has XADC disabled
    );

    assign rst_link2_n = ~mig_ui_rst;

    // LEDs: calibration done, heartbeat, uart tx echo
    assign led[0] = calib_done;
    logic [24:0] hb_cnt;
    always_ff @(posedge clk_sys) hb_cnt <= hb_cnt + 25'd1;
    assign led[1] = ~hb_cnt[24];
    assign led[2] = rst_sys_n;        // live: CPU reset actually released
    assign led[3] = mig_mmcm_locked;  // MIG's internal MMCM locked
    // (dbg_alive_led/dbg_banner_led unconnected in this build)

endmodule
