// Compare each output against the released core. Derive the expected blend
// from the stock *emitted pixels*, without using the DUT's internal state.
`default_nettype none
module tb_blend;
    bit clk_sys, clk_pix, dclk, hbl_n, vbl_n, field, interlace, pal, bob;
    bit hs_n = 1, vs_n = 1;
    bit [1:0] hres, vres, blend_low;
    bit [1:0] dot_origin;
    bit soft_mesh;
    bit [7:0] r, g, b;
    bit ovl_on, ovl_disp;
    bit [7:0] ovl_flags = 8'ha5;
    bit [3:0] ovl_set = 4'hb;
    wire vs, hs, de, skip, v0, h0, d0, s0;
    wire [23:0] raw, overlay, ref_rgb, ref_ov;
    av_video_stock stock (.video_rgb(ref_rgb), .video_rgb_ov(ref_ov),
        .video_de(d0), .video_skip(s0), .video_vs(v0), .video_hs(h0), .*);
    av_video dut (.video_rgb(raw), .video_rgb_ov(overlay),
        .video_de(de), .video_skip(skip), .video_vs(vs), .video_hs(hs), .*);

    localparam integer DOTS = 4, N = DOTS*2-1;
    bit [3:0] ctrl[8];
    bit marked[8], square[8], event_now;
    bit [23:0] rgb[8], over[8];
    int marked_dots, revisited, words;

    // Both rising edges coincide every second system clock.
    always #2 clk_sys = ~clk_sys;
    initial begin #2; forever begin clk_pix = ~clk_pix; #4; end end

    function automatic logic [7:0] mean(input logic [7:0] x, y);
        mean = 8'((int'(x) + int'(y) + 1) / 2);
    endfunction

    int frames, lines, pixels, skipped, padded, overlays, clipped, firsts;
    int changed[4], tested[4], sizes[4];
    bit [7:0] slots;
    bit [2:0] paths[4];  // progressive, weave, bob with each active blend
    int line, x, pos;
    bit [1:0] mode;
    bit last_de, valid;
    bit [23:0] prev, expected;
    bit soften_on;
    int filtered[4], pass_type, bypass_type, bypass_layer, bypass_disabled;
    int bypass_same, bypass_approx;
    bit [255:0] masks;
    // First 256 pixels cycle all 4-dot masks over four lines and
    // the next 384 include runs, ineligible dots, repeated colors,
    // near matches, equal colors with different low bits and edges.
    function automatic bit [1:0] source_at(input int px, py);
        int sel;
        sel = (px >> 2) + ((py & 3) << 6);
        if (px < 256)
            return 2'(sel >> (2*(px & 3)));
        case ((px/16)%8)
            0: return 2'b10;
            1: return 2'b11;
            2: return {1'b0, px[0]};
            3: return {px[1], px[0]};
            default: return {1'b1, px[0] ^ py[0]};
        endcase
    endfunction
    function automatic bit [14:0] reduced(input bit [23:0] c);
        return {c[23:19], c[15:11], c[7:3]};
    endfunction
    bit [23:0] history[3];
    bit [7:0] src;
    bit colors_match, layers_match, supported, different;
    always @(posedge clk_pix) begin
        #1;
        if (v0) begin
            mode = blend_low;
            soften_on = soft_mesh;
            frames++;
            if (ref_rgb !== {21'd0, interlace & ~bob & field, interlace & ~bob, 1'b0})
                $fatal(1, "Unexpected VS feature word");
        end
        event_now = 0;
        expected = ref_rgb;
        if (!d0) begin
            if (last_de && !v0) begin
                if (ref_rgb !== {8'd0, interlace & ~bob, pal, hres[0], 13'd0})
                    $fatal(1, "Unexpected scaler slot");
                slots[ref_rgb[15:13]] = 1;
                if (pos == 640 && hres[0]) clipped++;
                else if (pos == (hres[0] ? 704 : 640)) sizes[hres]++;
                else $fatal(1, "Unexpected line length %0d", pos);
                lines++;
            end
            pos = 0;
            valid = 0;
        end else if (s0) begin
            skipped++;
        end else begin
            pixels++;
            if (!vbl_n) padded++;
            if (!hres[1] && vbl_n) begin
                tested[mode]++;
                paths[mode][!interlace ? 0 : bob ? 2 : 1] = 1;
                if (pos == 0) firsts++;
                if (valid && (mode == 3 || (mode == 1 && !pos[0]))) begin
                    for (int c = 0; c < 24; c += 8)
                        expected[c+:8] = mean(ref_rgb[c+:8], prev[c+:8]);
                end
                if (pos[0]) begin
                    prev = ref_rgb;
                    valid = 1;
                end
                if (expected != ref_rgb) changed[mode]++;
            end else valid = 0;
            if (hres[1] && vbl_n) begin
                if (pos >= 3) begin
                    src = {source_at(pos,line),source_at(pos-1,line),
                           source_at(pos-2,line),source_at(pos-3,line)};
                    masks[src] = 1;
                    supported = &{src[7],src[5],src[3],src[1]};
                    layers_match = src == 8'hbb || src == 8'hee;
                    colors_match = reduced(ref_rgb)==reduced(history[1]) &&
                                   reduced(history[0])==reduced(history[2]);
                    different = reduced(ref_rgb)!=reduced(history[0]);
                    if (layers_match && colors_match && different) begin
                        if (soften_on) begin
                            for (int c = 0; c < 24; c += 8)
                                expected[c+:8] = mean(ref_rgb[c+:8], history[0][c+:8]);
                            filtered[hres]++;
                            event_now = 1;
                            pass_type++;
                        end else bypass_disabled++;
                    end else if (soften_on) begin
                        if (!supported) bypass_type++;
                        else if (!layers_match) bypass_layer++;
                        else if (!different) bypass_same++;
                        else if (!colors_match) bypass_approx++;
                    end
                end
                history[2] = history[1];
                history[1] = history[0];
                history[0] = ref_rgb;
            end
            pos++;
        end
        // The release's overlay mask tells us when to retain its square,
        // including the rare case where its colour matches the source.
        if (stock.ov_sq) overlays++;
        // Reconstruct the field from stock pixels, then mark the union
        // of eligible windows. A dot keeps the first average that covers it.
        for (int n=7; n>0; --n) begin
            ctrl[n]=ctrl[n-1];
            rgb[n]=rgb[n-1];
            over[n]=over[n-1];
            square[n]=square[n-1];
            marked[n]=marked[n-1];
        end
        ctrl[0]={v0,h0,d0,s0};
        // A matching fourth dot may be the protected background end.
        rgb[0]=event_now ? ref_rgb : expected;
        square[0]=stock.ov_sq;
        over[0]=ref_ov;
        marked[0]=0;
        if (event_now) begin
            for (int n=0; n<7; n++)
                if (ctrl[n] !== {3'b001,n[0]})
                    $fatal(1, "Unexpected high-resolution cadence %0d %b",n,ctrl[n]);
            for (int n=0; n<DOTS; n++) begin
                if ((n==0 || n==3) && !src[6-2*n]) continue;
                if (marked[n*2]) revisited++;
                else begin
                    rgb[n*2]=expected;
                    marked[n*2]=1;
                    marked_dots++;
                end
            end
        end
        if ({vs,hs,de,skip} !== ctrl[N] || raw !== rgb[N] ||
            overlay !== (square[N] ? over[N] : rgb[N]))
            $fatal(1, "Word %0d: expected %h/%h got %h/%h with %0d clocks",words,
                   ctrl[N], rgb[N], {vs,hs,de,skip}, raw, N);
        words++;
        last_de = d0;
    end

    task automatic send_field(input bit [1:0] width, input bit region,
                              input bit [1:0] strength);
        int active, total, count, period, height;
        bit [23:0] pattern;
        hres = width;
        pal = region;
        vres = strength == 0 ? 0 : (pal && strength == 3) ? 2 : 1;
        // Across the four low-res width/region combinations, exercise
        // each active blend in progressive, bob and both weave parities.
        interlace = !strength[0] ? strength[1] : (width[0] || region);
        field = width[0];
        bob = strength[0] && width[0] && region;
        ovl_on = strength[0];
        ovl_disp = width[0];
        blend_low = strength;
        soft_mesh = strength != 0;
        period = hres[1] ? 4 : 8;
        active = (hres[0] ? 352 : 320) * (hres[1] ? 2 : 1);
        total = (hres[0] ? 455 : 427) * (hres[1] ? 2 : 1);
        count = pal ? 313 : 263;
        height = 224 + int'(vres) * 16;
        repeat (6 + int'(strength[0])) @(negedge clk_sys);
        for (line = 1; line <= count; line++) begin
            vbl_n = line >= 20 && line < 20 + height;
            for (x = -40; x < total - 40; x++) begin
                hs_n = x >= -36;
                vs_n = line != 1 || x >= -34;
                hbl_n = x >= 0 && x < active;
                // Changing the setting during a visible line must have no
                // effect until the next VS, even on the very next pixel.
                if (line == 131 && x == 117) begin
                    blend_low = ~strength;
                    soft_mesh = strength == 0;
                end
                case (x)
                    0: pattern = 24'hff0180;
                    1: pattern = 24'h000000;
                    2: pattern = 24'hffffff;
                    3: pattern = 24'hffff00;
                    default: pattern = {8'(x*53 + line), 8'(line*11 - x), 8'(x ^ line)};
                endcase
                dot_origin = source_at(x,line);
                if (hres[1] || line%29==0) begin
                    pattern = x[0] ? 24'hff03e2 : 24'h002802;
                    if (x >= 256) begin
                        case ((x/16)%8)
                            4: if (x[1]) pattern ^= 24'h000008;
                            5: pattern = {21'h144444,x[2:0]};
                            6: pattern ^= {5'd0,x[2:0],5'd0,line[2:0],5'd0,x[3:1]};
                            default: ;
                        endcase
                    end
                end
                {r, g, b} = pattern;
                dclk = 1;
                @(negedge clk_sys);
                dclk = 0;
                repeat (period-1) @(negedge clk_sys);
            end
        end
    endtask

    initial begin
        for (int region = 0; region < 2; region++)
            for (int width = 0; width < 4; width++)
                for (int strength = 0; strength < 4; strength++)
                    send_field(width[1:0], region[0], strength[1:0]);
        repeat (16) @(negedge clk_sys);
        if (frames != 32 || slots != 8'hff || skipped == 0 || overlays == 0 || padded == 0 || clipped == 0 || firsts == 0)
            $fatal(1, "Incomplete coverage, fields=%0d slots=%h", frames, slots);
        for (int i = 0; i < 4; i++)
            if (sizes[i] == 0 || tested[i] == 0 || (changed[i] != 0) != i[0])
                $fatal(1, "Missing coverage for width or mode %0d", i);
        if (paths[1] != 7 || paths[3] != 7) $fatal(1, "Missing active deinterlace paths");
        if (!(&masks) || filtered[2]==0 || filtered[3]==0 ||
            bypass_type==0 || bypass_layer==0 || bypass_disabled==0 ||
            bypass_same==0 || bypass_approx==0)
            $fatal(1,"Incomplete high-res tests");
        $display("PASS all 256 masks, type C hits %0d, bypass mode %0d layer %0d switch %0d same %0d near %0d",
            pass_type,bypass_type,bypass_layer,bypass_disabled,bypass_same,bypass_approx);
        $display("PASS %0d fields, %0d lines, %0d pixels, %0d skipped clocks, all 8 scaler slots", frames, lines, pixels, skipped);
        $display("PASS %0d first dots, %0d padded pixels, %0d overlay clocks, %0d transition lines clipped", firsts, padded, overlays, clipped);
        $display("PASS changed pixels for modes 0/1/2/3 = %0d/%0d/%0d/%0d", changed[0], changed[1], changed[2], changed[3]);
        if (marked_dots < 100 || revisited < 100)
            $fatal(1, "Missing coverage");
        $display("PASS %0d-dot detector, %0d clocks, %0d APF words, %0d marked dots and %0d overlap checks",
                 DOTS,N,words,marked_dots,revisited);
        $finish;
    end
endmodule
`default_nettype wire
