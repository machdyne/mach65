// mach65 -- sh_pad.v: every key and every pad button gives its bit and
// no other; nothing but a keyboard or a pad gives anything.
`timescale 1ns/1ps
module pad_tb;
    reg [1:0] typ; reg [7:0] mod, k1, k2, k3, k4;
    reg gl, gr, gu, gd, ga, gb, gsel, gsta;
    wire [7:0] pad; wire rk, mk;
    sh_pad dut (.typ(typ), .key_modifiers(mod), .key1(k1), .key2(k2), .key3(k3), .key4(k4),
                .game_l(gl), .game_r(gr), .game_u(gu), .game_d(gd), .game_a(ga), .game_b(gb),
                .game_sel(gsel), .game_sta(gsta), .pad(pad), .reset_key(rk), .menu_key(mk));
    integer bad = 0, n = 0, i, s;
    reg [7:0] keys [0:7];
    task want(input [7:0] p, input r); begin
        #1; n = n + 1;
        if (pad !== p || rk !== r) begin bad = bad + 1; $display("typ %d: pad %b reset %b, wanted %b %b", typ, pad, rk, p, r); end
    end endtask
    task clear; begin mod = 0; k1 = 0; k2 = 0; k3 = 0; k4 = 0; {gl, gr, gu, gd, ga, gb, gsel, gsta} = 0; end endtask
    initial begin
        keys[0] = 8'h1b; keys[1] = 8'h1d; keys[2] = 8'h2b; keys[3] = 8'h28;
        keys[4] = 8'h52; keys[5] = 8'h51; keys[6] = 8'h50; keys[7] = 8'h4f;
        typ = 1; clear; want(8'd0, 0);
        for (i = 0; i < 8; i = i + 1) for (s = 0; s < 4; s = s + 1) begin
            clear;
            case (s) 0: k1 = keys[i]; 1: k2 = keys[i]; 2: k3 = keys[i]; default: k4 = keys[i]; endcase
            want(8'd1 << i, 0);
        end
        clear; mod = 8'h02; want(8'h04, 0);
        clear; mod = 8'h20; want(8'h04, 0);
        clear; mod = 8'h01; want(8'h00, 0);
        clear; k3 = 8'h45; want(8'h00, 1);
        if (mk !== 1'b0) begin bad = bad + 1; $display("menu key with F12"); end
        clear; k2 = 8'h29; want(8'h00, 0);
        if (mk !== 1'b1) begin bad = bad + 1; $display("no menu key with Esc"); end
        clear; k1 = 8'h4f; k2 = 8'h52; k3 = 8'h1b; k4 = 8'h1d; want(8'h93, 0);
        clear; k1 = 8'h04; want(8'h00, 0);
        typ = 3; clear; want(8'd0, 0);
        clear; ga = 1; want(8'h01, 0);   clear; gb = 1; want(8'h02, 0);
        clear; gsel = 1; want(8'h04, 0); clear; gsta = 1; want(8'h08, 0);
        clear; gu = 1; want(8'h10, 0);   clear; gd = 1; want(8'h20, 0);
        clear; gl = 1; want(8'h40, 0);   clear; gr = 1; want(8'h80, 0);
        clear; k1 = 8'h1b; k2 = 8'h45; want(8'h00, 0);            // a pad's report is not keys
        typ = 1; clear; ga = 1; gu = 1; want(8'h00, 0);           // nor a keyboard's buttons
        typ = 0; k1 = 8'h1b; want(8'h00, 0);
        typ = 2; k1 = 8'h45; want(8'h00, 0);
        $display("pad: %0d cases, %0d wrong", n, bad);
        if (bad) $fatal;
        $finish;
    end
endmodule
