// Shared AXI/APB type definitions for the serial-test SoC (PULP style).
// AXI: 32-bit data, 4-bit id, 32-bit addr. APB: 32-bit data.
package soc_axi_pkg;

    `include "axi/typedef.svh"
    `include "apb/typedef.svh"

    localparam int unsigned AxiIdWidth   = 4;
    localparam int unsigned AxiAddrWidth = 32;
    localparam int unsigned AxiDataWidth = 32;
    localparam int unsigned AxiStrbWidth = AxiDataWidth / 8;
    localparam int unsigned AxiUserWidth = 1;

    typedef logic [AxiIdWidth-1:0]     axi_id_t;
    typedef logic [AxiAddrWidth-1:0]   axi_addr_t;
    typedef logic [AxiDataWidth-1:0]   axi_data_t;
    typedef logic [AxiStrbWidth-1:0]   axi_strb_t;
    typedef logic [AxiUserWidth-1:0]   axi_user_t;

    `AXI_TYPEDEF_ALL(soc_axi, axi_addr_t, axi_id_t, axi_data_t, axi_strb_t, axi_user_t)

    typedef soc_axi_req_t  axi_req_t;
    typedef soc_axi_resp_t axi_resp_t;

    // APB types (serial link register file)
    localparam int unsigned ApbAddrWidth = 32;
    localparam int unsigned ApbDataWidth = 32;
    localparam int unsigned ApbStrbWidth = ApbDataWidth / 8;

    typedef logic [ApbAddrWidth-1:0] apb_addr_t;
    typedef logic [ApbDataWidth-1:0] apb_data_t;
    typedef logic [ApbStrbWidth-1:0] apb_strb_t;

    `APB_TYPEDEF_ALL(soc_apb, apb_addr_t, apb_data_t, apb_strb_t)

    typedef soc_apb_req_t  apb_req_t;
    typedef soc_apb_resp_t apb_resp_t;

endpackage
