module HPS2PAD (
	input              CLK,                // clk_sys (the multitap's handshake state)
	input              MTAP,               // Core Settings Multitap: a 6-Player Adaptor on port 2 (players 2-4)

	output     [ 6: 0] PDR1I,
	input      [ 6: 0] PDR1O,
	input      [ 6: 0] DDR1,
	output     [ 6: 0] PDR2I,
	input      [ 6: 0] PDR2O,
	input      [ 6: 0] DDR2,

	input      [15: 0] JOY1,
	output     [ 1: 0] JOY2_SEL,           // the controller JOY2 must show: 0, 1, 2 = controller 2, 3, 4 (0 without MTAP)
	input      [15: 0] JOY2,               // its pad, a few clocks after JOY2_SEL changes
	input              JOY2_ON,            // a controller 2 is connected (else port 2 is empty, as before)
	input              JOY3_ON,
	input              JOY4_ON
);

	// Ports 1 and 2: a digital pad each (the Pocket: controller 1, and controller 2 when one is connected, e.g. a
	// second Dock controller; without it port 2 reads back the pull-ups: nothing connected).
	// MTAP: port 2 is a Sega 6-Player Adaptor (multitap) with controllers 2, 3, 4 on its ports A-C (the ones connected)
	// and D-F empty: Mednafen's ss/input/multitap.cpp. With TH (PDR bit 6) high it resets; with TH low it answers each
	// TR (bit 5) edge with the next nibble on bits 3:0 and toggles TL (bit 4): the adaptor's ID 0x41, 0x60, then per port
	// 0x02 and the pad's 4 nibbles (a pad) or 0xFF (empty), then 0x01. A line the SMPC does not drive (DDR 0) is high.
	function automatic [3:0] pad_nib(input [15:0] j, input [2:0] k);
		case (k)                                // the select states 01, 10, 00, 11 of the direct mode above
			3'd2: pad_nib = j[15:12];
			3'd3: pad_nib = j[11: 8];
			3'd4: pad_nib = j[ 7: 4];
			3'd5: pad_nib = {j[3], 3'b111};
			3'd1: pad_nib = 4'h2;
			default: pad_nib = 4'h0;
		endcase
	endfunction

	reg  [1:0] mt_st = 2'd0;                // 0 header, 1 ports, 2 trailer, 3 done (until TH high)
	reg  [2:0] mt_p = 3'd0, mt_k = 3'd0;    // port, nibble within the stage
	reg        mt_tl = 1'b1;
	wire       mt_th = PDR2O[6] | ~DDR2[6];
	wire       mt_tr = PDR2O[5] | ~DDR2[5];
	reg  [3:0] mt_d = 4'h1;
	wire       p_on = mt_p == 3'd0 ? JOY2_ON : mt_p == 3'd1 ? JOY3_ON : mt_p == 3'd2 ? JOY4_ON : 1'b0;
	assign     JOY2_SEL = mt_p[1:0];       // (the pad's first two nibbles, 0x02, do not need JOY2 yet)
	reg  [3:0] mt_nib;
	always_comb begin
		case (mt_st)
			2'd0:    mt_nib = mt_k == 3'd0 ? 4'h4 : mt_k == 3'd1 ? 4'h1 : mt_k == 3'd2 ? 4'h6 : 4'h0;
			2'd1:    mt_nib = p_on ? pad_nib(JOY2, mt_k) : 4'hF;
			default: mt_nib = mt_k == 3'd0 ? 4'h0 : 4'h1;
		endcase
	end
	always @(posedge CLK) begin
		if (!MTAP || mt_th) begin
			mt_st <= 2'd0; mt_p <= 3'd0; mt_k <= 3'd0; mt_tl <= 1'b1; mt_d <= 4'h1;
		end else if (mt_st != 2'd3 && mt_tr != mt_tl) begin
			mt_d <= mt_nib; mt_tl <= ~mt_tl;
			case (mt_st)
				2'd0: begin mt_k <= mt_k + 3'd1; if (mt_k == 3'd3) begin mt_st <= 2'd1; mt_k <= 3'd0; end end
				2'd1: if (mt_k == (p_on ? 3'd5 : 3'd1)) begin
				          mt_k <= 3'd0; mt_p <= mt_p + 3'd1;
				          if (mt_p == 3'd5) mt_st <= 2'd2;
				      end else mt_k <= mt_k + 3'd1;
				2'd2: begin mt_k <= mt_k + 3'd1; if (mt_k == 3'd1) mt_st <= 2'd3; end
				default: ;
			endcase
		end
	end

	always_comb begin
		PDR1I = (PDR1O & DDR1) | ~DDR1;
		if (DDR1[6:5] == 2'b10) begin
			case (PDR1O[6])
				1'b0:  PDR1I[3:0] = JOY1[15:12];
				1'b1:  PDR1I[3:0] = {JOY1[3],3'b100};
			endcase
		end else if (DDR1[6:5] == 2'b11) begin
			case (PDR1O[6:5])
				2'b00: PDR1I[3:0] = JOY1[ 7: 4];
				2'b01: PDR1I[3:0] = JOY1[15:12];
				2'b10: PDR1I[3:0] = JOY1[11: 8];
				2'b11: PDR1I[3:0] = {JOY1[3],3'b100};
			endcase
		end

		PDR2I = (PDR2O & DDR2) | ~DDR2;
		if (MTAP)
			PDR2I[4:0] = ({mt_tl, mt_d} & ~DDR2[4:0]) | (PDR2O[4:0] & DDR2[4:0]);
		else if (!JOY2_ON) ;
		else if (DDR2[6:5] == 2'b10) begin
			case (PDR2O[6])
				1'b0:  PDR2I[3:0] = JOY2[15:12];
				1'b1:  PDR2I[3:0] = {JOY2[3],3'b100};
			endcase
		end else if (DDR2[6:5] == 2'b11) begin
			case (PDR2O[6:5])
				2'b00: PDR2I[3:0] = JOY2[ 7: 4];
				2'b01: PDR2I[3:0] = JOY2[15:12];
				2'b10: PDR2I[3:0] = JOY2[11: 8];
				2'b11: PDR2I[3:0] = {JOY2[3],3'b100};
			endcase
		end
	end

endmodule
