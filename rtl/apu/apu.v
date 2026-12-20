/*
 * mach65 -- the SNES's sound unit in gateware, as model/snes_apu.c has
 * it: the SPC700 (spc700.v), its registers at F0h-FFh (the timers, the
 * four ports, the DSP's address and data), our boot program at FFC0h
 * (tools/mkipl.py), the DSP (dsp.v), and its 64 KB of RAM in main
 * memory.
 *
 * Time: a cycle of the sound processor ends (`ce`) at the master clock
 * at which an accumulator, 5632 added every master clock, reaches
 * 118125: 1.024 MHz. Its read or write happens then.
 *
 * RAM: the processor's read or write and the DSP's (two at most a
 * cycle) go out in order through a queue of four: the DSP's for a
 * cycle the clock after it ends, then the processor's for the next
 * as soon as the core shows it. Main memory takes one when it can
 * (`mgrant`) and answers reads in order (`mrv`, the byte on `mq`). A
 * processor's read is held for its `ce`, some twenty clocks later.
 * `late` says something was not there in time (the bench counts them;
 * none should be).
 *
 * The main processor's side: `cwr` writes port `cwa` (2140h-2143h) in
 * the clock of the access; `cout` holds the four bytes it reads, as
 * they were before this clock (a write by the sound processor in the
 * same clock is seen in the next).
 *
 * Sources: SNESDEV (the S-SMP's registers, timers and ports; the boot
 * protocol), SST-SPC through spc700.v; the DSP: dsp.v.
 */
`default_nettype none
module apu #(
    parameter [24:0] BASE = 25'h0080000     // the RAM's place in main memory
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        mce,
    // the main processor's side
    input  wire        cwr,
    input  wire [1:0]  cwa,
    input  wire [7:0]  cwd,
    output wire [31:0] cout,
    // main memory: the queue's head on mreq..md, taken with `mgrant`;
    // a read's byte on `mq` with `mrv`, in order
    output wire        mreq,
    output wire        mwe,
    output wire [24:0] maddr,
    output wire [7:0]  md,
    input  wire        mgrant,
    input  wire        mrv,
    input  wire [7:0]  mq,
    output wire        late,
    // the sound, 32,000 samples a second
    output wire        snd_stb,
    output wire signed [15:0] snd_l,
    output wire signed [15:0] snd_r,
    // for the bench: each cycle, at its end
    output reg         dbg_cyc,
    output reg  [15:0] dbg_addr,
    output reg  [1:0]  dbg_kind,
    output reg  [7:0]  dbg_data
);
`include "spc_ipl.vh"

    // ---- the cycles ----
    localparam [16:0] STEP = 17'd5632, DIV = 17'd118125;
    reg  [16:0] acc;
    wire [17:0] acc_s = {1'b0, acc} + {1'b0, STEP};
    wire        ce = mce && (acc_s >= {1'b0, DIV});

    wire [1:0]  kind;
    wire [15:0] a;
    wire [7:0]  dout;
    wire        ready;
    reg  [7:0]  din;
    spc700 core (
        .clk(clk), .rst(rst), .ce(ce), .din(din),
        .kind(kind), .addr(a), .dout(dout), .ready(ready), .sync(),
        .pc(), .a(), .x(), .y(), .sp(), .psw());

    // ---- the registers ----
    integer i;
    reg  [7:0]  pin [0:3];          // from the main processor
    reg  [7:0]  pout [0:3];         // to it
    reg  [7:0]  control, dspaddr;
    reg  [7:0]  target [0:2], stage2 [0:2];
    reg  [3:0]  stage3 [0:2];
    reg  [6:0]  div01;
    reg  [3:0]  div2;
    assign cout = {pout[3], pout[2], pout[1], pout[0]};

    wire        io = (a[15:4] == 12'h00f);
    wire        ipl = (a[15:6] == 10'h3ff) && control[7];
    wire        ram = !io && !ipl;
    reg  [7:0]  io_q;
    always @* begin
        case (a[3:0])
        4'h2: io_q = dspaddr;
        4'h3: io_q = dsp_q;
        4'h4, 4'h5, 4'h6, 4'h7: io_q = pin[a[1:0]];
        4'hd: io_q = {4'd0, stage3[0]};
        4'he: io_q = {4'd0, stage3[1]};
        4'hf: io_q = {4'd0, stage3[2]};
        default: io_q = 8'd0;
        endcase
    end

    // ---- the DSP ----
    reg         ev;             // the clock after a cycle's end
    wire [7:0]  dsp_q;
    wire [1:0]  d_n;
    wire        d0_we, d1_we, d_late;
    wire [15:0] d0_a, d1_a;
    wire [7:0]  d0_d, d1_d;
    reg         d_rv;
    dsp dsp (
        .clk(clk), .rst(rst), .ce(ce), .ev(ev),
        .rwe(ce && kind == 2'd1 && io && a[3:0] == 4'h3 && !dspaddr[7]), .ra(dspaddr[6:0]), .rd(dout), .rq_reg(dsp_q),
        .rq_n(d_n), .rq0_we(d0_we), .rq1_we(d1_we), .rq0_a(d0_a), .rq1_a(d1_a), .rq0_d(d0_d), .rq1_d(d1_d),
        .rv(d_rv), .rvd(mq), .late(d_late),
        .snd_stb(snd_stb), .snd_l(snd_l), .snd_r(snd_r));

    // ---- RAM in main memory: the queue ----
    reg         issued, got, q_late;
    reg  [7:0]  rq;
    wire        rdram = ram || (io && (a[3:0] == 4'h8 || a[3:0] == 4'h9));     // F8h, F9h: RAM
    wire        want = ready && !issued && (kind == 2'd1 || (kind == 2'd0 && rdram));
    reg         f_we [0:3], f_dsp [0:3];
    reg  [15:0] f_a [0:3];
    reg  [7:0]  f_d [0:3];
    reg  [1:0]  f_head, f_tail;
    reg  [2:0]  f_n;
    reg         t_dsp [0:3];    // the reads gone out, in order: the DSP's?
    reg  [1:0]  t_head, t_tail;
    assign mreq = f_n != 3'd0;
    assign mwe = f_we[f_head];
    assign maddr = BASE + {9'd0, f_a[f_head]};
    assign md = f_d[f_head];
    assign late = q_late || d_late;
    wire [2:0]  pushes = {1'b0, d_n} + {2'd0, want};
    always @* d_rv = mrv && t_dsp[t_head];

    always @* begin
        if (kind == 2'd0 && io && (a[3:0] == 4'h8 || a[3:0] == 4'h9)) din = rq;   // F8h, F9h: RAM
        else if (io) din = io_q;
        else if (ipl) din = spc_ipl(a[5:0]);
        else din = rq;
    end

    reg [2:0] rdc;              // the counter read this cycle (3: none)
    always @* begin
        rdc = 3'd3;
        if (kind == 2'd0 && io && a[3:0] >= 4'hd) rdc = {1'b0, a[1:0]} - 3'd1;
    end
    wire [6:0] div01_n = div01 + 7'd1;
    wire [3:0] div2_n = div2 + 4'd1;

    always @(posedge clk) begin
        dbg_cyc <= 1'b0;
        ev <= ce;
        // the queue: the DSP's first, then the processor's
        if (d_n != 2'd0) begin f_we[f_tail] <= d0_we; f_a[f_tail] <= d0_a; f_d[f_tail] <= d0_d; f_dsp[f_tail] <= 1'b1; end
        if (d_n == 2'd2) begin f_we[f_tail + 2'd1] <= d1_we; f_a[f_tail + 2'd1] <= d1_a; f_d[f_tail + 2'd1] <= d1_d; f_dsp[f_tail + 2'd1] <= 1'b1; end
        if (want) begin
            f_we[f_tail + d_n] <= (kind == 2'd1); f_a[f_tail + d_n] <= a; f_d[f_tail + d_n] <= dout; f_dsp[f_tail + d_n] <= 1'b0;
            issued <= 1'b1; got <= 1'b0;
        end
        f_tail <= f_tail + pushes[1:0];
        f_n <= f_n + pushes - {2'd0, mgrant};
        if (f_n + pushes - {2'd0, mgrant} > 3'd4) q_late <= 1'b1;
        if (mgrant) begin
            f_head <= f_head + 2'd1;
            if (!f_we[f_head]) begin t_dsp[t_tail] <= f_dsp[f_head]; t_tail <= t_tail + 2'd1; end
        end
        if (mrv) begin
            t_head <= t_head + 2'd1;
            if (!t_dsp[t_head]) begin rq <= mq; got <= 1'b1; end
        end
        if (rst) begin
            acc <= 17'd0; issued <= 1'b0; got <= 1'b0; q_late <= 1'b0; ev <= 1'b0;
            f_head <= 2'd0; f_tail <= 2'd0; f_n <= 3'd0; t_head <= 2'd0; t_tail <= 2'd0;
            control <= 8'h80; dspaddr <= 8'd0; div01 <= 7'd0; div2 <= 4'd0;
            for (i = 0; i < 4; i = i + 1) begin pin[i] <= 8'd0; pout[i] <= 8'd0; end
            for (i = 0; i < 3; i = i + 1) begin target[i] <= 8'd0; stage2[i] <= 8'd0; stage3[i] <= 4'd0; end
        end else begin
            if (mce) acc <= ce ? acc_s[16:0] - DIV : acc_s[16:0];
            if (ce) begin
                issued <= 1'b0;
                if (kind == 2'd0 && rdram && !got) q_late <= 1'b1;
                dbg_cyc <= 1'b1; dbg_kind <= kind; dbg_addr <= (kind == 2'd2) ? 16'd0 : a;
                dbg_data <= (kind == 2'd0) ? din : (kind == 2'd1) ? dout : 8'd0;
                // the registers' writes
                if (kind == 2'd1 && io) case (a[3:0])
                    4'h1: begin
                        if (dout[4]) begin pin[0] <= 8'd0; pin[1] <= 8'd0; end
                        if (dout[5]) begin pin[2] <= 8'd0; pin[3] <= 8'd0; end
                        control <= dout;
                    end
                    4'h2: dspaddr <= dout;
                    4'h4, 4'h5, 4'h6, 4'h7: pout[a[1:0]] <= dout;
                    4'ha: target[0] <= dout;
                    4'hb: target[1] <= dout;
                    4'hc: target[2] <= dout;
                    default: ;
                endcase
                // the timers, after the access: with the control as this
                // cycle's write left it (switched on: both counts from 0)
                div01 <= div01_n; div2 <= div2_n;
                for (i = 0; i < 3; i = i + 1) begin : tm
                    reg wctl, on, start, step, hit;
                    reg [7:0] s2, tg;
                    reg [3:0] s3;
                    wctl = kind == 2'd1 && io && a[3:0] == 4'h1;
                    on = wctl ? dout[i] : control[i];
                    start = wctl && dout[i] && !control[i];
                    step = (i < 2) ? (div01_n == 7'd0) : (div2_n == 4'd0);
                    s2 = (start ? 8'd0 : stage2[i]) + 8'd1;
                    s3 = (start || rdc == i) ? 4'd0 : stage3[i];
                    tg = (kind == 2'd1 && io && a[3:0] == 4'ha + i[3:0]) ? dout : target[i];
                    hit = step && on && (s2 == tg);
                    if (step && on) stage2[i] <= hit ? 8'd0 : s2;
                    else if (start) stage2[i] <= 8'd0;
                    stage3[i] <= s3 + {3'd0, hit};
                end
            end
            // the main processor's write: after the sound processor's clearing in the same clock
            if (cwr) pin[cwa] <= cwd;
        end
    end
endmodule
`default_nettype wire
