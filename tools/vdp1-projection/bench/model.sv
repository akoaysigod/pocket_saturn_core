// SPDX-License-Identifier: GPL-3.0-only
// Verification-only CellularRAM model for the configured LC=2, RDLAT=2 PHY.
// A K edge presents data on the following RAM-clock cycle. Alternate
// data on unused cycles makes early and late captures easy to detect.
module psram_model(
    input wire clk, p_clk, p_dq_oe, p_adv_n,p_cre,p_ce0_n,p_ce1_n,p_oe_n,p_we_n,p_ub_n,p_lb_n,
    input wire [21:16] p_a,
    input wire [15:0] p_dq_out,
    output logic [15:0] p_dq_in,
    output logic p_wait
);
    logic [15:0] mem[0:(1<<23)-1];
    logic prev=0, active=0, write_op;
    logic [22:0] addr;
    integer count, latency, reads=0;
    wire selected = !(p_ce0_n && p_ce1_n);
    wire [22:0] bus = {!p_ce1_n,p_a,p_dq_out};
    always_ff @(posedge clk) begin
        prev <= p_clk;
        p_wait <= !p_wait;
        p_dq_in <= ~p_dq_in;
        if (!selected || p_cre) active<=0;
        else if (p_clk && !prev) begin
            if (!p_adv_n) begin
                if (!p_dq_oe || active || p_ce0_n==p_ce1_n) $fatal(1,"invalid address phase");
                active<=1;
                write_op<=!p_we_n;
                addr<=bus;
                count<=1;
                if (p_we_n) begin
                    reads<=reads+1;
                    latency<=(reads % 9 == 3) ? 4 : 2;
                end
                p_wait<=1;
            end else if (active) begin
                count<=count+1;
                p_wait<=!write_op || count<2;
                if (write_op && count>=3) begin
                    if (!p_dq_oe || !p_oe_n) $fatal(1,"invalid write");
                    if (!p_lb_n) mem[addr][7:0]<=p_dq_out[7:0];
                    if (!p_ub_n) mem[addr][15:8]<=p_dq_out[15:8];
                    addr<=addr+1'b1;
                end else if (!write_op && count>=latency) begin
                    if (p_dq_oe || p_oe_n) $fatal(1,"invalid read");
                    p_dq_in<=mem[addr];
                    p_wait<=0;
                    addr<=addr+1'b1;
                end
            end
        end
    end
endmodule
