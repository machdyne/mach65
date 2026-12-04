/*
 * mach65 2600 -- the RIOT (6532) without its RAM: the two ports and
 * the timer. a2600.v keeps the 128 bytes. `tick` once a processor
 * cycle, before its access; `acc` with the access, every cycle (the
 * PA7 edge is looked at after each); `sel` when the access is the
 * RIOT's I/O half. The model's riot_tick(), riot_read(), riot_write()
 * and pa7_check() (model/a2600.c) are this.
 *
 * Sources: A26-FACTS riot.md (3 the decode, 5 the ports, 6 the timer,
 * 7 the flag register, 8 the PA7 edge, 10 the switches).
 */
`default_nettype none
module a26_riot (
    input  wire        clk,
    input  wire        rst,
    input  wire        tick,
    input  wire        acc,
    input  wire        sel,
    input  wire        we,
    input  wire [4:0]  addr,
    input  wire [7:0]  wdata,
    output reg  [7:0]  rdata,
    input  wire [7:0]  sw_a,        // the joysticks' switches, 1 open (SWCHA's bits)
    input  wire [7:0]  pins_b       // port B's pins (SWCHB's bits)
);
    reg [7:0]  ora, ddra, orb, ddrb, count;
    reg [9:0]  pre;
    reg [3:0]  shift;
    reg        tflag, uflow_now, free, pa7_flag, pa7_pos, pa7_prev;

    wire [7:0] pa = (ora & ddra & sw_a) | (sw_a & ~ddra);

    always @(*) begin
        if (!addr[2])
            case (addr[1:0])
            2'd0: rdata = pa;
            2'd1: rdata = ddra;
            2'd2: rdata = (orb & ddrb) | (pins_b & ~ddrb);
            default: rdata = ddrb;
            endcase
        else if (addr[0]) rdata = {tflag, pa7_flag, 6'd0};
        else rdata = count;
    end

    // worked out in blocking temporaries, step after step as the model does, and set the ordinary way:
    // the processor reads these in the very clock edge a read changes them
    reg [7:0]  n_ora, n_ddra, n_orb, n_ddrb, n_count, pa_n;
    reg [9:0]  n_pre;
    reg [3:0]  n_shift;
    reg        n_tflag, n_uflow, n_free, n_pa7f, n_pa7pos, n_pa7prev;
    always @(posedge clk) begin
        if (rst) begin
            ora <= 8'd0; ddra <= 8'd0; orb <= 8'd0; ddrb <= 8'd0; count <= 8'd0; pre <= 10'd1023; shift <= 4'd10;
            tflag <= 1'b0; uflow_now <= 1'b0; free <= 1'b0; pa7_flag <= 1'b0; pa7_pos <= 1'b0; pa7_prev <= 1'b1;
        end else begin
            n_ora = ora; n_ddra = ddra; n_orb = orb; n_ddrb = ddrb; n_count = count; n_pre = pre; n_shift = shift;
            n_tflag = tflag; n_uflow = uflow_now; n_free = free; n_pa7f = pa7_flag; n_pa7pos = pa7_pos; n_pa7prev = pa7_prev;
            if (tick) begin
                n_uflow = 1'b0;
                if (n_free || n_pre == 10'd0) begin
                    if (!n_free) n_pre = (10'd1 << n_shift) - 10'd1;
                    if (n_count == 8'd0 && !n_free) begin n_free = 1'b1; n_tflag = 1'b1; n_uflow = 1'b1; end
                    n_count = n_count - 8'd1;
                end else n_pre = n_pre - 10'd1;
            end
            if (acc) begin
                if (sel) begin
                    if (we) begin
                        if (!addr[2])
                            case (addr[1:0])
                            2'd0: n_ora = wdata;
                            2'd1: n_ddra = wdata;
                            2'd2: n_orb = wdata;
                            default: n_ddrb = wdata;
                            endcase
                        else if (!addr[4]) n_pa7pos = addr[0];
                        else begin
                            n_count = wdata; n_pre = 10'd0; n_tflag = 1'b0; n_free = 1'b0;
                            case (addr[1:0])
                            2'd0: n_shift = 4'd0;
                            2'd1: n_shift = 4'd3;
                            2'd2: n_shift = 4'd6;
                            default: n_shift = 4'd10;
                            endcase
                        end
                    end else if (addr[2]) begin
                        if (addr[0]) n_pa7f = 1'b0;
                        else if (!n_uflow) begin
                            n_tflag = 1'b0;
                            if (n_free) begin n_free = 1'b0; n_pre = (10'd1 << n_shift) - 10'd1; end
                        end
                    end
                end
                pa_n = (n_ora & n_ddra & sw_a) | (sw_a & ~n_ddra);
                if (pa_n[7] != n_pa7prev && pa_n[7] == n_pa7pos) n_pa7f = 1'b1;
                n_pa7prev = pa_n[7];
            end
            ora <= n_ora; ddra <= n_ddra; orb <= n_orb; ddrb <= n_ddrb; count <= n_count; pre <= n_pre; shift <= n_shift;
            tflag <= n_tflag; uflow_now <= n_uflow; free <= n_free; pa7_flag <= n_pa7f; pa7_pos <= n_pa7pos; pa7_prev <= n_pa7prev;
        end
    end
endmodule
`default_nettype wire
