/*
 * mach65 shell -- an SNES controller's twelve buttons from what a USB
 * HID host (shell/ext/usb_hid_host) reports of one device: a pad, or
 * a keyboard. The word is in the order the controller sends its bits,
 * the first in bit 15:
 *
 *   bit   15 B  14 Y  13 Select  12 Start  11 Up  10 Down  9 Left  8 Right
 *          7 A   6 X   5 L        4 R       3-0 none
 *
 *   keyboard  B: Z   Y: A   A: X   X: S   L: Q   R: W
 *             Select: Tab or Shift   Start: Enter   the arrow keys
 *   pad       its A, B, X, Y, Select, Start, directions; L and R from
 *             its report's seventh byte, bits 0 and 1, where the pads
 *             the host knows keep them (a pad that keeps them elsewhere
 *             has none here)
 *
 * `reset_key` is F12 on a keyboard.
 *
 * Sources: the USB HID usage tables (the keyboard page's key numbers);
 * SNESDEV (the controller's bit order).
 */
`default_nettype none
module sh_pad_snes (
    input  wire [1:0]  typ,             // 0 nothing, 1 keyboard, 2 mouse, 3 pad
    input  wire [7:0]  key_modifiers,
    input  wire [7:0]  key1, key2, key3, key4,
    input  wire        game_l, game_r, game_u, game_d,
    input  wire        game_a, game_b, game_x, game_y, game_sel, game_sta,
    input  wire [63:0] report,
    output wire [15:0] pad,
    output wire        reset_key
);
    function held(input [31:0] keys, input [7:0] k);
        held = (keys[7:0] == k) || (keys[15:8] == k) || (keys[23:16] == k) || (keys[31:24] == k);
    endfunction
    wire [31:0] ks = {key4, key3, key2, key1};
    wire kb = (typ == 2'd1), gp = (typ == 2'd3);
    wire shift = key_modifiers[1] | key_modifiers[5];
    assign pad[15] = (kb && held(ks, 8'h1d)) || (gp && game_b);
    assign pad[14] = (kb && held(ks, 8'h04)) || (gp && game_y);
    assign pad[13] = (kb && (held(ks, 8'h2b) || shift)) || (gp && game_sel);
    assign pad[12] = (kb && held(ks, 8'h28)) || (gp && game_sta);
    assign pad[11] = (kb && held(ks, 8'h52)) || (gp && game_u);
    assign pad[10] = (kb && held(ks, 8'h51)) || (gp && game_d);
    assign pad[9]  = (kb && held(ks, 8'h50)) || (gp && game_l);
    assign pad[8]  = (kb && held(ks, 8'h4f)) || (gp && game_r);
    assign pad[7]  = (kb && held(ks, 8'h1b)) || (gp && game_a);
    assign pad[6]  = (kb && held(ks, 8'h16)) || (gp && game_x);
    assign pad[5]  = (kb && held(ks, 8'h14)) || (gp && report[48]);
    assign pad[4]  = (kb && held(ks, 8'h1a)) || (gp && report[49]);
    assign pad[3:0] = 4'd0;
    assign reset_key = kb && held(ks, 8'h45);
endmodule
`default_nettype wire
