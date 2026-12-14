// Adapters between CVA5's SV-interface AXI master ports and PULP struct AXI4.

// CVA5 m_axi / axi_adapter.axi (axi_interface.master) -> PULP axi_req_t/axi_resp_t
module axi_if_to_struct
    import soc_axi_pkg::*;
(
    axi_interface.slave axi_if,
    output axi_req_t     req_o,
    input  axi_resp_t    rsp_i
);

    // AW
    assign req_o.aw.addr  = axi_if.awaddr;
    assign req_o.aw.id    = axi_if.awid[3:0];
    assign req_o.aw.len   = axi_if.awlen;
    assign req_o.aw.size  = axi_if.awsize;
    assign req_o.aw.burst = axi_if.awburst;
    assign req_o.aw.lock  = axi_if.awlock;
    assign req_o.aw.cache = axi_if.awcache;
    assign req_o.aw.qos   = '0;
    assign req_o.aw.prot  = '0;
    assign req_o.aw.atop  = '0;
    assign req_o.aw.user  = '0;
    assign req_o.aw_valid = axi_if.awvalid;
    assign axi_if.awready = rsp_i.aw_ready;

    // W
    assign req_o.w.data  = axi_if.wdata;
    assign req_o.w.strb  = axi_if.wstrb;
    assign req_o.w.last  = axi_if.wlast;
    assign req_o.w.user  = '0;
    assign req_o.w_valid = axi_if.wvalid;
    assign axi_if.wready = rsp_i.w_ready;

    // B
    assign axi_if.bvalid = rsp_i.b_valid;
    assign axi_if.bresp  = rsp_i.b.resp;
    assign axi_if.bid    = rsp_i.b.id;
    assign req_o.b_ready = axi_if.bready;

    // AR
    assign req_o.ar.addr  = axi_if.araddr;
    assign req_o.ar.id    = axi_if.arid[3:0];
    assign req_o.ar.len   = axi_if.arlen;
    assign req_o.ar.size  = axi_if.arsize;
    assign req_o.ar.burst = axi_if.arburst;
    assign req_o.ar.lock  = axi_if.arlock;
    assign req_o.ar.cache = axi_if.arcache;
    assign req_o.ar.qos   = '0;
    assign req_o.ar.prot  = '0;
    assign req_o.ar.user  = '0;
    assign req_o.ar_valid = axi_if.arvalid;
    assign axi_if.arready = rsp_i.ar_ready;

    // R
    assign axi_if.rvalid = rsp_i.r_valid;
    assign axi_if.rdata  = rsp_i.r.data;
    assign axi_if.rresp  = rsp_i.r.resp;
    assign axi_if.rlast  = rsp_i.r.last;
    assign axi_if.rid    = rsp_i.r.id;
    assign req_o.r_ready = axi_if.rready;

endmodule

// PULP axi_req_t/axi_resp_t (slave side) -> axi_interface.master signals
// (for the AXI master output of serial_link #2 toward the DDR controller)
module axi_struct_to_if
    import soc_axi_pkg::*;
(
    input  axi_req_t  req_i,
    output axi_resp_t rsp_o,
    axi_interface.master axi_if
);

    assign axi_if.awaddr  = req_i.aw.addr;
    assign axi_if.awid    = req_i.aw.id;
    assign axi_if.awlen   = req_i.aw.len;
    assign axi_if.awsize  = req_i.aw.size;
    assign axi_if.awburst = req_i.aw.burst;
    assign axi_if.awlock  = req_i.aw.lock;
    assign axi_if.awcache = req_i.aw.cache;
    assign axi_if.awvalid = req_i.aw_valid;
    assign rsp_o.aw_ready = axi_if.awready;

    assign axi_if.wdata  = req_i.w.data;
    assign axi_if.wstrb  = req_i.w.strb;
    assign axi_if.wlast  = req_i.w.last;
    assign axi_if.wvalid = req_i.w_valid;
    assign rsp_o.w_ready = axi_if.wready;

    assign req_i.b_ready = axi_if.bready;
    assign rsp_o.b_valid = axi_if.bvalid;
    assign rsp_o.b.resp  = axi_if.bresp;
    assign rsp_o.b.id    = axi_if.bid;
    assign rsp_o.b.user  = '0;

    assign axi_if.araddr  = req_i.ar.addr;
    assign axi_if.arid    = req_i.ar.id;
    assign axi_if.arlen   = req_i.ar.len;
    assign axi_if.arsize  = req_i.ar.size;
    assign axi_if.arburst = req_i.ar.burst;
    assign axi_if.arlock  = req_i.ar.lock;
    assign axi_if.arcache = req_i.ar.cache;
    assign axi_if.arvalid = req_i.ar_valid;
    assign rsp_o.ar_ready = axi_if.arready;

    assign req_i.r_ready = axi_if.rready;
    assign rsp_o.r_valid = axi_if.rvalid;
    assign rsp_o.r.data  = axi_if.rdata;
    assign rsp_o.r.resp  = axi_if.rresp;
    assign rsp_o.r.last  = axi_if.rlast;
    assign rsp_o.r.id    = axi_if.rid;
    assign rsp_o.r.user  = '0;

endmodule
