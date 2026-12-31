// SPDX-License-Identifier: GPL-3.0-or-later
// Exercise the real VDP2 decoder, priority sorter and color/tag pipeline.
// Only the synthetic palette and unused bus FIFO replace vendor memories.
module VDP2_PAL_RAM (
    input wire CLK, input wire [9:0] ADDR_A, ADDR_B,
    input wire [15:0] DATA_A, DATA_B, input wire [1:0] WREN_A, WREN_B,
    output logic [15:0] Q_A, Q_B
);
    always @(posedge CLK) Q_A <= {6'h15, ADDR_A};
    assign Q_B = 0;
endmodule

module VDP2_WRITE_FIFO (
    input wire CLK, RST_N, input wire [35:0] DATA, input wire WRREQ, RDREQ,
    output wire [35:0] Q, output wire EMPTY, FULL, LAST
);
    assign {Q, EMPTY, FULL, LAST} = {36'd0, 3'b100};
endmodule

module tb_origin;
    import VDP2_PKG::*;
    localparam bit [23:0] BACK = 24'h241317, BG = 24'h18d0e8; // BGR
    bit clk, rst_n, ce, high;
    bit [15:0] word_in;
    bit [7:0] screens;
    wire [7:0] b, g, r;
    wire dclk, hbl_n, vbl_n;
    wire [1:0] origin;
    VDP2Regs_t cfg;

    VDP2 dut (
        .CLK(clk), .RST_N(rst_n), .RES_N(rst_n), .CE_R(ce), .CE_F(~ce),
        .DI('0), .CS_N(1), .AD_N(1), .DTEN_N(1), .REQ_N(1), .EXLAT_N(1),
        .RA0_Q('0), .RA1_Q('0), .RB0_Q('0), .RB1_Q('0), .PAL(0), .DBG_EXT('0),
        .SCRN_EN(screens), .FB_HIGH(high), .FBDI(word_in),
        .DCLK(dclk), .HBL_N(hbl_n), .VBL_N(vbl_n), .DOT_ORIGIN(origin), .B(b), .G(g), .R(r)
    );

    // Sample immediately before the DCLK edge, like the Pocket scanout.
    bit [25:0] sample_out;
    bit active;
    task automatic dot;
        bit strobe;
        do begin
            ce = !ce;
            #1;
            strobe = dclk;
            if (strobe) begin
                sample_out = {origin,b,g,r};
                active = hbl_n;
            end
            clk = 1; #1; clk = 0; #1;
        end while (!strobe);
    endtask

    // The sorter may use DISP or the vertical-blank latch DISP_INT.
    // Let the counters reach blank and allow one rising dot enable at
    // either dot rate before testing winners. Neither latch is forced.
    task automatic enable_display;
        cfg.TVMD.DISP = 1;
        do dot(); while (vbl_n);
        repeat (2) dot();
        if (dut.DISP !== 1'b1 || dut.DISP_INT !== 1'b1)
            $fatal(1,"display did not latch in vertical blank");
    endtask

    // At input event n the sprite word is decoded. Sort, first color and
    // output follow at n+1..n+3. The next capture sees those pins at n+4.
    int checked, blended, qualified, blanks;
    task automatic pattern(input bit wide, mix);
        bit [25:0] expected[4];
        bit [7:0] code;
        bit [23:0] color;
        bit sprite;
        cfg.TVMD.HRESO = wide ? 3 : 2;
        cfg.SPCTL = 16'h000c;
        cfg.SPCTL.SPCCN = 7;
        cfg.CCCTL.SPCCEN = mix;
        cfg.CCRSA.S0CCRT = 15;
        cfg.BGON.R0ON = 1;
        cfg.PRIR.R0PRIN = 5;
        cfg.PRISA = 16'h0503;  // bit 7 chooses a tie (sprite wins) or a loss
        screens = 8'h30;
        repeat (8) dot();
        for (int i = 0; i < 512; i++) begin
            // Vary mode and winner independently. Include transparent and
            // normal-shadow words, neither of which may win as a sprite.
            high = (i % 7) != 0;
            cfg.SPCTL.SPWINEN = (i % 11) == 0;
            code = {i[0],i[7:1]};
            if (i % 13 == 0) code = 0;
            if (i % 17 == 0) code = 8'hfe;
            word_in = {high ? 8'hff : 8'h00,code};
            dot();
            if (i >= 4) begin
                if (sample_out !== expected[i%4])
                    $fatal(1,"HRES=%d mix=%b i=%d tag+BGR got %h expected %h",
                        cfg.TVMD.HRESO,mix,i,sample_out,expected[i%4]);
                checked++;
            end
            sprite = code[7] && code != 8'hfe;
            color = sprite ? {8'ha8,2'b00,code[7:5],3'b000,code[4:0],3'b000} : BG;
            if (mix && sprite) begin
                for (int c = 0; c < 24; c += 8)
                    color[c+:8] = 8'((int'(color[c+:8]) + int'(BG[c+:8])) / 2);
                if (i < 508) blended++;
            end
            expected[i%4] = {high && !cfg.SPCTL.SPWINEN,sprite,color};
        end
    endtask

    initial begin
        force dut.REGS = cfg;
        force dut.BACK_DC = BACK;
        force dut.R0DOT = {4'b0000,BG};
        force dut.HB_INT = 0;
        repeat (8) begin clk = 1; #1; clk = 0; #1; end
        rst_n = 1;
        enable_display();
        cfg.PRISA = 16'h0505;
        cfg.PRISB = 16'h0505;
        cfg.PRISC = 16'h0505;
        cfg.PRISD = 16'h0505;
        for (int m = 0; m < 1024; m++) begin
            bit eligible;
            cfg.TVMD.HRESO = m[9:7];
            cfg.SPCTL.SPTYPE = m[3:0];
            high = m[4];
            cfg.SPCTL.SPCLMD = m[5];
            cfg.SPCTL.SPWINEN = m[6];
            word_in = high ? 16'hff01 : 16'h0001;
            eligible = m[6:0] == 7'h1c && m[9:8] == 1;
            if (eligible) qualified++;
            for (int win = 0; win < 2; win++) begin
                screens = win ? 8'h20 : 0;
                repeat (8) dot();
                if (!win && sample_out[23:0] !== BACK)
                    $fatal(1,"format %h back color got %h",m,sample_out[23:0]);
                if (win && high && cfg.SPCTL.SPCLMD && sample_out[23:0] !== 24'hf8c008)
                    $fatal(1,"format %h direct RGB got %h",m,sample_out[23:0]);
                if (sample_out[25:24] !== {eligible,win[0]})
                    $fatal(1,"format %h winner %d got tag %b",m,win,sample_out[25:24]);
            end
        end
        for (int k = 0; k < 4; k++) pattern(k[0],k[1]);
        cfg.TVMD.DISP = 0;
        repeat (8) dot();
        if (sample_out !== {2'b00,BACK}) $fatal(1,"forced back color");
        if (dut.DISP_INT !== 1'b0) $fatal(1,"display did not disable");
        enable_display();
        release dut.HB_INT;
        repeat (3000) begin
            dot();
            if (!active) begin
                blanks++;
                if (sample_out[25:24] != 0) $fatal(1,"tag in H blank");
            end
        end
        // Exercise asynchronous reset from a known nonzero tag.
        force dut.HB_INT = 0;
        high = 1;
        word_in = 16'hff81;
        cfg.SPCTL = 16'h000c;
        repeat (8) dot();
        if (origin != 3) $fatal(1,"missing active tag before reset");
        rst_n = 0;
        #1;
        if (origin != 0 || !blanks || !blended || qualified != 2 || checked != 2032)
            $fatal(1,"incomplete coverage or bad reset");
        $display("PASS VDP2 2048 format/winner cases, %0d RGB/tag samples, %0d blends, %0d blank dots",
                 checked,blended,blanks);
        $finish;
    end
    // Allow two full NTSC fields for the two display enables plus the matrix.
    initial begin #7000000; $fatal(1,"VDP2 timeout"); end
endmodule
