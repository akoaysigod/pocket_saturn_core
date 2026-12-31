// SPDX-License-Identifier: GPL-3.0-only
// VDP1, both framebuffer queues and the production PSRAM PHY. No CPU or
// VDP2. The external driver writes TVMR and PTMR via VDP1's CPU port.
module draw(
    input wire CLK, clk_ram, rst, RST_N, RES_N, CE_R, CE_F, DCE_R, DCE_F,
    input wire VTIM_N, CS_N, AD_N, DTEN_N, REQ_N,
    input wire [15:0] DI, VRAM_Q,
    input wire [1:0] TRANSPARENCY,
    input wire DIRECT_RGB, fetch, competing, gap,
    input wire [17:1] raster,
    input wire [17:0] inspect,
    output wire [15:0] pixel,
    output wire IRQ_N, ready, overflow, idle, VOUT_HIGH, FB_RDY,
    output wire [7:0] flags,
    output wire [18:1] VRAM_A,
    output wire [1:0] VRAM_WE,
    output wire [17:1] FBD_A,
    output wire [15:0] FBD_Q,FBD_D,
    output wire [1:0] FBD_WE,
    output wire FBD_RD, FBE_WE, FB_SEL,
    output logic [31:0] rd_bursts, rd_words, wr_bursts, wr_words, displays
);
    wire [17:1] FBV_A;
    wire [15:0] FBE_D, FBV_Q;
    wire FBV_VB;
    VDP1 vdp(
        .CLK(CLK), .CE_R(CE_R), .CE_F(CE_F), .RST_N(RST_N), .EN(1'b1), .RES_N(RES_N),
        .DI(DI), .CS_N(CS_N), .AD_N(AD_N), .DTEN_N(DTEN_N), .REQ_N(REQ_N), .IRQ_N(IRQ_N),
        .DCE_R(DCE_R), .DCE_F(DCE_F), .HTIM_N(1'b1), .VTIM_N(VTIM_N),
        .VOUTI(16'b0), .VOUT_HIGH(VOUT_HIGH),
        .VRAM_A(VRAM_A), .VRAM_Q(VRAM_Q), .VRAM_RDY(1'b1), .VRAM_WE(VRAM_WE),
        .FBD_A(FBD_A), .FBD_D(FBD_D), .FBD_WE(FBD_WE), .FBD_RD(FBD_RD), .FBD_Q(FBD_Q),
        .FBV_A(FBV_A), .FBV_Q(FBV_Q), .FBE_WE(FBE_WE), .FBE_D(FBE_D),
        .FB_SEL_O(FB_SEL), .FBV_VB(FBV_VB), .FB_RDY(FB_RDY),
        .FAST(1'b0), .BLUR_MESH(1'b0), .TRANSPARENCY(TRANSPARENCY),
        .DIRECT_RGB(DIRECT_RGB), .DBG_EXT(8'd0)
    );

    wire [21:16] a;
    wire [15:0] dout, din;
    wire den, ck, adv, cre, ce0, ce1, oe, we, ub, lb, busy;
    vdp1fb_ext #(.PS_BWC(1'b1)) fb (
        .clk_sys(CLK), .clk_ram(clk_ram), .rst(rst), .ready(ready), .overflow(overflow), .idle(idle),
        .FB_SEL(FB_SEL), .FBD_A(FBD_A), .FBD_D(FBD_D), .FBD_WE(FBD_WE), .FBD_RD(FBD_RD),
        .FBD_Q(FBD_Q), .FB_RDY(FB_RDY), .FBV_A(competing ? raster : FBV_A), .FBV_Q(FBV_Q),
        .FBE_WE(FBE_WE), .FBE_D(FBE_D), .FBV_VB(FBV_VB),
        .dbg_layout(2'b0), .dbg_wcoff(1'b0), .dbg_gap2(gap), .dbg_clr(1'b0), .dbg_crst(!RES_N),
        .dbg_ext(1'b0), .dbg_flags(flags),
`ifndef BASELINE
        .mesh_fetch(fetch && &TRANSPARENCY),
`endif
        .sram_dq_in(16'b0), .cram1_a(a), .cram1_dq_out(dout), .cram1_dq_oe(den), .cram1_dq_in(din),
        .cram1_clk(ck), .cram1_adv_n(adv), .cram1_cre(cre), .cram1_ce0_n(ce0), .cram1_ce1_n(ce1),
        .cram1_oe_n(oe), .cram1_we_n(we), .cram1_ub_n(ub), .cram1_lb_n(lb), .cram1_wait(busy)
    );

    psram_model chip(
        .clk(clk_ram), .p_a(a), .p_dq_out(dout), .p_dq_oe(den), .p_dq_in(din), .p_wait(busy),
        .p_clk(ck), .p_adv_n(adv), .p_cre(cre), .p_ce0_n(ce0), .p_ce1_n(ce1),
        .p_oe_n(oe), .p_we_n(we), .p_ub_n(ub), .p_lb_n(lb)
    );
    assign pixel=chip.mem[{inspect[17],5'b0,inspect[16:0]}];
    always_ff @(posedge clk_ram) begin
        if (rst || !RES_N) begin
            rd_bursts<=0; rd_words<=0; wr_bursts<=0; wr_words<=0; displays<=0;
        end else if (fb.psram.cmd_valid && fb.psram.cmd_ready) begin
            if ({1'b0,fb.psram.cmd_addr[4:0]} + {1'b0,fb.psram.cmd_len} >= 32)
                $fatal(1,"burst escaped its block");
            if (fb.psram.cmd_addr[22] != FB_SEL) begin
                if (!fb.psram.cmd_we) displays<=displays+1;
            end else if (fb.psram.cmd_we) begin
                wr_bursts<=wr_bursts+1;
                wr_words<=wr_words+32'(fb.psram.cmd_len)+1;
            end else begin
                rd_bursts<=rd_bursts+1;
                rd_words<=rd_words+32'(fb.psram.cmd_len)+1;
            end
        end
    end
endmodule
