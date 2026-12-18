/*
 * mach65 NES -- the machine: the processor, the picture unit, the
 * sound unit, 2 KB of memory, the controllers' ports, both kinds of
 * DMA, and the cartridge's side of things: its logic (nes_cart.v) and
 * its two optional memories. Its two ROMs are outside, on the two read
 * ports; the `cfg_` inputs say what cartridge it is, and hold still
 * from before reset is let go.
 *
 * `dot_ce` is one picture-unit dot; the processor's cycle is three of
 * them, its access falling together with the third. The model
 * (model/nes.c) is the same machine in C.
 *
 * The ROMs: the program ROM's byte is wanted a processor cycle (three
 * dots) after its address appears, a pattern byte two dots after its
 * address; `prg_cs` and `chr_cs` say when an address is one that may
 * be read. A ROM may answer sooner (block RAM does, a clock later).
 *
 * Not there yet: docs/nes.md.
 * Sources: NESDEV-CPU (memory map, controller ports, open bus),
 * NESDEV-DMA (sprite DMA, the sample channel's DMA, the two together),
 * NESDEV-PPU, NESDEV-APU, NESDEV-INES (mirroring).
 */
`default_nettype none
module nes #(
    parameter ODD_SKIP = 1,         // 0, for display tests only (nes_ppu.v)
    parameter CHR16 = 0             // 16 KB of pattern RAM (mapper 13), not 8
) (
    input  wire        clk,
    input  wire        dot_ce,
    input  wire        rst,         // power-on
    input  wire        soft_rst,    // the reset button: a clock or more
    // Off: the machine is as if without power, but its picture unit
    // goes on counting dots and lines, so a display that follows them
    // keeps its picture. When `off` goes away the machine starts at
    // the next beginning of an even frame, in the state `rst` leaves it
    // in (but for the memories' contents): the same machine to the dot.
    input  wire        off,
    output wire        running,
    // the cartridge (nes_cart.v has the meanings)
    input  wire [7:0]  cfg_mapper,
    input  wire [3:0]  cfg_sub,
    input  wire        cfg_mirror,
    input  wire        cfg_alt,
    input  wire        cfg_batt,
    input  wire [5:0]  cfg_prg_mask,
    input  wire [7:0]  cfg_chr_mask,
    input  wire        cfg_chr_ram, // the patterns are 8 KB of memory, not the ROM
    input  wire        cfg_wram,    // 8 KB of memory at 6000h
    // The memory at 6000h from outside, for loading and saving it:
    // `sav_req` held with the rest until `sav_ack`; a read's byte is on
    // `sav_q` from then. While the machine runs, an access takes the
    // clock after a processor cycle's end, which the machine does not
    // need: it sees nothing of it. `sav_dirty`: the machine has just
    // written there.
    input  wire        sav_req,
    input  wire        sav_we,
    input  wire [12:0] sav_addr,
    input  wire [7:0]  sav_d,
    output reg  [7:0]  sav_q,
    output reg         sav_ack,
    output wire        sav_dirty,
    // controllers: bit 0 A, 1 B, 2 Select, 3 Start, 4 Up, 5 Down, 6 Left, 7 Right
    input  wire [7:0]  pad1,
    input  wire [7:0]  pad2,
    // the cartridge's ROMs
    output wire [18:0] prg_addr,
    output wire        prg_cs,      // the address is one of the program ROM's (it may be read)
    input  wire [7:0]  prg_data,
    output wire [17:0] chr_addr,
    output wire        chr_cs,      // ... of the pattern ROM's
    // early notice of the pattern ROM's next address (nes_ppu.v's
    // `pre_addr`, through the cartridge's bank switching as it stands)
    output wire [17:0] chr_pre_addr,
    output wire        chr_pre_tog,     // nes_ppu.v's pre_tog and pre_fast
    output wire        chr_pre_fast,
    output wire        chr_pre_cs,
    input  wire [7:0]  chr_data,
    // the picture
    output wire        pix_stb,
    output wire [8:0]  pix,
    output wire [7:0]  pix_x,
    output wire [7:0]  pix_y,
    output wire [8:0]  ppu_dot,
    output wire [8:0]  ppu_line,
    // the sound: a sample a processor cycle
    output wire [15:0] snd,
    output wire        snd_stb,
    output wire        jammed,
    // for the tests: the bus of the cycle that is ending
    output wire        dbg_ce,
    output wire [15:0] dbg_addr,
    output wire        dbg_rw,
    output wire [7:0]  dbg_dout,
    output wire [7:0]  dbg_din
);
    // ---- on and off ----
    wire [8:0] dot_w, line_w;
    wire       odd_w;
    reg        off_r;
    always @(posedge clk) begin
        if (rst) off_r <= off;
        else if (off) off_r <= 1'b1;
        else if (off_r && dot_ce && dot_w == 9'd340 && line_w == 9'd261 && odd_w) off_r <= 1'b0;
    end
    wire mrst = rst | off_r;        // everything but the picture unit's counters
    assign running = !mrst;

    // ---- time: three dots a processor cycle ----
    reg [1:0] ph;
    wire cpu_ce = dot_ce && (ph == 2'd2);
    reg  getput;                    // which half of DMA's read/write pair this cycle is
    always @(posedge clk) begin
        if (mrst) begin ph <= 2'd0; getput <= 1'b1; end
        else if (dot_ce) begin
            ph <= (ph == 2'd2) ? 2'd0 : ph + 2'd1;
            if (ph == 2'd2) getput <= ~getput;
        end
    end
    assign snd_stb = cpu_ce;

    // ---- the processor ----
    wire [15:0] c_addr;
    wire        c_rw;
    wire [7:0]  c_dout;
    reg  [7:0]  bus_din;
    wire        nmi, apu_irq, cart_irq;
    wire        irq = apu_irq | cart_irq;
    wire        rdy;
    m65 #(.DECIMAL(0), .ANE_CONST(8'hee), .LXA_CONST(8'hff)) cpu (
        .clk(clk), .ce(cpu_ce), .rdy(rdy), .rst(mrst), .res(soft_rst), .nmi(nmi), .irq(irq),
        .addr(c_addr), .rw(c_rw), .dout(c_dout), .din(bus_din),
        .sync(), .jammed(jammed)
    );

    // ---- DMA ----
    // Sprite DMA: after a write to 4014h the processor waits while 256
    // bytes are read and written to the sprite memory's port, reads in
    // "get" cycles, writes in "put" cycles: 513 or 514 cycles.
    // The sample channel's DMA: when it wants a byte, the processor is
    // stopped at its next read; that read is made and thrown away,
    // once or twice more, then the byte is fetched in a "get" cycle,
    // then the read is made for good.
    // The two together: the sample channel has the next "get" cycle
    // that comes two cycles or more after it asked, and the sprite copy
    // waits a cycle more to be in step again.
    wire        dmc_req;
    wire [15:0] dmc_addr;
    reg  [1:0]  dmc_wait;           // cycles since it asked (3: three or more)

    localparam [3:0] D_IDLE = 4'd0, O_HALT = 4'd1, O_ALIGN = 4'd2, O_GET = 4'd3, O_PUT = 4'd4, O_DALIGN = 4'd5,
                     C_DUMMY = 4'd6, C_ALIGN = 4'd7, C_GET = 4'd8, T_DUMMY2 = 4'd9;
    reg [3:0] dstate;
    reg [7:0] dpage, didx, dbyte;
    reg       tail;                 // the cycle after the sprite copy's last

    wire dmc_ready = dmc_req && (dmc_wait >= 2'd2);
    wire tail2 = (dstate == D_IDLE) && tail && dmc_ready;                       // the copy's last cycles were the wait: fetch now
    wire tail1 = (dstate == D_IDLE) && tail && dmc_req && (dmc_wait == 2'd1);   // ... or two cycles more first
    wire dmc_start = (dstate == D_IDLE) && !tail2 && !tail1 && dmc_req && c_rw;
    wire o_dmc = (dstate == O_GET) && dmc_ready;                                // the sample channel takes this get cycle
    wire dmc_get = (dstate == C_GET) || o_dmc || tail2;                         // this cycle fetches its byte
    assign rdy = (dstate == D_IDLE) && !dmc_start && !tail1 && !tail2;

    wire [15:0] b_addr = dmc_get ? dmc_addr :
                         (dstate == O_GET) ? {dpage, didx} :
                         (dstate == O_PUT) ? 16'h2004 : c_addr;
    wire        b_rw   = (dstate == O_PUT) ? 1'b0 : rdy ? c_rw : 1'b1;
    wire [7:0]  b_dout = (dstate == O_PUT) ? dbyte : c_dout;

    always @(posedge clk) begin
        if (mrst || soft_rst) begin
            dstate <= D_IDLE; tail <= 1'b0;
            if (mrst) begin dpage <= 8'd0; didx <= 8'd0; dbyte <= 8'd0; dmc_wait <= 2'd0; end
        end else if (cpu_ce) begin
            dmc_wait <= !dmc_req ? 2'd0 : (dmc_wait == 2'd3) ? 2'd3 : dmc_wait + 2'd1;
            tail <= 1'b0;
            case (dstate)
            D_IDLE: begin
                if (tail1) dstate <= T_DUMMY2;
                else if (tail2) dstate <= D_IDLE;
                else if (dmc_start) dstate <= C_DUMMY;
                else if (!c_rw && c_addr == 16'h4014) begin dpage <= c_dout; didx <= 8'd0; dstate <= O_HALT; end
            end
            O_HALT:   dstate <= getput ? O_ALIGN : O_GET;
            O_ALIGN:  dstate <= O_GET;
            O_GET:    if (o_dmc) dstate <= O_DALIGN; else begin dbyte <= bus_din; dstate <= O_PUT; end
            O_DALIGN: dstate <= O_GET;
            O_PUT: begin
                didx <= didx + 8'd1;
                if (didx == 8'hff) begin dstate <= D_IDLE; tail <= 1'b1; end
                else dstate <= O_GET;
            end
            C_DUMMY:  dstate <= getput ? C_ALIGN : C_GET;
            C_ALIGN:  dstate <= C_GET;
            C_GET:    dstate <= D_IDLE;
            default:  dstate <= C_GET;          // T_DUMMY2
            endcase
        end
    end

    // ---- the memory map ----
    wire sel_ram  = (b_addr[15:13] == 3'b000);
    wire sel_ppu  = (b_addr[15:13] == 3'b001);
    wire prg6, wram_off, cart_hit, cart_ram, wram_wp, ee_use, ee_we;
    wire [7:0] cart_q, ee_a, ee_d;
    wire sel_prg  = (b_addr[15] && !cart_ram) || (b_addr[15:13] == 3'b011 && prg6);
    wire sel_wram = ((b_addr[15:13] == 3'b011) && cfg_wram && !wram_off && !prg6) || cart_ram;
    wire sel_apu  = (b_addr[15:5] == 11'b0100_0000_000) && (b_addr[4:0] <= 5'h17);
    wire sel_j1   = (b_addr == 16'h4016);
    wire sel_j2   = (b_addr == 16'h4017);
    wire sel_15   = (b_addr == 16'h4015);

    assign dbg_ce = cpu_ce;
    assign dbg_addr = b_addr;
    assign dbg_rw = b_rw;
    assign dbg_dout = b_dout;
    assign dbg_din = bus_din;

    reg [7:0] ram [0:2047];
    reg [7:0] ram_q;
    integer i0;
    initial for (i0 = 0; i0 < 2048; i0 = i0 + 1) ram[i0] = 8'd0;
    always @(posedge clk) begin
        ram_q <= ram[b_addr[10:0]];
        if (cpu_ce && sel_ram && !b_rw) ram[b_addr[10:0]] <= b_dout;
    end

    reg [7:0] wram [0:8191];
    reg [7:0] wram_q;
    // The machine's own use of this memory: its address at a processor
    // cycle's end (a write), and in the clock before it (the byte read
    // is taken at the end). The clock after the end is free.
    reg  ce_d = 1'b0, sav_cap = 1'b0;
    wire sav_slot = sav_req && !sav_cap && !sav_ack && (mrst || (ce_d && !cpu_ce));
    wire [12:0] wram_a = sav_slot ? sav_addr : ee_use ? {5'd0, ee_a} : b_addr[12:0];
    assign sav_dirty = !mrst && cpu_ce && ((sel_wram && !b_rw && !wram_wp) || ee_we);
    initial begin sav_ack = 1'b0; sav_q = 8'd0; end
    integer i1;
    initial for (i1 = 0; i1 < 8192; i1 = i1 + 1) wram[i1] = 8'd0;
    always @(posedge clk) begin
        wram_q <= wram[wram_a];
        if (sav_slot && sav_we) wram[wram_a] <= sav_d;
        else if (cpu_ce && ee_we) wram[wram_a] <= ee_d;
        else if (cpu_ce && sel_wram && !b_rw && !wram_wp) wram[wram_a] <= b_dout;
        ce_d <= cpu_ce;
        sav_cap <= sav_slot;
        if (sav_cap) sav_q <= wram_q;
        sav_ack <= sav_cap;
    end

    // controllers: while the strobe is high the buttons pass straight
    // through; when it falls they are held, to be shifted out. The
    // port's clock is the read line: reads in cycles one after another
    // are one long pulse, and shift once.
    reg       strobe, j1_last, j2_last;
    reg [7:0] sh1, sh2;
    always @(posedge clk) begin
        if (mrst) begin strobe <= 1'b0; sh1 <= 8'd0; sh2 <= 8'd0; j1_last <= 1'b0; j2_last <= 1'b0; end
        else if (cpu_ce) begin
            if (sel_j1 && !b_rw) begin
                if (b_dout[0] || strobe) begin sh1 <= pad1; sh2 <= pad2; end
                strobe <= b_dout[0];
            end
            if (sel_j1 && b_rw && !strobe && !j1_last) sh1 <= {1'b1, sh1[7:1]};
            if (sel_j2 && b_rw && !strobe && !j2_last) sh2 <= {1'b1, sh2[7:1]};
            j1_last <= sel_j1 && b_rw;
            j2_last <= sel_j2 && b_rw;
        end
        if (soft_rst) strobe <= 1'b0;
    end

    // the data bus keeps its last byte where nothing answers
    reg  [7:0] bus_r;
    wire [7:0] ppu_q, apu_q;
    always @* begin
        if (sel_ram)       bus_din = ram_q;
        else if (sel_ppu)  bus_din = ppu_q;
        else if (sel_prg)  bus_din = prg_data;
        else if (sel_wram) bus_din = wram_q;
        else if (cart_hit) bus_din = cart_q;
        else if (sel_15)   bus_din = apu_q;
        else if (sel_j1)   bus_din = {bus_r[7:5], 4'b0000, strobe ? pad1[0] : sh1[0]};
        else if (sel_j2)   bus_din = {bus_r[7:5], 4'b0000, strobe ? pad2[0] : sh2[0]};
        else               bus_din = bus_r;
    end
    always @(posedge clk) begin
        if (mrst) bus_r <= 8'd0;
        // (4015h is read inside the chip: the bus keeps its byte)
        else if (cpu_ce && !(b_rw && sel_15)) bus_r <= b_rw ? bus_din : b_dout;
    end

    // ---- the sound unit ----
    nes_apu apu (
        .clk(clk), .ce(cpu_ce), .rst(mrst), .soft_rst(soft_rst),
        .wr(sel_apu && !b_rw), .areg(b_addr[4:0]), .din(b_dout),
        .rd15(sel_15 && b_rw), .bus5(bus_r[5]), .rdval(apu_q), .irq(apu_irq),
        .dmc_req(dmc_req), .dmc_addr(dmc_addr), .dmc_ack(dmc_get), .dmc_data(bus_din),
        .out(snd)
    );

    // ---- the picture unit and its memory ----
    wire [13:0] p_addr, p_waddr;
    wire [7:0]  p_wdata;
    wire        p_we;
    reg  [7:0]  vram [0:2047];
    reg  [7:0]  vram_q;
    initial for (i0 = 0; i0 < 2048; i0 = i0 + 1) vram[i0] = 8'd0;
    wire [3:0]  nt_page;
    wire        chr_off;
    wire [17:0] chr_waddr;
    wire [13:0] p_pre;
    wire        nt_ovr, nt_wblock, chr_ram_r, chr_ram_w;
    wire [7:0]  nt_q;
    wire [10:0] nt_ra = {nt_page[p_addr[11:10]], p_addr[9:0]};
    wire [10:0] nt_wa = {nt_page[p_waddr[11:10]], p_waddr[9:0]};
    always @(posedge clk) begin
        vram_q <= vram[nt_ra];
        if (p_we && p_waddr[13] && !nt_wblock) vram[nt_wa] <= p_wdata;
    end
    // the pattern RAM: 8 KB, or 16 (CHR16: mapper 13)
    localparam CRAM = CHR16 ? 16384 : 8192;
    localparam CW = CHR16 ? 14 : 13;
    reg [7:0] cram [0:CRAM-1];
    reg [7:0] cram_q;
    integer i2;
    initial for (i2 = 0; i2 < CRAM; i2 = i2 + 1) cram[i2] = 8'd0;
    always @(posedge clk) begin
        cram_q <= cram[chr_addr[CW-1:0]];
        if (p_we && !p_waddr[13] && (cfg_chr_ram || chr_ram_w)) cram[chr_waddr[CW-1:0]] <= p_wdata;
    end
    wire [7:0] p_din = p_addr[13] ? (nt_ovr ? nt_q : vram_q) : chr_off ? 8'hff : (cfg_chr_ram || chr_ram_r) ? cram_q : chr_data;
    assign prg_cs = sel_prg;
    assign chr_pre_cs = !p_pre[13] && !cfg_chr_ram;
    assign chr_cs = !p_addr[13] && !cfg_chr_ram && !chr_ram_r;
    wire ppu_ren, ppu_spr16;

    nes_cart cart (
        .clk(clk), .rst(mrst), .dot_ce(dot_ce), .cpu_ce(cpu_ce),
        .cfg_mapper(cfg_mapper), .cfg_sub(cfg_sub), .cfg_mirror(cfg_mirror), .cfg_alt(cfg_alt), .cfg_batt(cfg_batt),
        .cfg_chr_ram(cfg_chr_ram), .cfg_prg_mask(cfg_prg_mask), .cfg_chr_mask(cfg_chr_mask),
        .b_addr(b_addr), .b_rw(b_rw), .b_dout(b_dout),
        .p_addr(p_addr), .p_waddr(p_waddr), .p_pre(p_pre), .p_we(p_we), .p_wdata(p_wdata),
        .ppu_dot(dot_w), .ppu_line(line_w), .ppu_ren(ppu_ren), .ppu_spr16(ppu_spr16), .bus_r(bus_r), .wram_q(wram_q),
        .prg_addr(prg_addr), .prg6(prg6), .chr_addr(chr_addr), .chr_waddr(chr_waddr), .chr_pre(chr_pre_addr),
        .chr_off(chr_off), .nt_page(nt_page), .wram_off(wram_off), .rd_hit(cart_hit), .rd_q(cart_q),
        .prg_ram(cart_ram), .wram_wp(wram_wp), .nt_ovr(nt_ovr), .nt_q(nt_q), .nt_wblock(nt_wblock),
        .chr_ram_r(chr_ram_r), .chr_ram_w(chr_ram_w), .ee_use(ee_use), .ee_a(ee_a), .ee_we(ee_we), .ee_d(ee_d),
        .irq(cart_irq)
    );

    nes_ppu #(.ODD_SKIP(ODD_SKIP)) ppu (
        .clk(clk), .ce(dot_ce), .rst(rst), .soft_rst(soft_rst), .off(off_r),
        .reg_cs(cpu_ce && sel_ppu), .reg_rw(b_rw), .reg_a(b_addr[2:0]), .reg_d(b_dout), .reg_q(ppu_q),
        .nmi(nmi),
        .addr(p_addr), .pre_addr(p_pre), .pre_tog(chr_pre_tog), .pre_fast(chr_pre_fast), .din(p_din), .we(p_we), .waddr(p_waddr), .wdata(p_wdata),
        .pix_stb(pix_stb), .pix(pix), .pix_x(pix_x), .pix_y(pix_y),
        .dot(dot_w), .line(line_w), .odd(odd_w), .ren_o(ppu_ren), .spr16_o(ppu_spr16)
    );
    assign ppu_dot = dot_w;
    assign ppu_line = line_w;
endmodule
`default_nettype wire
