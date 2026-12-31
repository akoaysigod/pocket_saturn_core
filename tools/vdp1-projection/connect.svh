// SPDX-License-Identifier: GPL-3.0-only
    wire p_active, p_ready, p_eligible;
    wire [19:0] p_top,p_bottom;
    wire [7:0] p_row;
    wire [13:0] p_offsy;
    wire p_kill = FRAME_START || DRAW_TERMINATE || CMD_ST==CMDS_END;
    wire p_command = (CMD.CMDCTRL.COMM==2 || CMD.CMDCTRL.COMM==3) && TVMR.TVM==0 &&
                     CMD.CMDPMOD.ECD && !CMD.CMDPMOD.MON && !CMD.CMDPMOD.MESH &&
                     CMD.CMDPMOD.CM<=5 && CMD.CMDPMOD.CCB[1:0]==0 &&
                     ORIG_HEIGHT>=8 && ORIG_WIDTH[8:3]!=0;
    wire p_load = CMD_ST==CMDS_GRD_CALC_LEFT && GRD_CALC_STATE==5'd12;
    row_shape p_shape(
        .clk(CLK),.reset_n(RST_N),.ce(EN),.kill(p_kill),
        .capture_left(CMD_ST==CMDS_EDGE_INIT),.capture_right(CMD_ST==CMDS_POLYGON_CALCE),
        .edge_x(NEW_LINE_SX),.edge_y(NEW_LINE_SY),
        .prepare(CMD_ST==CMDS_GRD_CALC_COL),.measuring(CMD_ST==CMDS_GRD_CALC_LEFT),
        .mode(PROJECT_ROWS),.candidate(p_command),.opaque(CMD.CMDPMOD.SPD),
        .ax(VERTA.X),.ay(VERTA.Y),.bx(VERTB.X),.by(VERTB.Y),
        .cx(VERTC.X),.cy(VERTC.Y),.dx(VERTD.X),.dy(VERTD.Y),
        .intervals({1'b0,COL_HEIGHT}),.qualified(p_eligible),.top_span(p_top),.bottom_span(p_bottom));
    row_walk p_walk(
        .clk(CLK),.reset_n(RST_N),.ce(EN),.kill(p_kill),
        .load(p_load),.eligible(p_eligible),
        .take(CMD_ST==CMDS_ROW_DRAW),.last(COL_D==0),
        .top_span(p_top),.bottom_span(p_bottom),.intervals(COL_HEIGHT[8:0]),
        .texture_last(ORIG_HEIGHT-8'd1),.stride(ORIG_WIDTH[8:3]),.flip(TEXT_DIRY),
        .first_offset(SPR_OFFSY),
        .active(p_active),.ready(p_ready),.row_index(p_row),.offset(p_offsy));
`ifdef VERILATOR
    // Simulation-only assertions about the original line state machine.
    integer p_seen;
    logic p_hold;
    logic [7:0] p_saved_row;
    logic [13:0] p_saved_offset;
    always @(posedge CLK) begin
        if (!RST_N || p_kill) begin
            p_seen<=0;
            p_hold<=0;
        end else if (EN) begin
            if (p_load) p_seen<=0;
            if (p_hold) begin
                assert (p_saved_row==TEXT_Y && p_saved_offset==SPR_OFFSY)
                    else $fatal(1,"Row advanced during wait");
            end
            p_saved_row<=TEXT_Y;
            p_saved_offset<=SPR_OFFSY;
            p_hold<=p_active && CMD_ST==CMDS_ROW_DRAW && !p_ready;
            if (p_active && CMD_ST==CMDS_ROW_DRAW && p_ready) begin
                assert (COL_DRAW_STEP && p_seen+int'(COL_D)==int'(COL_HEIGHT))
                    else $fatal(1,"Row sequence");
                assert (p_row<ORIG_HEIGHT && (COL_D!=0 || p_row==ORIG_HEIGHT-8'd1))
                    else $fatal(1,"Last source row");
                assert (int'(p_offsy)==(TEXT_DIRY?(int'(ORIG_HEIGHT)-1-int'(p_row)):int'(p_row))*int'(ORIG_WIDTH[8:3]))
                    else $fatal(1,"Source pitch");
                p_seen<=p_seen+1;
            end
        end
    end
`endif
