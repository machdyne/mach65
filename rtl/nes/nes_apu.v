/*
 * mach65 NES -- the sound unit: two pulse channels, triangle, noise,
 * the sample channel (DMC), the frame counter with its interrupt, and
 * the mixer.
 *
 * One `ce` is one processor cycle. The model's nes_apu_tick()
 * (model/nes_apu.c) is the same thing in C, statement for statement:
 * everything is worked out from the state before the cycle, and what
 * the processor writes in the cycle wins over what the cycle itself
 * would have set.
 *
 * The sample channel asks for a byte with `dmc_req` at `dmc_addr`;
 * the machine stops the processor, fetches it, and gives it with
 * `dmc_ack` in the cycle of the fetch.
 *
 * Sources: NESDEV-APU.
 */
`default_nettype none
module nes_apu #(
    parameter PTAB = "rtl/nes/nes_apu_p.hex",
    parameter TTAB = "rtl/nes/nes_apu_t.hex"
) (
    input  wire        clk,
    input  wire        ce,
    input  wire        rst,         // power-on
    input  wire        soft_rst,    // the reset button
    input  wire        wr,          // the processor writes `din` to 4000h + `areg`
    input  wire [4:0]  areg,
    input  wire [7:0]  din,
    input  wire        rd15,        // it reads 4015h
    input  wire        bus5,        // bit 5 of the data bus (4015h does not drive it)
    output wire [7:0]  rdval,       // what a read of 4015h gives in this cycle
    output wire        irq,         // the flags as they stood before this cycle
    output reg         dmc_req,
    output wire [15:0] dmc_addr,
    input  wire        dmc_ack,
    input  wire [7:0]  dmc_data,
    output reg  [15:0] out          // the mixed sample
);
    // ---- tables ----
    function [7:0] len_tab;
        input [4:0] i;
        case (i)
        5'd0: len_tab = 8'd10;   5'd1: len_tab = 8'd254;  5'd2: len_tab = 8'd20;   5'd3: len_tab = 8'd2;
        5'd4: len_tab = 8'd40;   5'd5: len_tab = 8'd4;    5'd6: len_tab = 8'd80;   5'd7: len_tab = 8'd6;
        5'd8: len_tab = 8'd160;  5'd9: len_tab = 8'd8;    5'd10: len_tab = 8'd60;  5'd11: len_tab = 8'd10;
        5'd12: len_tab = 8'd14;  5'd13: len_tab = 8'd12;  5'd14: len_tab = 8'd26;  5'd15: len_tab = 8'd14;
        5'd16: len_tab = 8'd12;  5'd17: len_tab = 8'd16;  5'd18: len_tab = 8'd24;  5'd19: len_tab = 8'd18;
        5'd20: len_tab = 8'd48;  5'd21: len_tab = 8'd20;  5'd22: len_tab = 8'd96;  5'd23: len_tab = 8'd22;
        5'd24: len_tab = 8'd192; 5'd25: len_tab = 8'd24;  5'd26: len_tab = 8'd72;  5'd27: len_tab = 8'd26;
        5'd28: len_tab = 8'd16;  5'd29: len_tab = 8'd28;  5'd30: len_tab = 8'd32;  default: len_tab = 8'd30;
        endcase
    endfunction
    function [11:0] noise_tab;
        input [3:0] i;
        case (i)
        4'd0: noise_tab = 12'd4;     4'd1: noise_tab = 12'd8;     4'd2: noise_tab = 12'd16;    4'd3: noise_tab = 12'd32;
        4'd4: noise_tab = 12'd64;    4'd5: noise_tab = 12'd96;    4'd6: noise_tab = 12'd128;   4'd7: noise_tab = 12'd160;
        4'd8: noise_tab = 12'd202;   4'd9: noise_tab = 12'd254;   4'd10: noise_tab = 12'd380;  4'd11: noise_tab = 12'd508;
        4'd12: noise_tab = 12'd762;  4'd13: noise_tab = 12'd1016; 4'd14: noise_tab = 12'd2034; default: noise_tab = 12'd4068;
        endcase
    endfunction
    function [8:0] dmc_tab;
        input [3:0] i;
        case (i)
        4'd0: dmc_tab = 9'd428;  4'd1: dmc_tab = 9'd380;  4'd2: dmc_tab = 9'd340;  4'd3: dmc_tab = 9'd320;
        4'd4: dmc_tab = 9'd286;  4'd5: dmc_tab = 9'd254;  4'd6: dmc_tab = 9'd226;  4'd7: dmc_tab = 9'd214;
        4'd8: dmc_tab = 9'd190;  4'd9: dmc_tab = 9'd160;  4'd10: dmc_tab = 9'd142; 4'd11: dmc_tab = 9'd128;
        4'd12: dmc_tab = 9'd106; 4'd13: dmc_tab = 9'd84;  4'd14: dmc_tab = 9'd72;  default: dmc_tab = 9'd54;
        endcase
    endfunction
    function duty_bit;                  // the output at step s of duty d
        input [1:0] d;
        input [2:0] s;
        reg [7:0] w;
        begin
            w = (d == 2'd0) ? 8'h02 : (d == 2'd1) ? 8'h06 : (d == 2'd2) ? 8'h1e : 8'hf9;
            duty_bit = w[s];
        end
    endfunction
    reg [15:0] ptab [0:31];
    reg [15:0] ttab [0:255];
    initial $readmemh(PTAB, ptab);
    initial $readmemh(TTAB, ttab);

    // ---- state ----
    // triangle
    reg        t_ctrl, t_reload;
    reg [6:0]  t_load, t_lin;
    reg [4:0]  t_seq;
    reg [7:0]  t_len;
    reg [10:0] t_period, t_timer;
    // noise
    reg        n_halt, n_cvol, n_mode, n_env_start;
    reg [3:0]  n_vol, n_per, n_env_div, n_env_decay;
    reg [7:0]  n_len;
    reg [11:0] n_timer;
    reg [14:0] n_lfsr;
    // the sample channel
    reg        d_irq_en, d_loop, d_full, d_silence, d_irq;
    reg [3:0]  d_rate;
    reg [6:0]  d_out;
    reg [7:0]  d_buf, d_sr;
    reg [3:0]  d_bits;
    reg [15:0] d_addr_load, d_addr;
    reg [11:0] d_len_load, d_left;
    reg [8:0]  d_timer;
    reg [1:0]  d_delay;
    // the rest
    reg [4:0]  en;
    reg        f_mode, f_inh, f_irq, f_newmode;
    reg [1:0]  f_delay;
    reg [15:0] fc;
    reg        half;

    assign irq = f_irq | d_irq;
    assign dmc_addr = d_addr;

    // ---- this cycle's clocks, from the frame counter ----
    reg q, h, irq_now;
    always @* begin
        q = 1'b0; h = 1'b0; irq_now = 1'b0;
        if (f_delay == 2'd1) begin
            if (f_newmode) begin q = 1'b1; h = 1'b1; end
        end else case (fc)
            16'd7456:  q = 1'b1;
            16'd14912: begin q = 1'b1; h = 1'b1; end
            16'd22370: q = 1'b1;
            16'd29827: if (!f_mode) irq_now = 1'b1;
            16'd29828: if (!f_mode) begin q = 1'b1; h = 1'b1; irq_now = 1'b1; end
            16'd29829: if (!f_mode) irq_now = 1'b1;
            16'd37280: begin q = 1'b1; h = 1'b1; end
            default: ;
        endcase
    end

    // ---- the two pulse channels ----
    wire [3:0] p1, p2;
    wire       p1_on, p2_on;
    nes_apu_pulse #(.FIRST(1)) pulse1 (
        .clk(clk), .ce(ce), .rst(rst), .q(q), .h(h),
        .wr(wr && areg[4:2] == 3'd0), .wreg(areg[1:0]), .din(din), .en(en[0]),
        .off((wr && areg == 5'h15 && !din[0]) || soft_rst), .on(p1_on), .sample(p1)
    );
    nes_apu_pulse #(.FIRST(0)) pulse2 (
        .clk(clk), .ce(ce), .rst(rst), .q(q), .h(h),
        .wr(wr && areg[4:2] == 3'd1), .wreg(areg[1:0]), .din(din), .en(en[1]),
        .off((wr && areg == 5'h15 && !din[1]) || soft_rst), .on(p2_on), .sample(p2)
    );

    // ---- what the processor reads at 4015h: the state before this
    // cycle. Reading clears the frame flag, unless it is set in this
    // very cycle. ----
    assign rdval = {d_irq, f_irq, bus5, d_left != 12'd0, n_len != 8'd0, t_len != 8'd0, p2_on, p1_on};

    // ---- the mixer ----
    wire [3:0] tv = t_seq[4] ? t_seq[3:0] : ~t_seq[3:0];
    wire [3:0] nv = (n_len != 8'd0 && !n_lfsr[0]) ? (n_cvol ? n_vol : n_env_decay) : 4'd0;
    wire [4:0] pidx = {1'b0, p1} + {1'b0, p2};
    wire [7:0] tidx = {2'b00, tv, 1'b0} + {4'd0, tv} + {3'd0, nv, 1'b0} + {1'b0, d_out};

    // values that change within a cycle, in the model's order
    reg        d_full_n;
    reg [11:0] d_left_n;
    reg [1:0]  d_delay_n;
    reg [15:0] d_addr_n;

    always @(posedge clk) begin
        if (rst) begin
            t_ctrl <= 1'b0; t_reload <= 1'b0; t_load <= 7'd0; t_lin <= 7'd0; t_seq <= 5'd0; t_len <= 8'd0;
            t_period <= 11'd0; t_timer <= 11'd0;
            n_halt <= 1'b0; n_cvol <= 1'b0; n_mode <= 1'b0; n_env_start <= 1'b0;
            n_vol <= 4'd0; n_per <= 4'd0; n_env_div <= 4'd0; n_env_decay <= 4'd0; n_len <= 8'd0;
            n_timer <= 12'd0; n_lfsr <= 15'd1;
            d_irq_en <= 1'b0; d_loop <= 1'b0; d_full <= 1'b0; d_silence <= 1'b1; d_irq <= 1'b0;
            d_rate <= 4'd0; d_out <= 7'd0; d_buf <= 8'd0; d_sr <= 8'd0; d_bits <= 4'd8;
            d_addr_load <= 16'd0; d_addr <= 16'd0; d_len_load <= 12'd0; d_left <= 12'd0; d_timer <= 9'd0;
            d_delay <= 2'd0; dmc_req <= 1'b0;
            en <= 5'd0; f_mode <= 1'b0; f_inh <= 1'b0; f_irq <= 1'b0; f_newmode <= 1'b0; f_delay <= 2'd1;
            fc <= 16'd0; half <= 1'b0; out <= 16'd0;
        end else if (ce) begin
            d_full_n = d_full; d_left_n = d_left; d_delay_n = d_delay; d_addr_n = d_addr;
            half <= ~half;

            // ---- the frame counter ----
            fc <= fc + 16'd1;
            if (f_delay != 2'd0) begin
                f_delay <= f_delay - 2'd1;
                if (f_delay == 2'd1) begin fc <= 16'd0; f_mode <= f_newmode; end    // the write to 4017h takes effect
            end
            if (f_delay != 2'd1) begin
                if (fc == 16'd29829 && !f_mode) fc <= 16'd0;
                if (fc == 16'd37281) fc <= 16'd0;
            end
            if (irq_now && !f_inh) f_irq <= 1'b1;

            // ---- the triangle ----
            if (t_timer == 11'd0) begin
                t_timer <= t_period;
                if (t_len != 8'd0 && t_lin != 7'd0) t_seq <= t_seq + 5'd1;
            end else t_timer <= t_timer - 11'd1;
            if (q) begin
                if (t_reload) t_lin <= t_load; else if (t_lin != 7'd0) t_lin <= t_lin - 7'd1;
                if (!t_ctrl) t_reload <= 1'b0;
            end
            if (h && !t_ctrl && t_len != 8'd0) t_len <= t_len - 8'd1;
            // ---- the noise ----
            if (n_timer == 12'd0) begin
                n_timer <= noise_tab(n_per) - 12'd1;
                n_lfsr <= {n_lfsr[0] ^ (n_mode ? n_lfsr[6] : n_lfsr[1]), n_lfsr[14:1]};
            end else n_timer <= n_timer - 12'd1;
            if (q) begin
                if (n_env_start) begin n_env_start <= 1'b0; n_env_decay <= 4'd15; n_env_div <= n_vol; end
                else if (n_env_div == 4'd0) begin
                    n_env_div <= n_vol;
                    if (n_env_decay != 4'd0) n_env_decay <= n_env_decay - 4'd1;
                    else if (n_halt) n_env_decay <= 4'd15;
                end else n_env_div <= n_env_div - 4'd1;
            end
            if (h && !n_halt && n_len != 8'd0) n_len <= n_len - 8'd1;
            // ---- the sample channel ----
            if (d_timer == 9'd0) begin
                d_timer <= dmc_tab(d_rate) - 9'd1;
                if (!d_silence) begin
                    if (d_sr[0]) begin if (d_out <= 7'd125) d_out <= d_out + 7'd2; end
                    else begin if (d_out >= 7'd2) d_out <= d_out - 7'd2; end
                end
                d_sr <= {1'b0, d_sr[7:1]};
                if (d_bits == 4'd1) begin
                    d_bits <= 4'd8;
                    if (d_full) begin d_silence <= 1'b0; d_sr <= d_buf; d_full_n = 1'b0; end
                    else d_silence <= 1'b1;
                end else d_bits <= d_bits - 4'd1;
            end else d_timer <= d_timer - 9'd1;

            if (rd15 && !(irq_now && !f_inh)) f_irq <= 1'b0;

            // ---- what the processor writes ----
            if (wr) case (areg)
            5'h08: begin t_ctrl <= din[7]; t_load <= din[6:0]; end
            5'h0a: t_period[7:0] <= din;
            5'h0b: begin
                t_period[10:8] <= din[2:0];
                if (en[2] && !(h && t_len != 8'd0)) t_len <= len_tab(din[7:3]);
                t_reload <= 1'b1;
            end
            5'h0c: begin n_halt <= din[5]; n_cvol <= din[4]; n_vol <= din[3:0]; end
            5'h0e: begin n_mode <= din[7]; n_per <= din[3:0]; end
            5'h0f: begin
                if (en[3] && !(h && n_len != 8'd0)) n_len <= len_tab(din[7:3]);
                n_env_start <= 1'b1;
            end
            5'h10: begin d_irq_en <= din[7]; d_loop <= din[6]; d_rate <= din[3:0]; if (!din[7]) d_irq <= 1'b0; end
            5'h11: d_out <= din[6:0];
            5'h12: d_addr_load <= {2'b11, din, 6'd0};
            5'h13: d_len_load <= {din, 4'b0001};
            5'h15: begin
                en <= din[4:0];
                if (!din[2]) t_len <= 8'd0;
                if (!din[3]) n_len <= 8'd0;
                if (!din[4]) d_left_n = 12'd0;
                else if (d_left == 12'd0) begin
                    d_addr_n = d_addr_load; d_left_n = d_len_load;
                    // the first fetch waits for the right half of the cycle pair
                    d_delay_n = half ? 2'd2 : 2'd3;
                end
                d_irq <= 1'b0;
            end
            5'h17: begin
                f_inh <= din[6]; f_newmode <= din[7];
                if (din[6]) f_irq <= 1'b0;
                f_delay <= half ? 2'd2 : 2'd3;
            end
            default: ;
            endcase

            // the sample channel's buffer is empty and there is more: fetch
            if (d_delay != 2'd0 && !(wr && areg == 5'h15)) d_delay_n = d_delay - 2'd1;
            dmc_req <= !d_full_n && d_left_n != 12'd0 && d_delay_n == 2'd0;

            // the byte it asked for (the machine's fetch falls in this cycle)
            if (dmc_ack) begin
                d_buf <= dmc_data; d_full_n = 1'b1; dmc_req <= 1'b0;
                d_addr_n = (d_addr_n == 16'hffff) ? 16'h8000 : d_addr_n + 16'd1;
                if (d_left_n != 12'd0) d_left_n = d_left_n - 12'd1;
                if (d_left_n == 12'd0) begin
                    if (d_loop) begin d_addr_n = d_addr_load; d_left_n = d_len_load; end
                    else if (d_irq_en) d_irq <= 1'b1;
                end
            end
            d_full <= d_full_n; d_left <= d_left_n; d_delay <= d_delay_n; d_addr <= d_addr_n;

            out <= ptab[pidx] + ttab[tidx];
        end
        if (soft_rst && !rst) begin
            // the reset button: the channels are switched off, and it is
            // as if the frame counter had been written with what it holds
            en <= 5'd0; t_len <= 8'd0; n_len <= 8'd0; d_left <= 12'd0;
            d_irq <= 1'b0; f_irq <= 1'b0;
            f_newmode <= f_mode; f_delay <= 2'd1;
        end
    end
endmodule

/*
 * One pulse channel: an 11-bit period, a duty, a length counter, an
 * envelope, a sweep. FIRST = 1 for the first of the two, whose sweep
 * subtracts one more when it goes down.
 */
module nes_apu_pulse #(
    parameter FIRST = 0
) (
    input  wire       clk,
    input  wire       ce,
    input  wire       rst,
    input  wire       q,            // this cycle clocks the envelope
    input  wire       h,            // ... the length counter and the sweep
    input  wire       wr,           // the processor writes `din` to register `wreg` of the four
    input  wire [1:0] wreg,
    input  wire [7:0] din,
    input  wire       en,           // 4015h's bit, as before this cycle
    input  wire       off,          // the length counter is cleared (4015h's bit written 0, or the reset button)
    output wire       on,           // the length counter has not run out
    output wire [3:0] sample
);
    reg [1:0]  duty;
    reg        halt, cvol, sw_en, sw_neg, sw_reload, env_start;
    reg [3:0]  vol, env_div, env_decay;
    reg [2:0]  sw_per, sw_sh, sw_div, seq;
    reg [10:0] period;
    reg [11:0] timer;
    reg [7:0]  len;

    function [7:0] len_tab;
        input [4:0] i;
        case (i)
        5'd0: len_tab = 8'd10;   5'd1: len_tab = 8'd254;  5'd2: len_tab = 8'd20;   5'd3: len_tab = 8'd2;
        5'd4: len_tab = 8'd40;   5'd5: len_tab = 8'd4;    5'd6: len_tab = 8'd80;   5'd7: len_tab = 8'd6;
        5'd8: len_tab = 8'd160;  5'd9: len_tab = 8'd8;    5'd10: len_tab = 8'd60;  5'd11: len_tab = 8'd10;
        5'd12: len_tab = 8'd14;  5'd13: len_tab = 8'd12;  5'd14: len_tab = 8'd26;  5'd15: len_tab = 8'd14;
        5'd16: len_tab = 8'd12;  5'd17: len_tab = 8'd16;  5'd18: len_tab = 8'd24;  5'd19: len_tab = 8'd18;
        5'd20: len_tab = 8'd48;  5'd21: len_tab = 8'd20;  5'd22: len_tab = 8'd96;  5'd23: len_tab = 8'd22;
        5'd24: len_tab = 8'd192; 5'd25: len_tab = 8'd24;  5'd26: len_tab = 8'd72;  5'd27: len_tab = 8'd26;
        5'd28: len_tab = 8'd16;  5'd29: len_tab = 8'd28;  5'd30: len_tab = 8'd32;  default: len_tab = 8'd30;
        endcase
    endfunction

    // where the sweep would take the period; too low a period, or a
    // target beyond 11 bits going up, silences the channel
    wire [11:0] amt = {1'b0, period >> sw_sh};
    wire [11:0] target = sw_neg ? ({1'b0, period} - amt - (FIRST ? 12'd1 : 12'd0)) : ({1'b0, period} + amt);
    wire        mute = (period < 11'd8) || (!sw_neg && target[11]);
    wire [7:0]  wave = (duty == 2'd0) ? 8'h02 : (duty == 2'd1) ? 8'h06 : (duty == 2'd2) ? 8'h1e : 8'hf9;

    assign on = (len != 8'd0);
    assign sample = (on && !mute && wave[seq]) ? (cvol ? vol : env_decay) : 4'd0;

    always @(posedge clk) begin
        if (rst) begin
            duty <= 2'd0; halt <= 1'b0; cvol <= 1'b0; vol <= 4'd0;
            sw_en <= 1'b0; sw_per <= 3'd0; sw_neg <= 1'b0; sw_sh <= 3'd0; sw_reload <= 1'b0; sw_div <= 3'd0;
            period <= 11'd0; timer <= 12'd0; seq <= 3'd0; len <= 8'd0;
            env_start <= 1'b0; env_div <= 4'd0; env_decay <= 4'd0;
        end else if (ce) begin
            if (timer == 12'd0) begin timer <= {period, 1'b1}; seq <= seq + 3'd1; end
            else timer <= timer - 12'd1;
            if (q) begin
                if (env_start) begin env_start <= 1'b0; env_decay <= 4'd15; env_div <= vol; end
                else if (env_div == 4'd0) begin
                    env_div <= vol;
                    if (env_decay != 4'd0) env_decay <= env_decay - 4'd1;
                    else if (halt) env_decay <= 4'd15;
                end else env_div <= env_div - 4'd1;
            end
            if (h) begin
                if (!halt && len != 8'd0) len <= len - 8'd1;
                if (sw_div == 3'd0 && sw_en && sw_sh != 3'd0 && !mute) period <= target[10:0];
                if (sw_div == 3'd0 || sw_reload) begin sw_div <= sw_per; sw_reload <= 1'b0; end
                else sw_div <= sw_div - 3'd1;
            end
            if (wr) case (wreg)
            2'd0: begin duty <= din[7:6]; halt <= din[5]; cvol <= din[4]; vol <= din[3:0]; end
            2'd1: begin sw_en <= din[7]; sw_per <= din[6:4]; sw_neg <= din[3]; sw_sh <= din[2:0]; sw_reload <= 1'b1; end
            2'd2: period[7:0] <= din;       // (on top of what the sweep did in this cycle)
            default: begin
                period[10:8] <= din[2:0];
                // a new length in the cycle the counter is clocked counts only if it had run out
                if (en && !(h && len != 8'd0)) len <= len_tab(din[7:3]);
                seq <= 3'd0; env_start <= 1'b1;
            end
            endcase
            if (off && ce) len <= 8'd0;
        end
        if (off && !ce) len <= 8'd0;        // the reset button, whenever it comes
    end
endmodule
`default_nettype wire
