//============================================================================
//  snkz80_dispatcher - SNKZ80 shared pools and board select
//  Copyright (C) 2026 Rodimus
//============================================================================

module snkz80_dispatcher
(
    input  logic         clk,
    input  logic         reset,
    input  logic         pause,
    input  logic   [7:0] variant,
    input  logic   [7:0] core_byte,
    input  logic   [7:0] game_flags2,
    input  logic [127:0] game_cfg,
    output logic         ce_pix,

    input  logic  [63:0] in_ports,
    input  logic  [27:0] dials,           // tdfever board: the four knob counters {P4, P3, P2, P1}, 7 bits each

    input  logic  [24:0] ioctl_addr,
    input  logic   [7:0] ioctl_dout,
    input  logic         ioctl_wr0,

    output logic         ddr_row_req,
    output logic  [24:0] ddr_row_addr,
    input  logic  [63:0] ddr_row_q,
    input  logic         ddr_row_rdy,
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

    output logic signed [15:0] audio_l,
    output logic signed [15:0] audio_r,

    input  logic  [15:0] hs_address,
    input  logic   [7:0] hs_data_in,
    output logic   [7:0] hs_data_out,
    input  logic         hs_write
);

//   variant 0 test card; 1-22 = tools/gen_mra.py VARIANTS (one per machine config)
wire is_tc = variant == 8'd0;
wire is_mv = variant >= 8'd1 && variant <= 8'd3;   // marvins board: marvins / vangrd2 (madcrash) / madcrush
wire is_tk = variant >= 8'd4 && variant <= 8'd12;   // tnk3 board: jcross / sgladiat / hal21 / tnk3 / aso / athena / fitegolf / fitegolf2 / countryc
wire is_ik = variant >= 8'd13 && variant <= 8'd14;   // ikari board: ikari / victroad
wire is_gw = variant >= 8'd15 && variant <= 8'd20;   // gwar board: bermudat / psychos / gwar / gwara / chopper1 / choppera
wire is_td = variant >= 8'd21 && variant <= 8'd22;   // tdfever board: tdfever / tdfever2

/////////////////////////////  Shared CPU / sound chip pool  /////////////////////////////

chip_pool_pkg::z80r_i_t z80_0_i;
chip_pool_pkg::z80r_o_t z80_0_o;
chip_pool_pkg::z80r_i_t z80_1_i;
chip_pool_pkg::z80r_o_t z80_1_o;
chip_pool_pkg::z80r_i_t z80_2_i;
chip_pool_pkg::z80r_o_t z80_2_o;
chip_pool_pkg::ay8910_i_t ay8910_0_i;
chip_pool_pkg::ay8910_o_t ay8910_0_o;
chip_pool_pkg::ay8910_i_t ay8910_1_i;
chip_pool_pkg::ay8910_o_t ay8910_1_o;
chip_pool_pkg::ym3526_i_t ym3526_0_i;
chip_pool_pkg::ym3526_o_t ym3526_0_o;
chip_pool_pkg::ym3526_i_t ym3526_1_i;
chip_pool_pkg::ym3526_o_t ym3526_1_o;
chip_pool_pkg::ym3526_i_t ym3526_2_i;
chip_pool_pkg::ym3526_o_t ym3526_2_o;

//   z80_0 main / z80_1 sub / z80_2 sound: users mv tk ik gw td
t80sv_z80r z80_0 (.clk(clk), .i(z80_0_i), .o(z80_0_o));
t80sv_z80r z80_1 (.clk(clk), .i(z80_1_i), .o(z80_1_o));
t80sv_z80r z80_2 (.clk(clk), .i(z80_2_i), .o(z80_2_o));

//   ay8910_0 / ay8910_1: users mv (marvins, vangrd2, madcrash, madcrush), tk (jcross, sgladiat, hal21)
ay8910sv_fleet #(.TYPE(0)) ay8910_0 (.clk(clk), .i(ay8910_0_i), .o(ay8910_0_o));
ay8910sv_fleet #(.TYPE(0)) ay8910_1 (.clk(clk), .i(ay8910_1_i), .o(ay8910_1_o));

//   ym3526_0: YM3526 (opl2 0) tk ik gw td / YM3812 (opl2 1) tk fitegolf countryc, gw chopper
ym3526sv_fleet #(.TYPE(2)) ym3526_0 (.clk(clk), .i(ym3526_0_i), .o(ym3526_0_o));
//   ym3526_1: YM3526, users tk (athena), ik (ikari)
ym3526sv_fleet #(.TYPE(0)) ym3526_1 (.clk(clk), .i(ym3526_1_i), .o(ym3526_1_o));
//   ym3526_2: Y8950, users ik (victroad), gw (all), td (all)
ym3526sv_fleet #(.TYPE(3)) ym3526_2 (.clk(clk), .i(ym3526_2_i), .o(ym3526_2_o));
//   snkwave_0: SNK wave generator, users mv (marvins, vangrd2, madcrash, madcrush)
chip_pool_pkg::snkwave_i_t snkwave_0_i;
chip_pool_pkg::snkwave_o_t snkwave_0_o;
snkwave_fleet snkwave_0 (.clk(clk), .i(snkwave_0_i), .o(snkwave_0_o));

chip_pool_pkg::z80r_i_t mv_z80_0_i;
chip_pool_pkg::z80r_i_t mv_z80_1_i;
chip_pool_pkg::z80r_i_t mv_z80_2_i;
chip_pool_pkg::ay8910_i_t mv_ay8910_0_i;
chip_pool_pkg::ay8910_i_t mv_ay8910_1_i;
chip_pool_pkg::snkwave_i_t mv_snkwave_0_i;
chip_pool_pkg::z80r_i_t tk_z80_0_i;
chip_pool_pkg::z80r_i_t tk_z80_1_i;
chip_pool_pkg::z80r_i_t tk_z80_2_i;
chip_pool_pkg::ay8910_i_t tk_ay8910_0_i;
chip_pool_pkg::ay8910_i_t tk_ay8910_1_i;
chip_pool_pkg::ym3526_i_t tk_ym3526_0_i;
chip_pool_pkg::ym3526_i_t tk_ym3526_1_i;
chip_pool_pkg::z80r_i_t ik_z80_0_i;
chip_pool_pkg::z80r_i_t ik_z80_1_i;
chip_pool_pkg::z80r_i_t ik_z80_2_i;
chip_pool_pkg::ym3526_i_t ik_ym3526_0_i;
chip_pool_pkg::ym3526_i_t ik_ym3526_1_i;
chip_pool_pkg::ym3526_i_t ik_ym3526_2_i;
chip_pool_pkg::z80r_i_t gw_z80_0_i;
chip_pool_pkg::z80r_i_t gw_z80_1_i;
chip_pool_pkg::z80r_i_t gw_z80_2_i;
chip_pool_pkg::ym3526_i_t gw_ym3526_0_i;
chip_pool_pkg::ym3526_i_t gw_ym3526_2_i;
chip_pool_pkg::z80r_i_t td_z80_0_i;
chip_pool_pkg::z80r_i_t td_z80_1_i;
chip_pool_pkg::z80r_i_t td_z80_2_i;
chip_pool_pkg::ym3526_i_t td_ym3526_0_i;
chip_pool_pkg::ym3526_i_t td_ym3526_2_i;

assign z80_0_i = is_mv ? mv_z80_0_i : is_tk ? tk_z80_0_i : is_ik ? ik_z80_0_i : is_gw ? gw_z80_0_i : is_td ? td_z80_0_i : '0;
assign z80_1_i = is_mv ? mv_z80_1_i : is_tk ? tk_z80_1_i : is_ik ? ik_z80_1_i : is_gw ? gw_z80_1_i : is_td ? td_z80_1_i : '0;
assign z80_2_i = is_mv ? mv_z80_2_i : is_tk ? tk_z80_2_i : is_ik ? ik_z80_2_i : is_gw ? gw_z80_2_i : is_td ? td_z80_2_i : '0;
always_comb begin
    ay8910_0_i = is_mv ? mv_ay8910_0_i : is_tk ? tk_ay8910_0_i : '0;
    if (!(is_mv | is_tk)) ay8910_0_i.rst = 1'b1;
end
always_comb begin
    ay8910_1_i = is_mv ? mv_ay8910_1_i : is_tk ? tk_ay8910_1_i : '0;
    if (!(is_mv | is_tk)) ay8910_1_i.rst = 1'b1;
end
always_comb begin
    snkwave_0_i = is_mv ? mv_snkwave_0_i : '0;
    if (!is_mv) snkwave_0_i.rst = 1'b1;
end
always_comb begin
    ym3526_0_i = is_tk ? tk_ym3526_0_i : is_ik ? ik_ym3526_0_i : is_gw ? gw_ym3526_0_i : is_td ? td_ym3526_0_i : '0;
    if (!(is_tk | is_ik | is_gw | is_td)) ym3526_0_i.rst = 1'b1;
end
always_comb begin
    ym3526_1_i = is_tk ? tk_ym3526_1_i : is_ik ? ik_ym3526_1_i : '0;
    if (!(is_tk | is_ik)) ym3526_1_i.rst = 1'b1;
end
always_comb begin
    ym3526_2_i = is_ik ? ik_ym3526_2_i : is_gw ? gw_ym3526_2_i : is_td ? td_ym3526_2_i : '0;
    if (!(is_ik | is_gw | is_td)) ym3526_2_i.rst = 1'b1;
end

/////////////////////////////  Shared ROM blocks  /////////////////////////////

//   one store, max-game packing (tools/gen_mra.py --rom-budget): index-0 0x00000-0x2DFFF = maincpu, sub, audiocpu,
//   tx_tiles, fg_tiles, proms of the running set, packed; bases in KB = game_cfg bytes 0-5 (game-ID 84-89).
//   0x2E000 up (bg / sp16 / sp32 tiles, ym2 ADPCM) = DDR3 only (ddr_rom, ROM_OFFCHIP); bases in KB from 0x2E000 =
//   game_cfg bytes 6-13 (16-bit LE). Blocks: 128K @ 00000, 32K @ 20000, 16K @ 28000, 8K @ 2C000.
//   Port A: ioctl load while reset, else rom0 (board CPU side); port B: rom1 (board video side). Load decode = address only.
localparam int ROM_AW = 18;
localparam logic [24:0] ROM_STORE = 25'h2E000;

logic [ROM_AW-1:0] rom0_a, rom1_a, tc_rom_a, ra, rb;
logic        [7:0] rom0_d, rom1_d;
logic        [3:0] qa_w;
logic        [7:0] qa [4];
logic        [7:0] qb [4];
logic        [1:0] sa, sb;
wire               rom_we = ioctl_wr0 && ioctl_addr < ROM_STORE;

assign ra = reset ? ioctl_addr[ROM_AW-1:0] : rom0_a;
assign rb = rom1_a;

function automatic [1:0] rom_blk(input logic [ROM_AW-1:0] a);
    rom_blk = !a[17] ? 2'd0 : a[17:15] == 3'b100 ? 2'd1 : a[17:14] == 4'b1010 ? 2'd2 : 2'd3;
endfunction

always_comb begin
    qa_w = '0;
    if (rom_we) qa_w[rom_blk(ioctl_addr[ROM_AW-1:0])] = 1'b1;
end

dpram_dc #(.widthad_a(17)) rom_b0 (.clock_a(clk), .address_a(ra[16:0]), .data_a(ioctl_dout), .wren_a(qa_w[0]), .q_a(qa[0]),
                                   .clock_b(clk), .address_b(rb[16:0]), .data_b(8'd0), .wren_b(1'b0), .q_b(qb[0]));
dpram_dc #(.widthad_a(15)) rom_b1 (.clock_a(clk), .address_a(ra[14:0]), .data_a(ioctl_dout), .wren_a(qa_w[1]), .q_a(qa[1]),
                                   .clock_b(clk), .address_b(rb[14:0]), .data_b(8'd0), .wren_b(1'b0), .q_b(qb[1]));
dpram_dc #(.widthad_a(14)) rom_b2 (.clock_a(clk), .address_a(ra[13:0]), .data_a(ioctl_dout), .wren_a(qa_w[2]), .q_a(qa[2]),
                                   .clock_b(clk), .address_b(rb[13:0]), .data_b(8'd0), .wren_b(1'b0), .q_b(qb[2]));
dpram_dc #(.widthad_a(13)) rom_b3 (.clock_a(clk), .address_a(ra[12:0]), .data_a(ioctl_dout), .wren_a(qa_w[3]), .q_a(qa[3]),
                                   .clock_b(clk), .address_b(rb[12:0]), .data_b(8'd0), .wren_b(1'b0), .q_b(qb[3]));

always_ff @(posedge clk) begin
    sa <= rom_blk(ra);
    sb <= rom_blk(rb);
end

assign rom0_d = qa[sa];
assign rom1_d = qb[sb];

logic [ROM_AW-1:0] mv_rom0_a, mv_rom1_a;
logic [ROM_AW-1:0] tk_rom0_a, tk_rom1_a;
logic [ROM_AW-1:0] ik_rom0_a, ik_rom1_a;
logic [ROM_AW-1:0] gw_rom0_a, gw_rom1_a;
logic [ROM_AW-1:0] td_rom0_a, td_rom1_a;
assign rom0_a = is_mv ? mv_rom0_a : is_tk ? tk_rom0_a : is_ik ? ik_rom0_a : is_gw ? gw_rom0_a : is_td ? td_rom0_a : '0;
assign rom1_a = is_tc ? tc_rom_a : is_mv ? mv_rom1_a : is_tk ? tk_rom1_a : is_ik ? ik_rom1_a : is_gw ? gw_rom1_a : is_td ? td_rom1_a : '0;

/////////////////////////////  Shared DDR3 row port  /////////////////////////////

//   rom_rows: the running board's row clients (tile / sprite planes) share ddr_rom's row port; INFL = top level ROW_INFL
localparam int RR_N = 4;

logic [RR_N-1:0]        rr_req, rr_gnt, rr_rdy;
logic [RR_N-1:0][24:0]  rr_addr;
logic [63:0]            rr_q;
logic [RR_N-1:0]        mv_rr_req;
logic [RR_N-1:0][24:0]  mv_rr_addr;
logic [RR_N-1:0]        tk_rr_req;
logic [RR_N-1:0][24:0]  tk_rr_addr;
logic [RR_N-1:0]        ik_rr_req;
logic [RR_N-1:0][24:0]  ik_rr_addr;
logic [RR_N-1:0]        gw_rr_req;
logic [RR_N-1:0][24:0]  gw_rr_addr;
logic [RR_N-1:0]        td_rr_req;
logic [RR_N-1:0][24:0]  td_rr_addr;

assign rr_req  = is_mv ? mv_rr_req : is_tk ? tk_rr_req : is_ik ? ik_rr_req : is_gw ? gw_rr_req : is_td ? td_rr_req : '0;
assign rr_addr = is_mv ? mv_rr_addr : is_tk ? tk_rr_addr : is_ik ? ik_rr_addr : is_gw ? gw_rr_addr : is_td ? td_rr_addr : '0;

rom_rows #(.N(RR_N), .INFL(4)) rows
(
    .clk(clk), .reset(reset), .req(rr_req), .addr(rr_addr), .gnt(rr_gnt), .rdy(rr_rdy), .q(rr_q),
    .row_req(ddr_row_req), .row_addr(ddr_row_addr), .row_q(ddr_row_q), .row_rdy(ddr_row_rdy)
);

/////////////////////////////  Shared RAM pool  /////////////////////////////

//   block  size  marvins (mv)          tnk3 (tk)                   ikari (ik)       gwar (gw) / tdfever (td)
//   0      8K    sprite + work c000    sprite + work (2K)          sprite + work 6K sprite + work 6K
//   1      8K    bg vram 2K            bg vram (2K-8K)             bg vram 2K       bg vram 2K
//   2      2K    tx vram (+ work)      tx vram (+ work)            tx vram (+ work) tx vram (+ work)
//   3      2K    fg vram               bg line buffer              bg line buffer   -
//   4      2K    sharedram             aso sharedram               tx line buffer   sharedram d800
//   5      2K    sharedram2            tnk3 sub-only f000 / sgladiat e800   -       -
//   6      4K    sound RAM 2K + tx line sound RAM 2K / 4K           sound RAM 4K     sound RAM 4K
//                buffer (upper 2K)
//   7-10   1K    line buffers (halves = line parity): marvins 7 / 8 sprites lo / hi, 9 bg, 10 fg; ikari 7 lo, 8 hi;
//                tnk3 7 lo, 8 hi, 9 tx, 10 unused; gwar 7 lo, 8 hi (3 bg line, 5 tx line)
//   hiscore: port B of blocks 0 / 2 / 4 by main-CPU address (board decode); test card: block 0
localparam int RAM_BLOCKS = 11;

ram_pool_pkg::pram_i_t [RAM_BLOCKS-1:0] pool_i;
ram_pool_pkg::pram_o_t [RAM_BLOCKS-1:0] pool_o;
ram_pool_pkg::pram_i_t [0:0] tc_pr_i;
ram_pool_pkg::pram_i_t [RAM_BLOCKS-1:0] mv_pr_i;
ram_pool_pkg::pram_i_t [RAM_BLOCKS-1:0] tk_pr_i;
ram_pool_pkg::pram_i_t [RAM_BLOCKS-1:0] ik_pr_i;
ram_pool_pkg::pram_i_t [RAM_BLOCKS-1:0] gw_pr_i;
ram_pool_pkg::pram_i_t [RAM_BLOCKS-1:0] td_pr_i;

always_comb begin
    pool_i = '0;
    if (is_tc) pool_i[0] = tc_pr_i[0];
    if (is_mv) pool_i = mv_pr_i;
    if (is_tk) pool_i = tk_pr_i;
    if (is_ik) pool_i = ik_pr_i;
    if (is_gw) pool_i = gw_pr_i;
    if (is_td) pool_i = td_pr_i;
end

function automatic int ram_aw(input int n);
    ram_aw = n <= 1 ? 13 : n <= 5 ? 11 : n == 6 ? 12 : 10;
endfunction

genvar pn;
generate
    for (pn = 0; pn < RAM_BLOCKS; pn = pn + 1) begin : rpool
        localparam int AW = ram_aw(pn);
        dpram_dc #(.widthad_a(AW)) ram
        (
            .clock_a(clk), .address_a(pool_i[pn].a_addr[AW-1:0]), .data_a(pool_i[pn].a_d), .wren_a(pool_i[pn].a_we),
            .q_a(pool_o[pn].a_q),
            .clock_b(clk), .address_b(pool_i[pn].b_addr[AW-1:0]), .data_b(pool_i[pn].b_d), .wren_b(pool_i[pn].b_we),
            .q_b(pool_o[pn].b_q)
        );
    end
endgenerate

/////////////////////////////  Boards  /////////////////////////////

logic        mv_ce, mv_hs, mv_vs, mv_hb, mv_vb, mv_byte_en;
logic  [7:0] mv_r, mv_g, mv_b, mv_hs_d;
logic [24:0] mv_byte_addr;
logic signed [15:0] mv_audio;
logic        tk_ce, tk_hs, tk_vs, tk_hb, tk_vb, tk_byte_en;
logic  [7:0] tk_r, tk_g, tk_b, tk_hs_d;
logic [24:0] tk_byte_addr;
logic signed [15:0] tk_audio;
logic        ik_ce, ik_hs, ik_vs, ik_hb, ik_vb, ik_byte_en;
logic  [7:0] ik_r, ik_g, ik_b, ik_hs_d;
logic [24:0] ik_byte_addr;
logic signed [15:0] ik_audio;
logic        gw_ce, gw_hs, gw_vs, gw_hb, gw_vb, gw_byte_en;
logic  [7:0] gw_r, gw_g, gw_b, gw_hs_d;
logic [24:0] gw_byte_addr;
logic signed [15:0] gw_audio;
logic        td_ce, td_hs, td_vs, td_hb, td_vb, td_byte_en;
logic  [7:0] td_r, td_g, td_b, td_hs_d;
logic [24:0] td_byte_addr;
logic signed [15:0] td_audio;

//   marvins board (marvins / vangrd2 (madcrash) / madcrush): rtl/boards/marvins/
//   (mv_ym3526 slots unused: the board drives them into reset, the muxes never select them)
marvins_board marvins
(
    .clk(clk),
    .reset(reset | ~is_mv),
    .pause(pause),
    .variant(variant),
    .game_cfg(game_cfg),
    .ce_pix(mv_ce),
    .in_ports(in_ports),
    .z80_0_i(mv_z80_0_i), .z80_0_o(z80_0_o),
    .z80_1_i(mv_z80_1_i), .z80_1_o(z80_1_o),
    .z80_2_i(mv_z80_2_i), .z80_2_o(z80_2_o),
    .ay8910_0_i(mv_ay8910_0_i), .ay8910_0_o(ay8910_0_o),
    .ay8910_1_i(mv_ay8910_1_i), .ay8910_1_o(ay8910_1_o),
    .ym3526_0_i(), .ym3526_0_o(ym3526_0_o),
    .ym3526_1_i(), .ym3526_1_o(ym3526_1_o),
    .ym3526_2_i(), .ym3526_2_o(ym3526_2_o),
    .snkwave_0_i(mv_snkwave_0_i), .snkwave_0_o(snkwave_0_o),
    .rom0_a(mv_rom0_a), .rom0_d(rom0_d),
    .rom1_a(mv_rom1_a), .rom1_d(rom1_d),
    .rr_req(mv_rr_req), .rr_addr(mv_rr_addr), .rr_gnt(rr_gnt), .rr_rdy(rr_rdy), .rr_q(rr_q),
    .ddr_byte_en(mv_byte_en), .ddr_byte_addr(mv_byte_addr), .ddr_byte_q(ddr_byte_q), .ddr_byte_rdy(ddr_byte_rdy),
    .crt_flip(crt_flip),
    .h_adj(h_adj),
    .v_adj(v_adj),
    .video_r(mv_r),
    .video_g(mv_g),
    .video_b(mv_b),
    .video_hs(mv_hs),
    .video_vs(mv_vs),
    .video_hblank(mv_hb),
    .video_vblank(mv_vb),
    .audio(mv_audio),
    .hs_address(hs_address),
    .hs_data_in(hs_data_in),
    .hs_data_out(mv_hs_d),
    .hs_write(hs_write),
    .pr_i(mv_pr_i),
    .pr_o(pool_o)
);

//   tnk3 board (jcross / sgladiat / hal21 / tnk3 / aso / athena / fitegolf / fitegolf2 / countryc): rtl/boards/tnk3/
//   (tk_ym3526_2 slot unused: the board drives it into reset, the mux below never selects it)
tnk3_board tnk3
(
    .clk(clk),
    .reset(reset | ~is_tk),
    .pause(pause),
    .variant(variant),
    .game_cfg(game_cfg),
    .ce_pix(tk_ce),
    .in_ports(in_ports),
    .z80_0_i(tk_z80_0_i), .z80_0_o(z80_0_o),
    .z80_1_i(tk_z80_1_i), .z80_1_o(z80_1_o),
    .z80_2_i(tk_z80_2_i), .z80_2_o(z80_2_o),
    .ay8910_0_i(tk_ay8910_0_i), .ay8910_0_o(ay8910_0_o),
    .ay8910_1_i(tk_ay8910_1_i), .ay8910_1_o(ay8910_1_o),
    .ym3526_0_i(tk_ym3526_0_i), .ym3526_0_o(ym3526_0_o),
    .ym3526_1_i(tk_ym3526_1_i), .ym3526_1_o(ym3526_1_o),
    .ym3526_2_i(), .ym3526_2_o(ym3526_2_o),
    .rom0_a(tk_rom0_a), .rom0_d(rom0_d),
    .rom1_a(tk_rom1_a), .rom1_d(rom1_d),
    .rr_req(tk_rr_req), .rr_addr(tk_rr_addr), .rr_gnt(rr_gnt), .rr_rdy(rr_rdy), .rr_q(rr_q),
    .ddr_byte_en(tk_byte_en), .ddr_byte_addr(tk_byte_addr), .ddr_byte_q(ddr_byte_q), .ddr_byte_rdy(ddr_byte_rdy),
    .crt_flip(crt_flip),
    .h_adj(h_adj),
    .v_adj(v_adj),
    .video_r(tk_r),
    .video_g(tk_g),
    .video_b(tk_b),
    .video_hs(tk_hs),
    .video_vs(tk_vs),
    .video_hblank(tk_hb),
    .video_vblank(tk_vb),
    .audio(tk_audio),
    .hs_address(hs_address),
    .hs_data_in(hs_data_in),
    .hs_data_out(tk_hs_d),
    .hs_write(hs_write),
    .pr_i(tk_pr_i),
    .pr_o(pool_o)
);

//   ikari board (ikari / victroad): rtl/boards/ikari/
ikari_board ikari
(
    .clk(clk),
    .reset(reset | ~is_ik),
    .pause(pause),
    .variant(variant),
    .game_cfg(game_cfg),
    .ce_pix(ik_ce),
    .in_ports(in_ports),
    .z80_0_i(ik_z80_0_i), .z80_0_o(z80_0_o),
    .z80_1_i(ik_z80_1_i), .z80_1_o(z80_1_o),
    .z80_2_i(ik_z80_2_i), .z80_2_o(z80_2_o),
    .ay8910_0_i(), .ay8910_0_o(ay8910_0_o),
    .ay8910_1_i(), .ay8910_1_o(ay8910_1_o),
    .ym3526_0_i(ik_ym3526_0_i), .ym3526_0_o(ym3526_0_o),
    .ym3526_1_i(ik_ym3526_1_i), .ym3526_1_o(ym3526_1_o),
    .ym3526_2_i(ik_ym3526_2_i), .ym3526_2_o(ym3526_2_o),
    .rom0_a(ik_rom0_a), .rom0_d(rom0_d),
    .rom1_a(ik_rom1_a), .rom1_d(rom1_d),
    .rr_req(ik_rr_req), .rr_addr(ik_rr_addr), .rr_gnt(rr_gnt), .rr_rdy(rr_rdy), .rr_q(rr_q),
    .ddr_byte_en(ik_byte_en), .ddr_byte_addr(ik_byte_addr), .ddr_byte_q(ddr_byte_q), .ddr_byte_rdy(ddr_byte_rdy),
    .crt_flip(crt_flip),
    .h_adj(h_adj),
    .v_adj(v_adj),
    .video_r(ik_r),
    .video_g(ik_g),
    .video_b(ik_b),
    .video_hs(ik_hs),
    .video_vs(ik_vs),
    .video_hblank(ik_hb),
    .video_vblank(ik_vb),
    .audio(ik_audio),
    .hs_address(hs_address),
    .hs_data_in(hs_data_in),
    .hs_data_out(ik_hs_d),
    .hs_write(hs_write),
    .pr_i(ik_pr_i),
    .pr_o(pool_o)
);

//   gwar board (bermudat / psychos / gwar / gwara / chopper1 / choppera): rtl/boards/gwar/
//   (gw_ym3526_1 / ay8910 / snkwave slots unused: the board drives them into reset, the muxes never select them)
gwar_board gwar
(
    .clk(clk),
    .reset(reset | ~is_gw),
    .pause(pause),
    .variant(variant),
    .game_cfg(game_cfg),
    .ce_pix(gw_ce),
    .in_ports(in_ports),
    .z80_0_i(gw_z80_0_i), .z80_0_o(z80_0_o),
    .z80_1_i(gw_z80_1_i), .z80_1_o(z80_1_o),
    .z80_2_i(gw_z80_2_i), .z80_2_o(z80_2_o),
    .ay8910_0_i(), .ay8910_0_o(ay8910_0_o),
    .ay8910_1_i(), .ay8910_1_o(ay8910_1_o),
    .ym3526_0_i(gw_ym3526_0_i), .ym3526_0_o(ym3526_0_o),
    .ym3526_1_i(), .ym3526_1_o(ym3526_1_o),
    .ym3526_2_i(gw_ym3526_2_i), .ym3526_2_o(ym3526_2_o),
    .snkwave_0_i(), .snkwave_0_o(snkwave_0_o),
    .rom0_a(gw_rom0_a), .rom0_d(rom0_d),
    .rom1_a(gw_rom1_a), .rom1_d(rom1_d),
    .rr_req(gw_rr_req), .rr_addr(gw_rr_addr), .rr_gnt(rr_gnt), .rr_rdy(rr_rdy), .rr_q(rr_q),
    .ddr_byte_en(gw_byte_en), .ddr_byte_addr(gw_byte_addr), .ddr_byte_q(ddr_byte_q), .ddr_byte_rdy(ddr_byte_rdy),
    .crt_flip(crt_flip),
    .h_adj(h_adj),
    .v_adj(v_adj),
    .video_r(gw_r),
    .video_g(gw_g),
    .video_b(gw_b),
    .video_hs(gw_hs),
    .video_vs(gw_vs),
    .video_hblank(gw_hb),
    .video_vblank(gw_vb),
    .audio(gw_audio),
    .hs_address(hs_address),
    .hs_data_in(hs_data_in),
    .hs_data_out(gw_hs_d),
    .hs_write(hs_write),
    .pr_i(gw_pr_i),
    .pr_o(pool_o)
);

//   tdfever board (tdfever / tdfever2): rtl/boards/tdfever/
//   (td_ym3526_1 / ay8910 / snkwave slots unused: the board drives them into reset, the muxes never select them)
tdfever_board tdfever
(
    .clk(clk),
    .reset(reset | ~is_td),
    .pause(pause),
    .variant(variant),
    .game_cfg(game_cfg),
    .ce_pix(td_ce),
    .in_ports(in_ports),
    .dials(dials),
    .z80_0_i(td_z80_0_i), .z80_0_o(z80_0_o),
    .z80_1_i(td_z80_1_i), .z80_1_o(z80_1_o),
    .z80_2_i(td_z80_2_i), .z80_2_o(z80_2_o),
    .ay8910_0_i(), .ay8910_0_o(ay8910_0_o),
    .ay8910_1_i(), .ay8910_1_o(ay8910_1_o),
    .ym3526_0_i(td_ym3526_0_i), .ym3526_0_o(ym3526_0_o),
    .ym3526_1_i(), .ym3526_1_o(ym3526_1_o),
    .ym3526_2_i(td_ym3526_2_i), .ym3526_2_o(ym3526_2_o),
    .snkwave_0_i(), .snkwave_0_o(snkwave_0_o),
    .rom0_a(td_rom0_a), .rom0_d(rom0_d),
    .rom1_a(td_rom1_a), .rom1_d(rom1_d),
    .rr_req(td_rr_req), .rr_addr(td_rr_addr), .rr_gnt(rr_gnt), .rr_rdy(rr_rdy), .rr_q(rr_q),
    .ddr_byte_en(td_byte_en), .ddr_byte_addr(td_byte_addr), .ddr_byte_q(ddr_byte_q), .ddr_byte_rdy(ddr_byte_rdy),
    .crt_flip(crt_flip),
    .h_adj(h_adj),
    .v_adj(v_adj),
    .video_r(td_r),
    .video_g(td_g),
    .video_b(td_b),
    .video_hs(td_hs),
    .video_vs(td_vs),
    .video_hblank(td_hb),
    .video_vblank(td_vb),
    .audio(td_audio),
    .hs_address(hs_address),
    .hs_data_in(hs_data_in),
    .hs_data_out(td_hs_d),
    .hs_write(hs_write),
    .pr_i(td_pr_i),
    .pr_o(pool_o)
);

logic        tc_ce, tc_hs, tc_vs, tc_hb, tc_vb;
logic  [7:0] tc_r, tc_g, tc_b, tc_hs_d;
logic signed [15:0] tc_audio;
logic [11:0] tc_rom_a12;

assign tc_rom_a = {6'd0, tc_rom_a12};

testcard_board testcard
(
    .clk(clk),
    .reset(reset | ~is_tc),
    .pause(pause),
    .ce_pix(tc_ce),
    .in_ports(in_ports[47:0]),
    .rom_a(tc_rom_a12),
    .rom_d(rom1_d),
    .crt_flip(crt_flip),
    .h_adj(h_adj),
    .v_adj(v_adj),
    .video_r(tc_r),
    .video_g(tc_g),
    .video_b(tc_b),
    .video_hs(tc_hs),
    .video_vs(tc_vs),
    .video_hblank(tc_hb),
    .video_vblank(tc_vb),
    .audio(tc_audio),
    .hs_address(hs_address),
    .hs_data_in(hs_data_in),
    .hs_data_out(tc_hs_d),
    .hs_write(hs_write),
    .pr_i(tc_pr_i),
    .pr_o(pool_o[0:0])
);

assign ce_pix        = is_tc ? tc_ce : is_mv ? mv_ce : is_tk ? tk_ce : is_ik ? ik_ce : is_gw ? gw_ce : is_td ? td_ce : 1'b0;
assign video_r       = is_tc ? tc_r : is_mv ? mv_r : is_tk ? tk_r : is_ik ? ik_r : is_gw ? gw_r : is_td ? td_r : 8'd0;
assign video_g       = is_tc ? tc_g : is_mv ? mv_g : is_tk ? tk_g : is_ik ? ik_g : is_gw ? gw_g : is_td ? td_g : 8'd0;
assign video_b       = is_tc ? tc_b : is_mv ? mv_b : is_tk ? tk_b : is_ik ? ik_b : is_gw ? gw_b : is_td ? td_b : 8'd0;
assign video_hs      = is_tc ? tc_hs : is_mv ? mv_hs : is_tk ? tk_hs : is_ik ? ik_hs : is_gw ? gw_hs : is_td ? td_hs : 1'b0;
assign video_vs      = is_tc ? tc_vs : is_mv ? mv_vs : is_tk ? tk_vs : is_ik ? ik_vs : is_gw ? gw_vs : is_td ? td_vs : 1'b0;
assign video_hblank  = is_tc ? tc_hb : is_mv ? mv_hb : is_tk ? tk_hb : is_ik ? ik_hb : is_gw ? gw_hb : is_td ? td_hb : 1'b1;
assign video_vblank  = is_tc ? tc_vb : is_mv ? mv_vb : is_tk ? tk_vb : is_ik ? ik_vb : is_gw ? gw_vb : is_td ? td_vb : 1'b1;
assign audio_l       = is_tc ? tc_audio : is_mv ? mv_audio : is_tk ? tk_audio : is_ik ? ik_audio : is_gw ? gw_audio : is_td ? td_audio : 16'sd0;
assign audio_r       = is_tc ? tc_audio : is_mv ? mv_audio : is_tk ? tk_audio : is_ik ? ik_audio : is_gw ? gw_audio : is_td ? td_audio : 16'sd0;
assign hs_data_out   = is_tc ? tc_hs_d : is_mv ? mv_hs_d : is_tk ? tk_hs_d : is_ik ? ik_hs_d : is_gw ? gw_hs_d : is_td ? td_hs_d : 8'd0;
assign ddr_byte_en   = is_tc ? 1'b0 : is_mv ? mv_byte_en : is_tk ? tk_byte_en : is_ik ? ik_byte_en : is_gw ? gw_byte_en : is_td ? td_byte_en : 1'b0;
assign ddr_byte_addr = is_tc ? 25'd0 : is_mv ? mv_byte_addr : is_tk ? tk_byte_addr : is_ik ? ik_byte_addr : is_gw ? gw_byte_addr : is_td ? td_byte_addr : 25'd0;

endmodule
