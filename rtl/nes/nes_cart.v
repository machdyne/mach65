/*
 * mach65 NES -- the cartridge's own logic: which part of its ROMs the
 * machine sees, which name table is under each quarter of 2000h-2FFFh,
 * registers it answers reads with, and its interrupt counters. The
 * ROMs themselves are outside the machine; this turns the machine's
 * addresses into theirs. model/nes_cart.h (and, for mappers 0-4 and 7,
 * model/nes.c) has the same in C, and says what each mapper is.
 *
 * Every mapper comes down to: the 8 KB bank in each quarter of
 * 8000h-FFFFh (pbank), the 1 KB bank in each eighth of the patterns
 * (cb, worked out once for the three addresses that need them), and the
 * name table under each quarter (nt_page). A bank number counts from
 * the start; FFh is the last bank, FEh the one before: the masks of the
 * ROMs' sizes make it so.
 *
 * Mappers 1-4 and 7 as before:
 *   1  MMC1: a five-bit register filled a bit a write; of writes in
 *      cycles one after another only the first's bit counts
 *   2  UxROM, 3 CNROM, 7 AxROM: one register (no bus conflicts: the
 *      byte written is the byte taken)
 *   4  MMC3 (118 too). Its counter is clocked by a rise of the picture
 *      unit's address line 12 that follows four processor cycles' ends
 *      with the line low; it counts as the "revision B" chips do (at
 *      0, or on request, it reloads; at 0 after either it asks for an
 *      interrupt). Its memory protection register is not kept.
 * Sizes are powers of two, to 512 KB of program and 256 KB of
 * patterns; the masks say which address lines the ROMs have.
 *
 * In a processor cycle's last clock: the counters of processor cycles
 * move, then the cycle's write is taken (it wins over the counting);
 * in a dot: line 12's clock, then the write. `irq` is the request as it
 * will stand after this clock, so that the processor, sampling at a
 * cycle's end, sees a request made in the cycle's last dot (set by
 * mmc3_test's scanline timing).
 *
 * cfg_sub is the NES 2.0 submapper (0: none given); cfg_alt the
 * header's "four screens" bit (mapper 78's variant), cfg_batt its
 * battery bit (mapper 210's).
 *
 * Sources: NESDEV-MAP (the registers of each), NESDEV-INES, NES-TESTS
 * (mmc3_test: what clocks the counter, and when the request is seen).
 */
`default_nettype none
module nes_cart (
    input  wire        clk,
    input  wire        rst,
    input  wire        dot_ce,
    input  wire        cpu_ce,
    // what cartridge this is
    input  wire [7:0]  cfg_mapper,
    input  wire [3:0]  cfg_sub,
    input  wire        cfg_mirror,      // from the header: name tables side by side (1) or one above the other (0)
    input  wire        cfg_alt,
    input  wire        cfg_batt,
    input  wire        cfg_chr_ram,
    input  wire [5:0]  cfg_prg_mask,    // program ROM address lines 18..13 it has
    input  wire [7:0]  cfg_chr_mask,    // pattern ROM address lines 17..10 it has
    // the processor's bus, in the cycle that is ending
    input  wire [15:0] b_addr,
    input  wire        b_rw,
    input  wire [7:0]  b_dout,
    // the picture unit's addresses
    input  wire [13:0] p_addr,
    input  wire [13:0] p_waddr,
    input  wire [13:0] p_pre,
    input  wire        p_we,
    input  wire [7:0]  p_wdata,
    // where the picture unit is (MMC5 tells its fetches by it)
    input  wire [8:0]  ppu_dot,
    input  wire [8:0]  ppu_line,
    input  wire        ppu_ren,
    input  wire        ppu_spr16,
    input  wire [7:0]  bus_r,           // the processor's data bus as it stands (open bus)
    input  wire [7:0]  wram_q,          // the cartridge RAM's byte at `ee_a` (the EEPROM's)
    output wire [18:0] prg_addr,        // for 8000h-FFFFh, and 6000h-7FFFh where `prg6`
    output wire        prg6,            // program ROM at 6000h-7FFFh
    output wire [17:0] chr_addr,
    output wire [17:0] chr_waddr,
    output wire [17:0] chr_pre,
    output wire        chr_off,         // the patterns read as FFh (mapper 185)
    output wire [3:0]  nt_page,         // the name table under each quarter of 2000h-2FFFh
    output wire        wram_off,        // nothing at 6000h
    output wire        rd_hit,          // a read in 4020h-7FFFh the cartridge answers...
    output wire [7:0]  rd_q,            // ... with this
    output wire        prg_ram,         // 8000h-DFFFh is the cartridge RAM here (MMC5)
    output wire        wram_wp,         // the cartridge RAM takes no writes (MMC5's protection)
    output wire        nt_ovr,          // the name table byte at p_addr is the cartridge's ...
    output wire [7:0]  nt_q,            // ... this, a clock after the address (MMC5)
    output wire        nt_wblock,       // a write to p_waddr does not go to the console's name tables
    output wire        chr_ram_r,       // the pattern at p_addr is in the pattern RAM (TQROM) ...
    output wire        chr_ram_w,       // ... and at p_waddr
    output wire        ee_use,          // the cartridge RAM's address is the EEPROM's
    output wire [7:0]  ee_a,
    output wire        ee_we,
    output wire [7:0]  ee_d,
    output wire        irq
);
    wire [7:0] M = cfg_mapper;
    reg [7:0] bank;
    reg [4:0] m1_sr, m1_ctrl, m1_chr0, m1_chr1, m1_prg;
    reg [2:0] m1_cnt;
    reg       lastw;
    reg [7:0] m3_sel, m3_latch, m3_cnt;
    reg [7:0] m3_r [0:7];
    reg       m3_mirror, m3_reload, m3_irq_en, m3_irq;
    reg       a12_prev;
    reg [2:0] a12_low;
    // the other mappers' (model/nes_cart.h says what each holds)
    reg [7:0]  r [0:15];
    reg [8:0]  c [0:7];
    reg [7:0]  sel;
    reg [1:0]  mode;
    reg        x;
    reg [1:0]  mir;                 // 0 horizontal, 1 vertical, 2 and 3 one-screen
    reg        latch0, latch1;
    reg [13:0] p_prev;
    reg [15:0] ic, il;
    reg [3:0]  ien;
    reg        icen, iflag, ia, itog;
    reg [8:0]  ipre;
    reg [2:0]  idly;
    reg [1:0]  reads2007;

    wire is_m3  = M == 8'd4 || M == 8'd118 || M == 8'd119;
    // MMC5's (nes_mmc5.v) and the EEPROM's (nes_eeprom.v), below
    wire [6:0]  m5_pb;
    wire        m5_ram, m5_ok, m5_ntovr, m5_ntwb, m5_hit, m5_irq;
    wire [17:0] m5_chr_a, m5_chr_p;
    wire [3:0]  m5_ntp;
    wire [7:0]  m5_q;
    wire        ee_on = M == 8'd159 || (M == 8'd16 && (cfg_sub == 4'd0 || cfg_sub == 4'd5));
    wire        ee_line;
    wire is_vrc24 = M == 8'd21 || M == 8'd22 || M == 8'd23 || M == 8'd25;
    wire is_vrc6 = M == 8'd24 || M == 8'd26;
    wire is_rambo = M == 8'd64 || M == 8'd158;
    wire is_n108 = M == 8'd206 || M == 8'd76 || M == 8'd88 || M == 8'd95 || M == 8'd154;
    wire is_bandai = M == 8'd16 || M == 8'd159 || M == 8'd153;
    wire n340  = cfg_sub == 4'd2 || (cfg_sub == 4'd0 && !cfg_batt);
    wire nina1 = cfg_sub == 4'd1 || (cfg_sub == 4'd0 && !cfg_chr_ram && cfg_chr_mask != 8'd7);

    wire wr  = cpu_ce && !b_rw && b_addr[15];
    wire wr4 = cpu_ce && !b_rw && b_addr[15:13] >= 3'd2 && b_addr[15:5] != 11'h200;   // 4020h-FFFFh
    wire [4:0] m1_in = {b_dout[0], m1_sr[4:1]};

    // VRC2/4/6: which of a register's four addresses
    reg b0, b1;
    always @* begin
        case (M)
        8'd21: begin b0 = b_addr[1] | b_addr[6]; b1 = b_addr[2] | b_addr[7]; end
        8'd22: begin b0 = b_addr[1]; b1 = b_addr[0]; end
        8'd23: begin b0 = b_addr[0] | b_addr[2]; b1 = b_addr[1] | b_addr[3]; end
        8'd25: begin b0 = b_addr[1] | b_addr[3]; b1 = b_addr[0] | b_addr[2]; end
        8'd24: begin b0 = b_addr[0]; b1 = b_addr[1]; end
        default: begin b0 = b_addr[1]; b1 = b_addr[0]; end        // 26
        endcase
    end
    wire [1:0] ab = {b1, b0};

    // ---- the program ROM ----
    reg [3:0] m1_b;
    always @* begin
        case (m1_ctrl[3:2])
        2'd0, 2'd1: m1_b = {m1_prg[3:1], b_addr[14]};
        2'd2:       m1_b = b_addr[14] ? m1_prg[3:0] : 4'd0;
        default:    m1_b = b_addr[14] ? 4'd15 : m1_prg[3:0];
        endcase
    end
    reg [7:0] m3_b;
    always @* begin
        case (b_addr[14:13])
        2'd0:    m3_b = m3_sel[6] ? 8'hfe : m3_r[6];
        2'd1:    m3_b = m3_r[7];
        2'd2:    m3_b = m3_sel[6] ? m3_r[6] : 8'hfe;
        default: m3_b = 8'hff;
        endcase
    end
    wire [1:0] s = b_addr[14:13];
    wire       s0 = s[0];
    wire       lo2 = s[1] == 1'b0;      // 8000h-BFFFh
    wire [7:0] fx = {6'h3f, s};         // FCh + s: the last four 8 KB banks
    reg  [7:0] pb;
    always @* begin
        case (M)
        8'd0:   pb = {6'd0, s};
        8'd1:   pb = {2'd0, cfg_prg_mask[5] & m1_chr0[4], m1_b, s0};
        8'd2:   pb = {2'd0, s[1] ? 5'h1f : bank[4:0], s0};
        8'd4, 8'd118, 8'd119: pb = m3_b;
        8'd5:   pb = {1'b0, m5_pb};
        8'd68:  pb = lo2 ? {3'd0, r[6][3:0], s0} : fx;
        8'd7:   pb = {3'd0, bank[2:0], s};
        8'd9:   pb = s == 2'd0 ? r[0] : fx;
        8'd10, 8'd71, 8'd67, 8'd73: pb = lo2 ? {r[0][6:0], s0} : fx;
        8'd70:  pb = lo2 ? {3'd0, r[0][7:4], s0} : fx;
        8'd152, 8'd89, 8'd93: pb = lo2 ? {4'd0, r[0][6:4], s0} : fx;
        8'd78:  pb = lo2 ? {4'd0, r[0][2:0], s0} : fx;
        8'd94:  pb = lo2 ? {4'd0, r[0][4:2], s0} : fx;
        8'd11:  pb = {4'd0, r[0][1:0], s};
        8'd66, 8'd140: pb = {4'd0, r[0][5:4], s};
        8'd34:  pb = {r[0][5:0], s};
        8'd79, 8'd146: pb = {5'd0, r[0][3], s};
        8'd113: pb = {3'd0, r[0][5:3], s};
        8'd232: pb = {3'd0, r[1][4:3], lo2 ? r[0][1:0] : 2'd3, s0};
        8'd97:  pb = lo2 ? {7'h7f, s0} : {2'd0, r[0][4:0], s0};
        8'd180: pb = lo2 ? {6'd0, s} : {r[0][6:0], s0};
        8'd16, 8'd159: pb = lo2 ? {r[8][6:0], s0} : fx;
        8'd153: pb = {2'd0, x, lo2 ? r[8][3:0] : 4'hf, s0};
        8'd21, 8'd22, 8'd23, 8'd25, 8'd32, 8'd65:
                pb = s == 2'd1 ? r[1] : s == 2'd3 ? 8'hff : ((s == 2'd0) == !mode[1]) ? r[0] : 8'hfe;
        8'd24, 8'd26: pb = lo2 ? {r[0][6:0], s0} : s == 2'd2 ? r[1] : 8'hff;
        8'd75, 8'd85, 8'd18, 8'd19, 8'd210, 8'd69, 8'd80, 8'd207, 8'd82:
                pb = s == 2'd3 ? 8'hff : r[s];
        8'd33, 8'd48: pb = lo2 ? r[s] : fx;
        8'd64, 8'd158: pb = s == 2'd1 ? r[7] : s == 2'd3 ? 8'hff : ((s == 2'd0) == !sel[6]) ? r[6] : r[15];
        8'd206, 8'd76, 8'd88, 8'd95, 8'd154: pb = lo2 ? {4'd0, s0 ? r[7][3:0] : r[6][3:0]} : fx;
        default: pb = fx;
        endcase
    end
    assign prg6 = M == 8'd69 && !r[8][6];
    wire [7:0] pbx = (b_addr[15]) ? pb : {2'd0, r[8][5:0]};
    assign prg_addr = {pbx[5:0], b_addr[12:0]} & {cfg_prg_mask, 13'h1fff};
    assign wram_off = (M == 8'd1 && m1_prg[4]) || (M == 8'd69 && r[8][7:6] == 2'b01) || (M == 8'd68 && !r[6][4]) || ee_on;
    assign prg_ram = M == 8'd5 && m5_ram;
    assign wram_wp = M == 8'd5 && !m5_ok;

    // ---- the pattern ROM: the 1 KB bank in each eighth ----
    function [8:0] cbank(input [2:0] t);
        reg [2:0] u;
        reg [7:0] b;
        begin
            cbank = {6'd0, t};
            case (M)
            8'd1: cbank = m1_ctrl[4] ? {2'd0, t[2] ? m1_chr1 : m1_chr0, t[1:0]} : {2'd0, m1_chr0[4:1], t};
            8'd3: cbank = {1'b0, bank[4:0], t};
            8'd4, 8'd118, 8'd119: begin
                u = t ^ {m3_sel[7], 2'b00};
                cbank = {1'b0, u[2] ? m3_r[{1'b0, u[1:0]} + 3'd2] : {m3_r[{2'b00, u[1]}][7:1], u[0]}};
            end
            8'd68: cbank = {r[{2'd0, t[2:1]}], t[0]};
            8'd13: cbank = t[2] ? {5'd0, r[0][1:0], t[1:0]} : {6'd0, t};
            8'd9, 8'd10: begin
                b = t[2] ? (latch1 ? r[4] : r[3]) : (latch0 ? r[2] : r[1]);
                cbank = {b[6:0], t[1:0]};
            end
            8'd11, 8'd78: cbank = {2'd0, r[0][7:4], t};
            8'd66:  cbank = {4'd0, r[0][1:0], t};
            8'd140, 8'd70, 8'd152: cbank = {2'd0, r[0][3:0], t};
            8'd113: cbank = {2'd0, r[0][6], r[0][2:0], t};
            8'd89:  cbank = {2'd0, r[0][7], r[0][2:0], t};
            8'd87:  cbank = {4'd0, r[0][0], r[0][1], t};
            8'd185: cbank = {r[0][5:0], t};
            8'd79, 8'd146: cbank = {3'd0, r[0][2:0], t};
            8'd34: cbank = nina1 ? {r[{3'd0, t[2]} + 4'd1][6:0], t[1:0]} : {6'd0, t};
            8'd184: cbank = t[2] ? {4'd0, 1'b1, r[0][5:4], t[1:0]} : {4'd0, r[0][2:0], t[1:0]};
            8'd75: cbank = t[2] ? {2'd0, r[3][2], r[5][3:0], t[1:0]} : {2'd0, r[3][1], r[4][3:0], t[1:0]};
            8'd21, 8'd23, 8'd25, 8'd24, 8'd26, 8'd85, 8'd16, 8'd159, 8'd18, 8'd19, 8'd210, 8'd32, 8'd65, 8'd69:
                cbank = c[t];
            8'd22: cbank = {1'b0, c[t][8:1]};
            8'd67: cbank = {c[{1'b0, t[2:1]}][7:0], t[0]};
            8'd33, 8'd48: cbank = t[2] ? c[{1'b0, t[1:0]} + 3'd2] : {c[{2'd0, t[1]}][7:0], t[0]};
            8'd80, 8'd207, 8'd82: begin
                u = (M == 8'd82 && mode[1]) ? t ^ 3'd4 : t;
                cbank = u[2] ? c[{1'b0, u[1:0]} + 3'd2] : {c[{2'd0, u[1]}][8:1], u[0]};
            end
            8'd64, 8'd158: begin
                u = sel[7] ? t ^ 3'd4 : t;
                if (u[2]) cbank = {1'b0, r[{2'd0, u[1:0]} + 4'd2]};
                else if (sel[5]) cbank = {1'b0, r[u[0] ? {3'd4, u[1]} : {3'd0, u[1]}]};
                else cbank = {1'b0, r[{3'd0, u[1]}][7:1], u[0]};
            end
            8'd206, 8'd95: cbank = t[2] ? {3'd0, r[{2'd0, t[1:0]} + 4'd2][5:0]} : {3'd0, r[{3'd0, t[1]}][5:1], t[0]};
            8'd76: cbank = {r[{2'd0, t[2:1]} + 4'd2], t[0]};
            8'd88, 8'd154: cbank = t[2] ? {3'd1, r[{2'd0, t[1:0]} + 4'd2][5:0]} : {3'd0, r[{3'd0, t[1]}][5:1], t[0]};
            default: ;
            endcase
        end
    endfunction
    // The full mapping for the two addresses whose patterns come from the
    // ROM; the pattern RAM's writes need only the mappers that bank it
    // (MMC1, MMC3); the name tables of 118 and 158 the four left banks of
    // MMC3's and RAMBO-1's arrangement. (One full mapping costs about a
    // thousand LUTs: three of them, not eight.)
    function [17:0] chr_map(input [12:0] a);
        reg [8:0] b;
        begin
            b = cbank(a[12:10]);
            chr_map = {b[7:0], a[9:0]} & {cfg_chr_mask, 10'h3ff};
        end
    endfunction
    function [8:0] cbank_ram(input [2:0] t);
        reg [2:0] u;
        begin
            cbank_ram = {6'd0, t};
            if (M == 8'd1) cbank_ram = m1_ctrl[4] ? {2'd0, t[2] ? m1_chr1 : m1_chr0, t[1:0]} : {2'd0, m1_chr0[4:1], t};
            else if (M == 8'd13) cbank_ram = t[2] ? {5'd0, r[0][1:0], t[1:0]} : {6'd0, t};
            else if (is_m3) begin
                u = t ^ {m3_sel[7], 2'b00};
                cbank_ram = {1'b0, u[2] ? m3_r[{1'b0, u[1:0]} + 3'd2] : {m3_r[{2'b00, u[1]}][7:1], u[0]}};
            end
        end
    endfunction
    // the 1 KB bank under a left quarter of the patterns, for 118 and 158
    function [7:0] cleft(input [1:0] q);
        reg [2:0] u;
        begin
            if (M == 8'd118) begin
                u = {m3_sel[7], q};
                cleft = u[2] ? m3_r[{1'b0, u[1:0]} + 3'd2] : {m3_r[{2'b00, u[1]}][7:1], u[0]};
            end else begin
                u = sel[7] ? {1'b1, q} : {1'b0, q};
                if (u[2]) cleft = r[{2'd0, u[1:0]} + 4'd2];
                else if (sel[5]) cleft = r[u[0] ? {3'd4, u[1]} : {3'd0, u[1]}];
                else cleft = {r[{3'd0, u[1]}][7:1], u[0]};
            end
        end
    endfunction
    wire [8:0] cbw = cbank_ram(p_waddr[12:10]);
    wire [8:0] cbr = cbank(p_addr[12:10]);
    wire [17:0] cmask = {(M == 8'd13) ? 8'h0f : cfg_chr_mask, 10'h3ff};    // (CPROM: 16 KB of pattern RAM)
    assign chr_addr  = M == 8'd5 ? (m5_chr_a & cmask) : M == 8'd13 ? ({cbr[7:0], p_addr[9:0]} & cmask) : chr_map(p_addr[12:0]);
    assign chr_waddr = {cbw[7:0], p_waddr[9:0]} & cmask;
    assign chr_pre   = M == 8'd5 ? (m5_chr_p & cmask) : chr_map(p_pre[12:0]);
    // TQROM: a bank number with bit 6 set is in the pattern RAM (its low three bits the 1 KB there)
    assign chr_ram_r = M == 8'd119 && cbr[6];
    assign chr_ram_w = M == 8'd119 && cbw[6];
    assign chr_off = M == 8'd185 && (cfg_sub[3:2] == 2'b01 ? (r[0][1:0] != cfg_sub[1:0]) : reads2007 != 2'd2);

    // ---- the name tables ----
    reg [1:0] m1_mir;
    always @* begin
        case (m1_ctrl[1:0])
        2'd0: m1_mir = 2'd2;
        2'd1: m1_mir = 2'd3;
        2'd2: m1_mir = 2'd1;
        default: m1_mir = 2'd0;
        endcase
    end
    wire [1:0] mm = (M == 8'd1) ? m1_mir : (M == 8'd7) ? {1'b1, bank[4]} :
                    (M == 8'd4 || M == 8'd119) ? {1'b0, m3_mirror} : (M == 8'd0 || M == 8'd2 || M == 8'd3) ? {1'b0, cfg_mirror} : mir;
    function pg(input [1:0] q, input [7:0] cq);
        begin
            case (M)
            8'd118, 8'd158: pg = cq[7];
            8'd95:  pg = r[{3'd0, q[1]}][5];
            8'd207: pg = c[{2'd0, q[1]}][7];
            8'd19:  pg = r[{2'd2, q}][0];
            default: pg = mm[1] ? mm[0] : mm[0] ? q[0] : q[1];
            endcase
        end
    endfunction
    wire [7:0] cl0 = cleft(2'd0), cl1 = cleft(2'd1), cl2 = cleft(2'd2), cl3 = cleft(2'd3);
    assign nt_page = M == 8'd5 ? m5_ntp : {pg(2'd3, cl3), pg(2'd2, cl2), pg(2'd1, cl1), pg(2'd0, cl0)};
    assign nt_ovr = M == 8'd5 && m5_ntovr;
    assign nt_wblock = M == 8'd5 && m5_ntwb;


    // ---- MMC3: the line counter ----
    // In a dot the order is: the clock from the picture unit's address,
    // then (if the dot ends a processor cycle) the processor's write.
    wire a12 = p_addr[12];
    wire a12_rise = dot_ce && a12 && !a12_prev && a12_low[2];
    wire m3_clk = a12_rise && is_m3;
    wire m3_load = (m3_cnt == 8'd0) || m3_reload;
    wire [7:0] m3_cnt_c = m3_clk ? (m3_load ? m3_latch : m3_cnt - 8'd1) : m3_cnt;
    wire m3_irq_c = m3_irq | (m3_clk && m3_cnt_c == 8'd0 && m3_irq_en);
    wire m3_wr = wr && is_m3;
    wire [2:0] m3_w = {b_addr[14:13], b_addr[0]};
    wire m3_irq_n = (m3_wr && m3_w == 3'd6) ? 1'b0 : m3_irq_c;

    // ---- the counters of processor cycles: this cycle's counting, then the write ----
    reg [15:0] ic_t;
    reg        iflag_t, icen_t;
    reg [8:0]  ipre_t;
    reg [2:0]  idly_t;
    reg [7:0]  rc_t;
    reg        rreload_t, rclk;
    reg [15:0] jm;
    always @* begin
        ic_t = ic; iflag_t = iflag; icen_t = icen; ipre_t = ipre; idly_t = idly;
        rc_t = m3_cnt; rreload_t = m3_reload; rclk = 1'b0;
        jm = ien[3] ? 16'h000f : ien[2] ? 16'h00ff : ien[1] ? 16'h0fff : 16'hffff;
        if (cpu_ce) begin
            case (M)
            8'd21, 8'd23, 8'd25, 8'd24, 8'd26, 8'd85:
                if (ien[1]) begin
                    if (ien[2] || ipre <= 9'd3) begin
                        if (!ien[2]) ipre_t = ipre + 9'd338;
                        if (ic[7:0] == 8'hff) begin ic_t = il; iflag_t = 1'b1; end
                        else ic_t = ic + 16'd1;
                    end else ipre_t = ipre - 9'd3;
                end
            8'd73:
                if (ien[1]) begin
                    if (ien[2]) begin
                        if (ic[7:0] == 8'hff) begin ic_t = {ic[15:8], il[7:0]}; iflag_t = 1'b1; end
                        else ic_t = ic + 16'd1;
                    end else begin
                        if (ic == 16'hffff) begin ic_t = il; iflag_t = 1'b1; end
                        else ic_t = ic + 16'd1;
                    end
                end
            8'd69: if (icen) begin if (ic == 16'd0 && ien[0]) iflag_t = 1'b1; ic_t = ic - 16'd1; end
            8'd67: if (icen) begin if (ic == 16'd0) begin iflag_t = 1'b1; icen_t = 1'b0; end ic_t = ic - 16'd1; end
            8'd65: if (icen && ic != 16'd0) begin ic_t = ic - 16'd1; if (ic == 16'd1) iflag_t = 1'b1; end
            8'd16, 8'd159, 8'd153: if (icen) begin ic_t = ic - 16'd1; if (ic == 16'd1) iflag_t = 1'b1; end
            8'd18:
                if (ien[0]) begin
                    if ((ic & jm) == 16'd0) begin iflag_t = 1'b1; ic_t = ic | jm; end
                    else ic_t = ic - 16'd1;
                end
            8'd19: if (ien[0] && ic[14:0] != 15'h7fff) begin ic_t = {1'b0, ic[14:0] + 15'd1}; if (ic[14:0] == 15'h7ffe) iflag_t = 1'b1; end
            8'd64, 8'd158:
                if (mode[0]) begin
                    if (ipre[1:0] == 2'd3) begin ipre_t = 9'd0; rclk = 1'b1; end
                    else ipre_t = ipre + 9'd1;
                end
            default: ;
            endcase
        end
        // RAMBO-1 and TC0690's counter: from the cycles (above) or line 12
        if (a12_rise && (M == 8'd48 || (is_rambo && !mode[0]))) rclk = 1'b1;
        // a request a few cycles after the counter's zero: the cycle's
        // countdown first (as the model does), then a new zero
        if (cpu_ce && idly != 3'd0) begin
            idly_t = idly - 3'd1;
            if (idly == 3'd1 && m3_irq_en) iflag_t = 1'b1;
        end
        if (rclk) begin
            if (m3_reload) begin rc_t = (m3_latch != 8'd0 && M != 8'd48) ? (m3_latch | 8'd1) : m3_latch; rreload_t = 1'b0; end
            else if (m3_cnt == 8'd0) rc_t = m3_latch;
            else rc_t = m3_cnt - 8'd1;
            if (rc_t == 8'd0 && m3_irq_en && idly_t == 3'd0) idly_t = (M == 8'd48) ? 3'd4 : 3'd2;
        end
    end

    // the request after this clock, the write of this cycle counted
    reg  iflag_n;
    always @* begin
        iflag_n = iflag_t;
        if (wr4) begin
            case (M)
            8'd21, 8'd23, 8'd25: if (b_addr[15:12] == 4'hf && ab[1]) iflag_n = 1'b0;
            8'd24, 8'd26: if (b_addr[15:12] == 4'hf && (ab == 2'd1 || ab == 2'd2)) iflag_n = 1'b0;
            8'd85: if (b_addr[15:12] == 4'hf) iflag_n = 1'b0;
            8'd73: if (b_addr[15:12] == 4'hc || b_addr[15:12] == 4'hd) iflag_n = 1'b0;
            8'd65: if (b_addr[15:12] == 4'h9 && (b_addr[2:0] == 3'd3 || b_addr[2:0] == 3'd4)) iflag_n = 1'b0;
            8'd48: if ({b_addr[15:13], b_addr[1:0]} == 5'b110_11) iflag_n = 1'b0;
            8'd64, 8'd158: if ({b_addr[15:13], b_addr[0]} == 4'b111_0) iflag_n = 1'b0;
            8'd67: if (b_addr[15] && !b_addr[11]) iflag_n = 1'b0;
            8'd69: if (b_addr[15:13] == 3'b101 && sel[3:0] == 4'd13) iflag_n = 1'b0;
            8'd16, 8'd159, 8'd153: if (bandai_on && b_addr[3:0] == 4'd10) iflag_n = (b_dout[0] && bandai_ic0);
            8'd18: if (b_addr[15:12] == 4'hf && !b_addr[1]) iflag_n = 1'b0;
            8'd19: if (b_addr[15:12] == 4'h5) iflag_n = 1'b0;
            default: ;
            endcase
        end
    end
    // Bandai: is this write one of the chip's, and LZ93D50's (a latch) or FCG's (the counter)
    wire bandai_lz  = b_addr[15] && !(M == 8'd16 && cfg_sub == 4'd4);
    wire bandai_fcg = b_addr[15:13] == 3'b011 && M == 8'd16 && cfg_sub != 4'd5;
    wire bandai_on  = bandai_lz || bandai_fcg;
    wire [15:0] bandai_ic = bandai_lz ? il : ic_t;
    wire bandai_ic0 = bandai_ic == 16'd0;

    assign irq = m3_irq_n | iflag_n | (M == 8'd5 && m5_irq);

    // ---- reads: Namco 163's counter, MMC5's, the EEPROM's line ----
    wire n163_hit = M == 8'd19 && b_addr[15:12] == 4'h5;
    wire [7:0] n163_q = b_addr[11] ? {ien[0], ic_t[14:8]} : ic_t[7:0];     // (this cycle counted, as the model reads)
    wire ee_hit = ee_on && b_addr[15:13] == 3'b011;
    assign rd_hit = n163_hit || (M == 8'd5 && m5_hit) || ee_hit;
    assign rd_q = M == 8'd5 ? m5_q : ee_hit ? {bus_r[7:5], ee_line, bus_r[3:0]} : n163_q;

    // ---- MMC5 ----
    nes_mmc5 mmc5 (
        .clk(clk), .rst(rst || M != 8'd5), .dot_ce(dot_ce), .cpu_ce(cpu_ce),
        .b_addr(b_addr), .b_rw(b_rw), .b_dout(b_dout),
        .dot(ppu_dot), .line(ppu_line), .ren(ppu_ren), .spr16(ppu_spr16),
        .p_addr(p_addr), .p_pre(p_pre), .p_waddr(p_waddr), .p_we(p_we), .p_wdata(p_wdata),
        .prg_bank(m5_pb), .prg_ram(m5_ram), .ram_ok(m5_ok), .chr_a(m5_chr_a), .chr_p(m5_chr_p),
        .nt_page(m5_ntp), .nt_ovr(m5_ntovr), .nt_q(nt_q), .nt_wblock(m5_ntwb),
        .rd_hit(m5_hit), .rd_q(m5_q), .irq(m5_irq)
    );

    // ---- Bandai's EEPROM (mapper 16, submappers 0 and 5: 24C02; 159: X24C01) ----
    assign ee_use = ee_on;
    nes_eeprom eeprom (
        .clk(clk), .rst(rst || !ee_on), .c01(M == 8'd159),
        .we(wr4 && ee_on && bandai_on && b_addr[3:0] == 4'd13), .d(b_dout),
        .line(ee_line), .mem_a(ee_a), .mem_we(ee_we), .mem_d(ee_d), .mem_q(wram_q)
    );

    wire [3:0] vk = {b_addr[15:12]} - 4'hb;             // VRC2/4: B000h.. as 0..3
    wire [2:0] vck = {vk[1:0], b1};
    wire [3:0] jk = b_addr[15:12] - 4'h8;               // Jaleco: 8000h.. as 0..7
    wire [1:0] ja = b_addr[1:0];
    wire [3:0] nk = b_addr[15:11] - 5'h10;              // Namco: 800h blocks from 8000h

    // ---- the write ports of r[] and c[] ----
    // Each write puts one byte (or some of its bits: the mask) into one
    // register of each set; the discrete mappers keep the byte as it
    // came, and the bank functions above take their fields from it.
    reg       rw_en, cw_en;
    reg [3:0] rw_i;
    reg [2:0] cw_i;
    reg [7:0] rw_d, rw_m;
    reg [8:0] cw_d, cw_m;
    wire [1:0] v7k = b_addr[13:12] - 2'd2;              // VRC7: A000h.. as 0..3
    always @* begin
        rw_en = 1'b0; rw_i = 4'd0; rw_d = b_dout; rw_m = 8'hff;
        cw_en = 1'b0; cw_i = 3'd0; cw_d = {1'b0, b_dout}; cw_m = 9'h1ff;
        case (M)
        8'd9, 8'd10: if (b_addr[15:12] >= 4'ha && b_addr[15:12] != 4'hf) begin rw_en = 1'b1; rw_i = b_addr[15:12] - 4'ha; end
        8'd11, 8'd66, 8'd70, 8'd152, 8'd78, 8'd89, 8'd93, 8'd94, 8'd180, 8'd185: rw_en = b_addr[15];
        8'd97: rw_en = b_addr[15:14] == 2'b10;
        8'd140, 8'd87, 8'd184: rw_en = b_addr[15:13] == 3'b011;
        8'd34:
            if (nina1) begin
                rw_en = b_addr[15:2] == 14'h1fff && b_addr[1:0] != 2'd0; rw_i = {2'd0, b_addr[1:0]} - 4'd1;
                rw_d = b_addr[1:0] == 2'd1 ? {7'd0, b_dout[0]} : {4'd0, b_dout[3:0]};
            end else rw_en = b_addr[15];
        8'd79, 8'd146, 8'd113: rw_en = {b_addr[15:13], b_addr[8]} == 4'b010_1;
        8'd71: rw_en = b_addr[15:14] == 2'b11;
        8'd232: begin rw_en = b_addr[15]; rw_i = {3'd0, !b_addr[14]}; end
        8'd75: begin
            rw_d = {4'd0, b_dout[3:0]};
            case (b_addr[15:12])
            4'h8: rw_en = 1'b1;
            4'h9: begin rw_en = 1'b1; rw_i = 4'd3; end
            4'ha: begin rw_en = 1'b1; rw_i = 4'd1; end
            4'hc: begin rw_en = 1'b1; rw_i = 4'd2; end
            4'he: begin rw_en = 1'b1; rw_i = 4'd4; end
            4'hf: begin rw_en = 1'b1; rw_i = 4'd5; end
            default: ;
            endcase
        end
        8'd21, 8'd22, 8'd23, 8'd25:
            case (b_addr[15:12])
            4'h8: begin rw_en = 1'b1; rw_d = {3'd0, b_dout[4:0]}; end
            4'ha: begin rw_en = 1'b1; rw_i = 4'd1; rw_d = {3'd0, b_dout[4:0]}; end
            4'hb, 4'hc, 4'hd, 4'he: begin
                cw_en = 1'b1; cw_i = vck;
                if (b0) begin cw_d = {b_dout[4:0], 4'd0}; cw_m = 9'h1f0; end
                else begin cw_d = {5'd0, b_dout[3:0]}; cw_m = 9'h00f; end
            end
            default: ;
            endcase
        8'd24, 8'd26:
            case (b_addr[15:12])
            4'h8: begin rw_en = 1'b1; rw_d = {4'd0, b_dout[3:0]}; end
            4'hc: begin rw_en = 1'b1; rw_i = 4'd1; rw_d = {3'd0, b_dout[4:0]}; end
            4'hd: begin cw_en = 1'b1; cw_i = {1'b0, ab}; end
            4'he: begin cw_en = 1'b1; cw_i = {1'b1, ab}; end
            default: ;
            endcase
        8'd85:
            case (b_addr[15:12])
            4'h8: begin rw_en = 1'b1; rw_i = {3'd0, b_addr[4] | b_addr[3]}; rw_d = {2'd0, b_dout[5:0]}; end
            4'h9: begin rw_en = !(b_addr[4] | b_addr[3]); rw_i = 4'd2; rw_d = {2'd0, b_dout[5:0]}; end
            4'ha, 4'hb, 4'hc, 4'hd: begin cw_en = 1'b1; cw_i = {v7k, b_addr[4] | b_addr[3]}; end
            default: ;
            endcase
        8'd73: if (b_addr[15:12] == 4'hf) begin rw_en = 1'b1; rw_d = {5'd0, b_dout[2:0]}; end
        8'd32:
            case (b_addr[15:12])
            4'h8: begin rw_en = 1'b1; rw_d = {3'd0, b_dout[4:0]}; end
            4'ha: begin rw_en = 1'b1; rw_i = 4'd1; rw_d = {3'd0, b_dout[4:0]}; end
            4'hb: begin cw_en = 1'b1; cw_i = b_addr[2:0]; end
            default: ;
            endcase
        8'd65:
            if (b_addr[15:12] == 4'hb) begin cw_en = 1'b1; cw_i = b_addr[2:0]; end
            else if ({b_addr[15:12], b_addr[2:0]} == 7'b1000_000) rw_en = 1'b1;
            else if ({b_addr[15:12], b_addr[2:0]} == 7'b1010_000) begin rw_en = 1'b1; rw_i = 4'd1; end
        8'd33, 8'd48:
            case ({b_addr[15:13], b_addr[1:0]})
            5'b100_00: begin rw_en = 1'b1; rw_d = {2'd0, b_dout[5:0]}; end
            5'b100_01: begin rw_en = 1'b1; rw_i = 4'd1; rw_d = {2'd0, b_dout[5:0]}; end
            5'b100_10: cw_en = 1'b1;
            5'b100_11: begin cw_en = 1'b1; cw_i = 3'd1; end
            5'b101_00, 5'b101_01, 5'b101_10, 5'b101_11: begin cw_en = 1'b1; cw_i = {1'b0, b_addr[1:0]} + 3'd2; end
            default: ;
            endcase
        8'd80, 8'd207:
            if ({b_addr[15:8], b_addr[6:4]} == 11'b0111_1110_111) begin
                if (b_addr[3:0] < 4'd6) begin cw_en = 1'b1; cw_i = b_addr[2:0]; end
                else if (b_addr[3:1] >= 3'd5) begin rw_en = 1'b1; rw_i = {2'd0, b_addr[3:1] - 3'd5}; end
            end
        8'd82:
            if (b_addr >= 16'h7ef0 && b_addr <= 16'h7efc) begin
                if (b_addr[3:0] < 4'd6) begin cw_en = 1'b1; cw_i = b_addr[2:0]; end
                else if (b_addr[3:0] >= 4'd10) begin rw_en = 1'b1; rw_i = b_addr[3:0] - 4'd10; rw_d = {2'd0, b_dout[7:2]}; end
            end
        8'd64, 8'd158: if (b_addr[15:13] == 3'b100 && b_addr[0]) begin rw_en = 1'b1; rw_i = sel[3:0]; end
        8'd67:
            if (b_addr[15] && b_addr[11]) begin
                if (!b_addr[14]) begin cw_en = 1'b1; cw_i = {1'b0, b_addr[13:12]}; end
                else if (b_addr[14:12] == 3'd7) begin rw_en = 1'b1; rw_d = {4'd0, b_dout[3:0]}; end
            end
        8'd69:
            if (b_addr[15:13] == 3'b101) begin
                if (!sel[3]) begin cw_en = 1'b1; cw_i = sel[2:0]; end
                else if (sel[3:0] == 4'd8) begin rw_en = 1'b1; rw_i = 4'd8; end
                else if (sel[3:0] <= 4'd11) begin rw_en = 1'b1; rw_i = sel[3:0] - 4'd9; rw_d = {2'd0, b_dout[5:0]}; end
            end
        8'd16, 8'd159, 8'd153:
            if (bandai_on) begin
                if (!b_addr[3] && M != 8'd153) begin cw_en = 1'b1; cw_i = b_addr[2:0]; end
                else if (b_addr[3:0] == 4'd8) begin rw_en = 1'b1; rw_i = 4'd8; rw_d = {4'd0, b_dout[3:0]}; end
            end
        8'd18:
            if (b_addr[15]) begin
                if (jk[2:0] == 3'd0 || (jk[2:0] == 3'd1 && !ja[1])) begin
                    rw_en = 1'b1; rw_i = {2'd0, jk[0], ja[1]};
                    if (ja[0]) begin rw_d = {2'd0, b_dout[1:0], 4'd0}; rw_m = 8'h30; end
                    else begin rw_d = {4'd0, b_dout[3:0]}; rw_m = 8'h0f; end
                end else if (jk[2:0] >= 3'd2 && jk[2:0] <= 3'd5) begin
                    cw_en = 1'b1; cw_i = {jk[1:0] - 2'd2, ja[1]};
                    if (ja[0]) begin cw_d = {1'b0, b_dout[3:0], 4'd0}; cw_m = 9'h0f0; end
                    else begin cw_d = {5'd0, b_dout[3:0]}; cw_m = 9'h00f; end
                end
            end
        8'd19, 8'd210:
            if (b_addr[15]) begin
                if (!nk[3]) begin cw_en = 1'b1; cw_i = nk[2:0]; end
                else if (nk[3:2] == 2'b10) begin rw_en = M == 8'd19; rw_i = nk; end
                else if (nk != 4'd15) begin rw_en = 1'b1; rw_i = nk - 4'd12; rw_d = {2'd0, b_dout[5:0]}; end
            end
        8'd206, 8'd76, 8'd88, 8'd95, 8'd154:
            if (b_addr[15:13] == 3'b100 && b_addr[0]) begin rw_en = 1'b1; rw_i = {1'b0, sel[2:0]}; end
        8'd68: if (b_addr[15]) begin rw_en = 1'b1; rw_i = b_addr[14:12] == 3'd6 ? 4'd7 : b_addr[14:12] == 3'd7 ? 4'd6 : {1'b0, b_addr[14:12]}; end
        8'd13: rw_en = b_addr[15];
        default: ;
        endcase
    end

    // ---- registers ----
    integer i;
    always @(posedge clk) begin
        if (rst) begin
            bank <= 8'd0;
            m1_sr <= 5'd0; m1_cnt <= 3'd0; m1_ctrl <= 5'h0c; m1_chr0 <= 5'd0; m1_chr1 <= 5'd0; m1_prg <= 5'd0;
            lastw <= 1'b0;
            m3_sel <= 8'd0; m3_latch <= 8'd0; m3_cnt <= 8'd0;
            m3_mirror <= cfg_mirror; m3_reload <= 1'b0; m3_irq_en <= 1'b0; m3_irq <= 1'b0;
            for (i = 0; i < 8; i = i + 1) begin m3_r[i] <= 8'd0; c[i] <= 9'd0; end
            for (i = 0; i < 16; i = i + 1) r[i] <= 8'd0;
            if (M == 8'd65) r[1] <= 8'd1;
            a12_prev <= 1'b0; a12_low <= 3'd0;
            sel <= 8'd0; mode <= 2'd0; x <= 1'b0;
            mir <= (M == 8'd32 && cfg_sub == 4'd1) ? 2'd3 : {1'b0, cfg_mirror};
            latch0 <= 1'b1; latch1 <= 1'b1; p_prev <= 14'd0;
            ic <= 16'd0; il <= 16'd0; ien <= 4'd0; icen <= 1'b0; iflag <= 1'b0; ia <= 1'b0; itog <= 1'b0;
            ipre <= 9'd0; idly <= 3'd0; reads2007 <= 2'd0;
        end else begin
            if (dot_ce) begin
                a12_prev <= a12;
                if (a12) a12_low <= 3'd0;
                else if (cpu_ce && !a12_low[2]) a12_low <= a12_low + 3'd1;
                m3_irq <= m3_irq_n;
                // MMC2/MMC4: the address leaves one of the four tiles' second bytes
                p_prev <= p_addr;
                if ((M == 8'd9 || M == 8'd10) && p_addr != p_prev) begin
                    if ((M == 8'd10 || p_prev[12]) ? p_prev[13:3] == 11'h1fb : p_prev == 14'h0fd8) latch0 <= 1'b0;
                    if ((M == 8'd10 || p_prev[12]) ? p_prev[13:3] == 11'h1fd : p_prev == 14'h0fe8) latch0 <= 1'b1;
                    if (p_prev[13:3] == 11'h3fb) latch1 <= 1'b0;
                    if (p_prev[13:3] == 11'h3fd) latch1 <= 1'b1;
                end
            end
            // the line counters
            if (is_m3) begin
                if (dot_ce) begin m3_cnt <= m3_cnt_c; if (m3_clk) m3_reload <= 1'b0; end
            end else begin
                m3_cnt <= rc_t; m3_reload <= rreload_t;
            end
            // the cycle counters
            ic <= ic_t; icen <= icen_t; ipre <= ipre_t; idly <= idly_t; iflag <= iflag_n;
            if (cpu_ce && b_rw && b_addr[15:13] == 3'b001 && b_addr[2:0] == 3'd7 && reads2007 != 2'd2) reads2007 <= reads2007 + 2'd1;

            if (cpu_ce) lastw <= !b_rw && b_addr[15];
            if (wr) begin
                case (M)
                8'd1: begin
                    if (b_dout[7]) begin m1_sr <= 5'd0; m1_cnt <= 3'd0; m1_ctrl <= m1_ctrl | 5'h0c; end
                    else if (lastw) ;
                    else if (m1_cnt == 3'd4) begin
                        case (b_addr[14:13])
                        2'd0: m1_ctrl <= m1_in;
                        2'd1: m1_chr0 <= m1_in;
                        2'd2: m1_chr1 <= m1_in;
                        default: m1_prg <= m1_in;
                        endcase
                        m1_sr <= 5'd0; m1_cnt <= 3'd0;
                    end else begin m1_sr <= m1_in; m1_cnt <= m1_cnt + 3'd1; end
                end
                8'd2, 8'd3, 8'd7: bank <= b_dout;
                8'd4, 8'd118, 8'd119: begin
                    case (m3_w)
                    3'd0: m3_sel <= b_dout;
                    3'd1: m3_r[m3_sel[2:0]] <= b_dout;
                    3'd2: if (M != 8'd118) m3_mirror <= ~b_dout[0];
                    3'd3: ;
                    3'd4: m3_latch <= b_dout;
                    3'd5: begin m3_cnt <= 8'd0; m3_reload <= 1'b1; end
                    3'd6: m3_irq_en <= 1'b0;
                    default: m3_irq_en <= 1'b1;
                    endcase
                end
                default: ;
                endcase
            end
            if (wr4) begin
                // the bank registers: one write port each (see below)
                if (rw_en) r[rw_i] <= (r[rw_i] & ~rw_m) | (rw_d & rw_m);
                if (cw_en) c[cw_i] <= (c[cw_i] & ~cw_m) | (cw_d & cw_m);
                // everything else
                case (M)
                8'd9, 8'd10: if (b_addr[15:12] == 4'hf) mir <= b_dout[0] ? 2'd0 : 2'd1;
                8'd68: if (b_addr[15:12] == 4'he) mir <= b_dout[1] ? b_dout[1:0] : {1'b0, !b_dout[0]};
                8'd152: if (b_addr[15]) mir <= {1'b1, b_dout[7]};
                8'd78: if (b_addr[15]) mir <= (cfg_alt || cfg_sub == 4'd3) ? {1'b0, b_dout[3]} : {1'b1, b_dout[3]};
                8'd89: if (b_addr[15]) mir <= {1'b1, b_dout[3]};
                8'd113: if ({b_addr[15:13], b_addr[8]} == 4'b010_1) mir <= {1'b0, b_dout[7]};
                8'd71: if (b_addr[15:12] == 4'h9) mir <= {1'b1, b_dout[4]};
                8'd97: if (b_addr[15:14] == 2'b10) mir <= {1'b0, b_dout[7]};
                8'd75: if (b_addr[15:12] == 4'h9) mir <= b_dout[0] ? 2'd0 : 2'd1;
                8'd21, 8'd22, 8'd23, 8'd25:
                    case (b_addr[15:12])
                    4'h9:
                        if (M == 8'd22) mir <= b_dout[0] ? 2'd0 : 2'd1;
                        else if (!ab[1]) mir <= {b_dout[1], b_dout[1] ? b_dout[0] : !b_dout[0]};
                        else if (ab == 2'd2) mode <= b_dout[1:0];
                    4'hf:
                        if (M != 8'd22)
                            case (ab)
                            2'd0: il <= {8'd0, il[7:4], b_dout[3:0]};
                            2'd1: il <= {8'd0, b_dout[3:0], il[3:0]};
                            2'd2: begin ien <= {1'b0, b_dout[2:0]}; ia <= b_dout[0]; ipre <= 9'd341; if (b_dout[1]) ic <= il; end
                            default: ien[1] <= ia;
                            endcase
                    default: ;
                    endcase
                8'd24, 8'd26:
                    if (b_addr[15:12] == 4'hb && ab == 2'd3) mir <= {b_dout[3], b_dout[3] ? b_dout[2] : !b_dout[2]};
                    else if (b_addr[15:12] == 4'hf)
                        case (ab)
                        2'd0: il <= {8'd0, b_dout};
                        2'd1: begin ien <= {1'b0, b_dout[2:0]}; ia <= b_dout[0]; ipre <= 9'd341; if (b_dout[1]) ic <= il; end
                        2'd2: ien[1] <= ia;
                        default: ;
                        endcase
                8'd85:
                    if (b_addr[15:12] == 4'he) begin
                        if (!(b_addr[4] | b_addr[3])) mir <= {b_dout[1], b_dout[1] ? b_dout[0] : !b_dout[0]};
                        else il <= {8'd0, b_dout};
                    end else if (b_addr[15:12] == 4'hf) begin
                        if (!(b_addr[4] | b_addr[3])) begin ien <= {1'b0, b_dout[2:0]}; ia <= b_dout[0]; ipre <= 9'd341; if (b_dout[1]) ic <= il; end
                        else ien[1] <= ia;
                    end
                8'd73:
                    case (b_addr[15:12])
                    4'h8: il[3:0] <= b_dout[3:0];
                    4'h9: il[7:4] <= b_dout[3:0];
                    4'ha: il[11:8] <= b_dout[3:0];
                    4'hb: il[15:12] <= b_dout[3:0];
                    4'hc: begin ien <= {1'b0, b_dout[2:0]}; ia <= b_dout[0]; if (b_dout[1]) ic <= il; end
                    4'hd: ien[1] <= ia;
                    default: ;
                    endcase
                8'd32: if (b_addr[15:12] == 4'h9 && cfg_sub != 4'd1) begin mir <= b_dout[0] ? 2'd0 : 2'd1; mode <= {b_dout[1], 1'b0}; end
                8'd65:
                    case ({b_addr[15:12], b_addr[2:0]})
                    7'b1001_000: mode <= {b_dout[7], 1'b0};
                    7'b1001_001: mir <= b_dout[6] ? 2'd2 : b_dout[7] ? 2'd0 : 2'd1;
                    7'b1001_011: icen <= b_dout[7];
                    7'b1001_100: ic <= il;
                    7'b1001_101: il[15:8] <= b_dout;
                    7'b1001_110: il[7:0] <= b_dout;
                    default: ;
                    endcase
                8'd33, 8'd48:
                    case ({b_addr[15:13], b_addr[1:0]})
                    5'b100_00: if (M == 8'd33) mir <= b_dout[6] ? 2'd0 : 2'd1;
                    5'b110_00: if (M == 8'd48) m3_latch <= ~b_dout;
                    5'b110_01: if (M == 8'd48) begin m3_cnt <= 8'd0; m3_reload <= 1'b1; end
                    5'b110_10: if (M == 8'd48) m3_irq_en <= 1'b1;
                    5'b110_11: if (M == 8'd48) begin m3_irq_en <= 1'b0; idly <= 3'd0; end
                    5'b111_00: if (M == 8'd48) mir <= b_dout[6] ? 2'd0 : 2'd1;
                    default: ;
                    endcase
                8'd80: if ({b_addr[15:8], b_addr[6:0]} == 15'b0111_1110_1110110) mir <= b_dout[0] ? 2'd1 : 2'd0;
                8'd82: if (b_addr == 16'h7ef6) begin mir <= b_dout[0] ? 2'd1 : 2'd0; mode <= {b_dout[1], 1'b0}; end
                8'd64, 8'd158:
                    if (b_addr[15])
                        case ({b_addr[14:13], b_addr[0]})
                        3'b00_0: sel <= b_dout;
                        3'b01_0: if (M == 8'd64) mir <= b_dout[0] ? 2'd0 : 2'd1;
                        3'b10_0: m3_latch <= b_dout;
                        3'b10_1: begin mode <= {1'b0, b_dout[0]}; m3_reload <= 1'b1; ipre <= 9'd0; end
                        3'b11_0: begin m3_irq_en <= 1'b0; idly <= 3'd0; end
                        3'b11_1: m3_irq_en <= 1'b1;
                        default: ;
                        endcase
                8'd67:
                    if (b_addr[15] && b_addr[11])
                        case (b_addr[14:12])
                        3'd4: begin if (itog) ic <= {ic_t[15:8], b_dout}; else ic <= {b_dout, ic_t[7:0]}; itog <= !itog; end
                        3'd5: begin icen <= b_dout[4]; itog <= 1'b0; end
                        3'd6: mir <= {b_dout[1], b_dout[1] ? b_dout[0] : !b_dout[0]};
                        default: ;
                        endcase
                8'd69:
                    if (b_addr[15:13] == 3'b100) sel <= {4'd0, b_dout[3:0]};
                    else if (b_addr[15:13] == 3'b101)
                        case (sel[3:0])
                        4'd12: mir <= {b_dout[1], b_dout[1] ? b_dout[0] : !b_dout[0]};
                        4'd13: begin ien[0] <= b_dout[0]; icen <= b_dout[7]; end
                        4'd14: ic <= {ic_t[15:8], b_dout};
                        4'd15: ic <= {b_dout, ic_t[7:0]};
                        default: ;
                        endcase
                8'd16, 8'd159, 8'd153:
                    if (bandai_on)
                        case (b_addr[3:0])
                        4'd9: mir <= {b_dout[1], b_dout[1] ? b_dout[0] : !b_dout[0]};
                        4'd10: begin icen <= b_dout[0]; if (bandai_lz) ic <= il; end
                        4'd11: if (bandai_lz) il[7:0] <= b_dout; else ic <= {ic_t[15:8], b_dout};
                        4'd12: if (bandai_lz) il[15:8] <= b_dout; else ic <= {b_dout, ic_t[7:0]};
                        default: if (M == 8'd153 && !b_addr[3]) x <= b_dout[0];
                        endcase
                8'd18:
                    if (b_addr[15:12] == 4'he)
                        case (ja)
                        2'd0: il[3:0] <= b_dout[3:0];
                        2'd1: il[7:4] <= b_dout[3:0];
                        2'd2: il[11:8] <= b_dout[3:0];
                        default: il[15:12] <= b_dout[3:0];
                        endcase
                    else if (b_addr[15:12] == 4'hf)
                        case (ja)
                        2'd0: ic <= il;
                        2'd1: ien <= b_dout[3:0];
                        2'd2: mir <= b_dout[1:0];
                        default: ;
                        endcase
                8'd19, 8'd210:
                    if (M == 8'd19 && b_addr[15:11] == 5'b01010) ic <= {1'b0, ic_t[14:8], b_dout};
                    else if (M == 8'd19 && b_addr[15:11] == 5'b01011) begin ic <= {1'b0, b_dout[6:0], ic_t[7:0]}; ien[0] <= b_dout[7]; end
                    else if (M == 8'd210 && n340 && b_addr[15:11] == 5'b11100)
                        case (b_dout[7:6])      // one-screen A, vertical, one-screen B, horizontal
                        2'd0: mir <= 2'd2;
                        2'd1: mir <= 2'd1;
                        2'd2: mir <= 2'd3;
                        default: mir <= 2'd0;
                        endcase
                8'd206, 8'd76, 8'd88, 8'd95, 8'd154:
                    if (b_addr[15]) begin
                        if (M == 8'd154) mir <= {1'b1, b_dout[6]};
                        if (b_addr[15:13] == 3'b100 && !b_addr[0]) sel <= {5'd0, b_dout[2:0]};
                    end
                default: ;
                endcase
            end
        end
    end
endmodule
`default_nettype wire
