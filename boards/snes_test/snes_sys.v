/*
 * mach65 -- the SNES test's machine with its memory: the machine
 * (rtl/snes/snes.v), its master clock, the cartridge's ROM in block RAM
 * and main memory on SDRAM (sh_sdram2x). The board top (top.v) adds
 * clocks, controllers and the picture; sim/snes_sys_tb.cpp runs this
 * against the model with an SDRAM that keeps the data sheet's times.
 *
 * Sources: as top.v.
 */
`default_nettype none
module snes_sys #(
    parameter CAPTURE_NEG = 1,
    parameter ROM_HEX = "build/roms/mach65-snes-test.hex"
) (
    input  wire        pclk,
    input  wire        clk2,
    input  wire        rst_p,           // the clocks are not there yet
    input  wire        rst_m,           // the machine held (rst_p, !ready, the reset button)
    output wire        ready,
    input  wire [15:0] pad0,
    input  wire [15:0] pad1,
    output wire        pix_we,
    output wire [7:0]  pix_x,
    output wire [7:0]  pix_line,
    output wire [14:0] pix,
    output wire        frame_start,
    output wire [8:0]  vid_dot,
    output wire [8:0]  vid_line,
    output wire        dbg_mce,
    output wire        dbg_alate,
    // the sound: the DSP's samples, and the outputs for a PT8211 or two sigma-delta pins
    output wire        snd_stb,
    output wire signed [15:0] snd_l,
    output wire signed [15:0] snd_r,
    output wire        aud_sd_l, aud_sd_r, aud_bck, aud_ws, aud_din,       // the sound unit's RAM answered late
    output wire        dbg_cyc,
    output wire [23:0] dbg_addr,
    output wire        dbg_wr,
    output wire        dbg_io,
    output wire [7:0]  dbg_data,
    output wire        sd_cke,
    output wire        sd_cs_n,
    output wire        sd_ras_n,
    output wire        sd_cas_n,
    output wire        sd_we_n,
    output wire [1:0]  sd_ba,
    output wire [12:0] sd_a,
    output wire [1:0]  sd_dm,
    output wire [15:0] sd_dq_o,
    output wire        sd_dq_oe,
    input  wire [15:0] sd_dq_i
);
    wire mce;
    sh_dotclk #(.NUM(1364), .DEN(1600)) mclk (.clk(pclk), .rst(rst_m), .tick(mce));
    assign dbg_mce = mce;
    wire        mem_req, mem_we, mem_rf;
    wire [24:0] mem_addr;
    wire [7:0]  mem_d, mem_q;
    snes #(.MEMLAT(3)) m (
        .clk(pclk), .rst(rst_m), .mce(mce), .pad0(pad0), .pad1(pad1),
        .hirom(1'b0), .rom_size(25'd32768), .rom_mask(25'h7fff), .sram_mask(17'd2047), .sram_en(1'b1),     // the cartridge's 2 KB of RAM (kept nowhere here)
        .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr), .mem_d(mem_d), .mem_q(mem_q), .mem_rf(mem_rf),
        .x_req(1'b0), .x_we(1'b0), .x_addr(25'd0), .x_d(8'd0), .x_q(), .x_ack(),
        .pix_we(pix_we), .pix_x(pix_x), .pix_line(pix_line), .pix(pix), .frame_start(frame_start),
        .vid_dot(vid_dot), .vid_line(vid_line),
        .dbg_cyc(dbg_cyc), .dbg_addr(dbg_addr), .dbg_wr(dbg_wr), .dbg_io(dbg_io), .dbg_data(dbg_data), .dbg_v(), .dbg_h(),
        .dbg_acyc(), .dbg_aaddr(), .dbg_akind(), .dbg_adata(), .dbg_alate(dbg_alate),
        .snd_stb(snd_stb), .snd_l(snd_l), .snd_r(snd_r));
    sh_audio_st #(.CLK_HZ(25200000)) audio (
        .clk(pclk), .rst(rst_m), .snd_l(snd_l), .snd_r(snd_r), .snd_stb(snd_stb),
        .sd_l(aud_sd_l), .sd_r(aud_sd_r), .bck(aud_bck), .ws(aud_ws), .din(aud_din));

    // the ROM's byte is there the clock after the request and held: in
    // time for the machine, which takes it three clocks after
    reg  [7:0] rom [0:32767];
    initial $readmemh(ROM_HEX, rom);
    reg  [7:0] rom_q;
    reg        sel_rom;
    wire       is_rom = mem_addr[24];
    always @(posedge pclk) begin
        if (mem_req && !mem_rf && !mem_we && is_rom) rom_q <= rom[mem_addr[14:0]];
        if (mem_req && !mem_rf && !mem_we) sel_rom <= is_rom;
    end
    wire [7:0] sd_q;
    assign mem_q = sel_rom ? rom_q : sd_q;

    sh_sdram2x #(.CAPTURE_NEG(CAPTURE_NEG)) sdram (
        .clk(pclk), .clk2(clk2), .rst(rst_p), .ready(ready),
        .req(mem_req && (mem_rf || !is_rom)), .we(mem_we), .addr(mem_addr), .d(mem_d), .q(sd_q),
        .rf(mem_rf), .self_ref(rst_m),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n),
        .sd_ba(sd_ba), .sd_a(sd_a), .sd_dm(sd_dm), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .sd_dq_i(sd_dq_i));
endmodule
`default_nettype wire
