// SPDX-License-Identifier: GPL-3.0-only
// Exact discrete inverse of the line-index map. With screen line i in
// [0,n], source row r in [0,m] and endpoint weights a and b, define
// d=(n-i)*a+i*b, E=2*i*b*m-(2*r+1)*d. Advance r while E>=0. On the
// next line add I=2*b*m-(2*r+1)*(b-a) to E. The engine works ahead
// during line draw and holds its result until VDP1 accepts the row.
module row_walk #(
    parameter integer W=20
)(
    input wire clk, reset_n, ce, kill,
    input wire load, eligible, take, last,
    input wire [W-1:0] top_span, bottom_span,
    input wire [8:0] intervals,
    input wire [7:0] texture_last,
    input wire [5:0] stride,
    input wire [13:0] first_offset,
    input wire flip,
    output logic active,
    output wire ready,
    output logic [7:0] row_index,
    output logic [13:0] offset
);
    // 8..511 intervals, 7..254 last source row and 1..63 pitch.
    // d < 2^(W+9), -2*d <= settled E < 0, |I| < 2^(W+9).
    wire [W+8:0] span_product = intervals * top_span;
    wire [W+7:0] row_product = texture_last * bottom_span;
    wire signed [W:0] diff = $signed({1'b0,bottom_span}) - $signed({1'b0,top_span});
    reg signed [W:0] delta;
    reg [W+8:0] denom;
    reg signed [W+10:0] error;
    reg signed [W+9:0] increase;
    reg signed [6:0] pitch;
    assign ready = active && error[W+10];
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            active <= 0;
        end else if (kill) begin
            active <= 0;
        end else if (ce) begin
            if (load) begin
                active <= eligible;
                if (eligible) begin
                    delta <= diff;
                    denom <= span_product;
                    error <= -$signed({2'b0,span_product});
                    increase <= $signed({1'b0,row_product,1'b0}) - $signed({{9{diff[W]}},diff});
                    row_index <= 0;
                    // Already computed by VDP1 in CMDS_POLYGON_CALCTY.
                    offset <= first_offset;
                    pitch <= flip ? -$signed({1'b0,stride}) : $signed({1'b0,stride});
                end
            end else if (active) begin
                if (!ready) begin
                    row_index <= row_index + 8'd1;
                    offset <= offset + {{7{pitch[6]}},pitch};
                    error <= error - $signed({1'b0,denom,1'b0});
                    increase <= increase - $signed({{8{delta[W]}},delta,1'b0});
                end else if (take) begin
                    if (last) active <= 0;
                    else begin
                        error <= error + $signed({increase[W+9],increase});
                        denom <= denom + {{8{delta[W]}},delta};
                    end
                end
            end
        end
    end
endmodule
