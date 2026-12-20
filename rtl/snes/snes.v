/*
 * mach65 -- the SNES in gateware: the processor (m816) and the rest of
 * its chip -- the memory map and access speeds, the line and frame
 * counters, the interrupt timers, the multiplier and divider, DMA and
 * HDMA, the pads -- and the picture unit (snes_ppu.v). Work RAM, the
 * cartridge's ROM and its SRAM are in main memory, outside.
 *
 * It follows model/snes.c, which says what happens at which master
 * clock; sim/snes_tb.cpp runs the two side by side and compares every
 * processor cycle (when it happens, where, what) and every dot of
 * picture.
 *
 * Time: `mce` is one master clock (21.477 MHz on average). A processor
 * cycle is 6, 8 or 12 of them by its address and ends with its read
 * or write. Three things stop the processor and DMA while a cycle is
 * under way: the memory refresh (40 master clocks after h = 538), HDMA
 * (after h = 1104 of lines 0-224, and its start after h = 12 of line
 * 0), and DMA (between cycles: after the opcode fetch that follows the
 * write to 420Bh, before that cycle ends). As in the model, the clock
 * at which a stall starts still counts toward the cycle, and a cycle's
 * read or write is never before a stall is over.
 *
 * Main memory: a byte port. `mem_req` for one clock with `mem_we`,
 * `mem_addr` and `mem_d`; a read's byte is on `mem_q` in the clock
 * that ends MEMLAT clocks after the one that set `mem_req`. The
 * processor's read is asked for at its cycle's third master clock (its
 * address has settled two clocks after the cycle before ended), at
 * once, so main memory must answer within the shortest cycle's
 * remaining three: with MEMLAT 3, the processor takes `mem_q` as it
 * comes. Requests are at least two clocks apart (sh_sdram2x wants
 * that): writes and DMA's and HDMA's reads wait for a free clock, and
 * for one in which the processor cannot ask in the next. After them
 * the sound unit's RAM (it has the rest of its cycle to wait), then
 * the SDRAM's refreshes: nine asked for from each line's memory
 * refresh on (`mem_rf` with `mem_req`), which go out while the
 * processor waits there.
 *
 *   0000000h-001FFFFh  work RAM
 *   0040000h-005FFFFh  the cartridge's SRAM
 *   0080000h-008FFFFh  the sound unit's RAM
 *   1000000h-          the cartridge's ROM
 *
 * The picture unit's registers are read and written in the clock of
 * the access itself, as the model has them.
 *
 * Not here, as in the model: the sound side (its four ports answer
 * AAh BBh 0 0, as its boot program does when it is ready), cartridge
 * chips. Not as in the model (docs/snes.md): the processor's read of
 * main memory is asked for before an HDMA that comes in its cycle, so
 * if that HDMA writes the same byte (B to A), the processor reads the
 * old one; DMA between work RAM and its own port (the real chip cannot
 * do it either).
 *
 * Sources: SNESDEV (timing, memory map, MMIO, DMA pages), WDC-816.
 */
`default_nettype none
module snes #(
    parameter MEMLAT = 3
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        mce,
    input  wire [15:0] pad0,
    input  wire [15:0] pad1,
    // the cartridge, as the loader found it
    input  wire        hirom,
    input  wire [24:0] rom_size,
    input  wire [24:0] rom_mask,
    input  wire [16:0] sram_mask,
    input  wire        sram_en,
    // main memory
    output reg         mem_req,
    output reg         mem_we,
    output reg  [24:0] mem_addr,
    output reg  [7:0]  mem_d,
    input  wire [7:0]  mem_q,
    output reg         mem_rf,          // with mem_req: a refresh of the SDRAM
    // another's byte of main memory, taken when nothing of the machine's
    // wants the clock (the I/O processor's reads of the cartridge RAM,
    // for saves): x_req held until x_ack; a read's byte on x_q with it
    input  wire        x_req,
    input  wire        x_we,
    input  wire [24:0] x_addr,
    input  wire [7:0]  x_d,
    output reg  [7:0]  x_q,
    output reg         x_ack,
    // the picture: a line's dots as they are made
    output wire        pix_we,
    output wire [7:0]  pix_x,
    output wire [7:0]  pix_line,        // the frame's line - 1: 0..238
    output wire [14:0] pix,
    output wire        frame_start,     // the first line after the picture
    output wire [8:0]  vid_dot,         // where the machine is, for the display: h / 4
    output wire [8:0]  vid_line,
    // for the bench: the processor's cycle, at its read or write
    output reg         dbg_cyc,
    output reg  [23:0] dbg_addr,
    output reg         dbg_wr,
    output reg         dbg_io,
    output reg  [7:0]  dbg_data,
    output reg  [8:0]  dbg_v,
    output reg  [10:0] dbg_h,
    // for the bench: the sound processor's cycles, at their ends
    output wire        dbg_acyc,
    output wire [15:0] dbg_aaddr,
    output wire [1:0]  dbg_akind,
    output wire [7:0]  dbg_adata,
    output wire        dbg_alate,
    // the sound, 32,000 samples a second
    output wire        snd_stb,
    output wire signed [15:0] snd_l,
    output wire signed [15:0] snd_r
);
    integer i;

    // ---------------------------------------------------------------
    // the line and frame counters, a master clock at a time; the
    // events belong to the master clock about to happen (h_n, v_n)
    reg  [10:0] h;
    reg  [8:0]  v;
    reg         field;
    wire [7:0]  setini;
    wire [8:0]  vstart = setini[2] ? 9'd240 : 9'd225;
    wire [10:0] line_len = (v == 9'd240 && field && !setini[0]) ? 11'd1360 : 11'd1364;
    wire        wrap_h = (h + 11'd1 == line_len);
    wire        wrap_v = wrap_h && v == 9'd261;
    wire [10:0] h_n = wrap_h ? 11'd0 : h + 11'd1;
    wire [8:0]  v_n = wrap_h ? (wrap_v ? 9'd0 : v + 9'd1) : v;
    wire        field_n = (mce && wrap_v) ? !field : field;
    assign vid_dot = h[10:2];
    assign vid_line = v;
    reg  [8:0]  lines;

    wire ev_vbl     = mce && h_n == 11'd2 && v_n == vstart;
    wire ev_vbl_end = mce && h_n == 11'd2 && v_n == 9'd0;
    wire ev_joy     = mce && h_n == 11'd130 && v_n == vstart;
    wire ev_line    = mce && h_n == 11'd88 && v_n >= 9'd1 && v_n <= lines;
    wire ev_hinit   = mce && h_n == 11'd12 && v_n == 9'd0;
    wire ev_refresh = mce && h_n == 11'd538;
    wire ev_hline   = mce && h_n == 11'd1104 && v_n < vstart;
    assign frame_start = ev_vbl;

    // ---------------------------------------------------------------
    // the processor
    // The address as the core makes it (ca_live), and the same a clock
    // later (ca): it has settled two clocks after `ce`, the cycle's read
    // is asked for from ca_live at its third master clock, and
    // everything at the cycle's end uses ca, which is then the same
    // and keeps the core's adders out of that path.
    wire [23:0] ca_live;
    reg  [23:0] ca;
    always @(posedge clk) ca <= ca_live;
    wire        crw, cvda, cvpa, csync;
    wire [7:0]  cdout;
    reg         cpu_ce;
    reg  [7:0]  cpu_din;
    reg         nmi_line, irq_line;
    m816 cpu (
        .clk(clk), .ce(cpu_ce), .rst(rst), .res(1'b0), .nmi(nmi_line), .irq(irq_line),
        .addr(ca_live), .rw(crw), .dout(cdout), .din(cpu_din),
        .vda(cvda), .vpa(cvpa), .vpb(), .mlb(), .e_out(), .sync(csync), .waiting()
    );
    wire cio = !cvda && !cvpa;

    // ---------------------------------------------------------------
    // registers of the processor's chip
    reg  [7:0]  nmitimen, wrio, wrmpya;
    reg         memsel;
    reg  [15:0] wrdiv, rddiv, rdmpy;
    // The divider: two quotient bits a clock, eight clocks from the
    // write to 4206h. The model has the answer at once; a program can
    // read it four processor cycles after the write at the soonest
    // (the next instruction's opcode and address bytes first), some
    // 28 clocks, so no program sees the difference. (One divide in one
    // clock held the machine to 10 MHz.)
    reg  [3:0]  dv_cnt;
    reg  [15:0] dv_q;
    reg  [7:0]  dv_r, dv_d;
    wire [8:0]  dv_t1 = {dv_r, dv_q[15]};
    wire        dv_b1 = dv_t1 >= {1'b0, dv_d};
    wire [7:0]  dv_r1 = dv_b1 ? dv_t1[7:0] - dv_d : dv_t1[7:0];
    wire [8:0]  dv_t2 = {dv_r1, dv_q[14]};
    wire        dv_b2 = dv_t2 >= {1'b0, dv_d};
    wire [7:0]  dv_r2 = dv_b2 ? dv_t2[7:0] - dv_d : dv_t2[7:0];
    reg  [8:0]  htime, vtime;
    reg  [7:0]  mdmaen, hdmaen;
    reg         nmi_flag, irq_flag, vblank, joy_busy;
    reg  [12:0] joy_cnt;
    reg  [15:0] joy_auto0, joy_auto1;
    reg         joyout;
    reg  [4:0]  joy_sh0, joy_sh1;
    reg  [7:0]  mdr;
    reg         dma_pending;
    reg  [16:0] wmadd;

    // DMA's channels
    // (registers, not memories: Yosys would share the read ports of a
    // memory, and with das[dch] and das[n_ch] sharing one, n_ch's
    // address would depend on itself, a loop that is not in the design)
    (* mem2reg *) reg  [7:0]  dmap [0:7];
    (* mem2reg *) reg  [7:0]  bbad [0:7];
    (* mem2reg *) reg  [7:0]  a1b [0:7];
    (* mem2reg *) reg  [7:0]  dasb [0:7];
    (* mem2reg *) reg  [7:0]  nltr [0:7];
    (* mem2reg *) reg  [7:0]  dunused [0:7];
    (* mem2reg *) reg  [15:0] a1t [0:7];
    (* mem2reg *) reg  [15:0] das [0:7];
    (* mem2reg *) reg  [15:0] a2a [0:7];
    reg  [7:0]  hdone, hdo;

    // ---------------------------------------------------------------
    // the memory map
    function [3:0] speed;               // master clocks of a cycle at this address
        input [23:0] a;
        input        ms;
        begin
            if (!a[22]) begin
                if (a[15:0] < 16'h2000) speed = 4'd8;
                else if (a[15:0] < 16'h4000) speed = 4'd6;
                else if (a[15:0] < 16'h4200) speed = 4'd12;
                else if (a[15:0] < 16'h6000) speed = 4'd6;
                else if (a[15:0] < 16'h8000) speed = 4'd8;
                else speed = (a[23] && ms) ? 4'd6 : 4'd8;
            end else speed = (a[23] && ms) ? 4'd6 : 4'd8;
        end
    endfunction

    // where an A-bus address lands
    localparam [2:0] T_OPEN = 3'd0, T_MEM = 3'd1, T_B = 3'd2, T_JOY = 3'd3, T_REG = 3'd4, T_DMA = 3'd5;
    wire [24:0] half = (rom_mask >> 1) + 25'd1;
    function [24:0] rom_ix;             // a size that is not a power of two: past it, the half below
        input [24:0] ix;
        reg   [24:0] m;
        begin
            m = ix & rom_mask;
            rom_ix = (m >= rom_size) ? m - half : m;
        end
    endfunction
    function [27:0] decode;             // {target, main memory address}
        input [23:0] a;
        reg [7:0]  b;
        reg [15:0] o;
        begin
            b = a[23:16]; o = a[15:0];
            decode = {T_OPEN, 25'd0};
            if (b == 8'h7e || b == 8'h7f) decode = {T_MEM, 8'd0, b[0], o};
            else if (!b[6] && o < 16'h2000) decode = {T_MEM, 9'd0, o};
            else if (!b[6] && o >= 16'h2100 && o < 16'h2200) decode = {T_B, 25'd0};
            else if (!b[6] && (o == 16'h4016 || o == 16'h4017)) decode = {T_JOY, 25'd0};
            else if (!b[6] && o >= 16'h4200 && o < 16'h4220) decode = {T_REG, 25'd0};
            else if (!b[6] && o >= 16'h4300 && o < 16'h4380) decode = {T_DMA, 25'd0};
            else if (rom_size != 25'd0) begin
                if (hirom) begin
                    if (b[6:0] >= 7'h20 && b[6:0] < 7'h40 && o >= 16'h6000 && o < 16'h8000 && sram_en)
                        decode = {T_MEM, 25'h0040000 | ({7'd0, b[4:0], o[12:0]} & {8'd0, sram_mask})};
                    else if (b[6] || o[15])
                        decode = {T_MEM, 25'h1000000 | rom_ix({3'd0, b[5:0], o})};
                end else begin
                    if (b[6:0] >= 7'h70 && b[6:0] < 7'h7e && !o[15] && sram_en)
                        decode = {T_MEM, 25'h0040000 | ({6'd0, b[3:0], o[14:0]} & {8'd0, sram_mask})};
                    else if (b[6] || o[15])
                        decode = {T_MEM, 25'h1000000 | rom_ix({3'd0, b[6:0], o[14:0]})};
                end
            end
        end
    endfunction

    // ---------------------------------------------------------------
    // the picture unit: its registers read and written in the clock of
    // the access (by the processor, DMA or HDMA)
    reg         b_wr, b_rd;              // combinational, below
    reg  [7:0]  b_ra, b_wa, b_wd;
    wire [7:0]  ppu_q;
    snes_ppu ppu (
        .clk(clk), .rst(rst), .mce(mce), .h_n(h_n), .v_n(v_n), .field(field_n), .wrap_h(mce && wrap_h),
        .ev_line(ev_line), .ev_vbl(ev_vbl), .vblank(vblank_n),
        .wr(b_wr && b_wa < 8'h40), .wa(b_wa[5:0]), .wd(b_wd),
        .rd(b_rd && b_ra < 8'h40), .ra(b_ra[5:0]), .q(ppu_q), .mdr(mdr),
        .setini(setini),
        .pix_we(pix_we), .pix_x(pix_x), .pix_line(pix_line), .pix(pix)
    );
    // the sound unit: its ports written in the clock of the access, its
    // RAM in main memory (below)
    wire [31:0] apu_q;
    wire        a_mreq, a_mwe, a_grant, a_mrv;
    wire [24:0] a_maddr;
    wire [7:0]  a_md;
    reg  [MEMLAT:0] who_a;
    assign a_mrv = who_a[MEMLAT-1];
    apu apu (
        .clk(clk), .rst(rst), .mce(mce),
        .cwr(b_wr && b_wa[7:6] == 2'b01), .cwa(b_wa[1:0]), .cwd(b_wd), .cout(apu_q),
        .mreq(a_mreq), .mwe(a_mwe), .maddr(a_maddr), .md(a_md), .mgrant(a_grant), .mrv(a_mrv), .mq(mem_q),
        .late(dbg_alate), .snd_stb(snd_stb), .snd_l(snd_l), .snd_r(snd_r),
        .dbg_cyc(dbg_acyc), .dbg_addr(dbg_aaddr), .dbg_kind(dbg_akind), .dbg_data(dbg_adata));
    // a B-bus read: what it gives (WMDATA: from main memory)
    function [7:0] b_val;
        input [7:0] r;
        input [7:0] pq, mq, md;
        begin
            if (r < 8'h40) b_val = pq;
            else if (r < 8'h80) b_val = apu_q[{r[1:0], 3'b000} +: 8];
            else if (r == 8'h80) b_val = mq;
            else b_val = md;
        end
    endfunction

    // ---------------------------------------------------------------
    // the stall engines. While one is busy (`stall`), the processor's
    // cycle and DMA's steps do not count.
    reg  [5:0]  ref_cnt;
    wire        ref_busy = ref_cnt != 6'd0;
    wire [5:0]  ref_cnt_n = ev_refresh ? 6'd40 : (mce && ref_busy) ? ref_cnt - 6'd1 : ref_cnt;

    // HDMA: steps of so many master clocks
    localparam [2:0] H_IDLE = 3'd0, H_OVER = 3'd1, H_CHAN = 3'd2, H_XFER = 3'd3, H_ENTRY = 3'd4, H_IND = 3'd5;
    reg  [2:0]  hst;
    reg         hinit;                   // the frame's start, not a line
    reg  [2:0]  hch;
    reg  [1:0]  hk;
    reg  [4:0]  hcnt;
    wire        hdma_busy = hst != H_IDLE;
    wire [4:0]  hcnt_n = mce ? hcnt - 5'd1 : hcnt;
    wire        h_end = hdma_busy && mce && hcnt == 5'd1;   // the step's last master clock

    // the channels after one: the next one HDMA has work for
    function [3:0] next_ch;              // {found, channel}
        input [2:0] from;                // the first one to look at
        input       first;               // from itself (else the one after)
        input       init;
        reg [3:0] k;
        reg       f;
        begin
            next_ch = 4'd0; f = 1'b0;
            for (k = 0; k < 8; k = k + 1)
                if (!f && ((first && k >= from) || (!first && k > from)) &&
                    hdmaen[k[2:0]] && (init || !hdone[k[2:0]])) begin
                    next_ch = {1'b1, k[2:0]}; f = 1'b1;
                end
        end
    endfunction

    // DMA
    localparam [1:0] D_IDLE = 2'd0, D_OVER = 2'd1, D_CHAN = 2'd2, D_BYTE = 2'd3;
    reg  [1:0]  dst;
    reg  [2:0]  dch;
    reg  [1:0]  dk;
    reg  [3:0]  dcnt;
    function [3:0] next_dch;             // {found, channel}: the first asked for, from `from` on
        input [2:0] from;
        input [7:0] en;
        reg [3:0] k;
        reg       f;
        begin
            next_dch = 4'd0; f = 1'b0;
            for (k = 0; k < 8; k = k + 1)
                if (!f && k >= from && en[k[2:0]]) begin next_dch = {1'b1, k[2:0]}; f = 1'b1; end
        end
    endfunction

    // the transfer patterns: B-bus offsets, and HDMA's bytes a line
    function [1:0] pat_off;
        input [2:0] p;
        input [1:0] k;
        begin
            case (p)
            3'd1, 3'd5: pat_off = {1'b0, k[0]};
            3'd3, 3'd7: pat_off = {1'b0, k[1]};
            3'd4: pat_off = k;
            default: pat_off = 2'd0;
            endcase
        end
    endfunction
    function [2:0] pat_len;
        input [2:0] p;
        begin
            case (p)
            3'd0: pat_len = 3'd1;
            3'd1, 3'd2, 3'd6: pat_len = 3'd2;
            default: pat_len = 3'd4;
            endcase
        end
    endfunction

    // ---------------------------------------------------------------
    // HDMA's next step. Its steps, each so many master clocks, the
    // step's byte moved (or its entry taken) at its end:
    //   a line:   OVER 18, then for each channel with work: CHAN 8,
    //             XFER 8 for each byte if it writes this line, then
    //             (if its count ran out) ENTRY 8 and, indirect, IND 16
    //   the frame's start: for each channel switched on: CHAN 8,
    //             ENTRY 8, IND 16
    // which is what the model's sums come to.
    reg  [2:0]  hst_n;
    reg  [2:0]  hch_n;
    reg  [1:0]  hk_n;
    reg  [4:0]  hcnt_set;
    reg         h_newstep, h_xfer, h_dec, h_entry_end, h_ind_end;
    reg  [3:0]  nc;
    wire [2:0]  hlen = pat_len(dmap[hch][2:0]);
    wire [6:0]  hcount_dec = nltr[hch][6:0] - 7'd1;
    always @* begin
        hst_n = hst; hch_n = hch; hk_n = hk; hcnt_set = 5'd0; h_newstep = 1'b0;
        h_xfer = 1'b0; h_dec = 1'b0; h_entry_end = 1'b0; h_ind_end = 1'b0; nc = 4'd0;
        if (!hdma_busy) begin
            if (ev_hinit) begin
                nc = next_ch(3'd0, 1'b1, 1'b1);
                if (nc[3]) begin hst_n = H_CHAN; hch_n = nc[2:0]; hcnt_set = 5'd8; h_newstep = 1'b1; end
            end else if (ev_hline && |(hdmaen & ~hdone)) begin
                hst_n = H_OVER; hcnt_set = 5'd18; h_newstep = 1'b1;
            end
        end else if (h_end) begin
            // where the channel goes after its bytes (or none): count down, maybe a new entry
            case (hst)
            H_OVER: begin
                nc = next_ch(3'd0, 1'b1, 1'b0);
                hst_n = H_CHAN; hch_n = nc[2:0]; hcnt_set = 5'd8; h_newstep = 1'b1;
            end
            H_CHAN, H_XFER: begin
                if (hst == H_XFER) h_xfer = 1'b1;
                if (hinit) begin hst_n = H_ENTRY; hcnt_set = 5'd8; h_newstep = 1'b1; end
                else if ((hst == H_CHAN && hdo[hch]) || (hst == H_XFER && {1'b0, hk} + 3'd1 < hlen)) begin
                    hst_n = H_XFER; hk_n = (hst == H_CHAN) ? 2'd0 : hk + 2'd1; hcnt_set = 5'd8; h_newstep = 1'b1;
                end else begin
                    h_dec = 1'b1;
                    if (hcount_dec == 7'd0) begin hst_n = H_ENTRY; hcnt_set = 5'd8; h_newstep = 1'b1; end
                    else begin
                        nc = next_ch(hch, 1'b0, 1'b0);
                        if (nc[3]) begin hst_n = H_CHAN; hch_n = nc[2:0]; hcnt_set = 5'd8; h_newstep = 1'b1; end
                        else hst_n = H_IDLE;
                    end
                end
            end
            H_ENTRY: begin
                h_entry_end = 1'b1;
                if (eng_mq != 8'd0 && dmap[hch][6]) begin hst_n = H_IND; hcnt_set = 5'd16; h_newstep = 1'b1; end
                else begin
                    nc = next_ch(hch, 1'b0, hinit);
                    if (nc[3]) begin hst_n = H_CHAN; hch_n = nc[2:0]; hcnt_set = 5'd8; h_newstep = 1'b1; end
                    else hst_n = H_IDLE;
                end
            end
            default: begin                // H_IND
                h_ind_end = 1'b1;
                nc = next_ch(hch, 1'b0, hinit);
                if (nc[3]) begin hst_n = H_CHAN; hch_n = nc[2:0]; hcnt_set = 5'd8; h_newstep = 1'b1; end
                else hst_n = H_IDLE;
            end
            endcase
        end
    end
    wire stall   = ref_busy || hdma_busy;
    wire stall_n = (ref_cnt_n != 6'd0) || (hst_n != H_IDLE);

    // ---------------------------------------------------------------
    // the processor's cycle
    reg  [3:0]  cyc_el;
    reg         cyc_hold;                // its fetch is done; DMA runs before the cycle ends
    reg  [7:0]  held_din;
    wire [3:0]  cyc_len = cio ? 4'd6 : speed(ca, memsel);
    wire        cpu_count = mce && !stall && dst == D_IDLE && !cyc_hold;
    wire [3:0]  cyc_el_n = cpu_count ? cyc_el + 4'd1 : cyc_el;
    wire        cpu_access = mce && dst == D_IDLE && !cyc_hold && cyc_el_n >= cyc_len && !stall_n;

    // DMA's steps: OVER 8, then for each channel asked for: CHAN 8,
    // BYTE 8 until its count runs out
    wire        dma_count = mce && !stall && dst != D_IDLE;
    wire [3:0]  dcnt_n = dma_count ? dcnt - 4'd1 : dcnt;
    wire        d_end = mce && dst != D_IDLE && dcnt_n == 4'd0 && !stall_n;
    reg  [1:0]  dst_n;
    reg  [2:0]  dch_n;
    reg         d_xfer, d_chan_done;
    reg  [3:0]  dn;
    wire [7:0]  mdmaen_left = mdmaen & ~(8'd1 << dch);
    always @* begin
        dst_n = dst; dch_n = dch; d_xfer = 1'b0; d_chan_done = 1'b0; dn = 4'd0;
        if (d_end) case (dst)
            D_OVER: begin
                dn = next_dch(3'd0, mdmaen);
                if (dn[3]) begin dst_n = D_CHAN; dch_n = dn[2:0]; end else dst_n = D_IDLE;
            end
            D_CHAN: dst_n = D_BYTE;
            D_BYTE: begin
                d_xfer = 1'b1;
                if (das[dch] == 16'd1) begin
                    d_chan_done = 1'b1;
                    dn = next_dch(dch, mdmaen_left);
                    if (dn[3]) begin dst_n = D_CHAN; dch_n = dn[2:0]; end else dst_n = D_IDLE;
                end
            end
            default: ;
        endcase
    end
    wire dma_done = d_end && dst_n == D_IDLE;
    wire d_newstep = d_end && dst_n != D_IDLE;

    // ---------------------------------------------------------------
    // the processor's access and the engines' bytes
    wire [27:0] cdec = decode(ca);
    wire [2:0]  ct = cdec[27:25];
    wire [7:0]  cb = ca[7:0];
    wire        c_wm = ct == T_B && cb == 8'h80;
    wire [27:0] cdec_live = decode(ca_live);
    wire        c_wm_live = cdec_live[27:25] == T_B && ca_live[7:0] == 8'h80;
    // the engine's byte: HDMA's while it is busy, else DMA's
    wire        e_h = hdma_busy;
    wire [2:0]  e_ch = e_h ? hch : dch;
    wire [7:0]  e_dmap = dmap[e_ch];
    wire [23:0] e_a = e_h ? (e_dmap[6] ? {dasb[e_ch], das[e_ch]} : {a1b[e_ch], a2a[e_ch]}) : {a1b[e_ch], a1t[e_ch]};
    wire [7:0]  e_b = bbad[e_ch] + {6'd0, pat_off(e_dmap[2:0], e_h ? hk : dk)};
    wire [27:0] edec = decode(e_a);
    wire        e_amem = edec[27:25] == T_MEM;
    wire        e_dir = e_dmap[7];            // 1: B to A
    reg  [1:0]  dk_next;
    always @* dk_next = (dst == D_BYTE && d_end && !d_chan_done) ? dk + 2'd1 : 2'd0;

    // A step's read is asked for the clock after the step begins, from
    // the registers as the step has them (its byte's address, the
    // table's), not from the next state in the clock it is decided:
    // that path was too long. The byte is wanted at the step's end.
    // DMA's byte, from its own channel (HDMA may have begun meanwhile):
    wire [7:0]  d_dmap = dmap[dch];
    wire [27:0] ddec = decode({a1b[dch], a1t[dch]});
    wire [7:0]  d_b = bbad[dch] + {6'd0, pat_off(d_dmap[2:0], dk)};
    // HDMA's table: the entry and the indirect address's first byte
    // (by then its address has moved past the entry), its second
    wire [27:0] tdec = decode({a1b[hch], a2a[hch]});
    wire [27:0] ind2_dec = decode({a1b[hch], a2a[hch] + 16'd1});
    reg         hq_pend, dq_pend;

    // main memory
    reg  [MEMLAT:0] who_c, who_e, who_x;
    reg         x_pend;
    reg  [7:0]  cpu_mq, eng_mq, ind_lo;
    reg         rq_w, rq_e;
    reg  [24:0] rq_wa, rq_ea;
    reg  [7:0]  rq_wd;

    // The processor asks for its read at once, in the clock it may:
    // nothing else may go out in that clock or the one before.
    wire        c_rdreq = cpu_count && cyc_el == 4'd2 && !cio && crw && (cdec_live[27:25] == T_MEM || c_wm_live);
    wire        cpu_may_n = !stall_n && dst_n == D_IDLE && !(cyc_hold && !dma_done) && dst == D_IDLE;
    wire        cpu_near = cpu_may_n && (cyc_el == 4'd2 || cyc_el_n == 4'd2);
    wire        arb_ok = !mem_req && !c_rdreq && !cpu_near;
    // the sound unit's queue: taken when nothing before it wants this clock
    assign a_grant = arb_ok && !rq_w && !rq_e && a_mreq;
    reg  [3:0]  rf_left;                // refreshes still to ask for this line
    wire        cpu_live = who_c[MEMLAT-1];
    wire [7:0]  cpu_mv = cpu_live ? mem_q : cpu_mq;

    // what the processor reads at its access: the flags as this clock's events leave them
    wire        vblank_n = ev_vbl ? 1'b1 : ev_vbl_end ? 1'b0 : vblank;
    wire        hb_n = (h_n >= 11'd1096) || (h_n < 11'd4);
    wire        nf_n = ev_vbl ? 1'b1 : ev_vbl_end ? 1'b0 : nmi_flag;
    wire [8:0]  dot_n = h_n[10:2];
    wire        irq_hit = mce && h_n[1:0] == 2'd0 && dot_n <= 9'd339 && (
                    (nmitimen[5:4] == 2'd1 && dot_n == htime) ||
                    (nmitimen[5:4] == 2'd2 && v_n == vtime && dot_n == 9'd0) ||
                    (nmitimen[5:4] == 2'd3 && v_n == vtime && dot_n == htime));
    wire        irf_n = irq_hit ? 1'b1 : irq_flag;
    wire        joy_start = ev_joy && nmitimen[0];
    wire        joy_busy_n = joy_start ? 1'b1 : (joy_busy && mce && joy_cnt == 13'd1) ? 1'b0 : joy_busy;
    reg  [7:0]  reg_rd;
    always @* begin
        case (ca[4:0])
        5'h10: reg_rd = {nf_n, mdr[6:4], 4'd2};
        5'h11: reg_rd = {irf_n, mdr[6:0]};
        5'h12: reg_rd = {vblank_n, hb_n, mdr[5:1], joy_busy_n};
        5'h13: reg_rd = wrio;
        5'h14: reg_rd = rddiv[7:0];
        5'h15: reg_rd = rddiv[15:8];
        5'h16: reg_rd = rdmpy[7:0];
        5'h17: reg_rd = rdmpy[15:8];
        5'h18: reg_rd = joy_auto0[7:0];
        5'h19: reg_rd = joy_auto0[15:8];
        5'h1a: reg_rd = joy_auto1[7:0];
        5'h1b: reg_rd = joy_auto1[15:8];
        5'h1c, 5'h1d, 5'h1e, 5'h1f: reg_rd = 8'd0;
        default: reg_rd = mdr;
        endcase
    end
    reg [7:0] dma_rd;
    always @* begin
        case (ca[3:0])
        4'h0: dma_rd = dmap[ca[6:4]];
        4'h1: dma_rd = bbad[ca[6:4]];
        4'h2: dma_rd = a1t[ca[6:4]][7:0];
        4'h3: dma_rd = a1t[ca[6:4]][15:8];
        4'h4: dma_rd = a1b[ca[6:4]];
        4'h5: dma_rd = das[ca[6:4]][7:0];
        4'h6: dma_rd = das[ca[6:4]][15:8];
        4'h7: dma_rd = dasb[ca[6:4]];
        4'h8: dma_rd = a2a[ca[6:4]][7:0];
        4'h9: dma_rd = a2a[ca[6:4]][15:8];
        4'ha: dma_rd = nltr[ca[6:4]];
        4'hb, 4'hf: dma_rd = dunused[ca[6:4]];
        default: dma_rd = mdr;
        endcase
    end
    wire [4:0]  jsh = ca[0] ? joy_sh1 : joy_sh0;
    wire [15:0] jpad = ca[0] ? pad1 : pad0;
    wire        jbit = jsh[4] ? 1'b1 : jpad[4'd15 - jsh[3:0]];
    reg  [7:0]  c_rd;
    always @* begin
        case (ct)
        T_MEM:  c_rd = cpu_mv;
        T_B:    c_rd = b_val(cb, ppu_q, cpu_mv, mdr);
        T_JOY:  c_rd = ca[0] ? {mdr[7:5], 3'b111, jbit} : {mdr[7:2], 1'b0, jbit};
        T_REG:  c_rd = reg_rd;
        T_DMA:  c_rd = dma_rd;
        default: c_rd = mdr;
        endcase
    end
    // an engine's byte: the A side's read (DMA may not read I/O: open bus), the B side's
    wire [7:0]  e_arv = e_amem ? eng_mq : mdr;
    wire [7:0]  e_brv = b_val(e_b, ppu_q, eng_mq, mdr);
    wire        e_byte = d_xfer || h_xfer;
    wire [7:0]  e_val = e_dir ? e_brv : e_arv;

    // the B bus this clock: the processor's access, or an engine's byte
    wire        c_rdacc = cpu_access && crw && !cio;
    wire        c_wracc = cpu_access && !crw;
    always @* begin
        b_wr = 1'b0; b_rd = 1'b0; b_ra = cb; b_wa = cb; b_wd = cdout;
        if (e_byte) begin
            if (e_dir) begin b_rd = 1'b1; b_ra = e_b; end
            else begin b_wr = 1'b1; b_wa = e_b; b_wd = e_arv; end
        end else begin
            if (c_rdacc && ct == T_B) b_rd = 1'b1;
            if (c_wracc && ct == T_B) b_wr = 1'b1;
        end
    end

    // the interrupt lines after this clock: its events, then the access's own effects
    wire        nmi_flag_after = (c_rdacc && ct == T_REG && ca[4:0] == 5'h10) ? 1'b0 : nf_n;
    wire [7:0]  nmt_after = (c_wracc && ct == T_REG && ca[4:0] == 5'h00) ? cdout : nmitimen;
    wire        irq_flag_after = (c_rdacc && ct == T_REG && ca[4:0] == 5'h11) ? 1'b0 :
                                 (c_wracc && ct == T_REG && ca[4:0] == 5'h00 && !(|cdout[5:4])) ? 1'b0 : irf_n;

    // B-bus side effects outside the picture unit: the work RAM port and the sound ports
    task b_side;
        input       wr;
        input [7:0] r;
        input [7:0] d;
        begin
            if (wr) begin
                if (r == 8'h80) begin rq_w <= 1'b1; rq_wa <= {8'd0, wmadd}; rq_wd <= d; wmadd <= wmadd + 17'd1; end
                else if (r == 8'h81) wmadd[7:0] <= d;
                else if (r == 8'h82) wmadd[15:8] <= d;
                else if (r == 8'h83) wmadd[16] <= d[0];
            end else if (r == 8'h80) wmadd <= wmadd + 17'd1;
        end
    endtask
    // an A-side write of main memory: work RAM and SRAM, not ROM
    task a_mem_wr;
        input [27:0] dc;
        input [7:0]  d;
        begin
            if (dc[27:25] == T_MEM && !dc[24]) begin rq_w <= 1'b1; rq_wa <= dc[24:0]; rq_wd <= d; end
        end
    endtask

    // ---------------------------------------------------------------
    always @(posedge clk) begin
        cpu_ce <= 1'b0;
        dbg_cyc <= 1'b0;
        mem_req <= 1'b0;
        mem_rf <= 1'b0;
        who_a <= {who_a[MEMLAT-1:0], 1'b0};
        who_c <= {who_c[MEMLAT-1:0], 1'b0};
        who_e <= {who_e[MEMLAT-1:0], 1'b0};
        who_x <= {who_x[MEMLAT-1:0], 1'b0};
        x_ack <= 1'b0;
        if (who_c[MEMLAT-1]) cpu_mq <= mem_q;
        if (who_e[MEMLAT-1]) eng_mq <= mem_q;
        if (rst) begin
            h <= 11'd0; v <= 9'd0; field <= 1'b0; lines <= 9'd224;
            nmitimen <= 8'd0; wrio <= 8'hff; memsel <= 1'b0; wrmpya <= 8'hff; wrdiv <= 16'hffff;
            rddiv <= 16'd0; rdmpy <= 16'd0; dv_cnt <= 4'd0;
            htime <= 9'h1ff; vtime <= 9'h1ff; mdmaen <= 8'd0; hdmaen <= 8'd0;
            nmi_flag <= 1'b0; irq_flag <= 1'b0; vblank <= 1'b0; joy_busy <= 1'b0; joy_cnt <= 13'd0;
            joy_auto0 <= 16'd0; joy_auto1 <= 16'd0;
            joyout <= 1'b0; joy_sh0 <= 5'd0; joy_sh1 <= 5'd0; mdr <= 8'd0; dma_pending <= 1'b0; wmadd <= 17'd0;
            ref_cnt <= 6'd0; hst <= H_IDLE; hinit <= 1'b0; hcnt <= 5'd0; hch <= 3'd0; hk <= 2'd0;
            dst <= D_IDLE; dcnt <= 4'd0; dch <= 3'd0; dk <= 2'd0;
            cyc_el <= 4'd0; cyc_hold <= 1'b0;
            nmi_line <= 1'b0; irq_line <= 1'b0; hdone <= 8'hff; hdo <= 8'd0;
            rf_left <= 4'd0; who_a <= 0;
            rq_w <= 1'b0; rq_e <= 1'b0; who_c <= 0; who_x <= 0; x_pend <= 1'b0; hq_pend <= 1'b0; dq_pend <= 1'b0; who_e <= 0;
            for (i = 0; i < 8; i = i + 1) begin
                dmap[i] <= 8'hff; bbad[i] <= 8'hff; a1t[i] <= 16'hffff; a1b[i] <= 8'hff; das[i] <= 16'hffff;
                dasb[i] <= 8'hff; a2a[i] <= 16'hffff; nltr[i] <= 8'hff; dunused[i] <= 8'hff;
            end
        end else begin
            // ---- main memory: the processor's read at once; else writes first ----
            if (c_rdreq) begin
                mem_req <= 1'b1; mem_we <= 1'b0; mem_addr <= c_wm_live ? {8'd0, wmadd} : cdec_live[24:0]; who_c[0] <= 1'b1;
            end else if (arb_ok && rq_w) begin
                mem_req <= 1'b1; mem_we <= 1'b1; mem_addr <= rq_wa; mem_d <= rq_wd; rq_w <= 1'b0;
            end else if (arb_ok && rq_e) begin
                mem_req <= 1'b1; mem_we <= 1'b0; mem_addr <= rq_ea; rq_e <= 1'b0; who_e[0] <= 1'b1;
            end else if (a_grant) begin
                mem_req <= 1'b1; mem_we <= a_mwe; mem_addr <= a_maddr; mem_d <= a_md;
                if (!a_mwe) who_a[0] <= 1'b1;
            end else if (arb_ok && rf_left != 4'd0) begin
                mem_req <= 1'b1; mem_rf <= 1'b1; mem_we <= 1'b0; rf_left <= rf_left - 4'd1;
            end else if (arb_ok && x_req && !x_pend && !x_ack) begin
                mem_req <= 1'b1; mem_we <= x_we; mem_addr <= x_addr; mem_d <= x_d;
                if (x_we) x_ack <= 1'b1;
                else begin who_x[0] <= 1'b1; x_pend <= 1'b1; end
            end
            if (who_x[MEMLAT-1]) begin x_q <= mem_q; x_ack <= 1'b1; x_pend <= 1'b0; end
            if (ev_refresh) rf_left <= 4'd9;

            // ---- the counters and their events ----
            if (mce) begin
                h <= h_n; v <= v_n;
                if (wrap_v) field <= !field;
                if (ev_vbl) begin vblank <= 1'b1; nmi_flag <= 1'b1; lines <= setini[2] ? 9'd239 : 9'd224; end
                if (ev_vbl_end) begin vblank <= 1'b0; nmi_flag <= 1'b0; end
                if (joy_start) begin joy_auto0 <= pad0; joy_auto1 <= pad1; joy_cnt <= 13'd4224; end
                else if (joy_busy) joy_cnt <= joy_cnt - 13'd1;
                joy_busy <= joy_busy_n;
                if (irq_hit) irq_flag <= 1'b1;
            end
            ref_cnt <= ref_cnt_n;

            // ---- HDMA ----
            if (hdma_busy && mce) hcnt <= hcnt_n;
            if (!hdma_busy && ev_hinit) begin hdone <= 8'd0; hdo <= 8'd0; end
            if (h_newstep) begin
                hcnt <= hcnt_set; hst <= hst_n; hch <= hch_n; hk <= hk_n;
                if (!hdma_busy) hinit <= ev_hinit;
                // the step's read, next clock: a byte to move, or the table's next entry
                hq_pend <= hst_n == H_XFER || hst_n == H_ENTRY || hst_n == H_IND;
            end else if (hst_n == H_IDLE) hst <= H_IDLE;
            if (hq_pend && !rq_e) begin
                hq_pend <= 1'b0;
                if (hst == H_XFER && !e_dmap[7] && edec[27:25] == T_MEM) begin
                    rq_e <= 1'b1; rq_ea <= edec[24:0];
                end else if (hst == H_XFER && e_dmap[7] && e_b == 8'h80) begin
                    rq_e <= 1'b1; rq_ea <= {8'd0, wmadd};
                end else if (hst == H_ENTRY || hst == H_IND) begin
                    rq_e <= 1'b1; rq_ea <= tdec[24:0];
                end
            end
            // the start's channel: its table from the top
            if (h_newstep && hst_n == H_CHAN && (hinit || (!hdma_busy && ev_hinit))) a2a[hch_n] <= a1t[hch_n];
            // the indirect address's second byte, half way
            if (hst == H_IND && mce && hcnt == 5'd9) begin
                ind_lo <= eng_mq;
                rq_e <= 1'b1; rq_ea <= ind2_dec[24:0];
            end
            if (h_xfer) begin
                if (e_dir) a_mem_wr(edec, e_val); else b_side(1'b1, e_b, e_arv);
                if (e_dir) b_side(1'b0, e_b, 8'd0);
                if (e_dmap[6]) das[hch] <= das[hch] + 16'd1; else a2a[hch] <= a2a[hch] + 16'd1;
            end
            if (h_dec) begin
                nltr[hch] <= {nltr[hch][7], hcount_dec};
                hdo[hch] <= nltr[hch][7];
            end
            if (h_entry_end) begin
                nltr[hch] <= eng_mq;
                a2a[hch] <= a2a[hch] + 16'd1;
                if (eng_mq == 8'd0) begin hdone[hch] <= 1'b1; hdo[hch] <= 1'b0; end
                else hdo[hch] <= 1'b1;
            end
            if (h_ind_end) begin
                das[hch] <= {eng_mq, ind_lo};
                a2a[hch] <= a2a[hch] + 16'd2;
            end

            // ---- DMA ----
            if (dma_count) dcnt <= dcnt_n;
            if (d_end) begin
                dst <= dst_n; dch <= dch_n; dcnt <= 4'd8; dk <= dk_next;
                if (d_newstep && dst_n == D_BYTE) dq_pend <= 1'b1;    // the byte's read, next clock
            end
            if (dq_pend && !rq_e && !(hq_pend && !rq_e)) begin
                dq_pend <= 1'b0;
                if (!d_dmap[7] && ddec[27:25] == T_MEM) begin rq_e <= 1'b1; rq_ea <= ddec[24:0]; end
                else if (d_dmap[7] && d_b == 8'h80) begin rq_e <= 1'b1; rq_ea <= {8'd0, wmadd}; end
            end
            if (d_xfer) begin
                if (e_dir) begin a_mem_wr(edec, e_val); b_side(1'b0, e_b, 8'd0); end
                else b_side(1'b1, e_b, e_arv);
                case (e_dmap[4:3])
                2'b00: a1t[dch] <= a1t[dch] + 16'd1;
                2'b10: a1t[dch] <= a1t[dch] - 16'd1;
                default: ;
                endcase
                das[dch] <= das[dch] - 16'd1;
            end
            if (d_chan_done) mdmaen[dch] <= 1'b0;
            if (dma_done) begin
                mdmaen <= 8'd0;
                cyc_hold <= 1'b0;
                cpu_din <= held_din; cpu_ce <= 1'b1;
            end

            // ---- the divider's steps ----
            if (dv_cnt != 4'd0) begin
                dv_q <= {dv_q[13:0], dv_b1, dv_b2};
                dv_r <= dv_r2;
                dv_cnt <= dv_cnt - 4'd1;
                if (dv_cnt == 4'd1) begin rddiv <= {dv_q[13:0], dv_b1, dv_b2}; rdmpy <= {8'd0, dv_r2}; end
            end

            // ---- the processor's cycle ----
            cyc_el <= cyc_el_n;
            if (cpu_access) begin
                cyc_el <= 4'd0;
                dbg_cyc <= 1'b1; dbg_addr <= ca; dbg_wr <= !crw; dbg_io <= cio; dbg_v <= v_n; dbg_h <= h_n;
                if (cio) begin
                    dbg_data <= 8'd0;
                    cpu_ce <= 1'b1;
                end else if (crw) begin
                    dbg_data <= c_rd;
                    mdr <= c_rd;
                    case (ct)
                    T_B: b_side(1'b0, cb, 8'd0);
                    T_JOY: begin
                        if (!ca[0] && !joyout && joy_sh0 < 5'd16) joy_sh0 <= joy_sh0 + 5'd1;
                        if (ca[0] && !joyout && joy_sh1 < 5'd16) joy_sh1 <= joy_sh1 + 5'd1;
                    end
                    T_REG: begin
                        if (ca[4:0] == 5'h10) nmi_flag <= 1'b0;
                        if (ca[4:0] == 5'h11) irq_flag <= 1'b0;
                    end
                    default: ;
                    endcase
                    if (csync && dma_pending) begin
                        // DMA first: the cycle ends when it is done
                        cyc_hold <= 1'b1; held_din <= c_rd;
                        dma_pending <= 1'b0;
                        dst <= D_OVER; dcnt <= 4'd8; dch <= 3'd0; dk <= 2'd0;
                    end else begin
                        cpu_din <= c_rd; cpu_ce <= 1'b1;
                    end
                end else begin
                    dbg_data <= cdout;
                    mdr <= cdout;
                    cpu_ce <= 1'b1;
                    case (ct)
                    T_MEM: a_mem_wr(cdec, cdout);
                    T_B: b_side(1'b1, cb, cdout);
                    T_JOY: if (!ca[0]) begin
                        joyout <= cdout[0];
                        if (cdout[0]) begin joy_sh0 <= 5'd0; joy_sh1 <= 5'd0; end
                    end
                    T_REG: case (ca[4:0])
                        5'h00: begin nmitimen <= cdout; if (!(|cdout[5:4])) irq_flag <= 1'b0; end
                        5'h01: wrio <= cdout;
                        5'h02: wrmpya <= cdout;
                        5'h03: begin rdmpy <= wrmpya * cdout; rddiv <= {8'd0, cdout}; end
                        5'h04: wrdiv[7:0] <= cdout;
                        5'h05: wrdiv[15:8] <= cdout;
                        5'h06: begin
                            if (cdout != 8'd0) begin dv_q <= wrdiv; dv_r <= 8'd0; dv_d <= cdout; dv_cnt <= 4'd8; end
                            else begin rddiv <= 16'hffff; rdmpy <= wrdiv; end
                        end
                        5'h07: htime[7:0] <= cdout;
                        5'h08: htime[8] <= cdout[0];
                        5'h09: vtime[7:0] <= cdout;
                        5'h0a: vtime[8] <= cdout[0];
                        5'h0b: begin mdmaen <= cdout; if (|cdout) dma_pending <= 1'b1; end
                        5'h0c: hdmaen <= cdout;
                        5'h0d: memsel <= cdout[0];
                        default: ;
                        endcase
                    T_DMA: case (ca[3:0])
                        4'h0: dmap[ca[6:4]] <= cdout;
                        4'h1: bbad[ca[6:4]] <= cdout;
                        4'h2: a1t[ca[6:4]][7:0] <= cdout;
                        4'h3: a1t[ca[6:4]][15:8] <= cdout;
                        4'h4: a1b[ca[6:4]] <= cdout;
                        4'h5: das[ca[6:4]][7:0] <= cdout;
                        4'h6: das[ca[6:4]][15:8] <= cdout;
                        4'h7: dasb[ca[6:4]] <= cdout;
                        4'h8: a2a[ca[6:4]][7:0] <= cdout;
                        4'h9: a2a[ca[6:4]][15:8] <= cdout;
                        4'ha: nltr[ca[6:4]] <= cdout;
                        4'hb, 4'hf: dunused[ca[6:4]] <= cdout;
                        default: ;
                        endcase
                    default: ;
                    endcase
                end
            end
            if (cpu_access || dma_done) begin
                nmi_line <= nmi_flag_after && nmt_after[7];
                irq_line <= irq_flag_after;
            end
        end
    end
endmodule
`default_nettype wire
