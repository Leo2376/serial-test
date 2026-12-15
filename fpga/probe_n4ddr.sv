// Probe v4: test the real MMCM configuration from top_n4ddr in isolation.
//   led[0] (H17): clk100 heartbeat (no MMCM)  -> clk100 arriving
//   led[1] (K15): MMCM LOCKED                 -> feedback/lock OK
//   led[2] (J13): blinks ~1.5 Hz from clk_sys -> 50 MHz output toggles
//   led[3] (N14): rst_sys_n level             -> reset actually released
module probe_n4ddr (
    input  logic clk100,
    output logic uart_tx_o,
    output logic [3:0] led
);
    // clk100 heartbeat
    logic [26:0] cnt;
    always_ff @(posedge clk100) cnt <= cnt + 1'b1;
    assign led[0] = ~cnt[26];

    logic clk_sys, locked, clkfb;
    MMCME2_BASE #(
        .BANDWIDTH          ("OPTIMIZED"),
        .CLKIN1_PERIOD      (10.000),
        .CLKFBOUT_MULT_F    (10.000),
        .DIVCLK_DIVIDE      (1),
        .CLKOUT0_DIVIDE_F   (20.000),
        .CLKOUT1_DIVIDE     (5),
        .CLKFBOUT_PHASE     (0.0)
    ) pll_sys (
        .CLKFBOUT   (clkfb),
        .CLKOUT0    (clk_sys),
        .CLKOUT1    (),
        .CLKOUT2    (), .CLKOUT3 (), .CLKOUT4 (), .CLKOUT5 (), .CLKOUT6 (),
        .LOCKED     (locked),
        .CLKIN1     (clk100),
        .PWRDWN     (1'b0),
        .RST        (1'b0),
        .CLKFBIN    (clkfb)
    );

    // clk_sys heartbeat + reset level
    logic [24:0] hb;
    always_ff @(posedge clk_sys) hb <= hb + 1'b1;
    assign led[1] = locked;
    assign led[2] = ~hb[24];
    assign led[3] = 1'b0; // rst_sys_n goes here once we know lock works
    assign uart_tx_o = locked;
endmodule
