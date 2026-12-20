/*
 * mach65 -- the SNES's sound DSP in gateware, as model/snes_dsp.c has
 * it, to the bit and to its schedule (see there): eight BRR voices,
 * envelopes, pitch modulation, noise, echo with its filter, the mix.
 *
 * `ev` comes the clock after each cycle of the sound processor ends
 * (after its read or write, and after any write to the registers here);
 * everything the schedule puts at a cycle happens at that `ev`, and the
 * reads it asks for go out on `rq` (at most two, in order) and come
 * back on `rv` in that order. A voice's sample is worked out over the
 * clocks of the next cycle, from the registers as they were at that
 * `ev` (copied then), and committed at the next `ev`, or, if it is not
 * done by then, as soon as it is: before the sound processor's next
 * access (`ce`), so that no read or write of its sees the difference;
 * else `late`.
 *
 * The registers are here (the processor's side reads and writes them
 * through F2h/F3h in apu.v): the 128 bytes as an array, but ENVX, OUTX
 * and ENDX, which the DSP writes, kept apart. Arrays, not wide vectors
 * with computed part-selects: Yosys makes a barrel shifter of each of
 * those, and the DSP did not fit. Cleared at reset a register a clock
 * (and at power-on by `initial`).
 *
 * Sources: as model/snes_dsp.c; the interpolation table is ours
 * (tools/mkgauss.py).
 */
`default_nettype none
module dsp (
    input  wire        clk,
    input  wire        rst,
    input  wire        ce,              // the sound processor's access (ev is a clock later)
    input  wire        ev,
    // the processor's side: a register written (at its cycle's end), one read
    input  wire        rwe,
    input  wire [6:0]  ra,
    input  wire [7:0]  rd,
    output wire [7:0]  rq_reg,
    // RAM: up to two requests at a time (0 first), the reads' bytes back in order
    output reg  [1:0]  rq_n,
    output reg         rq0_we, rq1_we,
    output reg  [15:0] rq0_a, rq1_a,
    output reg  [7:0]  rq0_d, rq1_d,
    input  wire        rv,
    input  wire [7:0]  rvd,
    output reg         late,
    // the sound: a sample a 32 kHz
    output reg         snd_stb,
    output reg  signed [15:0] snd_l,
    output reg  signed [15:0] snd_r
);
`include "dsp_gauss.vh"

    // ---- the registers ----
    reg  [7:0]  regs [0:127];
    `define R(a) regs[a]
    reg  [7:0]  envx [0:7], outx [0:7];
    reg  [7:0]  endx;
    reg  [7:0]  clr_a;              // the clearing at reset: the next register, 128 done
    integer i, rk;
    initial begin
        for (rk = 0; rk < 128; rk = rk + 1) regs[rk] = (rk == 8'h6c) ? 8'he0 : 8'd0;
        for (rk = 0; rk < 8; rk = rk + 1) begin envx[rk] = 8'd0; outx[rk] = 8'd0; end
        endx = 8'd0; clr_a = 8'd128;
    end
    assign rq_reg = (ra[3:0] == 4'h8) ? envx[ra[6:4]] : (ra[3:0] == 4'h9) ? outx[ra[6:4]] :
                    (ra == 7'h7c) ? endx : regs[ra];

    // (20 bits in: every sum clamped here fits; narrower than 32 is
    // smaller logic, as Yosys does not narrow it itself)
    function signed [15:0] clamp16;
        input signed [19:0] v;
        begin clamp16 = (v > 20'sd32767) ? 16'sd32767 : (v < -20'sd32768) ? -16'sd32768 : v[15:0]; end
    endfunction
    function [11:0] period;
        input [4:0] k;
        begin
            case (k)
            5'd1: period = 2048; 5'd2: period = 1536; 5'd3: period = 1280; 5'd4: period = 1024;
            5'd5: period = 768;  5'd6: period = 640;  5'd7: period = 512;  5'd8: period = 384;
            5'd9: period = 320;  5'd10: period = 256; 5'd11: period = 192; 5'd12: period = 160;
            5'd13: period = 128; 5'd14: period = 96;  5'd15: period = 80;  5'd16: period = 64;
            5'd17: period = 48;  5'd18: period = 40;  5'd19: period = 32;  5'd20: period = 24;
            5'd21: period = 20;  5'd22: period = 16;  5'd23: period = 12;  5'd24: period = 10;
            5'd25: period = 8;   5'd26: period = 6;   5'd27: period = 5;   5'd28: period = 4;
            5'd29: period = 3;   5'd30: period = 2;   5'd31: period = 1;   default: period = 0;
            endcase
        end
    endfunction

    // ---- the rates: does gcount divide by each period? Every period is
    // 2^a, 3 x 2^a or 5 x 2^a, and divides 30720, where gcount wraps: so
    // its low a bits zero, and gcount mod 3 or mod 5 (counted) zero ----
    reg  [14:0] gcount;
    reg  [1:0]  g3;                 // gcount mod 3
    reg  [2:0]  g5;                 // gcount mod 5
    wire [15:0] gnext = {1'b0, gcount} + 16'd1;     // (30720 divides by all: as good as 0)
    wire [1:0]  g3n = (g3 == 2'd2) ? 2'd0 : g3 + 2'd1;
    wire [2:0]  g5n = (g5 == 3'd4) ? 3'd0 : g5 + 3'd1;
    reg  [31:0] fire;               // fire[k]: rate k fires this sample
    reg  [31:0] wrap;               // wrap[k]: rate k fires at the next count
    always @* begin : rates
        reg [11:0] p, lowbit;
        fire[0] = 1'b0; wrap[0] = 1'b0;
        for (i = 1; i < 32; i = i + 1) begin
            p = period(i[4:0]);
            lowbit = p & (~p + 12'd1);
            fire[i] = ((gcount & {4'd0, lowbit[10:0] - 11'd1}) == 15'd0)
                      && ((p / lowbit == 12'd3) ? g3 == 2'd0 : (p / lowbit == 12'd5) ? g5 == 3'd0 : 1'b1);
            wrap[i] = ((gnext & {5'd0, lowbit[10:0] - 11'd1}) == 16'd0)
                      && ((p / lowbit == 12'd3) ? g3n == 2'd0 : (p / lowbit == 12'd5) ? g5n == 3'd0 : 1'b1);
        end
    end

    // ---- the voices ----
    reg  [15:0] v_addr [0:7];
    reg  [2:0]  v_grp [0:7];
    reg  [7:0]  v_hdr [0:7];
    reg  signed [14:0] vx0 [0:7], vx1 [0:7], vx2 [0:7], vx3 [0:7],    // eight samples a voice, oldest first
                       vx4 [0:7], vx5 [0:7], vx6 [0:7], vx7 [0:7];
    reg  [15:0] v_ctr [0:7];
    reg  [10:0] v_env [0:7];
    reg  [1:0]  v_mode [0:7];
    reg  [7:0]  v_on;
    reg  signed [14:0] v_out [0:7];
    reg  [1:0]  v_go [0:7];
    reg  [7:0]  t_d0, t_d1, t_h, t_b0, t_b1;    // the bytes read for the voice in hand
    reg  [7:0]  kon_pend, kon;
    reg  [14:0] noise;
    reg  [15:0] epos;
    reg  signed [14:0] eh [0:15];   // the echo filter's history: 0-7 left, 8-15 right, oldest first
    reg  signed [15:0] sum_l, sum_r, esum_l, esum_r, fir_l, fir_r, ewr_l, ewr_r;
    reg  [7:0]  el [0:3];
    reg  [3:0]  el_have;            // which of them have come
    reg  [4:0]  c;                  // the cycle in the sample

    // which byte the next read answers: 0-4 t_d0..t_b1, 5-8 el[0..3]
    reg  [3:0]  want0, want1;
    reg  [1:0]  nwant;

    // ---- a voice's sample: the copy and the work ----
    reg  [2:0]  w_v;                // the voice
    reg  [3:0]  w_st;
    reg  [2:0]  w_t;                // the interpolation's tap
    reg  [1:0]  w_k;                // the nibble being decoded
    reg         pend;               // a commit put off, of voice pend_v
    reg  [2:0]  pend_v;
    reg  signed [19:0] w_pt;        // the pitch, before it is held to 14 bits: from the copy, a clock on
    reg  signed [19:0] d_n, d_f;    // its two halves               // 0 idle, 1 wait for the byte, 2-5 decode, 6 interpolate, 7 env, 8 volumes, 9 done
    reg  [1:0]  w_go;
    reg  [15:0] w_addr, w_ctr;
    reg  [2:0]  w_grp;
    reg  [7:0]  w_hdr;
    reg  signed [14:0] w_x [0:7];
    reg  signed [14:0] w_nx [0:3];
    reg  [10:0] w_env;
    reg  [1:0]  w_mode;
    reg         w_on, w_endx_set, w_endx_clr;
    reg  signed [14:0] w_vout, w_smp;
    reg  signed [31:0] w_l, w_r;
    reg  signed [15:0] w_p1, w_p2;
    reg  [7:0]  s_voll, s_volr, s_a1, s_a2, s_gain;
    reg  [13:0] s_pitch;
    reg         s_non, s_pmon, s_koff, s_flg7;
    reg  signed [14:0] s_prev;
    reg  [14:0] s_noise;
    reg         w_have_b1;

    // decoding a nibble, in two halves summed the next clock: the nibble
    // with its shift, and the filter's terms from the last two samples
    function signed [19:0] brr_n;
        input [7:0] hdr;
        input [3:0] nib;
        reg signed [19:0] n;
        begin
            n = {{16{nib[3]}}, nib};
            brr_n = (hdr[7:4] <= 4'd12) ? ((n <<< hdr[7:4]) >>> 1) : (nib[3] ? -20'sd2048 : 20'sd0);
        end
    endfunction
    function signed [19:0] brr_f;
        input [7:0] hdr;
        input signed [15:0] p1i, p2i;
        reg signed [19:0] p1, p2;
        begin
            p1 = {{4{p1i[15]}}, p1i}; p2 = {{4{p2i[15]}}, p2i};
            case (hdr[3:2])
            2'd1: brr_f = p1 + ((-p1) >>> 4);
            2'd2: brr_f = 2 * p1 + ((-3 * p1) >>> 5) - p2 + (p2 >>> 4);
            2'd3: brr_f = 2 * p1 + ((-13 * p1) >>> 6) - p2 + ((3 * p2) >>> 4);
            default: brr_f = 20'sd0;
            endcase
        end
    endfunction

    // the envelope's step (the model's env_step), on the copy
    reg  [10:0] e_env;
    reg  [1:0]  e_mode;
    always @* begin : envstep
        reg [12:0] e;
        reg [4:0] rate;
        e = {2'b0, w_env}; e_mode = w_mode;
        if (w_mode == 2'd3) e = (w_env > 11'd8) ? w_env - 11'd8 : 13'd0;
        else if (s_a1[7]) begin
            if (w_mode == 2'd0) begin
                rate = {s_a1[3:0], 1'b1};
                if (fire[rate]) e = e + ((rate == 5'd31) ? 13'd1024 : 13'd32);
                if (e >= 13'h7ff) begin e = 13'h7ff; e_mode = 2'd1; end
            end else begin
                rate = (w_mode == 2'd1) ? {1'b1, s_a1[6:4], 1'b0} : s_a2[4:0];
                if (fire[rate] && e != 13'd0) e = e - ((e - 13'd1) >> 8) - 13'd1;
                if (w_mode == 2'd1 && e[10:8] <= s_a2[7:5]) e_mode = 2'd2;
            end
        end else if (!s_gain[7]) e = {s_gain[6:0], 4'd0};
        else if (fire[s_gain[4:0]]) begin
            case (s_gain[6:5])
            2'd0: e = (e >= 13'd32) ? e - 13'd32 : 13'd0;
            2'd1: if (e != 13'd0) e = e - ((e - 13'd1) >> 8) - 13'd1;
            2'd2: e = e + 13'd32;
            default: e = e + ((e < 13'h600) ? 13'd32 : 13'd8);
            endcase
            if (e > 13'h7ff) e = 13'h7ff;
        end
        e_env = e[10:0];
    end

    // the interpolation (the model's), on the copy
    // a tap a clock, one table (in block RAM: asked with w_t at 0-3,
    // its word there a clock later) and one multiplier for the four
    wire [3:0]  ii = {2'b0, w_ctr[13:12]} + {2'b0, w_t[1:0]};
    wire [7:0]  ff = w_ctr[11:4];
    wire [8:0]  gi = (w_t[1:0] == 2'd0) ? {1'b0, ~ff} : (w_t[1:0] == 2'd1) ? {1'b1, ~ff} : (w_t[1:0] == 2'd2) ? {1'b1, ff} : {1'b0, ff};
    reg  [10:0] gtab [0:511];
    integer gk;
    initial for (gk = 0; gk < 512; gk = gk + 1) gtab[gk] = dsp_gauss(gk[8:0]);
    reg  [10:0] gq;
    always @(posedge clk) gq <= gtab[gi];
    reg  signed [14:0] gx;
    wire signed [31:0] gtap = $signed({21'd0, gq}) * gx;
    reg  signed [31:0] gsum;
    wire signed [31:0] vmul = w_smp * $signed({21'd0, w_env});
    wire signed [31:0] lmul = w_vout * $signed(s_voll);
    wire signed [31:0] rmul = w_vout * $signed(s_volr);
    wire signed [31:0] pmul = $signed({18'd0, s_pitch}) * (s_prev >>> 5);
    always @(posedge clk) w_pt <= s_pmon ? $signed({6'd0, s_pitch}) + $signed(pmul >>> 10) : $signed({6'd0, s_pitch});

    // ---- the echo ----
    reg  [3:0]  e_st;               // 0 idle; 1 left, 2 right: wait, then 8 taps;
    reg         e_lr;
    reg  [3:0]  e_k;
    reg  signed [31:0] e_acc;
    reg  signed [19:0] e_fb;        // the feedback's product, shifted
    reg  [7:0]  s_fir [0:7];
    reg  [7:0]  s_efb;
    wire signed [31:0] tapmul = eh[{e_lr, e_k[2:0]}] * $signed(s_fir[e_k[2:0]]);
    wire signed [31:0] efbmul = $signed(e_acc[15:0]) * $signed(s_efb);
    wire [4:0]  nrate = regs[7'h6c][4:0];
    wire [15:0] ebase = {`R(7'h6d), 8'd0} + epos;

    // ---- the output ----
    // (the products at their own width first: inside clamp16's call they
    // would be worked out at its input's 20 bits)
    // (the volumes and FLG's mute copied at c = 27, as the model reads
    // them; the products registered; the sample out at c = 28)
    reg  [7:0]  o_mvl, o_mvr, o_evl, o_evr;
    reg         o_mute;
    reg  signed [31:0] o_ml, o_el, o_mr, o_er;
    always @(posedge clk) begin
        o_ml <= sum_l * $signed(o_mvl); o_el <= fir_l * $signed(o_evl);
        o_mr <= sum_r * $signed(o_mvr); o_er <= fir_r * $signed(o_evr);
    end
    wire signed [31:0] o_l = clamp16((o_ml >>> 7) + (o_el >>> 7));
    wire signed [31:0] o_r = clamp16((o_mr >>> 7) + (o_er >>> 7));

    // the voice and its part of the three cycles (c / 3, c mod 3), counted
    // beside c (a divider here was the slowest path of the whole machine)
    reg  [2:0]  v;
    reg  [1:0]  ph;
    wire [15:0] dir = {`R(7'h5d), 8'd0} + {6'd0, `R({v, 4'h4}), 2'd0};
    wire [15:0] cur_addr = (v_go[v] >= 2'd2) ? {t_d1, t_d0} : v_addr[v];
    wire [2:0]  cur_grp = (v_go[v] >= 2'd2) ? 3'd0 : v_grp[v];
    wire        late_now = (nwant != 2'd0);

    // the voice's commit (the model's commit), for voice cv
    task commit;
        input [2:0] cv;
        begin
            v_addr[cv] <= w_addr; v_grp[cv] <= w_grp; v_hdr[cv] <= w_hdr;
            vx0[cv] <= w_x[0]; vx1[cv] <= w_x[1]; vx2[cv] <= w_x[2]; vx3[cv] <= w_x[3];
            vx4[cv] <= w_x[4]; vx5[cv] <= w_x[5]; vx6[cv] <= w_x[6]; vx7[cv] <= w_x[7];
            v_ctr[cv] <= w_ctr; v_env[cv] <= w_env; v_mode[cv] <= w_mode; v_on[cv] <= w_on;
            v_out[cv] <= w_vout; v_go[cv] <= 2'd0;
            envx[cv] <= {1'b0, w_env[10:4]};
            outx[cv] <= w_vout[14:7];
            if (w_endx_clr) endx[cv] <= 1'b0;
            if (w_endx_set) endx[cv] <= 1'b1;
            sum_l <= clamp16(sum_l + w_l);
            sum_r <= clamp16(sum_r + w_r);
            if (regs[7'h4d][cv]) begin esum_l <= clamp16(esum_l + w_l); esum_r <= clamp16(esum_r + w_r); end
        end
    endtask

`ifdef VERILATOR
    // for the bench: the fewest clocks to spare before a commit's last
    // moment (the access after the one it is due at)
    reg [7:0] since_ce, spare_min;
    reg [31:0] nsmp;
    initial begin spare_min = 8'hff; nsmp = 0; since_ce = 0; end
    always @(posedge clk) begin
        since_ce <= ce ? 8'd0 : since_ce + 8'd1;
        if (pend && w_st == 4'd9 && gap_ce - since_ce < spare_min) spare_min <= gap_ce - since_ce;
        if (snd_stb) begin
            nsmp <= nsmp + 1;
            if (nsmp % 32000 == 31999 && $test$plusargs("dspspare")) $display("dsp: a put-off commit had %0d clocks to spare at the least", spare_min);
        end
    end
    // the shortest time between two accesses seen
    reg [7:0] gap_ce;
    initial gap_ce = 8'hff;
    always @(posedge clk) if (ce && since_ce > 8'd3 && since_ce + 8'd1 < gap_ce) gap_ce <= since_ce + 8'd1;
`endif
    always @(posedge clk) begin
        rq_n <= 2'd0;
        snd_stb <= 1'b0;
        // ---- the reads coming back ----
        if (rv) begin
            case (want0)
            4'd0: t_d0 <= rvd; 4'd1: t_d1 <= rvd; 4'd2: t_h <= rvd; 4'd3: t_b0 <= rvd;
            4'd4: begin t_b1 <= rvd; w_have_b1 <= 1'b1; end
            4'd5: begin el[0] <= rvd; el_have[0] <= 1'b1; end
            4'd6: begin el[1] <= rvd; el_have[1] <= 1'b1; end
            4'd7: begin el[2] <= rvd; el_have[2] <= 1'b1; end
            default: begin el[3] <= rvd; el_have[3] <= 1'b1; end
            endcase
            want0 <= want1; want1 <= 4'd0;
            nwant <= nwant - 2'd1;
        end
        // ---- the processor's writes to the registers ----
        if (rwe) begin
            if (ra[3:0] == 4'h8) envx[ra[6:4]] <= rd;
            else if (ra[3:0] == 4'h9) outx[ra[6:4]] <= rd;
            else if (ra == 7'h7c) endx <= 8'd0;
            else regs[ra] <= rd;
            if (ra == 7'h4c) kon_pend <= kon_pend | rd;
        end

        // ---- a voice's work, step by step ----
        case (w_st)
        // the four nibbles, two clocks each: the nibble shifted and the
        // filter's terms; then their sum, held to 16 bits and wrapped to 15
        // (the third and fourth wait for the block's second byte)
        4'd2: if (!w_k[1] || w_have_b1) begin
                case (w_k)
                2'd0: d_n <= brr_n(t_h, t_b0[7:4]); 2'd1: d_n <= brr_n(t_h, t_b0[3:0]);
                2'd2: d_n <= brr_n(t_h, t_b1[7:4]); default: d_n <= brr_n(t_h, t_b1[3:0]);
                endcase
                d_f <= brr_f(t_h, w_p1, w_p2);
                w_st <= 4'd3;
            end
        4'd3: begin : dec
                reg signed [15:0] cl;
                reg signed [14:0] s;
                cl = clamp16(d_n + d_f);
                s = cl[14:0];
                w_nx[w_k] <= s;
                w_p2 <= w_p1; w_p1 <= {s[14], s};
                if (w_k == 2'd3) begin
                    for (i = 0; i < 4; i = i + 1) begin w_x[i] <= w_x[i + 4]; end
                    w_x[4] <= w_nx[0]; w_x[5] <= w_nx[1]; w_x[6] <= w_nx[2]; w_x[7] <= s;
                    w_hdr <= t_h;
                    w_grp <= w_grp + 3'd1;
                    if (w_go != 2'd2) w_ctr <= w_ctr - 16'h4000;
                    if (w_grp == 3'd3 && t_h[0]) w_endx_set <= 1'b1;
                    w_st <= 4'd6;
                end else begin
                    w_k <= w_k + 2'd1;
                    w_st <= 4'd2;
                end
            end
        4'd6: begin
                // the four taps
                gx <= w_x[ii[2:0]];
                if (w_t != 3'd0) gsum <= ((w_t == 3'd1) ? 32'sd0 : gsum) + (gtap >>> 11);
                w_t <= w_t + 3'd1;
                if (w_t == 3'd4) w_st <= 4'd7;
                // with the last tap: the voice's sample, if it plays
                if (w_t == 3'd4 && w_on) begin : smp
                    reg signed [31:0] gs;
                    gs = gsum + (gtap >>> 11);
                    if (s_non) w_smp <= s_noise;
                    else w_smp <= (gs > 16383) ? 15'sd16383 : (gs < -16384) ? -15'sd16384 : gs[14:0];
                    if (s_koff || s_flg7) w_mode <= 2'd3;
                    if (s_flg7) w_env <= 11'd0;
                end
            end
        4'd7: begin
                if (w_on) w_vout <= vmul >>> 11; else w_vout <= 15'sd0;
                w_st <= 4'd8;
            end
        4'd8: begin
                if (w_on) begin
                    w_l <= lmul >>> 6; w_r <= rmul >>> 6;
                    w_env <= e_env; w_mode <= e_mode;
                    if (e_mode == 2'd3 && e_env == 11'd0) w_on <= 1'b0;
                    // the pitch (worked out a clock after the copy), held to 0-3FFFh
                    w_ctr <= w_ctr + (w_pt[19] ? 16'd0 : (w_pt > 20'sh3fff) ? 16'h3fff : w_pt[15:0]);
                end else begin w_l <= 32'sd0; w_r <= 32'sd0; end
                w_st <= 4'd9;
            end
        default: ;
        endcase

        // ---- the echo's work ----
        case (e_st)
        4'd1: if (el_have[{e_lr, 1'b0}] && el_have[{e_lr, 1'b1}]) begin
                // the side's two bytes are in: push the sample, then eight taps
                for (i = 0; i < 7; i = i + 1) eh[{e_lr, i[2:0]}] <= eh[{e_lr, i[2:0]} + 1];
                eh[{e_lr, 3'd7}] <= $signed({el[{e_lr, 1'b1}], el[{e_lr, 1'b0}]}) >>> 1;
                e_k <= 4'd0; e_acc <= 32'sd0; e_st <= 4'd2;
            end
        4'd2: begin
                e_acc <= e_acc + (tapmul >>> 6);
                e_k <= e_k + 4'd1;
                if (e_k == 4'd7) e_st <= 4'd3;
            end
        4'd3: begin e_acc <= clamp16(e_acc); e_st <= 4'd4; end
        4'd4: begin e_fb <= efbmul >>> 7; e_st <= 4'd5; end
        4'd5: begin
                if (e_lr) begin fir_r <= e_acc[15:0]; ewr_r <= clamp16(esum_r + e_fb) & ~16'sd1; end
                else begin fir_l <= e_acc[15:0]; ewr_l <= clamp16(esum_l + e_fb) & ~16'sd1; end
                e_st <= 4'd0;
            end
        default: ;
        endcase

        // ---- the schedule, at the cycle's end ----
        // a commit put off: when the work is done
        if (pend && w_st == 4'd9) begin commit(pend_v); pend <= 1'b0; end
        if (ce && pend && w_st != 4'd9) late <= 1'b1;
        if (ev) begin
            // late: a read not yet back, or the echo's work not done
            if (nwant > {1'b0, rv}) late <= 1'b1;
            if ((c == 5'd26 || c == 5'd27) && e_st != 4'd0) late <= 1'b1;
            if (c < 5'd24 && ph == 2'd0) begin
                if (v != 3'd0) begin
                    if (w_st == 4'd9) commit(v - 3'd1);
                    else begin pend <= 1'b1; pend_v <= v - 3'd1; end
                end
                // decide
                v_go[v] <= 2'd0;
                if (kon[v]) begin
                    v_go[v] <= 2'd2;
                    rq_n <= 2'd2; rq0_we <= 1'b0; rq1_we <= 1'b0; rq0_a <= dir; rq1_a <= dir + 16'd1;
                    want0 <= 4'd0; want1 <= 4'd1; nwant <= 2'd2;
                end else if (v_on[v] && v_ctr[v] >= 16'h4000) begin
                    if (v_grp[v] == 3'd4) begin
                        if (v_hdr[v][0]) begin
                            if (v_hdr[v][1]) begin
                                v_go[v] <= 2'd3;
                                rq_n <= 2'd2; rq0_we <= 1'b0; rq1_we <= 1'b0; rq0_a <= dir + 16'd2; rq1_a <= dir + 16'd3;
                                want0 <= 4'd0; want1 <= 4'd1; nwant <= 2'd2;
                            end else begin v_on[v] <= 1'b0; v_env[v] <= 11'd0; v_mode[v] <= 2'd3; end
                        end else begin v_addr[v] <= v_addr[v] + 16'd9; v_grp[v] <= 3'd0; v_go[v] <= 2'd1; end
                    end else v_go[v] <= 2'd1;
                end
            end else if (c < 5'd24 && ph == 2'd1) begin
                if (v_go[v] >= 2'd2) begin v_addr[v] <= {t_d1, t_d0}; v_grp[v] <= 3'd0; end
                if (v_go[v] != 2'd0) begin
                    rq_n <= 2'd2; rq0_we <= 1'b0; rq1_we <= 1'b0;
                    rq0_a <= cur_addr; rq1_a <= cur_addr + 16'd1 + {12'd0, cur_grp, 1'b0};
                    want0 <= 4'd2; want1 <= 4'd3; nwant <= 2'd2;
                end
            end else if (c < 5'd24) begin
                // the second byte, and the copy for the voice's sample
                w_go <= v_go[v];
                w_have_b1 <= 1'b0;
                if (v_go[v] != 2'd0) begin
                    rq_n <= 2'd1; rq0_we <= 1'b0; rq0_a <= v_addr[v] + 16'd2 + {12'd0, v_grp[v], 1'b0};
                    want0 <= 4'd4; nwant <= 2'd1;
                end
                w_v <= v; w_addr <= v_addr[v]; w_grp <= v_grp[v]; w_hdr <= v_hdr[v];
                w_endx_set <= 1'b0; w_endx_clr <= 1'b0;
                if (v_go[v] == 2'd2) begin
                    // keyed on: from nothing
                    for (i = 0; i < 8; i = i + 1) w_x[i] <= 15'sd0;
                    w_ctr <= 16'd0; w_env <= 11'd0; w_mode <= 2'd0; w_on <= 1'b1; w_endx_clr <= 1'b1;
                    w_p1 <= 16'sd0; w_p2 <= 16'sd0;
                end else begin
                    w_x[0] <= vx0[v]; w_x[1] <= vx1[v]; w_x[2] <= vx2[v]; w_x[3] <= vx3[v];
                    w_x[4] <= vx4[v]; w_x[5] <= vx5[v]; w_x[6] <= vx6[v]; w_x[7] <= vx7[v];
                    w_ctr <= v_ctr[v]; w_env <= v_env[v]; w_mode <= v_mode[v]; w_on <= v_on[v];
                    w_p1 <= {vx7[v][14], vx7[v]}; w_p2 <= {vx6[v][14], vx6[v]};
                end
                w_t <= 3'd0; w_k <= 2'd0;
                s_voll <= `R({v, 4'h0}); s_volr <= `R({v, 4'h1});
                s_pitch <= {regs[{v, 4'h3}][5:0], `R({v, 4'h2})};
                s_a1 <= `R({v, 4'h5}); s_a2 <= `R({v, 4'h6}); s_gain <= `R({v, 4'h7});
                s_non <= regs[7'h3d][v]; s_pmon <= regs[7'h2d][v] && v != 3'd0; s_koff <= regs[7'h5c][v]; s_flg7 <= regs[7'h6c][7];
                s_prev <= (v != 3'd0) ? v_out[v - 3'd1] : 15'sd0;
                s_noise <= noise;
                w_st <= (v_go[v] != 2'd0) ? 4'd2 : 4'd6;
            end else case (c)
            5'd24: begin
                if (w_st == 4'd9) commit(3'd7);
                else begin pend <= 1'b1; pend_v <= 3'd7; end
                rq_n <= 2'd2; rq0_we <= 1'b0; rq1_we <= 1'b0; rq0_a <= ebase; rq1_a <= ebase + 16'd1;
                want0 <= 4'd5; want1 <= 4'd6; nwant <= 2'd2;
                el_have <= 4'd0;
            end
            5'd25: begin
                rq_n <= 2'd2; rq0_we <= 1'b0; rq1_we <= 1'b0; rq0_a <= ebase + 16'd2; rq1_a <= ebase + 16'd3;
                want0 <= 4'd7; want1 <= 4'd8; nwant <= 2'd2;
                for (i = 0; i < 8; i = i + 1) s_fir[i] <= `R({i[2:0], 4'hf});
                s_efb <= `R(7'h0d);
                e_lr <= 1'b0; e_st <= 4'd1;
            end
            5'd26: begin
                if (!regs[7'h6c][5]) begin
                    rq_n <= 2'd2; rq0_we <= 1'b1; rq1_we <= 1'b1; rq0_a <= ebase; rq1_a <= ebase + 16'd1;
                    rq0_d <= ewr_l[7:0]; rq1_d <= ewr_l[15:8];
                end
                for (i = 0; i < 8; i = i + 1) s_fir[i] <= `R({i[2:0], 4'hf});
                s_efb <= `R(7'h0d);
                e_lr <= 1'b1; e_st <= 4'd1;
            end
            5'd27: begin
                if (!regs[7'h6c][5]) begin
                    rq_n <= 2'd2; rq0_we <= 1'b1; rq1_we <= 1'b1; rq0_a <= ebase + 16'd2; rq1_a <= ebase + 16'd3;
                    rq0_d <= ewr_r[7:0]; rq1_d <= ewr_r[15:8];
                end
                o_mvl <= `R(7'h0c); o_mvr <= `R(7'h1c); o_evl <= `R(7'h2c); o_evr <= `R(7'h3c);
                o_mute <= regs[7'h6c][6];
            end
            5'd28: begin : c28
                reg [15:0] len;
                len = (regs[7'h7d][3:0] != 4'd0) ? {1'b0, regs[7'h7d][3:0], 11'd0} : 16'd4;
                epos <= (epos + 16'd4 >= len) ? 16'd0 : epos + 16'd4;
                sum_l <= 16'sd0; sum_r <= 16'sd0; esum_l <= 16'sd0; esum_r <= 16'sd0;
                snd_stb <= 1'b1;
                snd_l <= o_mute ? 16'sd0 : o_l[15:0];
                snd_r <= o_mute ? 16'sd0 : o_r[15:0];
            end
            5'd31: begin : c31
                reg [14:0] n;
                gcount <= (gcount == 15'd30719) ? 15'd0 : gcount + 15'd1;
                g3 <= (gcount == 15'd30719) ? 2'd0 : g3n;
                g5 <= (gcount == 15'd30719) ? 3'd0 : g5n;
                // the noise, with the rate as it fires for the new count
                n = noise;
                if (wrap[nrate])
                    n = {noise[0] ^ noise[1], noise[14:1]};
                noise <= n;
                kon <= kon_pend;          // (a write to KON this cycle is in it: it came a clock before)
                kon_pend <= 8'd0;
            end
            default: ;
            endcase
            c <= c + 5'd1;
            if (c == 5'd31) begin v <= 3'd0; ph <= 2'd0; end
            else if (ph == 2'd2) begin v <= v + 3'd1; ph <= 2'd0; end
            else ph <= ph + 2'd1;
        end

        if (rst) begin
            c <= 5'd0; v <= 3'd0; ph <= 2'd0; kon_pend <= 8'd0; kon <= 8'd0; noise <= 15'h4000; gcount <= 15'd0; epos <= 16'd0;
            v_on <= 8'd0; nwant <= 2'd0; w_st <= 4'd9; e_st <= 4'd0; late <= 1'b0; el_have <= 4'd0; pend <= 1'b0;
            w_l <= 32'sd0; w_r <= 32'sd0; w_vout <= 15'sd0; w_endx_set <= 1'b0; w_endx_clr <= 1'b0;
            sum_l <= 16'sd0; sum_r <= 16'sd0; esum_l <= 16'sd0; esum_r <= 16'sd0;
            fir_l <= 16'sd0; fir_r <= 16'sd0;
            g3 <= 2'd0; g5 <= 3'd0;
            for (i = 0; i < 8; i = i + 1) begin
                v_mode[i] <= 2'd3; v_env[i] <= 11'd0; v_go[i] <= 2'd0; v_grp[i] <= 3'd0; v_ctr[i] <= 16'd0;
                v_out[i] <= 15'sd0; v_addr[i] <= 16'd0; v_hdr[i] <= 8'd0;
            end
            for (i = 0; i < 8; i = i + 1) begin
                vx0[i] <= 15'sd0; vx1[i] <= 15'sd0; vx2[i] <= 15'sd0; vx3[i] <= 15'sd0;
                vx4[i] <= 15'sd0; vx5[i] <= 15'sd0; vx6[i] <= 15'sd0; vx7[i] <= 15'sd0;
                envx[i] <= 8'd0; outx[i] <= 8'd0;
            end
            endx <= 8'd0;
            for (i = 0; i < 16; i = i + 1) eh[i] <= 15'sd0;
            clr_a <= 8'd0;
        end
        // the registers cleared, one a clock from reset (FLG to E0h: muted, echo off)
        if (!clr_a[7]) begin
            regs[clr_a[6:0]] <= (clr_a[6:0] == 7'h6c) ? 8'he0 : 8'd0;
            clr_a <= clr_a + 8'd1;
        end
    end
endmodule
`default_nettype wire
