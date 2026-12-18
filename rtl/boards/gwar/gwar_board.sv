//============================================================================
//  gwar_board.sv - SNK A6003 / A6004 board family: Bermuda Triangle / World Wars, Psycho Soldier, Guerrilla War,
//  Chopper I: CPUs, memory, I/O, sound
//  Copyright (C) 2026 Rodimus
//
//  Based on MAME snk.cpp (Ernesto Corvi, Tim Lindquist, Carlos A. Lozano, Bryan McPhail, Jarek Parchanski, Nicola Salmoria, Tomasz Slanina, Phil Stroffolino, Acho A. Tang, Victor Trucco, BSD-3-Clause)
//
//  Permission is hereby granted, free of charge, to any person obtaining a
//  copy of this software and associated documentation files (the "Software"),
//  to deal in the Software without restriction, including without limitation
//  the rights to use, copy, modify, merge, publish, distribute, sublicense,
//  and/or sell copies of the Software, and to permit persons to whom the
//  Software is furnished to do so, subject to the following conditions:
//
//  The above copyright notice and this permission notice shall be included in
//  all copies or substantial portions of the Software.
//
//  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
//  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
//  FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
//  DEALINGS IN THE SOFTWARE.
//
//============================================================================
//
//  Variants (machine configs): 15 bermudat, 16 psychos, 17 gwar, 18 gwara, 19 chopper1, 20 choppera.
//  Main maps: BM (bermudat_cpuA: 15 / 16 / 19), GW (gwar_cpuA: 17 / 20), GA (gwara_cpuA: 18). Sub maps: BM
//  (bermudat_cpuB, all video registers: 15 / 16), GW (gwar_cpuB, tx bank only: 17 / 19 / 20), GA (18).
//  Video register page c800 (BM / GW) or f800 (GA), offset = a[10:6]; attribute register: GW style (flip bit 2 +
//  every scroll msb) on GW mains, GA style (flip bit 4, bg msbs; sprite msbs in the a80 register) elsewhere.
//  clk = 48 MHz (3 x 16 MHz). cc = 12-clock phase counter: main CPU ce at cc 11, sub at cc 5, sound CPU + FM chips at
//  cc 2 (4 MHz each, exact); pixel ce at cc 5 / 11 (8 MHz).
//  Memory slots (cc[1:0]): pool port A and rom0 serve 0 main, 1 sub, 2 sound; the turbo-check scanner reads block 0
//  port A in slots 2 / 3. Main and sub share one RAM set. While paused, the hiscore port owns port A of 0 / 1 / 2 / 4.
//  Pool blocks: 0 sprite + work e000-f7ff (sp32 list e000, sp16 list e800), 1 bg vram d000, 2 tx vram (f800; GA c800),
//  3 bg line, 4 sharedram d800, 5 tx line, 6 sound RAM c000-cfff, 7 / 8 sprite line lo / hi. 9 / 10 unused.
//  Turbo check (bermudat main, ca00-ccf0): per 16x16 entry 0-63 / 32x32 entry 0-31, the bounds check of its position
//  against the tc16 / tc32 point; a scanner recomputes all 96 flags from sprite RAM, a read waits for a clean pass.
//  Sound: e000 latch, e800 / ec00 FM 1 (ym3526_0; YM3812 on 19 / 20), f000 / f400 Y8950 (ym3526_2, ADPCM from the
//  ym2 region through the DDR3 byte port), f800 status. game_cfg byte 14 = IN0 mask of the sound-busy flag.
//============================================================================

module gwar_board
(
    input  logic         clk,
    input  logic         reset,
    input  logic         pause,
    input  logic   [7:0] variant,
    input  logic [127:0] game_cfg,
    output logic         ce_pix,

    input  logic  [63:0] in_ports,

    output chip_pool_pkg::z80r_i_t    z80_0_i,
    input  chip_pool_pkg::z80r_o_t    z80_0_o,
    output chip_pool_pkg::z80r_i_t    z80_1_i,
    input  chip_pool_pkg::z80r_o_t    z80_1_o,
    output chip_pool_pkg::z80r_i_t    z80_2_i,
    input  chip_pool_pkg::z80r_o_t    z80_2_o,
    output chip_pool_pkg::ay8910_i_t  ay8910_0_i,
    input  chip_pool_pkg::ay8910_o_t  ay8910_0_o,
    output chip_pool_pkg::ay8910_i_t  ay8910_1_i,
    input  chip_pool_pkg::ay8910_o_t  ay8910_1_o,
    output chip_pool_pkg::ym3526_i_t  ym3526_0_i,
    input  chip_pool_pkg::ym3526_o_t  ym3526_0_o,
    output chip_pool_pkg::ym3526_i_t  ym3526_1_i,
    input  chip_pool_pkg::ym3526_o_t  ym3526_1_o,
    output chip_pool_pkg::ym3526_i_t  ym3526_2_i,
    input  chip_pool_pkg::ym3526_o_t  ym3526_2_o,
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

/////////////////////////////  configuration  /////////////////////////////

localparam logic [1:0]  G_BM = 2'd0, G_GW = 2'd1, G_GA = 2'd2;
localparam logic [24:0] STORE_DDR = 25'h2E000;   // index-0 byte address of the DDR3-only regions

wire       v_bt   = variant == 8'd15;
wire       v_ps   = variant == 8'd16;
wire       v_chop = variant == 8'd19 || variant == 8'd20;
wire [1:0] m_grp  = (variant == 8'd17 || variant == 8'd20) ? G_GW : variant == 8'd18 ? G_GA : G_BM;
wire [1:0] b_grp  = (variant == 8'd15 || variant == 8'd16) ? G_BM : variant == 8'd18 ? G_GA : G_GW;

wire  [7:0] kb_main  = game_cfg[7:0];
wire  [7:0] kb_sub   = game_cfg[15:8];
wire  [7:0] kb_snd   = game_cfg[23:16];
wire  [7:0] kb_tx    = game_cfg[31:24];
wire  [7:0] kb_pal   = game_cfg[47:40];
wire [15:0] kb_bg    = game_cfg[63:48];
wire [15:0] kb_s16   = game_cfg[79:64];
wire [15:0] kb_s32   = game_cfg[95:80];
wire [15:0] kb_ym2   = game_cfg[111:96];
wire  [7:0] busy_msk = game_cfg[119:112];

/////////////////////////////  clocks  /////////////////////////////

logic [3:0] cc;
always_ff @(posedge clk) cc <= (cc == 4'd11) ? 4'd0 : cc + 4'd1;
wire  [1:0] ph = cc[1:0];
assign ce_pix = cc == 4'd5 || cc == 4'd11;

logic [4:0] p_hold;
always_ff @(posedge clk) p_hold <= pause ? 5'd20 : (p_hold != 5'd0) ? p_hold - 5'd1 : 5'd0;
wire run = !pause && p_hold == 5'd0;

logic m_stall;
wire  m_ce   = cc == 4'd11 && run && !m_stall;
wire  b_ce   = cc == 4'd5 && run;
wire  snd_ce = cc == 4'd2 && run;

/////////////////////////////  CPU buses  /////////////////////////////

wire [15:0] m_a    = z80_0_o.a;
wire  [7:0] m_do   = z80_0_o.dout;
wire        m_mreq = !z80_0_o.mreq_n;
wire        m_rd   = !z80_0_o.rd_n;
wire        m_wr   = !z80_0_o.wr_n;
wire        m_iack = !z80_0_o.iorq_n && !z80_0_o.m1_n;

wire [15:0] b_a    = z80_1_o.a;
wire  [7:0] b_do   = z80_1_o.dout;
wire        b_mreq = !z80_1_o.mreq_n;
wire        b_rd   = !z80_1_o.rd_n;
wire        b_wr   = !z80_1_o.wr_n;
wire        b_iack = !z80_1_o.iorq_n && !z80_1_o.m1_n;

wire [15:0] s_a    = z80_2_o.a;
wire  [7:0] s_do   = z80_2_o.dout;
wire        s_mreq = !z80_2_o.mreq_n;
wire        s_rd   = !z80_2_o.rd_n;
wire        s_wr   = !z80_2_o.wr_n;
wire        s_iack = !z80_2_o.iorq_n && !z80_2_o.m1_n;

wire m_wact = m_mreq && m_wr;
wire b_wact = b_mreq && b_wr;
wire s_wact = s_mreq && s_wr;
logic m_wact_d, b_wact_d, s_wact_d;
always_ff @(posedge clk) begin
    m_wact_d <= m_wact;
    b_wact_d <= b_wact;
    s_wact_d <= s_wact;
end
wire m_wstb = m_wact && !m_wact_d;
wire b_wstb = b_wact && !b_wact_d;
wire s_wstb = s_wact && !s_wact_d;

// 0000-bfff ROM, c000-c7ff I/O, d000 bg vram, d800 sharedram, e000-f7ff sprite + work; c800 / f800 = registers or
// tx vram by group
localparam logic [2:0] D_ROM = 3'd0, D_IO = 3'd1, D_REG = 3'd2, D_BG = 3'd3, D_SH = 3'd4, D_SPR = 3'd5, D_TX = 3'd6,
                       D_NONE = 3'd7;
function automatic [2:0] cpu_dec(input logic [1:0] g, input logic [15:0] a);
    if (a[15:14] != 2'b11)             cpu_dec = D_ROM;
    else case (a[13:11])
        3'b000: cpu_dec = D_IO;
        3'b001: cpu_dec = g == G_GA ? D_TX : D_REG;
        3'b010: cpu_dec = D_BG;
        3'b011: cpu_dec = D_SH;
        3'b111: cpu_dec = g == G_GA ? D_REG : D_TX;
        default: cpu_dec = D_SPR;
    endcase
endfunction

wire [2:0] m_dec = cpu_dec(m_grp, m_a);
wire [2:0] b_dec = cpu_dec(b_grp, b_a);

/////////////////////////////  video registers  /////////////////////////////

logic [8:0] bg_sx, bg_sy, s16_sx, s16_sy, s32_sx, s32_sy, tc16_x, tc16_y, tc32_x, tc32_y;
logic [7:0] tx_bank, split;
logic       flip;

wire       m_rw   = m_wstb && m_dec == D_REG;
wire [4:0] m_ro   = m_a[10:6];
// sub writes: the whole page on BM subs, only the tx bank (offset 03) on GW / GA subs
wire       b_rw   = b_wstb && b_dec == D_REG && (b_grp == G_BM || b_a[10:6] == 5'h03);
wire [4:0] r_o    = m_rw ? m_ro : b_a[10:6];
wire [7:0] r_d    = m_rw ? m_do : b_do;
wire       gw_att = m_rw ? m_grp == G_GW : b_grp == G_GW;

always_ff @(posedge clk) begin
    if (reset) begin
        bg_sx <= 9'd0;  bg_sy <= 9'd0;
        s16_sx <= 9'd0; s16_sy <= 9'd0;
        s32_sx <= 9'd0; s32_sy <= 9'd0;
        tc16_x <= 9'd0; tc16_y <= 9'd0;
        tc32_x <= 9'd0; tc32_y <= 9'd0;
        tx_bank <= 8'd0; split <= 8'd0;
        flip <= 1'b0;
    end else if (m_rw || b_rw) case (r_o)
        5'h00: bg_sy[7:0]  <= r_d;
        5'h01: bg_sx[7:0]  <= r_d;
        5'h02: begin
            bg_sx[8] <= r_d[1];
            bg_sy[8] <= r_d[0];
            if (gw_att) begin
                flip      <= r_d[2];
                s32_sx[8] <= r_d[7];
                s16_sx[8] <= r_d[6];
                s32_sy[8] <= r_d[5];
                s16_sy[8] <= r_d[4];
            end else
                flip <= r_d[4];
        end
        5'h03: tx_bank     <= r_d;
        5'h04: s16_sy[7:0] <= r_d;
        5'h05: s16_sx[7:0] <= r_d;
        5'h06: s32_sy[7:0] <= r_d;
        5'h07: s32_sx[7:0] <= r_d;
        5'h08: tc16_y[7:0] <= r_d;
        5'h09: tc16_x[7:0] <= r_d;
        5'h0A: if (!gw_att) begin
            s32_sx[8] <= r_d[5];
            s16_sx[8] <= r_d[4];
            s32_sy[8] <= r_d[3];
            s16_sy[8] <= r_d[2];
        end
        5'h0B: split       <= r_d;
        5'h10: tc32_y[7:0] <= r_d;
        5'h11: tc32_x[7:0] <= r_d;
        5'h12: begin
            tc16_x[8] <= r_d[7]; tc32_x[8] <= r_d[7];
            tc16_y[8] <= r_d[6]; tc32_y[8] <= r_d[6];
        end
        default: ;
    endcase
end

/////////////////////////////  interrupts  /////////////////////////////

logic m_irq, b_irq, m_nmi, b_nmi;
wire  vbl_start;

wire [3:0] b_nmi_n = b_grp == G_BM ? 4'h7 : 4'h0;   // sub's NMI page: c700 (BM) / c000

always_ff @(posedge clk) begin
    if (reset) begin
        m_irq <= 1'b0;
        b_irq <= 1'b0;
        m_nmi <= 1'b0;
        b_nmi <= 1'b0;
    end else begin
        if (vbl_start) m_irq <= 1'b1;
        else if (m_iack) m_irq <= 1'b0;
        if (vbl_start) b_irq <= 1'b1;
        else if (b_iack) b_irq <= 1'b0;
        if (b_mreq && b_rd && b_dec == D_IO && b_a[11:8] == b_nmi_n) m_nmi <= 1'b1;
        else if (m_wstb && m_dec == D_IO && m_a[11:8] == 4'h7) m_nmi <= 1'b0;
        if (m_mreq && m_rd && m_dec == D_IO && m_a[11:8] == 4'h7) b_nmi <= 1'b1;
        else if (b_wstb && b_dec == D_IO && b_a[11:8] == b_nmi_n) b_nmi <= 1'b0;
    end
end

/////////////////////////////  turbo check (bermudat)  /////////////////////////////

logic [63:0] tf16;
logic [31:0] tf32;
logic  [6:0] tc_n;              // 0-63 sp16 entries (e800), 64-95 sp32 entries (e000)
logic        tc_b, tc_arm;
logic  [7:0] tc_yb, tc_xb;
logic        tc_dirty, tc_fresh;
logic  [2:0] tc_age;

wire        tc_big = tc_n[6];
wire [12:0] tc_ent = tc_big ? {6'd0, tc_n[4:0], 2'b00} : {5'd8, tc_n[5:0], 2'b00};   // sp32 e000, sp16 e800
wire [12:0] tc_a   = tc_ent | (tc_b ? 13'd3 : (ph == 2'd3 ? 13'd2 : 13'd0));

wire tc_reg = r_o == 5'h08 || r_o == 5'h09 || r_o == 5'h10 || r_o == 5'h11 || r_o == 5'h12;
wire tc_ev  = (ph == 2'd0 && m_wact && m_dec == D_SPR && m_a[12:8] <= 5'h08) ||
              (ph == 2'd1 && b_wact && b_dec == D_SPR && b_a[12:8] <= 5'h08) || ((m_rw || b_rw) && tc_reg);

wire [8:0] tc_px = tc_big ? tc32_x : tc16_x;
wire [8:0] tc_py = tc_big ? tc32_y : tc16_y;
wire [8:0] tc_dx = {pr_o[0].a_q[7], tc_xb} - tc_px;
wire [8:0] tc_dy = {pr_o[0].a_q[4], tc_yb} - tc_py;
wire       tc_in = tc_dx > 9'h020 && tc_dx <= 9'h1E0 && tc_dy > 9'h020 && tc_dy <= 9'h1E0;

always_ff @(posedge clk) begin
    if (reset || pause || !v_bt) begin
        tc_n     <= 7'd0;
        tc_b     <= 1'b0;
        tc_arm   <= 1'b0;
        tc_dirty <= 1'b0;
        tc_fresh <= 1'b0;
    end else begin
        if (tc_ev) begin
            tc_dirty <= 1'b1;
            tc_fresh <= 1'b0;
        end
        if (ph == 2'd2) tc_arm <= 1'b1;
        if (tc_arm && !tc_b && ph == 2'd3) tc_yb <= pr_o[0].a_q;
        if (tc_arm && !tc_b && ph == 2'd0) begin
            tc_xb  <= pr_o[0].a_q;
            tc_b   <= 1'b1;
            tc_arm <= 1'b0;
        end
        if (tc_arm && tc_b && ph == 2'd3) begin
            if (tc_big) tf32[tc_n[4:0]] <= !tc_in;
            else        tf16[tc_n[5:0]] <= !tc_in;
            tc_b   <= 1'b0;
            tc_arm <= 1'b0;
            if (tc_n == 7'd95) begin
                tc_n     <= 7'd0;
                tc_fresh <= !tc_dirty && !tc_ev;
                tc_dirty <= tc_ev;
            end else
                tc_n <= tc_n + 7'd1;
        end
    end
    tc_age <= !tc_fresh ? 3'd0 : (tc_age == 3'd7) ? tc_age : tc_age + 3'd1;
end

wire tc_ok  = tc_fresh && tc_age == 3'd7;
wire m_tc16 = m_dec == D_REG && m_ro[4:1] == 4'h6;      // cb00-cb70
wire m_tc32 = m_dec == D_REG && m_ro == 5'h13;          // ccc0-ccf0
assign m_stall = v_bt && m_mreq && m_rd && (m_tc16 || m_tc32) && !tc_ok;

wire [7:0] tc_q = m_tc32 ? tf32[{m_a[5:4], 3'b000} +: 8] : tf16[{m_a[6:4], 3'b000} +: 8];

/////////////////////////////  sound status / latch  /////////////////////////////

logic [7:0] snd_latch;
logic [3:0] snd_st;
logic       ym_a_irq_d, ym_b_irq_d;

wire latch_w = m_wstb && m_dec == D_IO && m_a[11:8] == 4'h4;
wire st_w    = s_wstb && s_a[15:11] == 5'b11111;

always_ff @(posedge clk) begin
    ym_a_irq_d <= ym3526_0_o.irq_n;
    ym_b_irq_d <= ym3526_2_o.irq_n;
    if (reset) begin
        snd_st    <= 4'd0;
        snd_latch <= 8'd0;
    end else begin : snd_upd
        logic [3:0] st;
        st = snd_st;
        if (st_w) st = st & s_do[7:4];
        if (ym_a_irq_d && !ym3526_0_o.irq_n) st[0] = 1'b1;
        if (ym_b_irq_d && !ym3526_2_o.irq_n) st[1] = 1'b1;
        if (latch_w) st[3:2] = 2'b11;
        snd_st <= st;
        if (latch_w) snd_latch <= m_do;
    end
end

/////////////////////////////  CPU read data  /////////////////////////////

wire [7:0] in0 = (in_ports[7:0] & ~busy_msk) | (snd_st[2] ? busy_msk : 8'h00);

logic [7:0] m_io_q;
always_comb begin
    case (m_a[10:8])
        3'd0:    m_io_q = in0;
        3'd1:    m_io_q = in_ports[15:8];
        3'd2:    m_io_q = in_ports[23:16];
        3'd3:    m_io_q = in_ports[31:24];
        3'd5:    m_io_q = in_ports[39:32];
        3'd6:    m_io_q = in_ports[47:40];
        default: m_io_q = 8'hFF;
    endcase
end

// sound map: 0000-bfff ROM, c000-cfff RAM, e000 latch, e800 / ec00 FM 1, f000 / f400 Y8950, f800 status
logic [7:0] s_io_q;
always_comb case (s_a[15:11])
    5'b11100: s_io_q = snd_latch;
    5'b11101: s_io_q = ym3526_0_o.dout;
    5'b11110: s_io_q = ym3526_2_o.dout;
    5'b11111: s_io_q = {4'h0, snd_st};
    default:  s_io_q = 8'hFF;
endcase
wire s_rom = s_a[15:14] != 2'b11;
wire s_ram = s_a[15:12] == 4'hC;

logic [2:0] m_sel, b_sel;
logic       s_sel_rom, s_sel_ram;
logic [7:0] m_ioq_r, s_ioq_r;
logic [7:0] m_lat, b_lat, s_lat;

function automatic [7:0] cpu_q(input logic [2:0] sel, input logic [7:0] rom, input logic [7:0] q_spr,
                               input logic [7:0] q_bg, input logic [7:0] q_tx, input logic [7:0] q_sh,
                               input logic [7:0] io);
    case (sel)
        D_ROM:   cpu_q = rom;
        D_BG:    cpu_q = q_bg;
        D_SPR:   cpu_q = q_spr;
        D_TX:    cpu_q = q_tx;
        D_SH:    cpu_q = q_sh;
        default: cpu_q = io;
    endcase
endfunction

always_ff @(posedge clk) begin
    case (ph)
        2'd0: begin
            m_sel   <= m_dec;
            m_ioq_r <= m_dec == D_REG ? tc_q : m_io_q;
            s_lat   <= s_sel_rom ? rom0_d : s_sel_ram ? pr_o[6].a_q : s_ioq_r;
        end
        2'd1: begin
            b_sel <= b_dec;
            m_lat <= cpu_q(m_sel, rom0_d, pr_o[0].a_q, pr_o[1].a_q, pr_o[2].a_q, pr_o[4].a_q, m_ioq_r);
        end
        2'd2: begin
            s_sel_rom <= s_rom;
            s_sel_ram <= s_ram;
            s_ioq_r   <= s_io_q;
            b_lat     <= cpu_q(b_sel, rom0_d, pr_o[0].a_q, pr_o[1].a_q, pr_o[2].a_q, pr_o[4].a_q, 8'hFF);
        end
        default: ;
    endcase
end

always_comb begin
    case (ph)
        2'd0:    rom0_a = {kb_main, 10'd0} + {2'd0, m_a};
        2'd1:    rom0_a = {kb_sub, 10'd0} + {2'd0, b_a};
        default: rom0_a = {kb_snd, 10'd0} + {2'd0, s_a};
    endcase
end

/////////////////////////////  CPU slot connections  /////////////////////////////

wire snd_irq = (snd_st & 4'b1011) != 4'd0;

always_comb begin
    z80_0_i         = '0;
    z80_0_i.reset_n = !reset;
    z80_0_i.ce      = m_ce;
    z80_0_i.wait_n  = 1'b1;
    z80_0_i.int_n   = !m_irq;
    z80_0_i.nmi_n   = !m_nmi;
    z80_0_i.di      = m_iack ? 8'hFF : m_lat;

    z80_1_i         = '0;
    z80_1_i.reset_n = !reset;
    z80_1_i.ce      = b_ce;
    z80_1_i.wait_n  = 1'b1;
    z80_1_i.int_n   = !b_irq;
    z80_1_i.nmi_n   = !b_nmi;
    z80_1_i.di      = b_iack ? 8'hFF : b_lat;

    z80_2_i         = '0;
    z80_2_i.reset_n = !reset;
    z80_2_i.ce      = snd_ce;
    z80_2_i.wait_n  = 1'b1;
    z80_2_i.int_n   = !snd_irq;
    z80_2_i.nmi_n   = 1'b1;
    z80_2_i.di      = s_iack ? 8'hFF : s_lat;
end

wire ym_a_cs = s_mreq && s_a[15:11] == 5'b11101;
wire ym_b_cs = s_mreq && s_a[15:11] == 5'b11110;

// Y8950 ADPCM memory: the ym2 region in DDR3 through the byte port (read only: writes acknowledged and dropped)
wire [24:0] ym_mem_a = STORE_DDR + {kb_ym2[14:0], 10'd0} + {4'd0, ym3526_2_o.mem_a};
assign ddr_byte_en   = ym3526_2_o.mem_req && !ym3526_2_o.mem_we;
assign ddr_byte_addr = ym_mem_a;

always_comb begin
    ym3526_0_i       = '0;
    ym3526_0_i.rst   = reset;
    ym3526_0_i.ce    = snd_ce;
    ym3526_0_i.cs_n  = !ym_a_cs;
    ym3526_0_i.we_n  = !s_wr;
    ym3526_0_i.rd_n  = !s_rd;
    ym3526_0_i.a0    = s_a[10];
    ym3526_0_i.din   = s_do;
    ym3526_0_i.ic_n  = 1'b1;
    ym3526_0_i.opl2  = v_chop;

    ym3526_1_i       = '0;
    ym3526_1_i.rst   = 1'b1;

    ym3526_2_i         = '0;
    ym3526_2_i.rst     = reset;
    ym3526_2_i.ce      = snd_ce;
    ym3526_2_i.cs_n    = !ym_b_cs;
    ym3526_2_i.we_n    = !s_wr;
    ym3526_2_i.rd_n    = !s_rd;
    ym3526_2_i.a0      = s_a[10];
    ym3526_2_i.din     = s_do;
    ym3526_2_i.ic_n    = 1'b1;
    ym3526_2_i.mem_ack = ym3526_2_o.mem_req && (ym3526_2_o.mem_we || ddr_byte_rdy);
    ym3526_2_i.mem_rd  = ddr_byte_q;
    ym3526_2_i.kb_in   = 8'hFF;
    ym3526_2_i.io_in   = 4'hF;

    ay8910_0_i     = '0;
    ay8910_0_i.rst = 1'b1;
    ay8910_1_i     = '0;
    ay8910_1_i.rst = 1'b1;
    snkwave_0_i     = '0;
    snkwave_0_i.rst = 1'b1;
end

// FM 1 at gain 2 (YM3812 boards: 1) + Y8950 at gain 2, saturated (the reference's speaker routes)
wire signed [17:0] fm_a = v_chop ? {{2{ym3526_0_o.snd[15]}}, ym3526_0_o.snd} : {ym3526_0_o.snd[15], ym3526_0_o.snd, 1'b0};
wire signed [17:0] fm_b = {ym3526_2_o.snd[15], ym3526_2_o.snd, 1'b0};
wire signed [17:0] mix  = fm_a + fm_b;
assign audio = (mix[17:15] == 3'b000 || mix[17:15] == 3'b111) ? mix[15:0] : (mix[17] ? 16'h8000 : 16'h7FFF);

/////////////////////////////  hiscore (main CPU addresses, port A while paused)  /////////////////////////////

wire [2:0] hs_dec = cpu_dec(m_grp, hs_address);
logic [2:0] hs_sel;
always_ff @(posedge clk) hs_sel <= hs_dec;
always_comb begin
    case (hs_sel)
        D_SPR:   hs_data_out = pr_o[0].a_q;
        D_BG:    hs_data_out = pr_o[1].a_q;
        D_TX:    hs_data_out = pr_o[2].a_q;
        D_SH:    hs_data_out = pr_o[4].a_q;
        default: hs_data_out = 8'hFF;
    endcase
end

/////////////////////////////  video  /////////////////////////////

logic [12:0] spr_a;
logic [10:0] bgv_a, txv_a;
logic  [9:0] bgl_wa, txl_wa, spl_wa, dsp_ra;
logic  [7:0] bgl_wd, txl_wd, spl_wd, sph_wd;
logic        bgl_we, txl_we, spl_we, spl_clr;

gwar_video video
(
    .clk(clk), .reset(reset), .cc(cc), .flip(crt_flip ^ flip), .h_adj(h_adj), .v_adj(v_adj),
    .psychos(v_ps), .s16_big(variant == 8'd17 || variant == 8'd18),
    .bg_sx(bg_sx), .bg_sy(bg_sy), .s16_sx(s16_sx), .s16_sy(s16_sy), .s32_sx(s32_sx), .s32_sy(s32_sy),
    .split(split), .tx_bank(tx_bank),
    .tx_kb(kb_tx), .pal_kb(kb_pal), .bg_kb(kb_bg), .s16_kb(kb_s16), .s32_kb(kb_s32),
    .spr_a(spr_a), .spr_q(pr_o[0].b_q), .bgv_a(bgv_a), .bgv_q(pr_o[1].b_q), .txv_a(txv_a), .txv_q(pr_o[2].b_q),
    .rom_a(rom1_a), .rom_d(rom1_d),
    .rr_req(rr_req), .rr_addr(rr_addr), .rr_gnt(rr_gnt), .rr_rdy(rr_rdy), .rr_q(rr_q),
    .bgl_wa(bgl_wa), .bgl_wd(bgl_wd), .bgl_we(bgl_we),
    .txl_wa(txl_wa), .txl_wd(txl_wd), .txl_we(txl_we),
    .spl_wa(spl_wa), .spl_wd(spl_wd), .spl_we(spl_we), .sph_wd(sph_wd),
    .dsp_ra(dsp_ra), .spl_clr(spl_clr),
    .bgl_q(pr_o[3].b_q), .txl_q(pr_o[5].b_q), .spl_q(pr_o[7].b_q), .sph_q(pr_o[8].b_q),
    .vbl_start(vbl_start),
    .video_r(video_r), .video_g(video_g), .video_b(video_b), .video_hs(video_hs), .video_vs(video_vs),
    .video_hblank(video_hblank), .video_vblank(video_vblank)
);

/////////////////////////////  RAM pool  /////////////////////////////

function automatic [15:0] ram_off(input logic [2:0] d, input logic [15:0] a);
    ram_off = d == D_SPR ? {3'd0, a[12:0]} : {5'd0, a[10:0]};
endfunction

wire [15:0] m_ra  = ram_off(m_dec, m_a);
wire [15:0] b_ra  = ram_off(b_dec, b_a);
wire [15:0] hs_ra = ram_off(hs_dec, hs_address);

function automatic [2:0] blk_dec(input int k);
    case (k)
        0:       blk_dec = D_SPR;
        1:       blk_dec = D_BG;
        2:       blk_dec = D_TX;
        default: blk_dec = D_SH;
    endcase
endfunction

always_comb begin
    pr_i = '0;

    // CPU RAM blocks 0 / 1 / 2 / 4, port A: hiscore while paused, else the slot owner (slots 2 / 3: block 0 = the
    // turbo-check scanner)
    for (int k = 0; k < 5; k = k + 1) begin : cpu_ram
        logic [2:0] d;
        d = blk_dec(k);
        if (k != 3) begin
            if (pause) begin
                pr_i[k].a_addr = hs_ra;
                pr_i[k].a_d    = hs_data_in;
                pr_i[k].a_we   = hs_write && hs_dec == d;
            end else if (ph == 2'd1) begin
                pr_i[k].a_addr = b_ra;
                pr_i[k].a_d    = b_do;
                pr_i[k].a_we   = b_wact && b_dec == d && !reset;
            end else begin
                pr_i[k].a_addr = m_ra;
                pr_i[k].a_d    = m_do;
                pr_i[k].a_we   = ph == 2'd0 && m_wact && m_dec == d && !reset;
            end
        end
    end
    if (!pause && ph[1]) pr_i[0].a_addr = {3'd0, tc_a};

    // CPU RAM blocks, port B: video reads
    pr_i[0].b_addr = {3'd0, spr_a};
    pr_i[1].b_addr = {5'd0, bgv_a};
    pr_i[2].b_addr = {5'd0, txv_a};

    // line buffers: 3 bg, 5 tx, 7 / 8 sprites lo / hi
    pr_i[3].a_addr = {6'd0, bgl_wa};
    pr_i[3].a_d    = bgl_wd;
    pr_i[3].a_we   = bgl_we;
    pr_i[3].b_addr = {6'd0, dsp_ra};
    pr_i[5].a_addr = {6'd0, txl_wa};
    pr_i[5].a_d    = txl_wd;
    pr_i[5].a_we   = txl_we;
    pr_i[5].b_addr = {6'd0, dsp_ra};
    pr_i[7].a_addr = {6'd0, spl_wa};
    pr_i[7].a_d    = spl_wd;
    pr_i[7].a_we   = spl_we;
    pr_i[7].b_addr = {6'd0, dsp_ra};
    pr_i[7].b_we   = spl_clr;
    pr_i[8].a_addr = {6'd0, spl_wa};
    pr_i[8].a_d    = sph_wd;
    pr_i[8].a_we   = spl_we;
    pr_i[8].b_addr = {6'd0, dsp_ra};
    pr_i[8].b_we   = spl_clr;

    // sound RAM c000-cfff, port A in slot 2
    pr_i[6].a_addr = {4'd0, s_a[11:0]};
    pr_i[6].a_d    = s_do;
    pr_i[6].a_we   = ph == 2'd2 && s_wact && s_ram && !reset;
end

endmodule
