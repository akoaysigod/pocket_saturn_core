// SPDX-License-Identifier: GPL-3.0-only
`timescale 1ps/1ps
module tb_rows;
    reg clk_74a=0, clk_sys=0;
    always #6734 clk_74a=~clk_74a;
    always #8725 clk_sys=~clk_sys;
    reg [31:0] bridge_addr=0, bridge_wr_data=0;
    reg bridge_wr=0,rtc_valid=0,disc_area_wr=0;
    reg [31:0] rtc_date_bcd=0,rtc_time_bcd=0;
    reg [3:0] disc_area=0;
    wire [1:0] project_rows;
    reg [1:0] expected=0;
    integer ticks=0,writes=0,hits=0;
    // INPUT_AND_OUTPUT_PINS

    always @(negedge clk_sys) begin
        ticks=ticks+1;
        if (legacy_bits!==new_bits) $fatal(1,"Legacy settings changed at tick %d",ticks);
    end
    task automatic write_setting(input [31:0] a,input [31:0] d);
        begin
            @(negedge clk_74a);
            bridge_wr=1;
            bridge_addr=a;
            bridge_wr_data=d;
            disc_area_wr=d[10];
            disc_area=d[7:4];
            rtc_date_bcd=~d;
            rtc_time_bcd=d;
            rtc_valid=d[7];
            @(negedge clk_74a);
            bridge_wr=0;
            disc_area_wr=0;
            writes=writes+1;
            if ((a&32'hfffffffc)==32'h80000044) begin
                expected=d[1:0]|d[9:8]|d[17:16]|d[25:24];
                hits=hits+1;
            end
            repeat(6) @(negedge clk_sys);
            if (project_rows!==expected) $fatal(1,"Menu %x data %x expected %d got %d",a,d,expected,project_rows);
        end
    endtask

    reg [31:0] r=32'h21df7acd;
    integer i,j,k;
    initial begin
        if ($bits(new_dut.s0)!=$bits(legacy_dut.s0)+2 || $bits(new_dut.s1)!=$bits(legacy_dut.s1)+2)
            $fatal(1,"Synchronizer width");
        repeat(20) @(negedge clk_sys);
        if(project_rows!==0) $fatal(1,"Mode enabled at startup");
        for(i=0;i<4;i=i+1) for(j=0;j<4;j=j+1) for(k=0;k<4;k=k+1)
            write_setting(32'h80000044+i,(k+j)%4<<(8*j));
        for(i=0;i<2048;i=i+1) begin
            r=r^(r<<13);r=r^(r>>17);r=r^(r<<5);
            write_setting(32'h80000000+(i%256),r);
            write_setting(32'h80000144,r^32'hffffffff);
        end
        if(hits!=96 || writes!=4160) $fatal(1,"No coverage");
        $display("PASS %0d writes including %0d matching menu addresses, %0d legacy comparisons",writes,hits,ticks);
        $finish;
    end
endmodule
