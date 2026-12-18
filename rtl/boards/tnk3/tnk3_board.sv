//============================================================================
//  tnk3_board.sv - SNK A5001 board family: T.N.K. III, ASO, Athena, Fighting Golf, Country Club, and the AY-3-8910
//  boards Jumping Cross, Gladiator 1984, HAL21: CPUs, memory, I/O, sound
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
//  Variants (machine configs): 4 jcross, 5 sgladiat, 6 hal21, 7 tnk3, 8 aso, 9 athena, 10 fitegolf, 11 fitegolf2,
//  12 countryc. Memory-map groups: JC (jcross), SG (sgladiat), HA (hal21), AS (aso), TK (tnk3, athena, fitegolf,
//  fitegolf2, countryc). Sound boards: AY (jcross, sgladiat, hal21: 2 x AY-3-8910 on pool ay8910_0 / _1, periodic IRQ,
//  command NMI), OLD (tnk3, aso: YM3526 on ym3526_0, status bits cleared by reads), NEW (athena: 2 x YM3526 on
//  ym3526_0 / _1; fitegolf / fitegolf2 / countryc: YM3812 = ym3526_0 with opl2; status register f800).
//
//  clk = 53.6 MHz (4 x 13.4 MHz). cc = 16-clock phase counter:
//    main CPU ce at cc 15, sub CPU ce at cc 7 (3.35 MHz each); pixel ce at cc[2:0] 7 (6.7 MHz);
//    sound CPU + FM chips: 4 MHz from frac_cen 5 / 67 (the sound board's 8 MHz crystal / 2), AY: 2 MHz (every 2nd).
//  Memory slots (cc[1:0]), one 4-clock round: pool port A and rom0 serve 0 main, 1 sub, 2 sound. Each slot reads the
//  slot owner's current address and latches the data one clock later; a CPU write is applied in its slot for as long
//  as its /WR is low. Main and sub share one RAM set (time-division bus, A5004 lineage). While paused, the hiscore
//  port owns port A of blocks 0 / 1 / 2 / 4 / 5.
//  Pool blocks: 0 sprite + work RAM (2K), 1 bg vram (2K / 4K / 8K), 2 tx vram + work, 3 bg line, 4 aso sharedram,
//  5 tnk3-family sub-only RAM f000 / sgladiat main e800, 6 sound RAM, 7 / 8 sprite line lo / hi, 9 tx line. 10 unused.
//  game_cfg byte 14 = IN0 bit mask of the sound-busy flag (0x20 jcross ... aso, 0x01 athena ... countryc).
//  countryc: IN1 / IN2 = trackball X / Y of the player selected by the c300 write (bit 0); in_ports slots 1 / 2 = P1,
//  6 / 7 = P2 (the top level overlays the counts in bits 6-0).
//============================================================================

module tnk3_board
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

localparam logic [2:0] G_JC = 3'd0, G_SG = 3'd1, G_HA = 3'd2, G_AS = 3'd3, G_TK = 3'd4;

wire v_jc  = variant == 8'd4;
wire v_sg  = variant == 8'd5;
wire v_ha  = variant == 8'd6;
wire v_tk3 = variant == 8'd7;
wire v_as  = variant == 8'd8;
wire v_at  = variant == 8'd9;
wire v_fg  = variant >= 8'd10 && variant <= 8'd12;
wire v_fg2 = variant == 8'd11;
wire v_cc  = variant == 8'd12;

wire [2:0] grp = v_jc ? G_JC : v_sg ? G_SG : v_ha ? G_HA : v_as ? G_AS : G_TK;
wire       old_io  = grp == G_JC || grp == G_SG || grp == G_HA;   // I/O page a000 / c000 + register page d000
wire       snd_ay  = v_jc | v_sg | v_ha;
wire       snd_old = v_tk3 | v_as;
wire       snd_new = v_at | v_fg;

wire  [7:0] kb_main  = game_cfg[7:0];
wire  [7:0] kb_sub   = game_cfg[15:8];
wire  [7:0] kb_snd   = game_cfg[23:16];
wire  [7:0] kb_tx    = game_cfg[31:24];
wire  [7:0] kb_pal   = game_cfg[47:40];
wire [15:0] kb_bg    = game_cfg[63:48];
wire [15:0] kb_s16   = game_cfg[79:64];
wire  [7:0] busy_msk = game_cfg[119:112];

/////////////////////////////  clocks  /////////////////////////////

logic [3:0] cc;
always_ff @(posedge clk) cc <= cc + 4'd1;
wire  [1:0] ph = cc[1:0];
assign ce_pix = cc[2:0] == 3'd7;

logic [4:0] p_hold;
always_ff @(posedge clk) p_hold <= pause ? 5'd20 : (p_hold != 5'd0) ? p_hold - 5'd1 : 5'd0;
wire run = !pause && p_hold == 5'd0;

wire [1:0] snd_tick;
frac_cen #(.W(2)) snd_cen (.clk(clk), .n(10'd5), .m(10'd67), .cen(snd_tick));

wire  m_ce   = cc == 4'd15 && run;
wire  b_ce   = cc == 4'd7 && run;
wire  snd_ce = snd_tick[0] && run;
wire  ay_ce  = snd_tick[1] && run;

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
wire        s_iord = !z80_2_o.iorq_n && z80_2_o.m1_n && s_rd;

wire m_wact = m_mreq && m_wr;
wire b_wact = b_mreq && b_wr;
logic m_wact_d, b_wact_d;
always_ff @(posedge clk) begin
    m_wact_d <= m_wact;
    b_wact_d <= b_wact;
end
wire m_wstb = m_wact && !m_wact_d;
wire b_wstb = b_wact && !b_wact_d;

// main / sub regions: D_IO = I/O + video registers, D_SH = block 4 (aso sharedram), D_PRV = block 5
localparam logic [2:0] D_ROM = 3'd0, D_IO = 3'd1, D_SPR = 3'd2, D_BG = 3'd3, D_TX = 3'd4, D_SH = 3'd5, D_PRV = 3'd6,
                       D_NONE = 3'd7;

function automatic [2:0] main_dec(input logic [2:0] g, input logic [15:0] a);
    logic [4:0] k;
    k = a[15:11];
    main_dec = D_NONE;
    case (g)
        G_JC, G_SG: begin
            if (a < 16'hA000)                   main_dec = D_ROM;
            else if (k == 5'h14 || k == 5'h1A)  main_dec = D_IO;     // a000-a7ff, d000-d7ff
            else if (k == 5'h1B)                main_dec = D_SPR;    // d800-dfff
            else if (k == 5'h1E)                main_dec = D_TX;     // f000-f7ff
            else if (k == 5'h1C)                main_dec = D_BG;     // e000-e7ff
            else if (k == 5'h1D)                main_dec = g == G_JC ? D_BG : D_PRV;   // e800-efff
        end
        G_HA: begin
            if (!a[15])                         main_dec = D_ROM;
            else if (k == 5'h18 || k == 5'h1A)  main_dec = D_IO;     // c000-c7ff, d000-d7ff
            else if (k == 5'h1C)                main_dec = D_SPR;    // e000-e7ff
            else if (k == 5'h1D || k == 5'h1E)  main_dec = D_BG;     // e800-f7ff
            else if (k == 5'h1F)                main_dec = D_TX;     // f800-ffff
        end
        G_AS: begin
            if (a[15:14] != 2'b11)              main_dec = D_ROM;
            else if (a[15:12] == 4'hC)          main_dec = D_IO;
            else if (k == 5'h1B)                main_dec = D_SH;     // d800-dfff
            else if (k == 5'h1C)                main_dec = D_SPR;    // e000-e7ff
            else if (k == 5'h1D || k == 5'h1E)  main_dec = D_BG;     // e800-f7ff
            else if (k == 5'h1F)                main_dec = D_TX;
        end
        default: begin
            if (a[15:14] != 2'b11)              main_dec = D_ROM;
            else if (a[15:12] == 4'hC)          main_dec = D_IO;
            else if (k == 5'h1A)                main_dec = D_SPR;    // d000-d7ff
            else if (k == 5'h1F)                main_dec = D_TX;     // f800-ffff
            else                                main_dec = D_BG;     // d800-f7ff
        end
    endcase
endfunction

function automatic [2:0] sub_dec(input logic [2:0] g, input logic [15:0] a);
    logic [4:0] k;
    k = a[15:11];
    sub_dec = D_NONE;
    case (g)
        G_JC, G_SG: begin
            if (!a[15])                         sub_dec = D_ROM;
            else if (k == 5'h14)                sub_dec = D_IO;      // a000-a7ff
            else if (k == 5'h1B)                sub_dec = g == G_SG ? D_IO : D_NONE;   // sgladiat regs d800-dfff
            else if (k == 5'h18)                sub_dec = D_SPR;     // c000-c7ff
            else if (k == 5'h19)                sub_dec = D_BG;      // c800-cfff
            else if (k == 5'h1A)                sub_dec = g == G_JC ? D_BG : D_NONE;   // d000-d7ff
            else if (k == 5'h1C)                sub_dec = D_TX;      // e000-e7ff
        end
        G_HA: begin
            if (a < 16'hA000)                   sub_dec = D_ROM;
            else if (k == 5'h14)                sub_dec = D_IO;      // a000-a7ff
            else if (k == 5'h18)                sub_dec = D_SPR;     // c000-c7ff
            else if (k == 5'h1A || k == 5'h1B)  sub_dec = D_BG;      // d000-dfff
            else if (k == 5'h1D)                sub_dec = D_TX;      // e800-efff
        end
        G_AS: begin
            if (a[15:14] != 2'b11)              sub_dec = D_ROM;
            else if (k == 5'h18)                sub_dec = D_IO;      // c000-c7ff
            else if (k == 5'h19)                sub_dec = D_SH;      // c800-cfff
            else if (k == 5'h1A)                sub_dec = D_SPR;     // d000-d7ff
            else if (k == 5'h1B || k == 5'h1C)  sub_dec = D_BG;      // d800-e7ff
            else if (k == 5'h1F)                sub_dec = D_TX;
        end
        default: begin
            if (a[15:14] != 2'b11)              sub_dec = D_ROM;
            else if (k == 5'h18)                sub_dec = D_IO;      // c000-c7ff
            else if (k == 5'h19)                sub_dec = D_SPR;     // c800-cfff
            else if (k == 5'h1E)                sub_dec = D_PRV;     // f000-f7ff
            else if (k == 5'h1F)                sub_dec = D_TX;
            else                                sub_dec = D_BG;      // d000-efff
        end
    endcase
endfunction

// bg vram base (low 13 bits) of each CPU's window
function automatic [12:0] bg_base(input logic [2:0] g, input logic sub);
    case (g)
        G_JC:    bg_base = sub ? 13'h0800 : 13'h0000;    // sub c800, main e000
        G_SG:    bg_base = sub ? 13'h0800 : 13'h0000;    // sub c800, main e000
        G_HA:    bg_base = sub ? 13'h1000 : 13'h0800;    // sub d000, main e800
        G_AS:    bg_base = sub ? 13'h1800 : 13'h0800;    // sub d800, main e800
        default: bg_base = sub ? 13'h1000 : 13'h1800;    // sub d000, main d800
    endcase
endfunction

wire [2:0] m_dec = main_dec(grp, m_a);
wire [2:0] b_dec = sub_dec(grp, b_a);

/////////////////////////////  I/O decode  /////////////////////////////
// old_io groups: page 0 = a000 (JC, SG) / c000 (HA), n = a[10:8]; register page = d000 (main) / d800 (sgladiat
// sub), n = a[10:8]. AS / TK: c000-cfff, n = a[11:8].

wire       m_io   = m_mreq && m_dec == D_IO;
wire       b_io   = b_mreq && b_dec == D_IO;
wire       m_pg0  = !m_a[12];
wire       b_pg0  = !b_a[12];
wire [2:0] m_n3   = m_a[10:8];
wire [2:0] b_n3   = b_a[10:8];
wire [3:0] m_n4   = m_a[11:8];
wire [3:0] b_n4   = b_a[11:8];

// main reads c700 / a700: sub NMI; sub reads its trigger address: main NMI
wire m_trig   = m_io && m_rd && (old_io ? (m_pg0 && m_n3 == 3'd7) : m_n4 == 4'h7);
wire b_trig   = b_io && b_rd && (grp == G_JC ? (b_pg0 && b_n3 == 3'd7) :
                                 grp == G_SG ? (b_pg0 && b_n3 == 3'd0) :
                                 grp == G_HA ? 1'b0 :
                                 grp == G_AS ? b_n4 == 4'h0 : (b_n4 == 4'h0 || b_n4 == 4'h7));
wire m_io_w   = m_wstb && m_dec == D_IO;
wire b_io_w   = b_wstb && b_dec == D_IO;
wire m_ack_w  = m_io_w && (old_io ? (m_pg0 && m_n3 == 3'd7) : m_n4 == 4'h7);
wire b_ack_w  = b_io_w && (grp == G_JC ? (b_pg0 && b_n3 == 3'd7) :
                           (grp == G_SG || grp == G_HA) ? (b_pg0 && b_n3 == 3'd0) :
                           grp == G_AS ? b_n4 == 4'h0 : (b_n4 == 4'h0 || b_n4 == 4'h7));
wire latch_w  = m_io_w && (old_io ? (m_pg0 && m_n3 == 3'd3) : m_n4 == 4'h4);

/////////////////////////////  video registers  /////////////////////////////

logic [8:0] bg_sx, bg_sy, sp_sx, sp_sy;
logic       flip, tx_bank, tb_sel;
logic [3:0] bg_pal;
logic [1:0] bg_bank;

// old_io register page writers: main (d000 page), sgladiat sub (d800 page)
wire       r_w  = (m_io_w && old_io && !m_pg0) || (b_io_w && grp == G_SG && !b_pg0);
wire [2:0] r_n  = (m_io_w && old_io && !m_pg0) ? m_n3 : b_n3;
wire [7:0] r_d  = (m_io_w && old_io && !m_pg0) ? m_do : b_do;
// old_io flip / bank register: main page 0 n 6, sgladiat sub a600
wire       f_w  = (m_io_w && old_io && m_pg0 && m_n3 == 3'd6) || (b_io_w && grp == G_SG && b_pg0 && b_n3 == 3'd6);
wire [7:0] f_d  = (m_io_w && old_io && m_pg0 && m_n3 == 3'd6) ? m_do : b_do;
wire       n_w  = m_io_w && !old_io;

always_ff @(posedge clk) begin
    if (reset) begin
        bg_sx <= 9'd0;  bg_sy <= 9'd0;
        sp_sx <= 9'd0;  sp_sy <= 9'd0;
        flip <= 1'b0; tx_bank <= 1'b0; tb_sel <= 1'b0;
        bg_pal <= 4'h8; bg_bank <= 2'd0;
    end else begin
        if (r_w) case (r_n)
            3'd3: begin
                bg_sx[8] <= r_d[1];
                sp_sx[8] <= r_d[0];
                if (grp != G_SG) begin
                    bg_sy[8] <= r_d[4];
                    sp_sy[8] <= r_d[3];
                end
            end
            3'd4: sp_sy[7:0] <= r_d;
            3'd5: sp_sx[7:0] <= r_d;
            3'd6: bg_sy[7:0] <= r_d;
            3'd7: bg_sx[7:0] <= r_d;
            default: ;
        endcase
        if (f_w) begin
            flip   <= f_d[7];
            bg_pal <= f_d[3:0] ^ 4'h8;
            if (grp == G_HA) bg_bank <= {1'b0, f_d[5]};
        end
        if (n_w) case (m_n4)
            4'h3: tb_sel <= m_do[0];
            4'h8: begin
                flip     <= grp == G_AS ? m_do[5] : m_do[7];
                if (grp == G_TK) tx_bank <= m_do[6];
                bg_sy[8] <= m_do[4];
                sp_sy[8] <= m_do[3];
                bg_sx[8] <= m_do[1];
                sp_sx[8] <= m_do[0];
            end
            4'h9: sp_sy[7:0] <= m_do;
            4'hA: sp_sx[7:0] <= m_do;
            4'hB: bg_sy[7:0] <= m_do;
            4'hC: bg_sx[7:0] <= m_do;
            4'hF: if (grp == G_AS) begin
                bg_pal  <= m_do[3:0] ^ 4'h8;
                bg_bank <= m_do[5:4];
            end
            default: ;
        endcase
    end
end

/////////////////////////////  interrupts  /////////////////////////////

logic m_irq, b_irq, m_nmi, b_nmi;
wire  vbl_start;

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
        if (b_trig) m_nmi <= 1'b1;
        else if (m_ack_w) m_nmi <= 1'b0;
        if (m_trig) b_nmi <= 1'b1;
        else if (b_ack_w) b_nmi <= 1'b0;
    end
end

/////////////////////////////  sound board  /////////////////////////////
// status bits: 0 FM 1 IRQ, 1 FM 2 IRQ, 2 busy (read by the main CPU in IN0), 3 command pending
// AY board:  c000 read (NMI ack) clears command (= NMI line) and busy, so a command written inside the NMI handler
//            gets its own NMI (handler: a000 latch read, c000 ack); IRQ = periodic tick, 244 Hz on all
//            three (A2003 sound-board divider 4 MHz / 16384; hal21 by owner decision), cleared by an I/O read of
//            port 00 (jcross, sgladiat) or by the interrupt acknowledge (hal21)
// OLD board: tnk3 a000 latch, c000 busy clear (+ latch clear), e000 / e001 FM, e004 command clear, e006 FM IRQ clear;
//            aso d000 latch, e000 busy clear, f000 / f001 FM, f004 / f006; IRQ = status & 1011
// NEW board: e000 latch, e800 / ec00 FM 1, f000 / f400 FM 2 (athena), f800 status r / w (write: bit 4+n low clears
//            bit n); IRQ = status & 1011

localparam logic [1:0] S_ROM = 2'd0, S_RAM = 2'd1, S_IO = 2'd2;

function automatic [1:0] snd_dec(input logic ay_or_tk3, input logic [15:0] a);
    if (ay_or_tk3) snd_dec = !a[15] ? S_ROM : a[15:13] == 3'b100 ? S_RAM : S_IO;
    else           snd_dec = a[15:14] != 2'b11 ? S_ROM : a[15:12] == 4'hC ? S_RAM : S_IO;
endfunction

wire       snd_lo = snd_ay || v_tk3;                 // 0000-7fff ROM, 8000 RAM, a000 / c000 / e000 I/O
wire [1:0] s_dec  = snd_dec(snd_lo, s_a);
wire       s_io   = s_mreq && s_dec == S_IO;

wire s_latch_r = s_io && s_rd && (snd_lo ? s_a[15:13] == 3'b101 : v_as ? s_a[15:12] == 4'hD : s_a[15:11] == 5'b11100);
wire s_busy_r  = s_io && s_rd && (snd_lo ? s_a[15:13] == 3'b110 : v_as && s_a[15:12] == 4'hE);
wire s_cmd_r   = s_io && s_rd && (snd_ay ? s_a[15:13] == 3'b110 :
                                  v_tk3 ? (s_a[15:13] == 3'b111 && s_a[2:1] == 2'b10) :
                                  v_as && s_a[15:12] == 4'hF && s_a[2:1] == 2'b10);
wire s_ymack_r = s_io && s_rd && (v_tk3 ? (s_a[15:13] == 3'b111 && s_a[2:1] == 2'b11) :
                                  v_as && s_a[15:12] == 4'hF && s_a[2:1] == 2'b11);
wire s_old_fm  = v_tk3 ? (s_a[15:13] == 3'b111 && s_a[2:1] == 2'b00) : (s_a[15:12] == 4'hF && s_a[2:1] == 2'b00);
wire ym_a_cs   = s_io && (snd_old ? s_old_fm : snd_new && s_a[15:11] == 5'b11101);
wire ym_b_cs   = s_io && v_at && s_a[15:11] == 5'b11110;
wire ym_a0     = snd_old ? s_a[0] : s_a[10];
wire st_w      = s_io && s_wr && snd_new && s_a[15:11] == 5'b11111;
logic s_wr_d;
always_ff @(posedge clk) s_wr_d <= st_w;
wire st_wstb   = st_w && !s_wr_d;

logic [7:0]  snd_latch;
logic [3:0]  snd_st;
logic        ym_a_irq_d, ym_b_irq_d;
logic        s_tick_irq;
logic [14:0] s_tdiv;

wire [14:0] s_tper = 15'd16383;                       // 4 MHz / 16384 = 244.1 Hz

always_ff @(posedge clk) begin
    ym_a_irq_d <= ym3526_0_o.irq_n;
    ym_b_irq_d <= ym3526_1_o.irq_n;
    if (reset) begin
        snd_st     <= 4'd0;
        snd_latch  <= 8'd0;
        s_tdiv     <= 15'd0;
        s_tick_irq <= 1'b0;
    end else begin : snd_upd
        logic [3:0] st;
        st = snd_st;
        if (st_wstb) st = st & s_do[7:4];
        if (s_busy_r) st[2] = 1'b0;
        if (s_cmd_r) st[3] = 1'b0;
        if (s_ymack_r) st[0] = 1'b0;
        if (!snd_ay && ym_a_irq_d && !ym3526_0_o.irq_n) st[0] = 1'b1;
        if (v_at && ym_b_irq_d && !ym3526_1_o.irq_n) st[1] = 1'b1;
        if (latch_w) st[3:2] = 2'b11;
        snd_st <= st;
        if (latch_w) snd_latch <= m_do;
        else if (snd_old && s_busy_r) snd_latch <= 8'd0;

        if (snd_ce) s_tdiv <= (s_tdiv == s_tper) ? 15'd0 : s_tdiv + 15'd1;
        if (snd_ay && snd_ce && s_tdiv == s_tper) s_tick_irq <= 1'b1;
        else if (v_ha ? s_iack : (s_iord && s_a[7:0] == 8'h00)) s_tick_irq <= 1'b0;
    end
end

wire snd_irq = snd_ay ? s_tick_irq : (snd_st & 4'b1011) != 4'd0;
wire snd_nmi = snd_ay && snd_st[3];

/////////////////////////////  CPU read data  /////////////////////////////

wire [7:0] in0 = (in_ports[7:0] & ~busy_msk) | (snd_st[2] ? busy_msk : 8'h00);
wire [7:0] in1 = (v_cc && tb_sel) ? in_ports[55:48] : in_ports[15:8];
wire [7:0] in2 = (v_cc && tb_sel) ? in_ports[63:56] : in_ports[23:16];

logic [7:0] m_io_q;
always_comb begin
    m_io_q = 8'hFF;
    if (old_io) begin
        if (m_pg0) case (m_n3)
            3'd0: m_io_q = in0;
            3'd1: m_io_q = in1;
            3'd2: m_io_q = in2;
            3'd4: m_io_q = in_ports[39:32];
            3'd5: m_io_q = in_ports[47:40];
            default: ;
        endcase
    end else case (m_n4)
        4'h0: m_io_q = in0;
        4'h1: m_io_q = in1;
        4'h2: m_io_q = in2;
        4'h3: m_io_q = grp == G_TK ? in_ports[31:24] : 8'hFF;
        4'h5: m_io_q = in_ports[39:32];
        4'h6: m_io_q = in_ports[47:40];
        default: ;
    endcase
end

logic [7:0] s_io_q;
always_comb begin
    s_io_q = 8'hFF;
    if (s_latch_r) s_io_q = snd_latch;
    else if (ym_a_cs) s_io_q = ym3526_0_o.dout;
    else if (ym_b_cs) s_io_q = ym3526_1_o.dout;
    else if (snd_new && s_a[15:11] == 5'b11111) s_io_q = {4'h0, snd_st};
end

logic [2:0] m_sel, b_sel;
logic [1:0] s_sel;
logic [7:0] m_ioq_r, b_ioq_r, s_ioq_r;
logic [7:0] m_lat, b_lat, s_lat;

function automatic [7:0] cpu_q(input logic [2:0] sel, input logic [7:0] rom, input logic [7:0] q_spr,
                               input logic [7:0] q_bg, input logic [7:0] q_tx, input logic [7:0] q_sh,
                               input logic [7:0] q_prv, input logic [7:0] io);
    case (sel)
        D_ROM:   cpu_q = rom;
        D_SPR:   cpu_q = q_spr;
        D_BG:    cpu_q = q_bg;
        D_TX:    cpu_q = q_tx;
        D_SH:    cpu_q = q_sh;
        D_PRV:   cpu_q = q_prv;
        default: cpu_q = io;
    endcase
endfunction

always_ff @(posedge clk) begin
    case (ph)
        2'd0: begin
            m_sel   <= m_dec;
            m_ioq_r <= m_io_q;
            s_lat   <= s_sel == S_ROM ? rom0_d : s_sel == S_RAM ? pr_o[6].a_q : s_ioq_r;
        end
        2'd1: begin
            b_sel   <= b_dec;
            b_ioq_r <= 8'hFF;
            m_lat   <= cpu_q(m_sel, rom0_d, pr_o[0].a_q, pr_o[1].a_q, pr_o[2].a_q, pr_o[4].a_q, pr_o[5].a_q, m_ioq_r);
        end
        2'd2: begin
            s_sel   <= s_dec;
            s_ioq_r <= s_io_q;
            b_lat   <= cpu_q(b_sel, rom0_d, pr_o[0].a_q, pr_o[1].a_q, pr_o[2].a_q, pr_o[4].a_q, pr_o[5].a_q, b_ioq_r);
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
    z80_2_i.nmi_n   = !snd_nmi;
    z80_2_i.di      = s_iack ? 8'hFF : s_lat;
end

// AY board: e000 / e001 AY 1 (address / data), AY 2 at e004 / e005 (jcross, sgladiat) or e008 / e009 (hal21)
wire ay_reg  = s_io && snd_ay && s_a[15:13] == 3'b111 && s_a[1] == 1'b0;
wire ay_sel2 = v_ha ? s_a[3] : s_a[2];
wire ay0_w   = ay_reg && !ay_sel2 && s_wr && !(v_ha && s_a[2]);
wire ay1_w   = ay_reg && ay_sel2 && s_wr && !(v_ha && s_a[2]);

always_comb begin
    ym3526_0_i       = '0;
    ym3526_0_i.rst   = reset || snd_ay;
    ym3526_0_i.ce    = snd_ce;
    ym3526_0_i.cs_n  = !ym_a_cs;
    ym3526_0_i.we_n  = !s_wr;
    ym3526_0_i.rd_n  = !s_rd;
    ym3526_0_i.a0    = ym_a0;
    ym3526_0_i.din   = s_do;
    ym3526_0_i.ic_n  = 1'b1;
    ym3526_0_i.opl2  = v_fg;

    ym3526_1_i       = '0;
    ym3526_1_i.rst   = reset || !v_at;
    ym3526_1_i.ce    = snd_ce;
    ym3526_1_i.cs_n  = !ym_b_cs;
    ym3526_1_i.we_n  = !s_wr;
    ym3526_1_i.rd_n  = !s_rd;
    ym3526_1_i.a0    = s_a[10];
    ym3526_1_i.din   = s_do;
    ym3526_1_i.ic_n  = 1'b1;

    ym3526_2_i       = '0;
    ym3526_2_i.rst   = 1'b1;

    ay8910_0_i        = '0;
    ay8910_0_i.rst    = reset || !snd_ay;
    ay8910_0_i.ce     = ay_ce;
    ay8910_0_i.sel    = 1'b1;
    ay8910_0_i.bdir   = ay0_w;
    ay8910_0_i.bc2    = 1'b1;
    ay8910_0_i.bc1    = ay0_w && !s_a[0];
    ay8910_0_i.din    = s_do;
    ay8910_0_i.ioa_in = 8'hFF;
    ay8910_0_i.iob_in = 8'hFF;

    ay8910_1_i        = '0;
    ay8910_1_i.rst    = reset || !snd_ay;
    ay8910_1_i.ce     = ay_ce;
    ay8910_1_i.sel    = 1'b1;
    ay8910_1_i.bdir   = ay1_w;
    ay8910_1_i.bc2    = 1'b1;
    ay8910_1_i.bc1    = ay1_w && !s_a[0];
    ay8910_1_i.din    = s_do;
    ay8910_1_i.ioa_in = 8'hFF;
    ay8910_1_i.iob_in = 8'hFF;
end

wire signed [18:0] ay_mix = {ay8910_0_o.mix[17], ay8910_0_o.mix} + {ay8910_1_o.mix[17], ay8910_1_o.mix};
wire signed [16:0] fm_mix = {ym3526_0_o.snd[15], ym3526_0_o.snd} + {ym3526_1_o.snd[15], ym3526_1_o.snd};
assign audio = snd_ay ? ay_mix[18:3] : v_at ? fm_mix[16:1] : ym3526_0_o.snd;

/////////////////////////////  hiscore (main CPU addresses, port A while paused)  /////////////////////////////

wire [2:0] hs_dec = main_dec(grp, hs_address);
logic [2:0] hs_sel;
always_ff @(posedge clk) hs_sel <= hs_dec;
always_comb begin
    case (hs_sel)
        D_SPR:   hs_data_out = pr_o[0].a_q;
        D_BG:    hs_data_out = pr_o[1].a_q;
        D_TX:    hs_data_out = pr_o[2].a_q;
        D_SH:    hs_data_out = pr_o[4].a_q;
        D_PRV:   hs_data_out = pr_o[5].a_q;
        default: hs_data_out = 8'hFF;
    endcase
end

/////////////////////////////  video  /////////////////////////////

logic [10:0] spr_a, txv_a;
logic [12:0] bgv_a;
logic  [9:0] bgl_wa, bgl_ra, txl_wa, txl_ra, spl_wa, spl_ra;
logic  [7:0] bgl_wd, txl_wd, spl_wd, sph_wd;
logic        bgl_we, txl_we, spl_we, sph_we, spl_clr;

wire       bg_mode   = grp == G_TK;
wire [9:0] bg_tmask  = (v_jc || v_sg) ? 10'h0FF : v_ha ? 10'h1FF : 10'h3FF;
wire [1:0] sp_mode   = (v_jc || v_sg) ? 2'd0 : (v_ha || v_tk3) ? 2'd1 : 2'd2;
wire [1:0] sp_stride = sp_mode;

tnk3_video video
(
    .clk(clk), .reset(reset), .cc(cc), .flip(crt_flip ^ flip), .h_adj(h_adj), .v_adj(v_adj),
    .bg_mode(bg_mode), .bg_rows32(v_sg), .bg_dx(v_as ? 9'd271 : 9'd15), .bg_tmask(bg_tmask),
    .bg_bank(bg_bank), .bg_pal(bg_pal),
    .sp_n50(!(v_jc || v_sg)), .sp_y8(v_sg), .sp_mode(sp_mode), .sp_stride(sp_stride), .sp_xadj(v_fg2),
    .tx_bank(tx_bank),
    .bg_sx(bg_sx), .bg_sy(bg_sy), .sp_sx(sp_sx), .sp_sy(sp_sy),
    .tx_kb(kb_tx), .pal_kb(kb_pal), .bg_kb(kb_bg), .sp_kb(kb_s16),
    .spr_a(spr_a), .spr_q(pr_o[0].b_q), .bgv_a(bgv_a), .bgv_q(pr_o[1].b_q), .txv_a(txv_a), .txv_q(pr_o[2].b_q),
    .rom_a(rom1_a), .rom_d(rom1_d),
    .rr_req(rr_req), .rr_addr(rr_addr), .rr_gnt(rr_gnt), .rr_rdy(rr_rdy), .rr_q(rr_q),
    .bgl_wa(bgl_wa), .bgl_wd(bgl_wd), .bgl_we(bgl_we), .bgl_ra(bgl_ra), .bgl_q(pr_o[3].b_q),
    .txl_wa(txl_wa), .txl_wd(txl_wd), .txl_we(txl_we), .txl_ra(txl_ra), .txl_q(pr_o[9].b_q),
    .spl_wa(spl_wa), .spl_wd(spl_wd), .spl_we(spl_we), .sph_wd(sph_wd), .sph_we(sph_we),
    .spl_ra(spl_ra), .spl_clr(spl_clr), .spl_q(pr_o[7].b_q), .sph_q(pr_o[8].b_q),
    .vbl_start(vbl_start),
    .video_r(video_r), .video_g(video_g), .video_b(video_b), .video_hs(video_hs), .video_vs(video_vs),
    .video_hblank(video_hblank), .video_vblank(video_vblank)
);

assign ddr_byte_en   = 1'b0;
assign ddr_byte_addr = 25'd0;

/////////////////////////////  RAM pool  /////////////////////////////

function automatic [15:0] ram_off(input logic [2:0] d, input logic [15:0] a, input logic [12:0] bgb);
    logic [12:0] o;
    o = a[12:0] - bgb;
    ram_off = d == D_BG ? {3'd0, o} : {5'd0, a[10:0]};
endfunction

wire [15:0] m_ra  = ram_off(m_dec, m_a, bg_base(grp, 1'b0));
wire [15:0] b_ra  = ram_off(b_dec, b_a, bg_base(grp, 1'b1));
wire [15:0] hs_ra = ram_off(hs_dec, hs_address, bg_base(grp, 1'b0));

function automatic [2:0] blk_dec(input int k);
    case (k)
        0:       blk_dec = D_SPR;
        1:       blk_dec = D_BG;
        2:       blk_dec = D_TX;
        4:       blk_dec = D_SH;
        default: blk_dec = D_PRV;
    endcase
endfunction

always_comb begin
    pr_i = '0;

    // CPU RAM blocks 0 / 1 / 2 / 4 / 5, port A: hiscore while paused, else the slot owner (main 0, sub 1)
    for (int k = 0; k < 6; k = k + 1) begin : cpu_ram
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

    // CPU RAM blocks, port B: video reads
    pr_i[0].b_addr = {5'd0, spr_a};
    pr_i[1].b_addr = {3'd0, bgv_a};
    pr_i[2].b_addr = {5'd0, txv_a};

    // line buffers: 3 bg, 9 tx, 7 / 8 sprites lo / hi
    pr_i[3].a_addr = {6'd0, bgl_wa};
    pr_i[3].a_d    = bgl_wd;
    pr_i[3].a_we   = bgl_we;
    pr_i[3].b_addr = {6'd0, bgl_ra};
    pr_i[9].a_addr = {6'd0, txl_wa};
    pr_i[9].a_d    = txl_wd;
    pr_i[9].a_we   = txl_we;
    pr_i[9].b_addr = {6'd0, txl_ra};
    pr_i[7].a_addr = {6'd0, spl_wa};
    pr_i[7].a_d    = spl_wd;
    pr_i[7].a_we   = spl_we;
    pr_i[7].b_addr = {6'd0, spl_ra};
    pr_i[7].b_we   = spl_clr;
    pr_i[8].a_addr = {6'd0, spl_wa};
    pr_i[8].a_d    = sph_wd;
    pr_i[8].a_we   = sph_we;
    pr_i[8].b_addr = {6'd0, spl_ra};
    pr_i[8].b_we   = spl_clr;

    // sound RAM, port A in slot 2 (2K: 8000 / c000; 4K: c000 on the NEW board)
    pr_i[6].a_addr = {4'd0, snd_new ? s_a[11] : 1'b0, s_a[10:0]};
    pr_i[6].a_d    = s_do;
    pr_i[6].a_we   = ph == 2'd2 && s_mreq && s_wr && s_dec == S_RAM && !reset;
end

endmodule
