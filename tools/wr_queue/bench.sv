// SPDX-License-Identifier: GPL-3.0-or-later
// Compare every output, state register and RAM slot, including idle cycles.
module bench (
    input wire clk, rst, cfg, req_valid,
    input wire [18:0] req_addr,
    input wire [15:0] req_data,
    input wire [1:0] req_be,
    input wire m_ready, m_wd_pop,
    output wire full, empty, full_n, m_valid,
    output wire [18:0] m_addr,
    output wire [4:0] m_len,
    output wire [15:0] m_wd_data,
    output wire [1:0] m_wd_be,
    output wire [3:0] mismatch
);
    wire [45:0] pins [0:1];
    wire [3:0] errors [0:1];
    for (genvar g = 0; g < 2; g++) begin : pair
        localparam int AW = 18+g, CD = 2+g, DD = 5;
        typedef struct packed {
            logic full, empty, full_n, valid;
            logic [AW-1:0] addr;
            logic [4:0] len;
            logic [15:0] data;
            logic [1:0] be;
        } status_t;
        wire status_t a, b;
`define PORTS(S) .clk(clk), .rst(rst || g != cfg), .req_valid(req_valid), \
        .req_addr(req_addr[AW-1:0]), .req_data(req_data), .req_be(req_be), \
        .full(S.full), .empty(S.empty), .full_n(S.full_n), .m_valid(S.valid), \
        .m_ready(m_ready), .m_addr(S.addr), .m_len(S.len), .m_wd_pop(m_wd_pop), \
        .m_wd_data(S.data), .m_wd_be(S.be)
        wr_queue          #(.AW(AW), .CD(CD), .DD(DD)) orig (`PORTS(a));
        wr_queue_factored #(.AW(AW), .CD(CD), .DD(DD)) prop (`PORTS(b));
`undef PORTS
        assign pins[g] = {a.full,a.empty,a.full_n,a.valid,19'(a.addr),a.len,a.data,a.be};
        wire [(1<<CD)-1:0] addr_diff;
        wire [(1<<DD)-1:0] payload_diff;
        for (genvar i=0; i<(1<<CD); ++i)
            assign addr_diff[i] = orig.amem[i] !== prop.amem[i];
        for (genvar i=0; i<(1<<DD); ++i)
            assign payload_diff[i] = orig.dmem[i] !== prop.dmem[i];
`define STATE(Q) {Q.chead,Q.ctail,Q.ccnt,Q.dhead,Q.dtail,Q.dcnt,Q.open,Q.o_next, \
        Q.o_lo,Q.o_len,Q.head_q,Q.dq,Q.mv_r,Q.full_r,Q.empty_r,Q.lw_v}
        assign errors[g] = {|payload_diff, |addr_diff, `STATE(orig) !== `STATE(prop), a !== b};
`undef STATE
    end
    assign {full,empty,full_n,m_valid,m_addr,m_len,m_wd_data,m_wd_be} = pins[cfg];
    assign mismatch = errors[cfg];
endmodule
