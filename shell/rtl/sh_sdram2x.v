/*
 * mach65 shell -- main memory on SDRAM for the SNES: a byte port with
 * a fixed answer time, on a clock twice the pixel clock.
 *
 * The SNES reads main memory in cycles of six master clocks (about
 * seven pixel clocks), and its address has settled only three pixel
 * clocks into the cycle: sh_sdram.v, at the pixel clock, cannot answer
 * in what is left. This controller runs the SDRAM at `clk2` (50.4 MHz,
 * 19.8 ns), twice the pixel clock and from the same PLL, its rising
 * edges on the pixel clock's; the SDRAM's own clock is `clk2`
 * inverted, as Zeitlos clocks these parts.
 *
 * The port is on the pixel clock: `req` for one clock with `we`,
 * `addr`, `d`. A read's byte is on `q` from the third pixel clock edge
 * after the one that set `req`, and stays until the next read; a write
 * is done by then too. Requests must be at least two pixel clocks
 * apart. A request that comes while the controller is busy (only
 * while the machine is held: its own refresh) waits, with what it
 * asked, and is done next.
 *
 *     pixel clock edge   e          e+1         e+2         e+3
 *     clk2 edge          e   e+.5   e+1   e+1.5 e+2   e+2.5
 *     pins               -   ACT    READ  -     PRE   (next ACT)
 *     the part's edges       e+.75  e+1.25 e+1.75     e+2.25 (CAS latency 2)
 *     the word taken                            (e+2) e+2.25 -> q at e+2.5
 *
 * The word is taken at the part's own edge two after READ (our clk2's
 * falling edge), as Zeitlos takes it on these boards: it has had a
 * whole clock to arrive and is held by the part's output hold time and
 * the pins' delays. CAPTURE_NEG 0 takes it half a clock earlier, at
 * clk2's rising edge. *
 * Every access opens its row and closes it: PRE three clocks after
 * ACT (tRAS), the next ACT a clock later (tRP; tRC four). CAS latency
 * 2, bursts of one, single writes.
 *
 * Refresh: the machine asks for each one, as a request with `rf` set
 * (no address, no data), and keeps it two pixel clocks from the next
 * request like any other: REF, and the next ACT four clocks later
 * (tRFC). The SNES asks for 9 a line, in its own memory refresh: one
 * every 7.1 us, for the 7.8 the parts want. While `self_ref` is high
 * (the machine held) the controller refreshes by itself every 7.6 us,
 * and a request that comes during one waits for it (a loader's writes
 * do not mind). The machine is held until `ready`.
 *
 * The part's numbers this relies on, at 19.84 ns: tRCD, tRP <= 1 clock,
 * tRAS <= 3, tRC, tRFC <= 4, tWR <= 1 (W9825G6KH-6: 18/18/42/60/60/
 * 15 ns, as remembered from its data sheet).
 *
 * NOT RUN ON A BOARD.
 * Sources: the SDRAM parts' data sheets (commands, the mode register,
 * the timing figures above); Zeitlos for how its boards clock the part.
 */
`default_nettype none
module sh_sdram2x #(
    parameter CAPTURE_NEG = 1,
    parameter POWERUP = 10080           // clk2 clocks before the first command: 200 us
) (
    input  wire        clk,             // the pixel clock
    input  wire        clk2,            // twice it, rising edges together
    input  wire        rst,             // on clk
    output reg         ready,           // on clk
    // the machine's port, on clk
    input  wire        req,
    input  wire        we,
    input  wire [24:0] addr,
    input  wire [7:0]  d,
    output reg  [7:0]  q,               // on clk2: read on clk from e+3
    input  wire        rf,              // with req: a refresh
    input  wire        self_ref,        // on clk
    // the part, on clk2
    output reg         sd_cke,
    output reg         sd_cs_n,
    output reg         sd_ras_n,
    output reg         sd_cas_n,
    output reg         sd_we_n,
    output reg  [1:0]  sd_ba,
    output reg  [12:0] sd_a,
    output reg  [1:0]  sd_dm,
    output reg  [15:0] sd_dq_o,
    output reg         sd_dq_oe,
    input  wire [15:0] sd_dq_i
);
    // ---- the pixel clock's side, as clk2 sees it ----
    // `req` is set at a pixel clock edge and seen by clk2 at the edge
    // half way through that clock (and again at the next, which is
    // ignored: the edge after a request is the one where it ends)
    reg        req_d;
    wire       start = req && !req_d;
    reg        rst2a, rst2;
    reg        pend, sr1, sr2;

    localparam [3:0] S_INIT = 4'd0, S_IDLE = 4'd1, S_RD1 = 4'd2, S_RD2 = 4'd3, S_RD3 = 4'd4,
                     S_WR1 = 4'd5, S_WR2 = 4'd6, S_WR3 = 4'd7, S_REF = 4'd8;
    reg  [3:0]  st;
    reg  [13:0] cnt;                    // the power-on wait, and each step's clocks
    reg  [3:0]  init_step;
    reg         rf_l, p_we;             // a request that waits: what it was
    reg  [24:0] p_addr;
    reg  [7:0]  p_d;
    wire [24:0] a_use = start ? addr : p_addr;
    reg  [11:0] own_ref;                // clocks since the last refresh, when the machine gives none
    reg         lo;                     // the byte asked for is the even one
    reg  [7:0]  wd;
    reg  [8:0]  col;
    reg         rdy2;
    reg         cap, cap_lo;
    reg  [15:0] dq_n;
    always @(negedge clk2) dq_n <= sd_dq_i;

    localparam [3:0] C_NOP = 4'b0111, C_ACT = 4'b0011, C_READ = 4'b0101, C_WRITE = 4'b0100,
                     C_PRE = 4'b0010, C_REF = 4'b0001, C_MRS = 4'b0000;
    // the pins quiet from power-on, before the reset reaches them
    initial begin
        sd_cke = 1'b0; {sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n} = 4'b1111; sd_dq_oe = 1'b0; sd_dm = 2'b11;
        rst2a = 1'b1; rst2 = 1'b1; st = S_INIT;
    end
    task cmd;
        input [3:0] c;
        begin {sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n} <= c; end
    endtask

    always @(posedge clk2) begin
        rst2a <= rst; rst2 <= rst2a;
        req_d <= req;
        sr1 <= self_ref; sr2 <= sr1;
        if (start && st != S_IDLE) begin pend <= 1'b1; rf_l <= rf; p_addr <= addr; p_we <= we; p_d <= d; end
        cmd(C_NOP);
        sd_dq_oe <= 1'b0;
        cap <= 1'b0;
        if (cap) q <= cap_lo ? dq_n[7:0] : dq_n[15:8];
        if (rst2) begin
            st <= S_INIT; cnt <= POWERUP[13:0]; init_step <= 4'd0; rdy2 <= 1'b0;
            sd_cke <= 1'b0; sd_dm <= 2'b11; own_ref <= 12'd0; pend <= 1'b0;
        end else begin
            if (own_ref != 12'hfff) own_ref <= own_ref + 12'd1;
            case (st)
            S_INIT: begin
                sd_cke <= 1'b1;
                if (cnt != 14'd0) cnt <= cnt - 14'd1;
                else begin
                    // PRE all, then REF twice, then the mode; four clocks apart
                    cnt <= 14'd3;
                    init_step <= init_step + 4'd1;
                    case (init_step)
                    4'd0: begin cmd(C_PRE); sd_a[10] <= 1'b1; end
                    4'd1, 4'd2: cmd(C_REF);
                    4'd3: begin cmd(C_MRS); sd_ba <= 2'b00; sd_a <= 13'h0220; end   // single writes, CAS 2, bursts of 1
                    default: begin st <= S_IDLE; rdy2 <= 1'b1; end
                    endcase
                end
            end
            S_IDLE: begin
                if ((start && rf) || (pend && rf_l)) begin
                    // a refresh asked for: done in the clock an access would take
                    pend <= 1'b0;
                    cmd(C_REF); own_ref <= 12'd0;
                    cnt <= 14'd2; st <= S_REF;
                end else if (start || pend) begin
                    pend <= 1'b0;
                    // ACT now; the byte's word: bank, row, column
                    cmd(C_ACT);
                    sd_ba <= a_use[24:23]; sd_a <= a_use[22:10];
                    col <= a_use[9:1]; lo <= !a_use[0]; wd <= start ? d : p_d;
                    st <= (start ? we : p_we) ? S_WR1 : S_RD1;
                end else if (sr2 && own_ref >= 12'd380) begin
                    cmd(C_REF); own_ref <= 12'd0;
                    cnt <= 14'd2; st <= S_REF;
                end
            end
            S_RD1: begin
                cmd(C_READ); sd_a <= {4'b0000, col}; sd_dm <= 2'b00;
                st <= S_RD2;
            end
            S_RD2: st <= S_RD3;
            S_RD3: begin
                cmd(C_PRE); sd_a[10] <= 1'b0;   // three clocks after ACT: tRAS
                if (CAPTURE_NEG != 0) begin cap <= 1'b1; cap_lo <= lo; end
                else q <= lo ? sd_dq_i[7:0] : sd_dq_i[15:8];
                st <= S_IDLE;
            end
            S_WR1: begin
                cmd(C_WRITE); sd_a <= {4'b0000, col};
                sd_dq_o <= {wd, wd}; sd_dq_oe <= 1'b1;
                sd_dm <= lo ? 2'b10 : 2'b01;
                st <= S_WR2;
            end
            S_WR2: st <= S_WR3;
            S_WR3: begin cmd(C_PRE); sd_a[10] <= 1'b0; sd_dm <= 2'b00; st <= S_IDLE; end
            S_REF: begin
                // REF, then three clocks: the next command four after it (tRFC)
                if (cnt != 14'd0) cnt <= cnt - 14'd1;
                else st <= S_IDLE;
            end
            default: st <= S_IDLE;
            endcase
        end
    end
    // `ready` onto the pixel clock
    reg r1;
    always @(posedge clk) begin r1 <= rdy2; ready <= r1 && !rst; end
endmodule
`default_nettype wire
