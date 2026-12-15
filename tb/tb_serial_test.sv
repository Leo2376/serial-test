// Simulation top for serial-test SoC: CPU + 2x serial link loopback + AXI RAM
// standing in for the DDR3 MIG. UART TX is decoded and printed to the console.
// Debug traces under +define+PC_TRACE.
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

    // ---- console test: inject UART RX at 115200 baud (50 MHz / 115200 = 434 cyc)
    task automatic uart_send_byte(input logic [7:0] b);
        uart_rx = 1'b0;                                  // start bit
        for (int j = 0; j < 434; j++) @(posedge clk_sys);
        for (int i = 0; i < 8; i++) begin
            uart_rx = b[i];
            for (int j = 0; j < 434; j++) @(posedge clk_sys);
        end
        uart_rx = 1'b1;                                  // stop bit
        for (int j = 0; j < 434; j++) @(posedge clk_sys);
    endtask

    task automatic uart_send_str(input string s);
        for (int i = 0; i < s.len(); i++) begin
            uart_send_byte(s[i]);
            // The console polls LSR every 2 ms and RBR holds one byte, so
            // space the injected bytes wider than the poll interval.
            #2_300_000;
        end
    endtask

    initial begin
        uart_rx = 1'b1;
        wait(rst_n === 1'b1);
        #10_000_000;                     // 10 ms: boot + scheduler up
        $display("[TB] sending console test commands at %0t", $time);
        // NOTE: 0x60050000+ is the FreeRTOS .data/.bss (pxCriticalNesting at
        // 0x60050000!) and the C stack lives at 0x60051980-0x60052980; use a
        // free scratch word above the stack for the poke test.
        uart_send_str("w 60053000 12345678\r\n"); // poke free scratch
        uart_send_str("r 60053000\r\n"); // peek scratch -> expect 12345678
        $display("[TB] sent all commands at %0t", $time);
    end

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

`ifdef PC_TRACE
    // ---------------- debug probes ----------------
    int n_uart_wr = 0, n_mem_ev = 0, n_axi_ev = 0, n_clint_ev = 0;
    int n_wwr = 0;
    bit mtip_seen = 0;
    bit lst_dumped = 0;
    bit ddr_dumped = 0;
    int unsigned probe_cnt = 0;
    bit prev_ar_hs = 0, prev_ar_hs2 = 0;
    bit aw_win = 0;
    bit prev_dreq = 0, prev_awh = 0, prev_awh2 = 0, prev_arh = 0, prev_mawh = 0, prev_marh = 0;
    bit dbg_win = 0;
    bit prev_arbpush = 0, prev_arbpop = 0, prev_dcw = 0, prev_apush = 0;
    bit dumped_once = 0;
    int n_dcache_w = 0, n_adapt_aw = 0, n_adapt_ar = 0, n_model_aw = 0, n_model_ar = 0, n_model_aw_c = 0, n_cwr = 0, n_cwb = 0, n_mmw = 0, n_dcw2 = 0, n_apush = 0, n_lsuw = 0, n_axiw = 0;
    int n_adapt2_aw = 0, n_adapt2_aw_c = 0, n_adapt2_w_c = 0;
    int n_arb_push_w = 0, n_arb_push_w_c = 0, n_arb_pop_w = 0, n_arb_pop_w_c = 0;
    time t_mtip = 0;
    time last_probe_t = 0;
    logic prev_mem_req = 0;
    logic [4:0] prev_axi_ev = '0;

    always @(posedge clk_sys) begin
        if (rst_n) begin
            dbg_win = (time'($time) >= 64'd12_100_000 && time'($time) < 64'd12_250_000);
            // one-shot dump of model contents near the fault
            if (!dumped_once && time'($time) >= 64'd12_180_000) begin
                dumped_once = 1;
                for (int w = 3200; w < 3212; w++)
                    $display("[DMP %0t] [%04x] = %08x", $time, w*4,
                             {u_ddr_model.mem[w*4+3], u_ddr_model.mem[w*4+2],
                              u_ddr_model.mem[w*4+1], u_ddr_model.mem[w*4]});
            end
            // UART writes -> decoded text
            if (dut.u_uart.wr_pulse) begin
                n_uart_wr++;
                $display("[UART wr %0t] addr=%08x data=%02x", $time,
                         dut.u_uart.awaddr_q, dut.u_uart.wdata_q[7:0]);
            end

            // hop counters: where do dcache write requests die?
            if (dut.mem_ch[0].request && !prev_dreq && !dut.mem_ch[0].rnw) begin
                prev_dreq = 1;
                n_dcache_w++;
            end
            if (!dut.mem_ch[0].request) prev_dreq = 0;
            if (dut.mem_req.aw_valid && dut.mem_rsp.aw_ready && !prev_awh) begin
                prev_awh = 1;
                n_adapt_aw++;
            end
            if (!dut.mem_req.aw_valid) prev_awh = 0;
            // arbiter-internal: FIFO push/pop address bits
            if (dut.u_mem_axi_adapter.arb.request_push && !dut.u_mem_axi_adapter.arb.in_req.rnw
                && !prev_arbpush) begin
                prev_arbpush = 1;
                n_arb_push_w++;
                if (dut.u_mem_axi_adapter.arb.in_req.addr[24]) n_arb_push_w_c++;
            end
            if (!dut.u_mem_axi_adapter.arb.request_push) prev_arbpush = 0;
            if (dut.u_mem_axi_adapter.arb.request_valid && dut.u_mem_axi_adapter.arb.request_pop
                && !dut.u_mem_axi_adapter.arb.out_req.rnw && !prev_arbpop) begin
                prev_arbpop = 1;
                n_arb_pop_w++;
                if (dut.u_mem_axi_adapter.arb.out_req.addr[24]) n_arb_pop_w_c++;
            end
            if (!(dut.u_mem_axi_adapter.arb.request_valid && dut.u_mem_axi_adapter.arb.request_pop)) prev_arbpop = 0;
            if (dut.mem_axi_if.awvalid && dut.mem_axi_if.awready && !prev_awh2) begin
                prev_awh2 = 1;
                n_adapt2_aw++;
                if (dut.mem_axi_if.awaddr[22:20] == 3'b100) n_adapt2_aw_c++;
            end
            if (!dut.mem_axi_if.awvalid) prev_awh2 = 0;
            if (dut.mem_axi_if.wvalid && dut.mem_axi_if.wready && dut.mem_axi_if.wlast
                && dut.mem_axi_if.awaddr[22:20] == 3'b100) n_adapt2_w_c++;
            if (dut.mem_req.ar_valid && dut.mem_rsp.ar_ready && !prev_arh) begin
                prev_arh = 1;
                n_adapt_ar++;
            end
            if (!dut.mem_req.ar_valid) prev_arh = 0;
            if (u_ddr_model.req_i.aw_valid && u_ddr_model.rsp_o.aw_ready && !prev_mawh) begin
                prev_mawh = 1;
                n_model_aw++;
                if (u_ddr_model.req_i.aw.addr[22:20] == 3'b100) n_model_aw_c++;
            end
            if (!u_ddr_model.req_i.aw_valid) prev_mawh = 0;
            if (u_ddr_model.req_i.ar_valid && u_ddr_model.rsp_o.ar_ready && !prev_marh) begin
                prev_marh = 1;
                n_model_ar++;
            end
            if (!u_ddr_model.req_i.ar_valid) prev_marh = 0;
            // cache-miss (serial-link DDR) path: requests + returned words
            if ((dbg_win && n_mem_ev < 900) && dut.cpu.cpu.dcache_mem.request && !prev_mem_req) begin
                prev_mem_req = 1;
                n_mem_ev++;
                $display("[MEM %0t] req rnw=%b addr=%08x rlen=%0d pc=%08x", $time,
                         dut.cpu.cpu.dcache_mem.rnw,
                         {dut.cpu.cpu.dcache_mem.addr, 2'b00},
                         dut.cpu.cpu.dcache_mem.rlen,
                         dut.cpu.cpu.fetch_block.pc);
            end
            if (!dut.cpu.cpu.dcache_mem.request) prev_mem_req = 0;
            if ((dbg_win && n_mem_ev < 900) && dut.cpu.cpu.dcache_mem.rvalid) begin
                n_mem_ev++;
                $display("[MEM %0t] rdata=%08x", $time, dut.cpu.cpu.dcache_mem.rdata);
            end
            // peripheral AXI events (ROM data / CLINT / UART reg reads)
            if ((dbg_win && n_axi_ev < 900) && (dut.cpu_periph_axi.awaddr[23:16] != 8'h05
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
                             $time, ev[4], ev[3], ev[2], ev[1], ev[0],
                             dut.cpu_periph_axi.awaddr, dut.cpu_periph_axi.araddr,
                             dut.cpu.cpu.fetch_block.pc);
                end
            end
            // adapter AXI handshakes: read/write issue and B-return ORDER
            if ((dbg_win && n_adapt2_aw < 200) && dut.mem_axi_if.awvalid && dut.mem_axi_if.awready) begin
                n_adapt2_aw++;
                $display("[ADW %0t] addr=%08x", $time, dut.mem_axi_if.awaddr);
            end
            if ((dbg_win && n_adapt2_aw < 200) && dut.mem_axi_if.arvalid && dut.mem_axi_if.arready)
                $display("[ADR %0t] addr=%08x", $time, dut.mem_axi_if.araddr);
            if ((dbg_win && n_adapt2_aw < 200) && dut.mem_axi_if.bvalid && dut.mem_axi_if.bready)
                $display("[ADB %0t] id=%0d", $time, dut.mem_axi_if.bid);
            // CLINT timer state
            if (dut.u_clint.mtimecmp_q != dut.u_clint.mtime_q && !mtip_seen
                && dut.u_clint.mtip_o) begin
                mtip_seen = 1;
                t_mtip = $time;
                $display("[MTIP %0t] mtimecmp=%08x_%08x mtime=%08x pc=%08x", $time,
                         dut.u_clint.mtimecmp_q[63:32], dut.u_clint.mtimecmp_q[31:0],
                         dut.u_clint.mtime_q[31:0], dut.cpu.cpu.fetch_block.pc);
            end
            // DDR model contents around heap header + first TCBs at 40 ms
            if ($time >= 40000000 && !ddr_dumped) begin
                ddr_dumped = 1;
                for (int w = 0; w < 16; w++)
                    $display("[DDR %0t] [%04x] = %08x", $time, w*4,
                             {u_ddr_model.mem[w*4+3], u_ddr_model.mem[w*4+2],
                              u_ddr_model.mem[w*4+1], u_ddr_model.mem[w*4]});
                for (int w = 65536; w < 65548; w++)
                    $display("[DDRC %0t] [%05x] = %08x", $time, w*4,
                             {u_ddr_model.mem[w*4+3], u_ddr_model.mem[w*4+2],
                              u_ddr_model.mem[w*4+1], u_ddr_model.mem[w*4]});
                for (int w = 256; w < 268; w++)
                    $display("[DDR %0t] [%04x] = %08x", $time, w*4,
                             {u_ddr_model.mem[w*4+3], u_ddr_model.mem[w*4+2],
                              u_ddr_model.mem[w*4+1], u_ddr_model.mem[w*4]});
            end



            // store-data integrity: LSU-level wdata vs adapter AXI wdata
            if (dut.cpu.cpu.dcache_mem.request && !dut.cpu.cpu.dcache_mem.rnw
                && dut.cpu.cpu.dcache_mem.addr[18]
                && n_lsuw < 10) begin
                n_lsuw++;
                $display("[LSUW %0t] addr=%08x wdata=%08x", $time,
                         {dut.cpu.cpu.dcache_mem.addr, 2'b00},
                         dut.cpu.cpu.dcache_mem.wdata);
            end
            if (dut.mem_axi_if.wvalid && dut.mem_axi_if.wready && dut.mem_axi_if.wlast
                && n_axiw < 10) begin
                n_axiw++;
                $display("[AXIW %0t] wdata=%08x", $time, dut.mem_axi_if.wdata);
            end

            // arbiter push trace (what enters the AXI adapter)
            if (dut.u_mem_axi_adapter.arb.request_push) begin
                if (n_apush < 60 && time'($time) >= 64'd19_000_000) begin
                    n_apush++;
                    $display("[APUSH %0t] addr=%08x rnw=%b rlen=%0d wdata=%08x", $time,
                             {dut.u_mem_axi_adapter.arb.in_req.addr, 2'b00},
                             dut.u_mem_axi_adapter.arb.in_req.rnw,
                             dut.u_mem_axi_adapter.arb.in_req.rlen,
                             dut.u_mem_axi_adapter.arb.in_req.wdata);
                end
            end

            // dcache-level write requests during the cached test window
            if (dut.cpu.cpu.dcache_mem.request && !dut.cpu.cpu.dcache_mem.rnw
                && !prev_dcw) begin
                prev_dcw = 1;
                if (time'($time) >= 64'd15_000_000_000 && time'($time) < 64'd40_000_000_000
                    && n_dcw2 < 12) begin
                    n_dcw2++;
                    $display("[DCW2 %0t] addr=%08x wdata=%08x wbe=%b", $time,
                             {dut.cpu.cpu.dcache_mem.addr, 2'b00},
                             dut.cpu.cpu.dcache_mem.wdata,
                             dut.cpu.cpu.dcache_mem.wbe);
                end
            end
            if (!dut.cpu.cpu.dcache_mem.request) prev_dcw = 0;

            // model mem-write trace for the cached region
            if (u_ddr_model.req_i.w_valid && u_ddr_model.rsp_o.w_ready && dbg_win) begin
                if (n_mmw < 400) begin
                    n_mmw++;
                    $display("[MMW %0t] idx=%05x data=%08x waddr_full=%08x", $time,
                             u_ddr_model.w_addr & 20'hffff0, u_ddr_model.req_i.w.data,
                             u_ddr_model.w_addr);
                end
            end

            // definitive write trace: cached-region writes at the model
            if (u_ddr_model.req_i.aw_valid && u_ddr_model.rsp_o.aw_ready
                     && u_ddr_model.req_i.aw.addr[31:24] == 8'h40) begin
                n_cwr++;
                if (n_cwr < 24)
                    $display("[CW %0t] AW addr=%08x wdata=%08x awq=%08x", $time,
                             u_ddr_model.req_i.aw.addr, u_ddr_model.req_i.w.data,
                             u_ddr_model.wr_addr_q);
            end
            if (u_ddr_model.req_i.w_valid && u_ddr_model.rsp_o.w_ready
                     && u_ddr_model.req_i.w.last
                     && u_ddr_model.req_i.aw.addr[31:24] == 8'h40) begin
                n_cwb++;
            end

            // axi_ram_model trace: what address/len does it see, what data returns
            if (dbg_win && !prev_ar_hs) prev_ar_hs = u_ddr_model.req_i.ar_valid && u_ddr_model.rsp_o.ar_ready;
            if (!u_ddr_model.req_i.ar_valid) prev_ar_hs = 0;
            if (mtip_seen && u_ddr_model.req_i.ar_valid && u_ddr_model.rsp_o.ar_ready && !prev_ar_hs2) begin
                prev_ar_hs2 = 1;
                $display("[DDRM %0t] AR addr=%08x len=%0d", $time,
                         u_ddr_model.req_i.ar.addr, u_ddr_model.req_i.ar.len);
            end
            if (!u_ddr_model.req_i.ar_valid) prev_ar_hs2 = 0;
            if (mtip_seen && u_ddr_model.rsp_o.r_valid && u_ddr_model.req_i.r_ready) begin
                $display("[DDRM %0t] R data=%08x last=%b", $time,
                         u_ddr_model.rsp_o.r.data, u_ddr_model.rsp_o.r.last);
            end
            // periodic core-state probe around MTIP
            if (mtip_seen && probe_cnt < 40) begin
                if ($time - last_probe_t >= 500000) begin
                    last_probe_t = $time;
                    probe_cnt++;
                    $display("[PROBE %0t] pc=%08x gc_state=%0d",
                             $time, dut.cpu.cpu.fetch_block.pc,
                             dut.cpu.cpu.gc_unit_block.state);
                end
            end
            // BRAM-resident FreeRTOS list heads at 40 ms
            if ($time >= 40000000 && !lst_dumped) begin
                lst_dumped = 1;
                $display("[LIST %0t] pxDelayed=%08x pxCurrentTCB=%08x", $time,
                         dut.u_scratch.mem[(32'h600518d0 - 32'h60050000) >> 2],
                         dut.u_scratch.mem[(32'h600518d4 - 32'h60050000) >> 2]);
                $display("[LIST] list1 count=%08x idx=%08x n0=%08x n1=%08x",
                         dut.u_scratch.mem[(32'h60050038 - 32'h60050000) >> 2],
                         dut.u_scratch.mem[(32'h6005003c - 32'h60050000) >> 2],
                         dut.u_scratch.mem[(32'h60050044 - 32'h60050000) >> 2],
                         dut.u_scratch.mem[(32'h60050048 - 32'h60050000) >> 2]);
            end
        end
    end
`endif

    // ------------------------------------------------------------------
    // UART TX decoder: prints received characters to stdout
    // ------------------------------------------------------------------
    localparam int BIT_NS = 8681; // 115200 baud @ ns
    logic [7:0] rx_shift = '0;
    int rx_count = 0;
    string rx_text; // full UART TX stream, dumped at end

    task automatic uart_decode;
        forever begin
            @(negedge uart_tx);
            #(BIT_NS/2);
            if (uart_tx == 1'b0) begin // valid start
                for (int b = 0; b < 8; b++) begin
                    #(BIT_NS); // sample at each bit center
                    rx_shift[b] = uart_tx;
                end
                #(BIT_NS); // stop bit
                $write("%c", rx_shift);
                rx_text = {rx_text, string'(rx_shift)};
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
    initial begin
        repeat (RstCycles) @(posedge clk_sys);
        rst_n = 1'b1;
        $display("[TB] reset released");
        // let the firmware run; it prints boot banner + DDR test results,
        // then the console test injects peek/poke commands and responses
`ifdef PC_TRACE
        #180_000_000; // 180 ms: bring-up + console test
`else
        #160_000_000; // 160 ms: bring-up + console test
`endif
        $display("\n[TB] done, %0d uart chars received", rx_count);
        $display("[TB] === UART stream ===\n%s", rx_text);
        $finish;
    end

    // watchdog
    initial begin
        #300_000_000;
        $display("[TB] watchdog timeout");
        $finish;
    end

endmodule
