// SPDX-License-Identifier: GPL-3.0-only
// Isolated resource and timing test. The VDP1 command decoder drives
// candidate and the setup strobes in the connected test.
module projection_top (
    input wire clk, reset_n, ce, kill, capture_left, capture_right, prepare, measuring,
    input wire [4:0] slot,
    input wire [1:0] mode,
    input wire candidate, opaque, take, last, flip,
    input wire [12:0] ax,ay,bx,by,cx,cy,dx,dy,
    input wire [12:0] intervals,edge_x,edge_y,
    input wire [13:0] first_offset,
    input wire [7:0] texture_last,
    input wire [5:0] stride,
    output wire active, ready,
    output wire [7:0] row_index,
    output wire [13:0] offset
);
    wire qualified;
    wire [19:0] top_span,bottom_span;
    row_shape shape (
        .clk(clk),.reset_n(reset_n),.ce(ce),.kill(kill),.prepare(prepare),.measuring(measuring),
        .mode(mode),.candidate(candidate),.opaque(opaque),
        .ax(ax),.ay(ay),.bx(bx),.by(by),.cx(cx),.cy(cy),.dx(dx),.dy(dy),.intervals(intervals),
        .capture_left(capture_left),.capture_right(capture_right),.edge_x(edge_x),.edge_y(edge_y),
        .qualified(qualified),.top_span(top_span),.bottom_span(bottom_span)
    );
    row_walk walker (
        .clk(clk),.reset_n(reset_n),.ce(ce),.kill(kill),
        .load(measuring && slot==12),.eligible(qualified),.take(take),.last(last),
        .top_span(top_span),.bottom_span(bottom_span),.intervals(intervals[8:0]),.first_offset(first_offset),
        .texture_last(texture_last),.stride(stride),.flip(flip),
        .active(active),.ready(ready),.row_index(row_index),.offset(offset)
    );
endmodule
