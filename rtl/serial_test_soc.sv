// serial-test SoC core: CVA5 + boot ROM + UART + CLINT + scratch RAM +
// two PULP serial_link instances back-to-back over the 36 IF wires.
//
// Clock domains:
//   clk_sys_i  (A): CPU, peripherals, ROM, serial link #1 (link + regs)
//   clk_link2_i(B): serial link #2 link clock (independent phase; represents
//                   the remote die's clock). Its AXI out is in this domain.
//                   Its APB regs are crossed by the slink's own apb_cdc.
// The two instances share NO clocks: only ddr_o/ddr_i and the forwarded
// source-synchronous clocks ddr_rcv_clk_o/i cross between them.
//
// Address decode (peripheral bus, absolute addresses):
//   0x6001_xxxx UART           0x6002_xxxx CLINT
//   0x6003_xxxx slink1 regs    0x6004_xxxx slink2 regs
//   0x6005_xxxx scratch RAM
//   0x6000_xxxx boot ROM (wishbone ibus, outside this decoder)
module serial_test_soc
    import soc_axi_pkg::*;
    import slink_reg_pkg::*; // NumChannels=2, NumLanes=8, EnDdr=1
(
    input  logic        clk_sys_i,
    input  logic        rst_sys_ni,
    input  logic        clk_link2_i,
    input  logic        rst_link2_ni,
    // DDR AXI (serial link #2 out, clk_link2_i domain)
    output axi_req_t    ddr_req_o,
    input  axi_resp_t   ddr_rsp_i,
    // UART
    input  logic        uart_rx_i,
    output logic        uart_tx_o,
    output logic        uart_irq_o,
    // diagnostics
    output logic [63:0] mtime_o,
    // bring-up: sticky flags, set by real AXI writes from the CPU
    output logic        dbg_alive_led,   // any peripheral-AXI write handshake
    output logic        dbg_banner_led   // a write to the UART THR (slave 1)
);

    // =========================================================
    // CPU
    // =========================================================
    axi_interface cpu_periph_axi();  // uncached peripheral AXI (used as AXI-Lite)
    mem_interface mem_ch [0:0]();    // cache-miss channel (single core)
    wishbone_interface rom_wb_if();

    logic [63:0] mtime;
    logic        mtip, msip;

    cva5_soc_wrapper cpu (
        .clk       (clk_sys_i),
        .rstn      (rst_sys_ni),
        .m_axi     (cpu_periph_axi),
        .mem       (mem_ch[0]),
        .iwishbone (rom_wb_if),
        .mtime     (mtime),
        .mtip      (mtip),
        .msip      (msip),
        .uart_irq  (uart_irq_o)
    );

    assign mtime_o = mtime;

    // cache misses -> AXI4 (still clk_sys domain)
    axi_interface mem_axi_if();
    axi_adapter #(.NUM_CORES(1)) u_mem_axi_adapter (
        .clk  (clk_sys_i),
        .rst  (~rst_sys_ni),
        .mems (mem_ch),
        .axi  (mem_axi_if)
    );

    // =========================================================
    // serial link #1 (host side): AXI in from cache-miss path
    // =========================================================
    axi_req_t  mem_req;
    axi_resp_t mem_rsp;
    axi_if_to_struct u_mem_axi2struct (
        .axi_if (mem_axi_if),
        .req_o  (mem_req),
        .rsp_i  (mem_rsp)
    );

    logic [NumChannels-1:0] slink1_rcv_clk, slink2_rcv_clk;
    logic [NumChannels-1:0][NumLanes-1:0] slink1_ddr_o, slink1_ddr_i;
    logic [NumChannels-1:0][NumLanes-1:0] slink2_ddr_o, slink2_ddr_i;

    axi_req_t  slink2_in_req;
    axi_resp_t slink2_in_rsp;
    axi_req_t  slink2_out_req;
    axi_resp_t slink2_out_rsp;

    apb_req_t  slink1_apb_req, slink2_apb_req;
    apb_resp_t slink1_apb_rsp, slink2_apb_rsp;

    // idle response for slink1's unused AXI master port (no local bus there)
    axi_resp_t slink1_axi_out_rsp_idle;
    assign slink1_axi_out_rsp_idle = '{aw_ready: 1'b1, ar_ready: 1'b1, w_ready: 1'b1,
                                       b_valid: 1'b0, r_valid: 1'b0, default: '0};

    slink #(
        .NumCredits (8),
        .NoRegCdc   (1'b1),      // reg clk == clk_i == clk_sys
        .axi_req_t  (axi_req_t),
        .axi_rsp_t  (axi_resp_t),
        .aw_chan_t  (soc_axi_aw_chan_t),
        .w_chan_t   (soc_axi_w_chan_t),
        .b_chan_t   (soc_axi_b_chan_t),
        .ar_chan_t  (soc_axi_ar_chan_t),
        .r_chan_t   (soc_axi_r_chan_t),
        .apb_req_t  (apb_req_t),
        .apb_rsp_t  (apb_resp_t),
        .apb_addr_t (apb_addr_t),
        .apb_data_t (apb_data_t),
        .apb_strb_t (apb_strb_t)
    ) u_slink_host (
        .clk_i        (clk_sys_i),
        .rst_ni       (rst_sys_ni),
        .clk_sl_i     (clk_sys_i),
        .rst_sl_ni    (rst_sys_ni),
        .clk_reg_i    (clk_sys_i),
        .rst_reg_ni   (rst_sys_ni),
        .testmode_i   (1'b0),
        .axi_in_req_i (mem_req),
        .axi_in_rsp_o (mem_rsp),
        .axi_out_req_o(),          // host side does not master the local bus
        .axi_out_rsp_i(slink1_axi_out_rsp_idle),
        .apb_req_i    (slink1_apb_req),
        .apb_rsp_o    (slink1_apb_rsp),
        .ddr_rcv_clk_i(slink2_rcv_clk),
        .ddr_rcv_clk_o(slink1_rcv_clk),
        .ddr_i        (slink1_ddr_i),
        .ddr_o        (slink1_ddr_o),
        .isolated_i   (2'b00),
        .isolate_o    (),
        .clk_ena_o    (),
        .reset_no     ()
    );

    // =========================================================
    // serial link #2 (remote die side): AXI out to DDR
    // =========================================================
    slink #(
        .NumCredits (8),
        .NoRegCdc   (1'b0),      // reg clk (clk_sys) crosses to clk_link2 via apb_cdc
        .axi_req_t  (axi_req_t),
        .axi_rsp_t  (axi_resp_t),
        .aw_chan_t  (soc_axi_aw_chan_t),
        .w_chan_t   (soc_axi_w_chan_t),
        .b_chan_t   (soc_axi_b_chan_t),
        .ar_chan_t  (soc_axi_ar_chan_t),
        .r_chan_t   (soc_axi_r_chan_t),
        .apb_req_t  (apb_req_t),
        .apb_rsp_t  (apb_resp_t),
        .apb_addr_t (apb_addr_t),
        .apb_data_t (apb_data_t),
        .apb_strb_t (apb_strb_t)
    ) u_slink_remote (
        .clk_i        (clk_link2_i),
        .rst_ni       (rst_link2_ni),
        .clk_sl_i     (clk_link2_i),
        .rst_sl_ni    (rst_link2_ni),
        .clk_reg_i    (clk_sys_i),
        .rst_reg_ni   (rst_sys_ni),
        .testmode_i   (1'b0),
        .axi_in_req_i (slink2_in_req),
        .axi_in_rsp_o (slink2_in_rsp),
        .axi_out_req_o(ddr_req_o),
        .axi_out_rsp_i(ddr_rsp_i),
        .apb_req_i    (slink2_apb_req),
        .apb_rsp_o    (slink2_apb_rsp),
        .ddr_rcv_clk_i(slink1_rcv_clk),
        .ddr_rcv_clk_o(slink2_rcv_clk),
        .ddr_i        (slink2_ddr_i),
        .ddr_o        (slink2_ddr_o),
        .isolated_i   (2'b00),
        .isolate_o    (),
        .clk_ena_o    (),
        .reset_no     ()
    );

    // the only thing crossing between the two instances: the 36 IF wires
    assign slink2_ddr_i = slink1_ddr_o;
    assign slink1_ddr_i = slink2_ddr_o;

    // =========================================================
    // Peripheral decode + slaves
    // =========================================================
    // slave index: 0 ROM, 1 UART, 2 CLINT, 3 slink1 regs, 4 slink2 regs,
    //              5 scratch BRAM, 6 internal DECERR
    logic [6:0][31:0] p_awaddr;  logic [6:0] p_awvalid;  logic [6:0] p_awready;
    logic [6:0][31:0] p_wdata;   logic [6:0] p_wvalid;   logic [6:0] p_wready;
    logic [6:0][3:0]  p_wstrb;
    logic [6:0]       p_bvalid;  logic [6:0] p_bready;   logic [6:0][1:0] p_bresp;
    logic [6:0][31:0] p_araddr;  logic [6:0] p_arvalid;  logic [6:0] p_arready;
    logic [6:0][31:0] p_rdata;   logic [6:0] p_rvalid;   logic [6:0] p_rready;
    logic [6:0][1:0]  p_rresp;

    axi_lite_decoder u_decoder (
        .clk_i    (clk_sys_i),
        .rst_ni   (rst_sys_ni),
        .awvalid_i(cpu_periph_axi.awvalid),
        .awready_o(cpu_periph_axi.awready),
        .awaddr_i (cpu_periph_axi.awaddr),
        .wdata_i  (cpu_periph_axi.wdata),
        .wvalid_i (cpu_periph_axi.wvalid),
        .wready_o (cpu_periph_axi.wready),
        .wstrb_i  (cpu_periph_axi.wstrb),
        .bresp_o  (cpu_periph_axi.bresp),
        .bvalid_o (cpu_periph_axi.bvalid),
        .bready_i (cpu_periph_axi.bready),
        .arvalid_i(cpu_periph_axi.arvalid),
        .arready_o(cpu_periph_axi.arready),
        .araddr_i (cpu_periph_axi.araddr),
        .rdata_o  (cpu_periph_axi.rdata),
        .rresp_o  (cpu_periph_axi.rresp),
        .rvalid_o (cpu_periph_axi.rvalid),
        .rready_i (cpu_periph_axi.rready),
        .sel_o    (),
        .awaddr_o (p_awaddr), .awvalid_o (p_awvalid), .awready_i (p_awready),
        .wdata_o  (p_wdata),  .wvalid_o  (p_wvalid),  .wready_i  (p_wready),
        .wstrb_o  (p_wstrb),
        .bvalid_i (p_bvalid), .bready_o  (p_bready),  .bresp_i   (p_bresp),
        .araddr_o (p_araddr), .arvalid_o (p_arvalid), .arready_i (p_arready),
        .rdata_i  (p_rdata),  .rvalid_i  (p_rvalid),  .rready_o  (p_rready),
        .rresp_i  (p_rresp)
    );

    // single-beat read responses from AXI-Lite slaves must carry rlast for the CPU
    assign cpu_periph_axi.rlast = cpu_periph_axi.rvalid;
    assign cpu_periph_axi.rid   = '0;
    assign cpu_periph_axi.bid   = '0;

    // ---- slave 6: DECERR fallback (always ready, error response) ----
    always_comb begin
        p_awready[6] = 1'b1;
        p_wready[6]  = 1'b1;
        p_bvalid[6]  = 1'b1;   // immediate B response
        p_arready[6] = 1'b1;
        p_rvalid[6]  = 1'b1;   // immediate R response
        p_rdata[6]   = 32'h0;
        p_bresp[6]   = 2'b10;  // DECERR
        p_rresp[6]   = 2'b10;
    end

    // ---- slave 0: ROM (AXI-Lite read-only data port) ----
    // ROM_HEX_FILE can be defined on the command line (Vivado build.tcl sets
    // it to an absolute path; sim/synthesis use the default "rom.hex").
`ifndef ROM_HEX_FILE
`define ROM_HEX_FILE "rom.hex"
`endif
    rom_wb #(
        .WORDS    (4096),
        .MEM_FILE (`ROM_HEX_FILE)
    ) u_rom (
        .clk_i  (clk_sys_i),
        .rst_ni (rst_sys_ni),
        .wb     (rom_wb_if),
        .araddr_i (p_araddr[0]),
        .arvalid_i(p_arvalid[0]), .arready_o (p_arready[0]),
        .rdata_o  (p_rdata[0]),  .rresp_o   (p_rresp[0]),
        .rvalid_o (p_rvalid[0]), .rready_i  (p_rready[0])
    );

    // ---- slave 1: UART ----
    uart_axi #(
        .CLK_HZ (50_000_000),
        .BAUD   (115_200)
    ) u_uart (
        .clk_i    (clk_sys_i),
        .rst_ni   (rst_sys_ni),
        .rx_i     (uart_rx_i),
        .tx_o     (uart_tx_o),
        .irq_o    (uart_irq_o),
        .awaddr_i (p_awaddr[1]), .awvalid_i (p_awvalid[1]), .awready_o (p_awready[1]),
        .wdata_i  (p_wdata[1]),  .wvalid_i  (p_wvalid[1]),  .wready_o  (p_wready[1]),
        .wstrb_i  (p_wstrb[1]),
        .bresp_o  (p_bresp[1]),  .bvalid_o  (p_bvalid[1]),  .bready_i  (p_bready[1]),
        .araddr_i (p_araddr[1]),
        .arvalid_i(p_arvalid[1]),.arready_o (p_arready[1]),
        .rdata_o  (p_rdata[1]),  .rresp_o   (p_rresp[1]),
        .rvalid_o (p_rvalid[1]), .rready_i  (p_rready[1])
    );

    // ---- slave 2: CLINT ----
    clint_axi #(
        .CLK_HZ (50_000_000)
    ) u_clint (
        .clk_i    (clk_sys_i),
        .rst_ni   (rst_sys_ni),
        .mtip_o   (mtip),
        .msip_o   (msip),
        .mtime_o  (mtime),
        .awaddr_i (p_awaddr[2]), .awvalid_i (p_awvalid[2]), .awready_o (p_awready[2]),
        .wdata_i  (p_wdata[2]),  .wvalid_i  (p_wvalid[2]),  .wready_o  (p_wready[2]),
        .wstrb_i  (p_wstrb[2]),
        .bresp_o  (p_bresp[2]),  .bvalid_o  (p_bvalid[2]),  .bready_i  (p_bready[2]),
        .araddr_i (p_araddr[2]),
        .arvalid_i(p_arvalid[2]),.arready_o (p_arready[2]),
        .rdata_o  (p_rdata[2]),  .rresp_o   (p_rresp[2]),
        .rvalid_o (p_rvalid[2]), .rready_i  (p_rready[2])
    );

    // ---- slave 3: slink1 APB regs ----
    logic        pb1_psel, pb1_penable, pb1_pwrite, pb1_pready, pb1_pslverr;
    logic [31:0] pb1_paddr, pb1_pwdata, pb1_prdata;
    logic [3:0]  pb1_pstrb;

    axi_lite_to_apb u_apb_bridge1 (
        .clk_i    (clk_sys_i),
        .rst_ni   (rst_sys_ni),
        .awaddr_i (p_awaddr[3]), .awvalid_i (p_awvalid[3]), .awready_o (p_awready[3]),
        .wdata_i  (p_wdata[3]),  .wvalid_i  (p_wvalid[3]),  .wready_o  (p_wready[3]),
        .wstrb_i  (p_wstrb[3]),
        .bresp_o  (p_bresp[3]),  .bvalid_o  (p_bvalid[3]),  .bready_i  (p_bready[3]),
        .araddr_i (p_araddr[3]),
        .arvalid_i(p_arvalid[3]),.arready_o (p_arready[3]),
        .rdata_o  (p_rdata[3]),  .rresp_o   (p_rresp[3]),
        .rvalid_o (p_rvalid[3]), .rready_i  (p_rready[3]),
        .paddr_o  (pb1_paddr), .psel_o (pb1_psel), .penable_o (pb1_penable),
        .pwrite_o (pb1_pwrite), .pwdata_o (pb1_pwdata), .pstrb_o (pb1_pstrb),
        .prdata_i (pb1_prdata), .pready_i (pb1_pready), .pslverr_i (pb1_pslverr)
    );

    assign slink1_apb_req.paddr   = pb1_paddr;
    assign slink1_apb_req.pprot   = '0;
    assign slink1_apb_req.psel    = pb1_psel;
    assign slink1_apb_req.penable = pb1_penable;
    assign slink1_apb_req.pwrite  = pb1_pwrite;
    assign slink1_apb_req.pwdata  = pb1_pwdata;
    assign slink1_apb_req.pstrb   = pb1_pstrb;
    assign pb1_prdata  = slink1_apb_rsp.prdata;
    assign pb1_pready  = slink1_apb_rsp.pready;
    assign pb1_pslverr = slink1_apb_rsp.pslverr;

    // ---- slave 4: slink2 APB regs (reg domain crossed inside slink) ----
    logic        pb2_psel, pb2_penable, pb2_pwrite, pb2_pready, pb2_pslverr;
    logic [31:0] pb2_paddr, pb2_pwdata, pb2_prdata;
    logic [3:0]  pb2_pstrb;

    axi_lite_to_apb u_apb_bridge2 (
        .clk_i    (clk_sys_i),
        .rst_ni   (rst_sys_ni),
        .awaddr_i (p_awaddr[4]), .awvalid_i (p_awvalid[4]), .awready_o (p_awready[4]),
        .wdata_i  (p_wdata[4]),  .wvalid_i  (p_wvalid[4]),  .wready_o  (p_wready[4]),
        .wstrb_i  (p_wstrb[4]),
        .bresp_o  (p_bresp[4]),  .bvalid_o  (p_bvalid[4]),  .bready_i  (p_bready[4]),
        .araddr_i (p_araddr[4]),
        .arvalid_i(p_arvalid[4]),.arready_o (p_arready[4]),
        .rdata_o  (p_rdata[4]),  .rresp_o   (p_rresp[4]),
        .rvalid_o (p_rvalid[4]), .rready_i  (p_rready[4]),
        .paddr_o  (pb2_paddr), .psel_o (pb2_psel), .penable_o (pb2_penable),
        .pwrite_o (pb2_pwrite), .pwdata_o (pb2_pwdata), .pstrb_o (pb2_pstrb),
        .prdata_i (pb2_prdata), .pready_i (pb2_pready), .pslverr_i (pb2_pslverr)
    );

    assign slink2_apb_req.paddr   = pb2_paddr;
    assign slink2_apb_req.pprot   = '0;
    assign slink2_apb_req.psel    = pb2_psel;
    assign slink2_apb_req.penable = pb2_penable;
    assign slink2_apb_req.pwrite  = pb2_pwrite;
    assign slink2_apb_req.pwdata  = pb2_pwdata;
    assign slink2_apb_req.pstrb   = pb2_pstrb;
    assign pb2_prdata  = slink2_apb_rsp.prdata;
    assign pb2_pready  = slink2_apb_rsp.pready;
    assign pb2_pslverr = slink2_apb_rsp.pslverr;

    // ---- slave 5: scratch BRAM ----
    scratch_ram_axi #(
        .WORDS (16384)
    ) u_scratch (
        .clk_i    (clk_sys_i),
        .rst_ni   (rst_sys_ni),
        .awaddr_i (p_awaddr[5]), .awvalid_i (p_awvalid[5]), .awready_o (p_awready[5]),
        .wdata_i  (p_wdata[5]),  .wvalid_i  (p_wvalid[5]),  .wready_o  (p_wready[5]),
        .wstrb_i  (p_wstrb[5]),
        .bresp_o  (p_bresp[5]),  .bvalid_o  (p_bvalid[5]),  .bready_i  (p_bready[5]),
        .araddr_i (p_araddr[5]),
        .arvalid_i(p_arvalid[5]),.arready_o (p_arready[5]),
        .rdata_o  (p_rdata[5]),  .rresp_o   (p_rresp[5]),
        .rvalid_o (p_rvalid[5]), .rready_i  (p_rready[5])
    );

    // ---- bring-up: sticky flags set by real CPU AXI writes ----
    // alive: any peripheral-AXI write handshake (crt0 .bss clear etc.)
    // banner: a write specifically to the UART THR (slave 1)
    logic alive_q, banner_q;
    always_ff @(posedge clk_sys_i) begin
        if (!rst_sys_ni) begin
            alive_q  <= 1'b0;
            banner_q <= 1'b0;
        end else begin
            if (|p_awvalid & p_awvalid[1] & p_awready[1]) banner_q <= 1'b1;
            if (|p_awvalid) alive_q <= 1'b1;
        end
    end
    assign dbg_alive_led  = alive_q;
    assign dbg_banner_led = banner_q;

endmodule
