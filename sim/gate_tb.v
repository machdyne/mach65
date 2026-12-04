// mach65 -- the test bitstream's system as synthesised (the netlist Yosys
// makes for the ECP5, with Lattice's cells as Yosys models them), a
// few frames of it. Prints a line a frame: a checksum of the 640 x 480
// picture, the lines and the pixel clocks of the frame. `make
// check-gate` compares them with sim/sys_tb's, which are the model's.
// Sources: sim/sys_tb.cpp.
`timescale 1ns/1ps
module gate_tb;
    reg pclk = 0, locked = 0;
    wire [7:0] vr, vg, vb;
    wire vde, vhs, vvs, dot_tick, led;
    wire [1:0] tr, tg, tb, tc;
    nes_test dut (.pclk(pclk), .bclk(1'b0), .locked(locked),
                  .tmds_r(tr), .tmds_g(tg), .tmds_b(tb), .tmds_c(tc), .led(led),
                  .vr(vr), .vg(vg), .vb(vb), .vde(vde), .vhs(vhs), .vvs(vvs), .dot_tick(dot_tick));
    always #20 pclk = ~pclk;
    integer frames = 6, fr = -1, lines = 0;
    integer clk = 0, frame_at = 0;
    reg [31:0] h = 32'd2166136261;
    reg hs_p = 1, vs_p = 1;
    initial begin
        if (!$value$plusargs("frames=%d", frames)) frames = 6;
        repeat (8) @(posedge pclk);
        locked = 1;
    end
    always @(posedge pclk) begin
        clk = clk + 1;
        if (vde) begin h = h ^ {8'd0, vr, vg, vb}; h = h * 32'd16777619; end
        if (hs_p && !vhs) lines = lines + 1;
        if (vs_p && !vvs) begin
            if (fr >= 0) $display("frame %0d: picture %08x, %0d lines, %0d clocks", fr, h, lines, clk - frame_at);
            fr = fr + 1; frame_at = clk; lines = 0; h = 32'd2166136261;
            if (fr == frames) $finish;
        end
        hs_p = vhs; vs_p = vvs;
    end
endmodule
