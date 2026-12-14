// Simulation top for serial-test SoC: CPU + 2x serial link loopback + AXI RAM
// standing in for the DDR3 MIG. UART TX is decoded and printed to the console.
// Success criteria: boot banner appears on UART; DDR peek/poke results are
// reported by the firmware over UART.
`timescale 1ns/1ps

module tb_serial_test;

    import soc_axi_pkg::*;

    localparam time TckSys = 20ns;                       // 50 MHz domain A
    localparam time TckLink2 = 21.6ns;                   // remote die clock, different period
    localparam int RstCycles = 10;

    logic clk_sys = 1'b0;
    logic clk_link2 = 1'b0;
    logic rst_n = 1'b0;

    always #(TckSys/2)     clk_sys   = ~clk_sys;
    always #(TckLink2/2)   clk_link2 = ~clk_link2;

    logic uart_tx, uart_irq;
    logic uart_rx = 1'b1;

    axi_req_t  ddr_req;
    axi_resp_t ddr_rsp;

    logic [63:0] mtime;

    serial_test_soc dut (
        .clk_sys_i   (clk_sys),
        .rst_sys_ni  (rst_n),
        .clk_link2_i (clk_link2),
        .rst_link2_ni(rst_n),
        .ddr_req_o   (ddr_req),
        .ddr_rsp_i   (ddr_rsp),
        .uart_rx_i   (uart_rx),
        .uart_tx_o   (uart_tx),
        .uart_irq_o  (uart_irq),
        .mtime_o     (mtime)
    );

    axi_ram_model #(.NUM_WORDS(1 << 20)) u_ddr_model (  // 4 MB
        .clk_i  (clk_link2),
        .rst_ni (rst_n),
        .req_i  (ddr_req),
        .rsp_o  (ddr_rsp)
    );

    // ------------------------------------------------------------------
    // UART TX decoder: prints received characters to stdout
    // ------------------------------------------------------------------
    localparam int BIT_NS = 8681; // 115200 baud @ ns
    logic [7:0] rx_shift = '0;
    int rx_count = 0;

    task automatic uart_decode;
        forever begin
            @(negedge uart_tx);
            #(BIT_NS/2);
            if (uart_tx == 1'b0) begin // valid start
                for (int b = 0; b < 8; b++) begin
                    #(BIT_NS); // sample at each bit center
                    rx_shift[b] = uart_tx;
                end
                #(BIT_NS); // stop
                $write("%c", rx_shift);
                rx_count++;
            end
        end
    endtask

    initial begin
        uart_decode();
    end

    // ------------------------------------------------------------------
    // main
    // ------------------------------------------------------------------
`ifdef PC_TRACE
    int trace_cnt = 0;
    int n_scratch_wr = 0, n_rom_axi_rd = 0, n_uart_wr = 0;
    int ms_cnt = 0;
    int clint_wr = 0, wstate_changes = 0;
    logic [1:0] prev_wstate = 0;
    int n_axi_ev = 0;
    int n_mem_ev = 0;
    logic prev_mem_req = 0;
    logic [4:0] prev_axi_ev = '0;
    bit dumped = 0;
    logic prev_clint_arq = 0;
    int n_clint_ev = 0;
    always @(posedge clk_sys) begin
        if (rst_n) begin
            if (dut.u_scratch.aw_q && dut.u_scratch.w_q) n_scratch_wr++;
            if (dut.u_rom.ar_q) n_rom_axi_rd++;
            if (dut.u_clint.mtip_o || dut.u_clint.msip_o)
                $display("[IRQ %0t] mtip=%b msip=%b", $time, dut.u_clint.mtip_o, dut.u_clint.msip_o);
            if (dut.u_uart.wr_pulse) begin
                n_uart_wr++;
                $display("[UART wr %0t] addr=%08x data=%02x", $time,
                         dut.u_uart.awaddr_q, dut.u_uart.wdata_q[7:0]);
            end
            // peripheral AXI activity trace (first 60 events)
            // mem-port (cache miss path) activity
            if (n_mem_ev < 40 && dut.cpu.cpu.dcache_mem.request && !prev_mem_req) begin
                n_mem_ev++;
                $display("[MEM %0t] rnw=%b addr=%08x pc=%08x", $time,
                         dut.cpu.cpu.dcache_mem.rnw, {dut.cpu.cpu.dcache_mem.addr, 2'b00},
                         dut.cpu.cpu.fetch_block.pc);
            end
            if (n_axi_ev < 80 && (dut.cpu_periph_axi.awaddr[23:16] != 8'h05
                                  || dut.cpu_periph_axi.araddr[23:16] != 8'h05)) begin
                logic [4:0] ev;
                ev = {dut.cpu_periph_axi.awvalid && dut.cpu_periph_axi.awready,
                      dut.cpu_periph_axi.wvalid && dut.cpu_periph_axi.wready,
                      dut.cpu_periph_axi.bvalid && dut.cpu_periph_axi.bready,
                      dut.cpu_periph_axi.arvalid && dut.cpu_periph_axi.arready,
                      dut.cpu_periph_axi.rvalid && dut.cpu_periph_axi.rready};
                if (ev != prev_axi_ev) begin
                    prev_axi_ev = ev;
                    n_axi_ev++;
                    $display("[AXI %0t] aw=%b w=%b b=%b ar=%b r=%b awaddr=%08x araddr=%08x pc=%08x",
                             $time,
                             dut.cpu_periph_axi.awvalid && dut.cpu_periph_axi.awready,
                             dut.cpu_periph_axi.wvalid && dut.cpu_periph_axi.wready,
                             dut.cpu_periph_axi.bvalid && dut.cpu_periph_axi.bready,
                             dut.cpu_periph_axi.arvalid && dut.cpu_periph_axi.arready,
                             dut.cpu_periph_axi.rvalid && dut.cpu_periph_axi.rready,
                             dut.cpu_periph_axi.awaddr, dut.cpu_periph_axi.araddr,
                             dut.cpu.cpu.fetch_block.pc);
                end
            end
            prev_mem_req <= dut.cpu.cpu.dcache_mem.request;
            if (n_clint_ev < 30 && dut.u_clint.ar_q != prev_clint_arq) begin
                prev_clint_arq = dut.u_clint.ar_q;
                n_clint_ev++;
                $display("[CLNT %0t] ar_q=%b rd_pulse=%b araddr_q=%08x", $time,
                         dut.u_clint.ar_q, dut.u_clint.rd_pulse, dut.u_clint.araddr_q);
            end
            if (n_clint_ev < 30 && dut.u_clint.rd_pulse) begin
                n_clint_ev++;
                $display("[CLNT %0t] RD_PULSE data=%08x", $time, dut.u_clint.rdata_o);
            end
            if ($time >= 987570 && $time <= 988000 && clk_sys)
                $display("[CYC %0t] dec_rs=%0d rsel=%0d rv2=%b rv_o=%b rvC=%b rdata_o=%08x cpu_rv=%b cpu_rr=%b",
                         $time, dut.u_decoder.r_state_q, dut.u_decoder.rsel_q,
                         dut.u_decoder.rvalid_i[2], dut.u_decoder.rvalid_o, dut.u_clint.rvalid_o, dut.u_decoder.rdata_o,
                         dut.cpu_periph_axi.rvalid, dut.cpu_periph_axi.rready);
            if (clk_sys) begin
                ms_cnt++;
                if (dut.u_clint.wr_pulse) clint_wr++;
                if (dut.u_decoder.w_state_q != prev_wstate) begin
                    prev_wstate = dut.u_decoder.w_state_q;
                    wstate_changes++;
                end
                if (dut.cpu.cpu.fetch_block.pc == 32'h6000018c && !dumped) begin
                    dumped = 1;
                    $display("[DUMP %0t] dec_rstate=%0d rsel=%0d clint_arq=%b rd_pulse=%b clint_araddr=%08x dec_rvalid2=%b dec_arvalid2=%b",
                             $time,
                             dut.u_decoder.r_state_q, dut.u_decoder.rsel_q,
                             dut.u_clint.ar_q, dut.u_clint.rd_pulse, dut.u_clint.araddr_q,
                             dut.u_decoder.rvalid_i[2], dut.u_decoder.arvalid_o[2]);
                end
                if (ms_cnt == 25_000) begin // 0.5ms @ 50MHz
                    ms_cnt = 0;
                    $display("[STAT %0t] clint_wr=%0d wstate=%0d wch=%0d pc=%08x sl2aw(v,r)=%b,%b upaw(v,r)=%b,%b upw(v,r)=%b,%b",
                             $time, clint_wr, prev_wstate, wstate_changes,
                             dut.cpu.cpu.fetch_block.pc,
                             dut.u_decoder.awvalid_o[2], dut.u_decoder.awready_i[2],
                             dut.u_decoder.awvalid_i, dut.u_decoder.awready_o,
                             dut.u_decoder.wvalid_i, dut.u_decoder.wready_o);
                end
            end
        end
    end
`endif

    initial begin
        repeat (RstCycles) @(posedge clk_sys);
        rst_n = 1'b1;
        $display("[TB] reset released");
        // let the firmware run; it prints boot banner + DDR test results
        #60_000_000; // 60 ms sim time
        $display("\n[TB] done, %0d uart chars received", rx_count);
        $finish;
    end

    // watchdog
    initial begin
        #100_000_000;
        $display("[TB] watchdog timeout");
        $finish;
    end

endmodule
