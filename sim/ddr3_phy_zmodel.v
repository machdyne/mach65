/*
 * mach65 -- for simulation: Zeitlos's own stand-ins behind the real
 * PHY's ports. Its simulation PHY (sim/zeitlos/ddr3_phy_sim.v: pins,
 * strobes, real delays) and its model of the DRAM
 * (sim/zeitlos/ddr3_model.v), which keeps the part's timing rules in
 * picoseconds at the pins and counts every one broken: tRCD, tRP,
 * tRC, tRAS, tRFC, the write recovery, the mode registers, the
 * refresh rate.
 *
 * This is the second opinion on sh_ddr3mem.v's engine: the stand-in
 * the system benches use (sim/ddr3_phy_model.v) was written with the
 * engine; these were written for Zeitlos's controller, before it.
 *
 * One number is not Zeitlos's here. Its model fails a memory left
 * two refresh intervals without a refresh, which its controller never
 * does. The part allows eight refreshes to be put off (nine intervals
 * between two), and the engine uses a little of that: the model is
 * given 4.5 times the interval, so that it fails at nine.
 *
 * The tuning inputs do nothing: this PHY needs no training.
 *
 * Sources: the ports of Zeitlos's ddr3_phy_ecp5.v; JEDEC DDR3 (the
 * refresh allowance).
 */
`timescale 1ps/1ps
`default_nettype none
module ddr3_phy_ecp5 (
    input wire clk_i,
    input wire eclk_i,
    input wire rst_i,
    input wire ddrdel_i,
    input wire pause_i,
    input wire phy_rst_i,
    input wire ctl_reset_n_i,
    input wire ctl_cke_i,
    input wire ctl_odt_i,
    input wire ctl_cs_n_i,
    input wire ctl_ras_n_i,
    input wire ctl_cas_n_i,
    input wire ctl_we_n_i,
    input wire [15:0] ctl_a_i,
    input wire [2:0] ctl_ba_i,
    input wire ctl_wren_i,
    input wire [127:0] ctl_wdata_i,
    input wire [15:0] ctl_wmask_i,
    input wire ctl_rden_i,
    output wire ctl_rvalid_o,
    output wire [127:0] ctl_rdata_o,
    input wire [2:0] cfg_wr_delay_i,
    input wire [2:0] cfg_rd_gate0_i,
    input wire [2:0] cfg_rd_gate1_i,
    input wire [2:0] cfg_rdclksel0_i,
    input wire [2:0] cfg_rdclksel1_i,
    input wire [3:0] cfg_rd_off0_i,
    input wire [3:0] cfg_rd_off1_i,
    output wire [1:0] sts_datavalid_o,
    output wire [1:0] sts_burstdet_o,
    input wire sts_clear_i,
    output wire [15:0] ddr3_a,
    output wire [2:0] ddr3_ba,
    output wire ddr3_ras_n,
    output wire ddr3_cas_n,
    output wire ddr3_we_n,
    output wire ddr3_cs_n,
    output wire ddr3_cke,
    output wire ddr3_odt,
    output wire ddr3_reset_n,
    output wire [1:0] ddr3_dm,
    inout wire [15:0] ddr3_dq,
    inout wire [1:0] ddr3_dqs_p,
    output wire ddr3_clk_p
);
    wire [1:0] dm; wire [1:0] dqs;
    wire d_reset_n, d_cke, d_odt, d_cs_n, d_ras_n, d_cas_n, d_we_n;
    wire [15:0] d_a; wire [2:0] d_ba;
    ddr3_phy_sim #(.TCK_PS(10417), .CL(6), .CWL(6)) phy (
        .clk_i(clk_i), .ck_i(eclk_i), .rst_i(rst_i),
        .ctl_reset_n_i(ctl_reset_n_i), .ctl_cke_i(ctl_cke_i), .ctl_odt_i(ctl_odt_i), .ctl_cs_n_i(ctl_cs_n_i),
        .ctl_ras_n_i(ctl_ras_n_i), .ctl_cas_n_i(ctl_cas_n_i), .ctl_we_n_i(ctl_we_n_i), .ctl_a_i(ctl_a_i), .ctl_ba_i(ctl_ba_i),
        .ctl_wren_i(ctl_wren_i), .ctl_wdata_i(ctl_wdata_i), .ctl_wmask_i(ctl_wmask_i), .ctl_rden_i(ctl_rden_i),
        .ctl_rvalid_o(ctl_rvalid_o), .ctl_rdata_o(ctl_rdata_o),
        .ddr_reset_n(d_reset_n), .ddr_cke(d_cke), .ddr_odt(d_odt), .ddr_cs_n(d_cs_n), .ddr_ras_n(d_ras_n),
        .ddr_cas_n(d_cas_n), .ddr_we_n(d_we_n), .ddr_a(d_a), .ddr_ba(d_ba), .ddr_dm(dm), .ddr_dq(ddr3_dq), .ddr_dqs(dqs));
    ddr3_model #(.ROW_BITS(15), .COL_BITS(10), .BANK_BITS(3), .ROW_ALIAS(6), .TCK_PS(10417), .TREFI_PS(35100000)) dram (
        .ck(eclk_i), .reset_n(d_reset_n), .cke(d_cke), .cs_n(d_cs_n), .ras_n(d_ras_n), .cas_n(d_cas_n), .we_n(d_we_n),
        .a(d_a), .ba(d_ba), .dm(dm), .dq(ddr3_dq), .dqs(dqs));
    assign ddr3_a = d_a; assign ddr3_ba = d_ba; assign ddr3_ras_n = d_ras_n; assign ddr3_cas_n = d_cas_n; assign ddr3_we_n = d_we_n;
    assign ddr3_cs_n = d_cs_n; assign ddr3_cke = d_cke; assign ddr3_odt = d_odt; assign ddr3_reset_n = d_reset_n;
    assign ddr3_dm = dm; assign ddr3_dqs_p = dqs; assign ddr3_clk_p = eclk_i;
    assign sts_datavalid_o = 2'b11; assign sts_burstdet_o = 2'b11;
endmodule
`default_nettype wire
