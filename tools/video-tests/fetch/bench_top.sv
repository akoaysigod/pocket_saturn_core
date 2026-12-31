// SPDX-License-Identifier: GPL-3.0-or-later
// Observe the real PHY's command port without overriding its control/data.
module bench_top(
    input  wire clk_sys, clk_ram, rst,
    input  wire FB_SEL, FBD_RD, FBE_WE, FBV_VB,
    input  wire [17:1] FBD_A, FBV_A,
    input  wire [15:0] FBD_D, FBE_D,
    input  wire [1:0] FBD_WE,
    output wire [15:0] FBD_Q, FBV_Q,
    output wire FB_RDY, ready, cfg, overflow, idle,
    input  wire [1:0] dbg_layout,
    input  wire dbg_wcoff, dbg_gap2, dbg_crst,
    output wire [7:0] dbg_flags,
    output wire dbg_disp,
    output wire [21:16] cram1_a,
    output wire [15:0] cram1_dq_out,
    input  wire [15:0] cram1_dq_in,
    input  wire cram1_wait,
    output wire cram1_dq_oe, cram1_clk, cram1_adv_n, cram1_cre,
                cram1_ce0_n, cram1_ce1_n, cram1_oe_n, cram1_we_n,
                cram1_ub_n, cram1_lb_n,
    output wire cmd_take, cmd_we, wd_pop, rd_valid, rd_last,
    output wire [22:0] cmd_addr,
    output wire [4:0] cmd_len,
    output wire [15:0] wd_data, rd_data,
    output wire [1:0] wd_be,
    output wire sram_idle
);
    wire [16:0] sram_a;
    wire [15:0] sram_dq_out;
    wire sram_dq_oe, sram_oe_n, sram_we_n, sram_ub_n, sram_lb_n;
    vdp1fb_ext #(.PS_BWC(1'b1)) dut (
`ifdef BENCH_MESH_FETCH
        .mesh_fetch(`BENCH_MESH_FETCH != 0),
`endif
        .sram_dq_in(16'hdada), .dbg_ext(1'b0), .dbg_clr(1'b0), .*
    );
    assign sram_idle = sram_oe_n && sram_we_n && sram_ub_n && sram_lb_n && !sram_dq_oe;
    assign cmd_take = dut.psram.cmd_valid && dut.psram.cmd_ready;
    assign cmd_we   = dut.psram.cmd_we;
    assign cmd_addr = dut.psram.cmd_addr;
    assign cmd_len  = dut.psram.cmd_len;
    assign wd_pop   = dut.psram.wd_pop;
    assign wd_data  = dut.psram.wd_data;
    assign wd_be    = dut.psram.wd_be;
    assign rd_valid = dut.psram.rd_valid;
    assign rd_data  = dut.psram.rd_data;
    assign rd_last  = dut.psram.rd_last;
endmodule
