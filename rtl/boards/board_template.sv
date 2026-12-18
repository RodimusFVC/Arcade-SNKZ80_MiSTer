//============================================================================
//  board_template.sv - SNKZ80 board template (NOT in files.qip, never compiled).
//  Copyright (C) 2026 Rodimus
//
//  Boards never instantiate a CPU, sound chip, ROM store or board RAM. Drive the pool ports. Copy this file to start a board.
//  Pools: rtl/snkz80_dispatcher.sv (chip slots, Shared ROM blocks rom0 / rom1, Shared RAM pool rpool, RAM_BLOCKS 11).
//  Boards go in rtl/boards/<board>/; replace the board's tie-off in the dispatcher.
//  Chip slots: z80_0 main, z80_1 sub, z80_2 sound (t80sv_z80r); ay8910_0 / ay8910_1; ym3526_0 (TYPE 2: opl2 = YM3812);
//  ym3526_1 (YM3526); ym3526_2 = Y8950 slot (pending chip). Leave a slot the board does not use at '0 with rst = 1.
//  ROM: rom0 (CPU side) / rom1 (video side), byte address into the 184 KB store, one clock to data; region bases in KB
//  from game_cfg[47:0] (bytes 0-5: maincpu, sub, audiocpu, tx_tiles, fg_tiles, proms). Tiles / sprites / ADPCM: DDR3
//  (rr_*: 4 row clients of the dispatcher rom_rows, 8-byte rows; ddr_byte_*), index-0 address = 0x2E000 + KB base from game_cfg bytes 6-13 (16-bit LE).
//  CRT Flip is mandatory: crt_flip mirrors the picture 180 degrees inside the board (HDMI follows).
//============================================================================

module board_template
(
    input  logic         clk,
    input  logic         reset,
    input  logic         pause,
    input  logic   [7:0] variant,
    input  logic [127:0] game_cfg,
    output logic         ce_pix,

    input  logic  [63:0] in_ports,

    output chip_pool_pkg::z80r_i_t   z80_0_i,
    input  chip_pool_pkg::z80r_o_t   z80_0_o,
    output chip_pool_pkg::z80r_i_t   z80_1_i,
    input  chip_pool_pkg::z80r_o_t   z80_1_o,
    output chip_pool_pkg::z80r_i_t   z80_2_i,
    input  chip_pool_pkg::z80r_o_t   z80_2_o,
    output chip_pool_pkg::ay8910_i_t ay8910_0_i,
    input  chip_pool_pkg::ay8910_o_t ay8910_0_o,
    output chip_pool_pkg::ay8910_i_t ay8910_1_i,
    input  chip_pool_pkg::ay8910_o_t ay8910_1_o,
    output chip_pool_pkg::ym3526_i_t ym3526_0_i,
    input  chip_pool_pkg::ym3526_o_t ym3526_0_o,
    output chip_pool_pkg::ym3526_i_t ym3526_1_i,
    input  chip_pool_pkg::ym3526_o_t ym3526_1_o,
    output chip_pool_pkg::ym3526_i_t ym3526_2_i,
    input  chip_pool_pkg::ym3526_o_t ym3526_2_o,
    output chip_pool_pkg::snkwave_i_t snkwave_0_i,
    input  chip_pool_pkg::snkwave_o_t snkwave_0_o,

    output logic  [17:0] rom0_a,
    input  logic   [7:0] rom0_d,
    output logic  [17:0] rom1_a,
    input  logic   [7:0] rom1_d,

    output logic  [3:0]        rr_req,
    output logic  [3:0][24:0]  rr_addr,
    input  logic  [3:0]        rr_gnt,
    input  logic  [3:0]        rr_rdy,
    input  logic  [63:0]       rr_q,
    output logic         ddr_byte_en,
    output logic  [24:0] ddr_byte_addr,
    input  logic   [7:0] ddr_byte_q,
    input  logic         ddr_byte_rdy,

    input  logic         crt_flip,
    input  logic   [3:0] h_adj,
    input  logic   [3:0] v_adj,

    output logic   [7:0] video_r,
    output logic   [7:0] video_g,
    output logic   [7:0] video_b,
    output logic         video_hs,
    output logic         video_vs,
    output logic         video_hblank,
    output logic         video_vblank,

    output logic signed [15:0] audio,

    input  logic  [15:0] hs_address,
    input  logic   [7:0] hs_data_in,
    output logic   [7:0] hs_data_out,
    input  logic         hs_write,

    output ram_pool_pkg::pram_i_t [10:0] pr_i,
    input  ram_pool_pkg::pram_o_t [10:0] pr_o
);

endmodule
