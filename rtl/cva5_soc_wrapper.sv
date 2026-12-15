// CVA5 configuration for the serial-test SoC.
// RV32IM, M-mode, 8 KB I$ and 8 KB D$ over the DDR window, Wishbone ibus to
// the boot ROM, AXI peripheral bus for UART/CLINT/serial-link regs/scratch.
module cva5_soc_wrapper
    import cva5_config::*;
    import cva5_types::*;
(
    input  logic clk,
    input  logic rstn, // synchronous active low
    // peripheral AXI (single-beat, uncached)
    axi_interface.master m_axi,
    // cache-miss path (to serial link / DDR)
    mem_interface.mem_master mem,
    // instruction bus (boot ROM)
    wishbone_interface.master iwishbone,
    // timer / interrupts
    input  logic [63:0] mtime,
    input  logic        mtip,
    input  logic        msip,
    input  logic        uart_irq
);

    localparam wb_group_config_t WB_CPU_CONFIG = '{
        0 : '{0: ALU_ID, default : NON_WRITEBACK_ID},
        1 : '{0: LS_ID, default : NON_WRITEBACK_ID},
        2 : '{0: MUL_ID, 1: DIV_ID, 2: CSR_ID, default : NON_WRITEBACK_ID},
        default : '{default : NON_WRITEBACK_ID}
    };

    localparam cpu_config_t CPU_CONFIG = '{
        MODES : M,
        INCLUDE_UNIT : '{
            MUL : 1,
            DIV : 1,
            CSR : 1,
            FPU : 0,
            CUSTOM : 0,
            default: '0
        },
        INCLUDE_IFENCE : 1,
        INCLUDE_AMO : 0,
        INCLUDE_CBO : 0,
        CSRS : '{
            MACHINE_IMPLEMENTATION_ID : 0,
            CPU_ID : 0,
            RESET_VEC : 32'h6000_0000,  // boot ROM
            RESET_TVEC : 32'h0000_0000,
            MCONFIGPTR : '0,
            INCLUDE_ZICNTR : 1,
            INCLUDE_ZIHPM : 0,
            INCLUDE_SSTC : 0,
            INCLUDE_SMSTATEEN : 0
        },
        SQ_DEPTH : 4,
        INCLUDE_FORWARDING_TO_STORES : 1,
        AMO_UNIT : '{
            LR_WAIT : 32,
            RESERVATION_WORDS : 8
        },
        INCLUDE_ICACHE : 1,
        ICACHE_ADDR : '{
            L: 32'h4000_0000,   // DDR window only
            H: 32'h4FFF_FFFF
        },
        ICACHE : '{
            LINES : 512,        // 512 * 1 * 4 * 4 B = 8 KB
            LINE_W : 4,
            WAYS : 1,
            USE_EXTERNAL_INVALIDATIONS : 0,
            USE_NON_CACHEABLE : 0,
            NON_CACHEABLE : '{
                L: 32'h4000_0000,
                H: 32'h4000_3FFF
            }
        },
        ITLB : '{
            WAYS : 2,
            DEPTH : 64
        },
        INCLUDE_DCACHE : 1,
        DCACHE_ADDR : '{
            L: 32'h4000_0000,
            H: 32'h4FFF_FFFF
        },
        DCACHE : '{
            LINES : 512,        // 8 KB
            LINE_W : 4,
            WAYS : 1,
            USE_EXTERNAL_INVALIDATIONS : 0,
            USE_NON_CACHEABLE : 0,   // no uncacheable window: the peripheral-AXI
                                     // decoder has no route to DDR, so uncacheable
                                     // accesses at 0x4000xxxx would alias to the
                                     // ROM slave (addr[23:16]==0x00). All DDR is
                                     // cached (write-through); peek/poke uses the
                                     // same cached path.
            NON_CACHEABLE : '{
                L: 32'h4000_0000,
                H: 32'h4000_3FFF
            }
        },
        DTLB : '{
            WAYS : 2,
            DEPTH : 64
        },
        INCLUDE_ILOCAL_MEM : 0,
        ILOCAL_MEM_ADDR : '{
            L : 32'h8000_0000,
            H : 32'h80FF_FFFF
        },
        INCLUDE_DLOCAL_MEM : 0,
        DLOCAL_MEM_ADDR : '{
            L : 32'h8000_0000,
            H : 32'h80FF_FFFF
        },
        INCLUDE_IBUS : 1,
        IBUS_ADDR : '{
            L : 32'h6000_0000,  // boot ROM
            H : 32'h6000_FFFF
        },
        INCLUDE_PERIPHERAL_BUS : 1,
        PERIPHERAL_BUS_ADDR : '{
            L : 32'h6000_0000,   // includes ROM (data load) + peripherals
            H : 32'h6005_FFFF
        },
        PERIPHERAL_BUS_TYPE : AXI_BUS,
        INCLUDE_BRANCH_PREDICTOR : 1,
        BP : '{
            WAYS : 2,
            ENTRIES : 512,
            RAS_ENTRIES : 8
        },
        NUM_WB_GROUPS : 3,
        WB_GROUP : WB_CPU_CONFIG
    };

    logic rst;
    assign rst = ~rstn;

    avalon_interface m_avalon(); // unused
    wishbone_interface dwishbone(); // unused
    local_memory_interface data_bram();
    local_memory_interface instruction_bram();
    interrupt_t s_interrupt;
    interrupt_t m_interrupt;

    assign s_interrupt = '{default: '0};
    assign m_interrupt = '{
        software : msip,
        timer    : mtip,
        external : uart_irq,
        default  : '0
    };

    cva5 #(.CONFIG(CPU_CONFIG)) cpu (
        .clk,
        .rst,
        .instruction_bram,
        .data_bram,
        .m_axi,
        .m_avalon,
        .dwishbone,
        .iwishbone,
        .mem,
        .mtime,
        .s_interrupt,
        .m_interrupt
    );

endmodule
