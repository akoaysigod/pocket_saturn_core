// SPDX-License-Identifier: GPL-3.0-or-later
`timescale 1ns/1ps
`default_nettype none
// Exercise the complete register block and its two clock domains in parallel
// with the original. All existing outputs including multitap must be equal.
module tb_settings;
   reg clk_74a=0,clk_sys=0;
   always #6.731 clk_74a=!clk_74a;
   always #8.732 clk_sys=!clk_sys;
   reg [31:0] bridge_addr=0, bridge_wr_data=0;
   reg bridge_wr=0, rtc_valid=0, disc_area_wr=0;
   reg [31:0] rtc_date_bcd=32'h00261229, rtc_time_bcd=32'h00125000;
   reg [3:0] disc_area=0;
   wire [1:0] blend_low, transparency;
   wire soft_mesh;
   wire [2:0] cart[0:1],ct[0:1];
   wire [3:0] area[0:1];
   wire pal[0:1],fast[0:1],tap[0:1],mesh[0:1],bob[0:1],dz[0:1],rst[0:1];
   wire [1:0] pad[0:1];
   wire [64:0] rtc[0:1];
   wire [1:0] layout[0:1];
   wire wcoff[0:1],flgoff[0:1],gap2[0:1];
`ifdef A6_DBG
`define PROBE(i) .dbg_layout(layout[i]),.dbg_wcoff(wcoff[i]),.dbg_flgoff(flgoff[i]),.dbg_gap2(gap2[i]),
`else
`define PROBE(i)
`endif
`define PINS(i) .clk_74a(clk_74a),.clk_sys(clk_sys),.bridge_addr(bridge_addr),.bridge_wr(bridge_wr),\
  .bridge_wr_data(bridge_wr_data),.rtc_valid(rtc_valid),.rtc_date_bcd(rtc_date_bcd),.rtc_time_bcd(rtc_time_bcd),\
  .disc_area(disc_area),.disc_area_wr(disc_area_wr),.cart_type(cart[i]),.area_code(area[i]),.pal(pal[i]),\
  .fast(fast[i]),.multitap(tap[i]),.blur(mesh[i]),.bob(bob[i]),.padmap(pad[i]),.dz_en(dz[i]),\
  .usr_reset(rst[i]),.rtc(rtc[i]),`PROBE(i) .cart_type_74(ct[i])
   pk_settings dut(`PINS(0),.blend_low(blend_low),.transparency(transparency),.soft_mesh(soft_mesh));
   original_settings ref0(`PINS(1));
   integer ticks=0, writes=0, k, lane, mode;
`define OLD(i) {cart[i],area[i],pal[i],fast[i],tap[i],mesh[i],bob[i],pad[i],dz[i],rst[i],rtc[i],ct[i]}
   always @(negedge clk_sys) begin
      ticks=ticks+1;
      if (`OLD(0)!==`OLD(1)) $fatal(1,"legacy setting change at tick %0d",ticks);
`ifdef A6_DBG
      if ({layout[0],wcoff[0],flgoff[0],gap2[0]}!=={layout[1],wcoff[1],flgoff[1],gap2[1]})
         $fatal(1,"debug setting changed");
`endif
   end
   reg [1:0] wanted=0;
   reg [1:0] expect_alpha=0;
   reg expect_soft=0;
   task automatic poke(input reg [31:0] addr,input reg [31:0] data);
      begin
         @(negedge clk_74a); bridge_wr=1;bridge_addr=addr;bridge_wr_data=data;
         @(negedge clk_74a); bridge_wr=0;
         if (addr==32'h8000001c) wanted=data[1:0]|data[9:8]|data[17:16]|data[25:24];
         if (addr==32'h8000002c) expect_alpha=data[1:0]|data[9:8]|data[17:16]|data[25:24];
         if (addr==32'h80000040) expect_soft=data[0]|data[8]|data[16]|data[24];
         repeat (5) @(negedge clk_sys);
         if ({soft_mesh,transparency}!=={expect_soft,expect_alpha}) $fatal(1,"addr %h alpha or soft mismatch",addr);
         if(blend_low!==wanted) $fatal(1,"addr %h data %h got %h expected %h",addr,data,blend_low,wanted);
         writes=writes+1;
      end
   endtask
   initial begin
      repeat (6) @(negedge clk_sys);
      if(soft_mesh!==0 || transparency!==0 || blend_low!==0 || tap[0]!==0 || mesh[0]!==0 || bob[0]!==0) $fatal(1,"power up");
      poke(32'h8000000c,1); poke(32'h80000010,32'h01000000);
      poke(32'h80000014,1); poke(32'h80000018,3);
      for(lane=0;lane<4;lane=lane+1) begin
         for(mode=0;mode<4;mode=mode+1) begin
            poke(32'h8000001c,mode<<(8*lane));
            if(blend_low!==mode[1:0] || {(tap[0]|fast[0]),mesh[0],bob[0],pad[0]}!==5'b11111) $fatal(1,"controller or picture setting");
            poke(32'h8000002c, (3-mode)<<(8*lane));
            if(transparency!==2'(3-mode) || blend_low!==mode[1:0]) $fatal(1,"alpha decode");
            poke(32'h8000012c,mode);
            if(transparency!==2'(3-mode)) $fatal(1,"alpha alias");
            poke(32'h80000040,mode<<(8*lane));
            poke(32'h80000140,~mode);
            poke(32'h81000040,~mode);
            if (soft_mesh!==mode[0]) $fatal(1,"soft mesh lane or alias");
            poke(32'h8000011c,~mode); poke(32'h80000020,mode); poke(32'h80000024,mode);
         end
      end
      disc_area=4'h2;disc_area_wr=1;rtc_valid=1;
      repeat(5) @(negedge clk_74a);
      disc_area_wr=0;rtc_valid=0;
      for(k=0;k<1024;k=k+1) poke(32'h80000000+((k%64)*4),$urandom);
      poke(32'h8000001c,0);
      poke(32'h8000002c,0);
      poke(32'h80000040,0);
      if(soft_mesh!==0 || transparency!==0 || blend_low!==0 || ticks<6000 || writes!=1175) $fatal(1,"short test");
      $display("PASS settings, %0d writes, %0d clk_sys cycles, all lanes, alpha, softening, tap, mesh and legacy outputs",writes,ticks);
      $finish;
   end
endmodule
`default_nettype wire
