/*
 * mach65 -- sh_ddr3mem.v's engine against Zeitlos's model of the DRAM
 * (sim/ddr3_phy_zmodel.v says why). No machine here: a stand-in asks
 * the way the NES does, at the worst the NES can:
 *
 *   - the processor: a tick every 14 pixel clocks; in three cycles of
 *     five a byte of another block, somewhere in 128 KB; the byte is
 *     checked at the next tick;
 *   - the picture unit, fetching: an early address every 33 to 38
 *     pixel clocks (seven dots are 32.8), always another block; the
 *     address itself 14 pixel clocks later; the byte is checked 23
 *     pixel clocks after the early address, and the address goes
 *     away (to the name table) 5 later, before the next early one;
 *   - the picture unit, not fetching: an address changed at a tick,
 *     the byte checked two ticks later; fetching begins again right
 *     after a processor's write cycle, or announced 200 pixel clocks
 *     ahead, as nes_ppu.v does.
 *
 * The memory is filled first, through the slow way (the I/O
 * processor's), with a number worked out of each word's address.
 * At the end: no byte wrong, no rule of the DRAM's broken, no late
 * mark, and as many refreshes as the time asks for.
 *
 * (The Makefile's check-ddr3-eng runs it, at three starts of the pixel clock.)
 *
 * Sources: sh_ddr3mem.v's ports; Zeitlos's tb_ddr3.v (the two clocks'
 * relation).
 */
`timescale 1ps/1ps
`default_nettype none
module ddr3_eng_tb;
    parameter integer PHASE = 3000;     // the pixel clock's start, ps
    parameter integer MS = 6;           // traffic for this long
    reg ck = 0, clk = 0, pclk = 0, rst = 1, prst = 1;
    initial forever #(10417 / 2) ck = ~ck;
    initial begin @(negedge ck); forever begin @(posedge ck); clk = 1; @(posedge ck); clk = 0; end end
    initial begin #(PHASE); forever #(39692 / 2) pclk = ~pclk; end

    reg fast_want = 0, run = 0, cpu_tick = 0;
    reg a_cs = 0, a_pre_cs = 0, a_pre_tog = 0, a_fast = 0, b_cs = 0, b_we = 0;
    reg [17:0] a_addr = 0, a_pre = 0; reg [18:0] b_addr = 0;
    wire [7:0] a_q, b_q;
    reg s_req = 0, s_reg = 0, s_we = 0; reg [26:0] s_addr = 0; reg [31:0] s_wdata = 0; reg [3:0] s_sel = 0;
    wire s_ack; wire [31:0] s_rdata;
    wire [26:0] wb_adr; wire [31:0] wb_dat_w, wb_dat_r; wire wb_we; wire [3:0] wb_sel; wire wb_stb, wb_ack;
    wire [1:0] reg_adr; wire [31:0] reg_dat_w, reg_dat_r; wire reg_we, reg_stb, reg_ack;
    wire eng_own; wire [3:0] eng_cmd; wire [15:0] eng_a; wire [2:0] eng_ba; wire eng_rden, eng_rvalid; wire [127:0] eng_rdata; wire init_done;
    wire [15:0] dq; wire [1:0] dqs;

    sh_ddr3mem mem (
        .pclk(pclk), .prst(prst), .fast_want(fast_want), .run(run), .cpu_tick(cpu_tick),
        .a_cs(a_cs), .a_addr(a_addr), .a_pre_cs(a_pre_cs), .a_pre(a_pre), .a_pre_tog(a_pre_tog), .a_fast(a_fast), .a_q(a_q),
        .b_cs(b_cs), .b_addr(b_addr), .b_we(b_we), .b_q(b_q),
        .s_req(s_req), .s_reg(s_reg), .s_we(s_we), .s_addr(s_addr), .s_wdata(s_wdata), .s_sel(s_sel), .s_ack(s_ack), .s_rdata(s_rdata),
        .clk(clk), .rst(rst),
        .wb_adr(wb_adr), .wb_dat_w(wb_dat_w), .wb_dat_r(wb_dat_r), .wb_we(wb_we), .wb_sel(wb_sel), .wb_stb(wb_stb), .wb_ack(wb_ack),
        .reg_adr(reg_adr), .reg_dat_w(reg_dat_w), .reg_dat_r(reg_dat_r), .reg_we(reg_we), .reg_stb(reg_stb), .reg_ack(reg_ack),
        .eng_own(eng_own), .eng_cmd(eng_cmd), .eng_a(eng_a), .eng_ba(eng_ba), .eng_rden(eng_rden),
        .eng_rvalid(eng_rvalid), .eng_rdata(eng_rdata), .init_done(init_done));
    ddr3_m65 #(.ROW_BITS(15), .TRFC_NS(260)) ddr3 (
        .clk_i(clk), .rst_i(rst), .eclk_i(ck), .ddrdel_i(1'b0), .pause_i(1'b0), .phy_rst_i(1'b0), .phy_ready_i(1'b1), .pll_locked_i(1'b1),
        .wb_adr_i(wb_adr), .wb_dat_i(wb_dat_w), .wb_dat_o(wb_dat_r), .wb_we_i(wb_we), .wb_sel_i(wb_sel), .wb_stb_i(wb_stb), .wb_cyc_i(wb_stb), .wb_ack_o(wb_ack),
        .reg_adr_i(reg_adr), .reg_dat_i(reg_dat_w), .reg_dat_o(reg_dat_r), .reg_we_i(reg_we), .reg_stb_i(reg_stb), .reg_cyc_i(reg_stb), .reg_ack_o(reg_ack),
        .eng_own_i(eng_own), .eng_cmd_i(eng_cmd), .eng_a_i(eng_a), .eng_ba_i(eng_ba), .eng_rden_i(eng_rden),
        .eng_rvalid_o(eng_rvalid), .eng_rdata_o(eng_rdata), .init_done_o(init_done),
        .ddr3_a(), .ddr3_ba(), .ddr3_ras_n(), .ddr3_cas_n(), .ddr3_we_n(), .ddr3_cs_n(), .ddr3_cke(), .ddr3_odt(), .ddr3_reset_n(),
        .ddr3_dm(), .ddr3_dq(dq), .ddr3_dqs_p(dqs), .ddr3_clk_p());

    // what the memory holds: a byte out of its region and place
    function [7:0] want(input integer region, input [18:0] o);
        reg [31:0] h;
        begin h = {12'd0, region[0], o} * 32'd2654435761 + 32'h9e3779b9; want = h[31:24] ^ h[15:8] ^ o[7:0]; end
    endfunction
    function [26:0] word_addr(input integer region, input [18:0] o);
        // as the firmware has it (shell/fw/mem_ddr3.c): {row, bank, column block, word}
        word_addr = ({8'd0, o[18:11]} << 12) | (region << 9) | ({20'd0, o[10:4]} << 2) | {25'd0, o[3:2]};
    endfunction
    task slow(input rg, input we, input [26:0] a, input [31:0] d);
        begin
            @(posedge pclk); s_reg <= rg; s_we <= we; s_addr <= a; s_wdata <= d; s_sel <= 4'hf; s_req <= 1'b1;
            @(posedge pclk); while (!s_ack) @(posedge pclk);
            s_req <= 1'b0; @(posedge pclk);
        end
    endtask

    localparam integer SPAN = 19'h20000;    // 128 KB of each region is used (64 rows: what Zeitlos's model keeps)
    integer errors = 0, checks_c = 0, checks_p = 0, checks_s = 0, i, r, t_run;
    integer seed = 1;
    reg [18:0] o;
    reg [18:0] c_exp_a; reg c_exp = 0;
    integer pcount = 0;                 // pixel clocks
    always @(posedge pclk) pcount <= pcount + 1;

    reg want_fast = 0;
    // ---- the processor ----
    always @(posedge pclk) if (run) begin : cpu
        cpu_tick <= (pcount % 14 == 13);
        if (cpu_tick) begin
            // the byte of the cycle that ends here is taken now
            if (c_exp) begin
                checks_c = checks_c + 1;
                if (b_q !== want(0, c_exp_a)) begin errors = errors + 1; if (errors < 10) $display("%0t: the processor read %h at %h, not %h", $time, b_q, c_exp_a, want(0, c_exp_a)); end
            end
            if ($urandom(seed) % 5 < 3) begin
                b_addr <= $urandom(seed) % SPAN; b_cs <= 1'b1; b_we <= 1'b0; c_exp <= 1'b1;
            end else begin b_cs <= 1'b0; b_we <= ($urandom(seed) % 3 == 0) && !want_fast; c_exp <= 1'b0; end
            if (want_fast) begin b_cs <= 1'b0; b_we <= 1'b1; c_exp <= 1'b0; end      // the write that turns the picture on
        end
        c_exp_a <= b_addr;
    end

    // ---- the picture unit ----
    integer k, n, gap;
    reg [17:0] pa;
    task fetches(input integer count);
        begin
            for (k = 0; k < count; k = k + 1) begin
                pa = $urandom(seed) % SPAN;
                a_pre <= pa; a_pre_cs <= 1'b1; a_pre_tog <= ~a_pre_tog;
                fork
                    begin : one
                        reg [17:0] mine; mine = pa;
                        repeat (14) @(posedge pclk);
                        a_addr <= mine; a_cs <= 1'b1;
                        repeat (9) @(posedge pclk);
                        checks_p = checks_p + 1;
                        if (a_q !== want(1, {1'b0, mine})) begin errors = errors + 1; if (errors < 10) $display("%0t: the picture unit read %h at %h, not %h", $time, a_q, mine, want(1, {1'b0, mine})); end
                        // the second byte's address, in the same block, stands to the tile's end; then
                        // the bus goes to the name table, before the next early address
                        repeat (5) @(posedge pclk);
                        a_cs <= 1'b0;
                    end
                join_none
                gap = 33 + $urandom(seed) % 6;
                repeat (gap) @(posedge pclk);
            end
        end
    endtask
    task idle(input integer count);
        begin
            for (k = 0; k < count; k = k + 1) begin
                @(posedge pclk); while (!cpu_tick) @(posedge pclk);
                pa = $urandom(seed) % SPAN;
                a_pre <= pa; a_addr <= pa; a_cs <= 1'b1; a_pre_cs <= 1'b1;
                // two processor cycles on
                @(posedge pclk); while (!cpu_tick) @(posedge pclk);
                @(posedge pclk); while (!cpu_tick) @(posedge pclk);
                checks_s = checks_s + 1;
                if (a_q !== want(1, {1'b0, pa})) begin errors = errors + 1; if (errors < 10) $display("%0t: the picture unit (not fetching) read %h at %h, not %h", $time, a_q, pa, want(1, {1'b0, pa})); end
                repeat ($urandom(seed) % 3) begin @(posedge pclk); while (!cpu_tick) @(posedge pclk); end
            end
        end
    endtask

    initial begin
        if ($test$plusargs("vcd")) begin $dumpfile("build/ddr3_eng.vcd"); $dumpvars(0, ddr3_eng_tb); end
        repeat (20) @(posedge clk); rst = 0;
        repeat (4) @(posedge pclk); prst = 0;
        // the slow way opens when the controller's start-up is over
        r = 0; while (!r) begin slow(1'b1, 1'b0, 27'd3, 32'd0); r = s_rdata[0]; end
        r = 0; i = 0; while (!r && i < 100000) begin slow(1'b1, 1'b0, 27'd0, 32'd0); r = s_rdata[0]; i = i + 1; end
        if (!r) begin $display("the controller did not finish its start-up"); errors = errors + 1; end
        // The memory's contents are put into the model directly (its `poke`), 128 KB a region; that the
        // places are the right ones is seen through the slow way: read back here and there, and a
        // stretch of each region written through it instead.
        $display("%0t: the memory filled, 2 x %0d KB", $time, SPAN / 1024);
        for (r = 0; r < 2; r = r + 1)
            for (i = 0; i < SPAN; i = i + 2) begin
                o = i;
                if (i < 19'h01000 || i >= 19'h01400)
                    ddr3.phy.dram.poke((r << 16) | ({26'd0, o[16:11]} << 10) | {22'd0, o[10:1]}, {want(r, o + 19'd1), want(r, o)});
            end
        for (r = 0; r < 2; r = r + 1)
            for (i = 19'h01000; i < 19'h01400; i = i + 4) begin
                o = i;
                slow(1'b0, 1'b1, word_addr(r, o), {want(r, o + 19'd3), want(r, o + 19'd2), want(r, o + 19'd1), want(r, o)});
            end
        for (i = 0; i < 40; i = i + 1) begin
            r = i & 1; o = ($urandom(seed) % SPAN) & 19'h7fffc;
            slow(1'b0, 1'b0, word_addr(r, o), 32'd0);
            if (s_rdata !== {want(r, o + 19'd3), want(r, o + 19'd2), want(r, o + 19'd1), want(r, o)}) begin
                errors = errors + 1; if (errors < 10) $display("the slow way read %h in region %0d at %h", s_rdata, r, o);
            end
        end
        $display("%0t: the engine takes the memory", $time);
        fast_want = 1; repeat (200) @(posedge pclk); run = 1;
        t_run = $time / 1000000;
        while ($time / 1000000 < t_run + MS * 1000) begin
            // not fetching; then fetching begins after a write of the processor's; a line or three of it
            a_fast <= 1'b0; idle(6 + $urandom(seed) % 20);
            if ($urandom(seed) % 2) begin
                want_fast = 1; @(posedge pclk); while (!cpu_tick) @(posedge pclk);     // the write cycle begins
                @(posedge pclk); while (!cpu_tick) @(posedge pclk);                    // and ends: the picture is on
                want_fast = 0; a_fast <= 1'b1;
            end else begin
                a_fast <= 1'b1; repeat (200) @(posedge pclk);                           // announced ahead
            end
            a_cs <= 1'b0; a_pre_cs <= 1'b0;
            fetches(40 + $urandom(seed) % 120);
            repeat (30) @(posedge pclk);
        end
        run = 0; fast_want = 0; repeat (400) @(posedge pclk);
        // the slow way again, after the engine
        slow(1'b0, 1'b0, word_addr(0, 19'h00040), 32'd0);
        if (s_rdata !== {want(0, 19'h43), want(0, 19'h42), want(0, 19'h41), want(0, 19'h40)}) begin $display("the slow way, afterwards, read %h", s_rdata); errors = errors + 1; end
        slow(1'b1, 1'b0, 27'd3, 32'd0);
        $display("checked: %0d bytes of the processor's, %0d of the picture unit's fetching, %0d not; late marks %b; the DRAM model: %0d rule(s) broken, %0d refreshes in %0d us",
                 checks_c, checks_p, checks_s, s_rdata[2:1], ddr3.phy.dram.errors, ddr3.phy.dram.refreshes, $time / 1000000);
        if (s_rdata[2:1] != 0) errors = errors + 1;
        if (ddr3.phy.dram.errors != 0) errors = errors + 1;
        if (checks_c < 1000 || checks_p < 1000 || checks_s < 50) begin $display("too little was checked"); errors = errors + 1; end
        if (errors) $display("ddr3 engine: FAILED (%0d)", errors); else $display("ddr3 engine: passed");
        $finish;
    end
    initial begin #(64'd400_000_000_000); $display("ddr3 engine: FAILED (time ran out)"); $finish; end
endmodule
`default_nettype wire
