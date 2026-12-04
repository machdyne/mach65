/*
 * mach65 2600 -- the machine: the processor (m65 with decimal mode, as
 * the 6507: thirteen address lines, no interrupts), the TIA, the RIOT
 * with its 128 bytes, the cartridge's logic. The cartridge's image is
 * outside, on the ROM port; the `cfg_` inputs say what board it is,
 * and hold still from before reset is let go.
 *
 * `cc` is one colour clock. A processor cycle is three of them, and
 * its bus access comes on the clock after the third: so a read sees
 * the TIA as that clock left it, and a write is in place before the
 * next one (a26_tia.v). The RIOT counts on the cycle's first colour
 * clock. While the TIA holds RDY (WSYNC) the processor repeats its
 * read; each repeat is a bus access. The model (model/a2600.c) is the
 * same machine in C.
 *
 * The data bus keeps its last byte (`bus`): the lines a read does not
 * drive (most of the TIA's) return it.
 *
 * Off: the machine is as if without power, but the TIA's horizontal
 * count goes on, so a display that follows its lines keeps them. When
 * `off` goes away the machine starts at the next line's start, in the
 * state `rst` leaves it in: the model's power-on, to the colour clock.
 *
 * Sources: A26-FACTS bus.md (the 6507, the decode, the floating bus,
 * RDY), tia.md, riot.md, cartridge.md; MOS-HM (RDY).
 */
`default_nettype none
module a2600 (
    input  wire        clk,
    input  wire        cc,
    input  wire        rst,
    input  wire        soft_rst,    // a power cycle
    input  wire        off,
    output wire        running,
    input  wire [3:0]  cfg_scheme,  // a26_cart.v
    input  wire [2:0]  cfg_size2k,  // log2 of the image's size in 2 KB (3F)
    input  wire        cfg_sc,
    // controllers: bit 0 A, 1 B, 2 Select, 3 Start, 4 Up, 5 Down, 6 Left, 7 Right
    input  wire [7:0]  pad1,
    input  wire [7:0]  pad2,
    input  wire        sw_bw,       // the colour switch at black and white
    input  wire [1:0]  sw_diff,     // the difficulty switches at A (left, right)
    // the cartridge's image
    output wire [15:0] rom_addr,
    output wire        rom_cs,
    input  wire [7:0]  rom_data,
    // the picture: a pixel each colour clock
    output wire        pix_stb,
    output wire [8:0]  pix,         // bit 8 blank, else the colour register's bits 7 to 1 (bit 0 is 0)
    output wire [7:0]  pix_x,       // 0 to 159 while the line is drawn
    output wire [7:0]  hc,          // the colour clock the next `cc` makes, 0 to 227
    output wire [8:0]  fline,       // the line, counted from the one VSYNC began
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
    reg off_r = 1'b1;
    wire mrst = rst || soft_rst || off_r;
    assign running = !off_r;
    always @(posedge clk) begin
        if (rst || soft_rst || off) off_r <= 1'b1;
        else if (off_r && cc && hc == 8'd227) off_r <= 1'b0;    // starts with the next line
    end

    // ---- the cycle ----
    reg [1:0] ph;
    reg       acc;              // the access: the clock after the cycle's third colour clock
    wire      cpu_ce = acc;
    always @(posedge clk) begin
        acc <= !mrst && cc && ph == 2'd2;
        if (mrst) ph <= 2'd0;
        else if (cc) ph <= (ph == 2'd2) ? 2'd0 : ph + 2'd1;
    end

    // ---- the processor ----
    wire [15:0] c_addr;
    wire        c_rw;
    wire [7:0]  c_dout;
    reg  [7:0]  din;
    wire        wsync;
    m65 #(.DECIMAL(1), .ANE_CONST(8'hee), .LXA_CONST(8'hee)) cpu (
        // RDY holds read cycles only: a write goes on, and the processor stops at its next read
        // (as the NMOS 6502 does; model/a2600.c rd() and wr()). An INC WSYNC writes twice.
        .clk(clk), .ce(cpu_ce), .rdy(!wsync || !c_rw), .rst(mrst), .res(1'b0), .nmi(1'b0), .irq(1'b0),
        .addr(c_addr), .rw(c_rw), .dout(c_dout), .din(din),
        .sync(), .jammed(jammed)
    );
    wire [12:0] a = c_addr[12:0];
    wire        sel_cart = a[12];
    wire        sel_tia  = !a[12] && !a[7];
    wire        sel_ram  = !a[12] && a[7] && !a[9];
    wire        sel_io   = !a[12] && a[7] && a[9];

    reg [7:0] bus;              // the data bus's last byte
    reg [7:0] ram [0:127];
    integer i0;
    initial for (i0 = 0; i0 < 128; i0 = i0 + 1) ram[i0] = 8'd0;

    // ---- the TIA ----
    wire [7:0] tia_q;
    wire [4:0] level;
    a26_tia tia (
        .clk(clk), .rst(mrst), .cc(cc),
        .we(cpu_ce && sel_tia && !c_rw), .wreg(a[5:0]), .wdata(c_dout),
        .rreg(a[3:0]), .bus(bus), .rdata(tia_q), .wsync_o(wsync),
        .fire_pin({!(pad2[0] || pad2[1]), !(pad1[0] || pad1[1])}),
        .out_q(pix), .hc_o(hc), .fline_o(fline), .level(level)
    );
    // the pixel the clock just made, on the clock after it
    reg [7:0] px;
    reg       ps;
    always @(posedge clk) begin
        if (cc) px <= hc - 8'd68;
        ps <= cc && running;
    end
    assign pix_stb = ps;
    assign pix_x = px;

    // ---- the RIOT ----
    wire [7:0] riot_q;
    wire [7:0] sw_a = { !pad1[7], !pad1[6], !pad1[5], !pad1[4], !pad2[7], !pad2[6], !pad2[5], !pad2[4] };
    wire [7:0] pins_b = { sw_diff[1], sw_diff[0], 2'b11, !sw_bw, 1'b1, !pad1[2], !pad1[3] };
    a26_riot riot (
        .clk(clk), .rst(mrst), .tick(cc && ph == 2'd0), .acc(cpu_ce), .sel(sel_io), .we(!c_rw),
        .addr(a[4:0]), .wdata(c_dout), .rdata(riot_q), .sw_a(sw_a), .pins_b(pins_b)
    );

    // ---- the cartridge ----
    wire [7:0] cart_q;
    a26_cart cart (
        .clk(clk), .rst(mrst), .scheme(cfg_scheme), .sc(cfg_sc), .size2k(cfg_size2k),
        .acc(cpu_ce && sel_cart), .we(!c_rw), .off(a[11:0]), .wdata(c_dout), .bus(bus),
        .wr3f(cpu_ce && !c_rw && !a[12] && !a[7] && !a[6]),
        .rom_addr(rom_addr), .rom_data(rom_data), .q(cart_q)
    );
    assign rom_cs = running && sel_cart;

    always @(*) begin
        if (sel_cart) din = cart_q;
        else if (sel_tia) din = tia_q;
        else if (sel_ram) din = ram[a[6:0]];
        else din = riot_q;
    end

    always @(posedge clk) begin
        if (mrst) bus <= 8'd0;
        else if (cpu_ce) begin
            bus <= c_rw ? din : c_dout;
            if (sel_ram && !c_rw) ram[a[6:0]] <= c_dout;
        end
    end

    // ---- the sound: 0 to 30, scaled to 16 bits ----
    // (taken the clock after the access, so that a volume written by it counts, as in the model)
    reg [15:0] snd_r;
    reg        snd_stb_r;
    always @(posedge clk) begin
        snd_stb_r <= cpu_ce;
        if (snd_stb_r) snd_r <= {level, 11'd0} - {5'd0, level, 6'd0};   // level x 1984
    end
    reg snd_stb_d;
    always @(posedge clk) snd_stb_d <= snd_stb_r;
    assign snd = snd_r;
    assign snd_stb = snd_stb_d;

    assign dbg_ce = cpu_ce;
    assign dbg_addr = c_addr;
    assign dbg_rw = c_rw;
    assign dbg_dout = c_dout;
    assign dbg_din = din;
endmodule
`default_nettype wire
