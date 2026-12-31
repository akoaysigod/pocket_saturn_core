// SPDX-License-Identifier: GPL-3.0-only
// Use VDP1's existing signed edge subtractors in three setup clocks.
// capture_left = D-A, capture_right = C-B, prepare = B-A.
// V = C-D is the only new vector subtractor. In Gouraud setup test all
// four corner turns and sum the two absolute turns at each endpoint.
module row_shape(
    input wire clk, reset_n, ce, kill, capture_left, capture_right, prepare, measuring,
    input wire [1:0] mode,
    input wire candidate, opaque,
    input wire [12:0] ax, ay, bx, by, cx, cy, dx, dy, intervals, edge_x, edge_y,
    output logic qualified,
    output logic [19:0] top_span, bottom_span
);
    function automatic fits_coord(input logic [12:0] a);
        fits_coord = ((a[12:10]==0 || a[12:10]==7) && a!=13'h1c00);
    endfunction
    function automatic fits_delta(input logic [12:0] a);
        fits_delta = ((a[12:9]==0 || a[12:9]==15) && a!=13'h1e00);
    endfunction
    function automatic [8:0] mag(input logic [9:0] x);
        mag = x[9] ? (~x[8:0] + 9'd1) : x[8:0];
    endfunction
    function automatic tiny(input logic [9:0] x);
        tiny = x[9:3]==0 || (x[9:3]==7'h7f && x[2:0]!=0);
    endfunction
    wire coord_ok = fits_coord(ax) && fits_coord(ay) && fits_coord(bx) && fits_coord(by)
                 && fits_coord(cx) && fits_coord(cy) && fits_coord(dx) && fits_coord(dy);
    wire edge_ok = fits_delta(edge_x) && fits_delta(edge_y);
    wire [12:0] dvx=cx-dx, dvy=cy-dy;
    wire seize = candidate && mode!=0 && (mode!=3 || opaque);
    logic wanted, right_seen, strict, valid, orientation;
    logic signed [9:0] ux,uy,vx,vy,lx,ly,rx,ry;
    wire horizontal = edge_y==0 && dvy==0 && mag(ly)==intervals[8:0];
    wire accept = wanted && right_seen && candidate && edge_ok &&
                  fits_delta(dvx) && fits_delta(dvy) && intervals>=13'd8 && intervals<=13'd511 &&
                  (!strict || horizontal);
    // Clock the four corner turns locally. Qualification only appears
    // after all four turns and a separate ratio check. VDP1 samples it
    // in Gouraud setup slot 12, never during the partial measurements.
    logic [2:0] phase;
    wire [1:0] sel = phase[1:0];
    wire signed [9:0] xa=sel[1]?vx:ux, ya=sel[1]?vy:uy;
    wire signed [9:0] xb=sel[0]?ry:ly, yb=sel[0]?rx:lx;
    wire signed [19:0] m=xa*xb, n=ya*yb, prod=m-n;
    wire [18:0] ap=prod[19] ? (~prod[18:0]+19'd1) : prod[18:0];
    logic [18:0] first;
    wire [19:0] lo = top_span<bottom_span ? top_span : bottom_span;
    wire [19:0] hi = top_span<bottom_span ? bottom_span : top_span;
    wire ratio_ok={1'b0,hi,2'b0}>=({1'b0,lo,2'b0}+{3'b0,lo}) &&
                   {3'b0,hi}<={1'b0,lo,2'b0};

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            qualified<=0;
            phase<=0;
            valid<=0;
            wanted<=0;
            right_seen<=0;
        end else if (kill) begin
            qualified<=0;
            phase<=0;
            valid<=0;
            wanted<=0;
            right_seen<=0;
        end else if (ce) begin
            if (capture_left) begin
                qualified<=0;
                phase<=0;
                valid<=0;
                wanted<=seize && coord_ok && edge_ok;
                right_seen<=0;
                strict<=mode==1;
                if (seize) begin
                    lx<=edge_x[9:0]; ly<=edge_y[9:0];
                end
            end else if (capture_right) begin
                right_seen<=wanted && edge_ok;
                if (wanted) begin
                    rx<=edge_x[9:0]; ry<=edge_y[9:0];
                end
            end else if (prepare) begin
                qualified<=0;
                phase<=0;
                valid<=accept;
                if (wanted) begin
                    ux<=edge_x[9:0]; uy<=edge_y[9:0];
                    vx<=dvx[9:0]; vy<=dvy[9:0];
                end
            end else if (measuring) begin
                wanted<=0;
                right_seen<=0;
                if (valid && !phase[2]) begin
                    phase<=phase+3'd1;
                    if (!phase[1] && !phase[0]) begin
                        orientation<=prod[19];
                        if (prod==0 || (tiny(ux) && tiny(uy)) ||
                            (tiny(vx) && tiny(vy))) valid<=0;
                    end else if (prod==0 || prod[19]!=orientation) valid<=0;
                    if (!phase[0]) first<=ap;
                    else if (!phase[1]) top_span<={1'b0,first}+{1'b0,ap};
                    else bottom_span<={1'b0,first}+{1'b0,ap};
                end else if (valid) begin
                    qualified<=ratio_ok;
                    valid<=0;
                end
            end
        end
    end
endmodule
