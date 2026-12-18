//============================================================================
//  marvins_board.sv - SNK A2003 board family: Marvin's Maze, Vanguard II, Mad Crasher / Mad Crusher: CPUs, memory,
//  I/O, sound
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
//  Variants (machine configs): 1 marvins, 2 vangrd2 (Vanguard II, Mad Crasher), 3 madcrush. Main / sub maps as the
//  reference driver; video registers decode a[15:8] (Vanguard II writes them at xxF1).
//  clk = 53.6 MHz (4 x 13.4 MHz). cc = 16-clock phase counter: main CPU ce at cc 15, sub CPU ce at cc 7 (3.35 MHz,
//  13.4 MHz / 4); pixel ce at cc[2:0] 7 (6.7 MHz); sound board (8 MHz crystal): wave 8 MHz, Z80 4 MHz, AY 2 MHz from
//  frac_cen 10 / 67.
//  Memory slots (cc[1:0]): pool port A and rom0 serve 0 main, 1 sub, 2 sound. Main and sub share one RAM set.
//  Pool blocks: 0 sprite + work RAM (4K marvins), 1 bg vram, 2 tx vram + work, 3 fg vram, 4 sharedram, 5 sharedram2,
//  6 sound RAM 2K (upper 2K: tx line buffer, port A in slots 0 / 1), 7 / 8 sprite line lo / hi, 9 bg line, 10 fg line.
//  Sound board A2003 (schematic): ROM 0000-3fff, latch read 4000-5fff, 8000-9fff AY 1 / 2 (a3) at a[2:1] = 0, SNK wave
//  a[2:0] 2-7, any access to a000-bfff clears the 244 Hz NMI flip-flop, RAM e000-ffff; the latch write sets the INT
//  flip-flop, any sound-CPU IORQ clears it. Busy (IN0 mask = game_cfg byte 14) = latch written, not yet read.
//============================================================================

module marvins_board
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

localparam logic [1:0] G_MV = 2'd0, G_VG = 2'd1, G_MC = 2'd2;

wire [1:0] grp = variant == 8'd2 ? G_VG : variant == 8'd3 ? G_MC : G_MV;

wire  [7:0] kb_main  = game_cfg[7:0];
wire  [7:0] kb_sub   = game_cfg[15:8];
wire  [7:0] kb_snd   = game_cfg[23:16];
wire  [7:0] kb_tx    = game_cfg[31:24];
wire  [7:0] kb_fg    = game_cfg[39:32];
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

wire [2:0] snd_tick;
frac_cen #(.W(3)) snd_cen (.clk(clk), .n(10'd10), .m(10'd67), .cen(snd_tick));

wire  m_ce    = cc == 4'd15 && run;
wire  b_ce    = cc == 4'd7 && run;
wire  wave_ce = snd_tick[0] && run;
wire  snd_ce  = snd_tick[1] && run;
wire  ay_ce   = snd_tick[2] && run;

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
wire        s_iorq = !z80_2_o.iorq_n;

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

// regions: D_IO = 8000-87ff ports, D_REG = video registers, D_PAL = palette bank, D_ACK = sub NMI ack (write only)
localparam logic [3:0] D_ROM = 4'd0, D_IO = 4'd1, D_REG = 4'd2, D_PAL = 4'd3, D_SPR = 4'd4, D_BG = 4'd5, D_TX = 4'd6,
                       D_FG = 4'd7, D_SH = 4'd8, D_SH2 = 4'd9, D_ACK = 4'd10, D_NONE = 4'd15;

function automatic [3:0] main_dec(input logic [1:0] g, input logic [15:0] a);
    logic [4:0] k;
    k = a[15:11];
    main_dec = D_NONE;
    if (g == G_MV ? a < 16'h6000 : !a[15])  main_dec = D_ROM;
    else if (g == G_MV && a[15:8] == 8'h60) main_dec = D_PAL;
    else if (k == 5'h10)                    main_dec = D_IO;
    else if (k == 5'h1F)                    main_dec = D_REG;
    else if (k == 5'h1E)                    main_dec = D_TX;
    else case (g)
        G_MV: case (k)
            5'h18, 5'h19: main_dec = D_SPR;
            5'h1A:        main_dec = D_FG;
            5'h1B:        main_dec = D_SH;
            5'h1C:        main_dec = D_BG;
            5'h1D:        main_dec = D_SH2;
            default: ;
        endcase
        G_VG: case (k)
            5'h18:        main_dec = D_SPR;
            5'h19:        main_dec = a[10:8] == 3'd0 ? D_PAL : D_NONE;
            5'h1A:        main_dec = D_BG;
            5'h1B:        main_dec = D_SH;
            5'h1C:        main_dec = D_FG;
            5'h1D:        main_dec = D_SH2;
            default: ;
        endcase
        default: case (k)
            5'h18:        main_dec = D_SPR;
            5'h19:        main_dec = a[10:8] == 3'd0 ? D_PAL : D_NONE;
            5'h1A:        main_dec = D_FG;
            5'h1B:        main_dec = D_SH2;
            5'h1C:        main_dec = D_BG;
            5'h1D:        main_dec = D_SH;
            default: ;
        endcase
    endcase
endfunction

// sub: marvins = the main map's RAM / registers + 8700; vangrd2 / madcrush: own maps, ROM 0000-9fff
function automatic [3:0] sub_dec(input logic [1:0] g, input logic [15:0] a, input logic wr);
    logic [4:0] k;
    k = a[15:11];
    sub_dec = D_NONE;
    case (g)
        G_MV: begin
            if (a < 16'h6000)                   sub_dec = D_ROM;
            else if (k == 5'h10)                sub_dec = D_IO;
            else if (k == 5'h1F)                sub_dec = D_REG;
            else if (k == 5'h1E)                sub_dec = D_TX;
            else if (k == 5'h18 || k == 5'h19)  sub_dec = D_SPR;
            else if (k == 5'h1A)                sub_dec = D_FG;
            else if (k == 5'h1B)                sub_dec = D_SH;
            else if (k == 5'h1C)                sub_dec = D_BG;
            else if (k == 5'h1D)                sub_dec = D_SH2;
        end
        G_VG: begin
            if (wr && (a[15:8] == 8'h87 || a[15:8] == 8'hA0)) sub_dec = D_ACK;
            else if (a < 16'hA000)              sub_dec = D_ROM;
            else if (k == 5'h18)                sub_dec = D_FG;
            else if (k == 5'h19)                sub_dec = D_SH2;
            else if (k == 5'h1A)                sub_dec = D_TX;
            else if (k == 5'h1B)                sub_dec = D_REG;
            else if (k == 5'h1C)                sub_dec = D_SPR;
            else if (k == 5'h1E)                sub_dec = D_BG;
            else if (k == 5'h1F)                sub_dec = D_SH;
        end
        default: begin
            if (wr && a[15:8] == 8'hA0)         sub_dec = D_ACK;
            else if (a < 16'hA000)              sub_dec = D_ROM;
            else if (k == 5'h18)                sub_dec = D_SPR;
            else if (k == 5'h19)                sub_dec = (wr && a[10:8] == 3'd0) ? D_PAL : D_SH2;
            else if (k == 5'h1A)                sub_dec = D_FG;
            else if (k == 5'h1C)                sub_dec = D_BG;
            else if (k == 5'h1D)                sub_dec = D_SH;
            else if (k == 5'h1E)                sub_dec = D_TX;
            else if (k == 5'h1F)                sub_dec = D_REG;
        end
    endcase
endfunction

wire [3:0] m_dec = main_dec(grp, m_a);
wire [3:0] b_dec = sub_dec(grp, b_a, b_wr);

/////////////////////////////  I/O, registers  /////////////////////////////

wire [2:0] m_n = m_a[10:8];
wire [2:0] b_n = b_a[10:8];

wire m_trig  = m_mreq && m_rd && m_dec == D_IO && m_n == 3'd7;                 // main reads 8700: sub NMI
wire b_trig  = b_mreq && b_rd && grp == G_MV && b_dec == D_IO && b_n == 3'd7;  // marvins sub reads 8700: main NMI
wire m_ack_w = m_wstb && m_dec == D_IO && m_n == 3'd7;
wire b_ack_w = b_wstb && (b_dec == D_ACK || (grp == G_MV && b_dec == D_IO && b_n == 3'd7));
wire latch_w = m_wstb && m_dec == D_IO && m_n == 3'd3;

// video registers: marvins / madcrush order; vangrd2 = the same with n ^ 4
wire       r_mw = m_wstb && m_dec == D_REG;
wire       r_bw = b_wstb && b_dec == D_REG;
wire [2:0] r_n  = (r_mw ? m_n : b_n) ^ (grp == G_VG ? 3'd4 : 3'd0);
wire [7:0] r_d  = r_mw ? m_do : b_do;
wire       p_w  = (m_wstb && m_dec == D_PAL) || (b_wstb && b_dec == D_PAL);
wire [7:0] p_d  = (m_wstb && m_dec == D_PAL) ? m_do : b_do;

logic [8:0] bg_sx, fg_sx, sp_sx;
logic [7:0] bg_sy, fg_sy, sp_sy, split;
logic [2:0] bg_bank, fg_bank;
logic       flip;

always_ff @(posedge clk) begin
    if (reset) begin
        bg_sx <= 9'd0;  bg_sy <= 8'd0;
        fg_sx <= 9'd0;  fg_sy <= 8'd0;
        sp_sx <= 9'd0;  sp_sy <= 8'd0;
        split <= 8'd0;
        bg_bank <= 3'd0; fg_bank <= 3'd0;
        flip <= 1'b0;
    end else begin
        if (r_mw || r_bw) case (r_n)
            3'd0: sp_sy <= r_d;
            3'd1: sp_sx[7:0] <= r_d;
            3'd2: fg_sy <= r_d;
            3'd3: fg_sx[7:0] <= r_d;
            3'd4: bg_sy <= r_d;
            3'd5: bg_sx[7:0] <= r_d;
            3'd6: split <= r_d;
            default: begin
                bg_sx[8] <= r_d[2];
                fg_sx[8] <= r_d[1];
                sp_sx[8] <= r_d[0];
            end
        endcase
        if (p_w) begin
            bg_bank <= p_d[6:4];
            fg_bank <= p_d[2:0];
        end
        if (m_wstb && m_dec == D_IO && m_n == 3'd6) flip <= m_do[7];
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

/////////////////////////////  sound board (A2003)  /////////////////////////////

localparam logic [2:0] S_ROM = 3'd0, S_RAM = 3'd1, S_LAT = 3'd2, S_PSG = 3'd3, S_NMI = 3'd4, S_NONE = 3'd7;

function automatic [2:0] snd_dec(input logic [15:0] a);
    case (a[15:13])
        3'b000, 3'b001: snd_dec = S_ROM;
        3'b010:         snd_dec = S_LAT;
        3'b100:         snd_dec = S_PSG;
        3'b101:         snd_dec = S_NMI;
        3'b111:         snd_dec = S_RAM;
        default:        snd_dec = S_NONE;
    endcase
endfunction

wire [2:0] s_dec = snd_dec(s_a);

logic [7:0]  snd_latch;
logic        snd_pend, snd_int, snd_nmi;
logic [13:0] s_tdiv;

always_ff @(posedge clk) begin
    if (reset) begin
        snd_latch <= 8'd0;
        snd_pend  <= 1'b0;
        snd_int   <= 1'b0;
        snd_nmi   <= 1'b0;
        s_tdiv    <= 14'd0;
    end else begin
        if (latch_w) begin
            snd_latch <= m_do;
            snd_pend  <= 1'b1;
        end else if (s_mreq && s_rd && s_dec == S_LAT)
            snd_pend  <= 1'b0;
        if (latch_w) snd_int <= 1'b1;
        else if (s_iorq) snd_int <= 1'b0;
        if (snd_ce) s_tdiv <= s_tdiv + 14'd1;                     // 4 MHz / 16384 = 244.1 Hz
        if (snd_ce && s_tdiv == 14'h3FFF) snd_nmi <= 1'b1;
        else if (s_mreq && s_dec == S_NMI) snd_nmi <= 1'b0;
    end
end

/////////////////////////////  CPU read data  /////////////////////////////

wire [7:0] in0 = (in_ports[7:0] & ~busy_msk) | (snd_pend ? busy_msk : 8'h00);

logic [7:0] m_io_q;
always_comb begin
    case (m_n)
        3'd0:    m_io_q = in0;
        3'd1:    m_io_q = in_ports[15:8];
        3'd2:    m_io_q = in_ports[23:16];
        3'd4:    m_io_q = in_ports[39:32];
        3'd5:    m_io_q = in_ports[47:40];
        default: m_io_q = 8'hFF;
    endcase
end

logic [3:0] m_sel, b_sel;
logic [2:0] s_sel;
logic [7:0] m_ioq_r, s_latq;
logic [7:0] m_lat, b_lat, s_lat;

function automatic [7:0] cpu_q(input logic [3:0] sel, input logic [7:0] rom, input logic [7:0] q0,
                               input logic [7:0] q1, input logic [7:0] q2, input logic [7:0] q3,
                               input logic [7:0] q4, input logic [7:0] q5, input logic [7:0] io);
    case (sel)
        D_ROM:   cpu_q = rom;
        D_SPR:   cpu_q = q0;
        D_BG:    cpu_q = q1;
        D_TX:    cpu_q = q2;
        D_FG:    cpu_q = q3;
        D_SH:    cpu_q = q4;
        D_SH2:   cpu_q = q5;
        D_IO:    cpu_q = io;
        default: cpu_q = 8'hFF;
    endcase
endfunction

always_ff @(posedge clk) begin
    case (ph)
        2'd0: begin
            m_sel   <= m_dec;
            m_ioq_r <= m_io_q;
            s_lat   <= s_sel == S_ROM ? rom0_d : s_sel == S_RAM ? pr_o[6].a_q : s_sel == S_LAT ? s_latq : 8'hFF;
        end
        2'd1: begin
            b_sel <= b_dec;
            m_lat <= cpu_q(m_sel, rom0_d, pr_o[0].a_q, pr_o[1].a_q, pr_o[2].a_q, pr_o[3].a_q, pr_o[4].a_q, pr_o[5].a_q, m_ioq_r);
        end
        2'd2: begin
            s_sel  <= s_dec;
            s_latq <= snd_latch;
            b_lat  <= cpu_q(b_sel, rom0_d, pr_o[0].a_q, pr_o[1].a_q, pr_o[2].a_q, pr_o[3].a_q, pr_o[4].a_q, pr_o[5].a_q, 8'hFF);
        end
        default: ;
    endcase
end

always_comb begin
    case (ph)
        2'd0:    rom0_a = {kb_main, 10'd0} + {2'd0, m_a};
        2'd1:    rom0_a = {kb_sub, 10'd0} + {2'd0, b_a};
        default: rom0_a = {kb_snd, 10'd0} + {4'd0, s_a[13:0]};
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
    z80_2_i.int_n   = !snd_int;
    z80_2_i.nmi_n   = !snd_nmi;
    z80_2_i.di      = s_iorq ? 8'hFF : s_lat;
end

// 8000-9fff (A3-A12 not decoded): a[2:1] = 0: AY 1 (a3 = 0) / AY 2 (a3 = 1), a0 = address / data; a[2:0] 2-7: wave
wire psg_w = s_mreq && s_wr && s_dec == S_PSG;
wire ay_w  = psg_w && s_a[2:1] == 2'b00;
wire ay0_w = ay_w && !s_a[3];
wire ay1_w = ay_w && s_a[3];

always_comb begin
    ym3526_0_i     = '0;
    ym3526_0_i.rst = 1'b1;
    ym3526_1_i     = '0;
    ym3526_1_i.rst = 1'b1;
    ym3526_2_i     = '0;
    ym3526_2_i.rst = 1'b1;

    ay8910_0_i        = '0;
    ay8910_0_i.rst    = reset;
    ay8910_0_i.ce     = ay_ce;
    ay8910_0_i.sel    = 1'b1;
    ay8910_0_i.bdir   = ay0_w;
    ay8910_0_i.bc2    = 1'b1;
    ay8910_0_i.bc1    = ay0_w && !s_a[0];
    ay8910_0_i.din    = s_do;
    ay8910_0_i.ioa_in = 8'hFF;
    ay8910_0_i.iob_in = 8'hFF;

    ay8910_1_i        = '0;
    ay8910_1_i.rst    = reset;
    ay8910_1_i.ce     = ay_ce;
    ay8910_1_i.sel    = 1'b1;
    ay8910_1_i.bdir   = ay1_w;
    ay8910_1_i.bc2    = 1'b1;
    ay8910_1_i.bc1    = ay1_w && !s_a[0];
    ay8910_1_i.din    = s_do;
    ay8910_1_i.ioa_in = 8'hFF;
    ay8910_1_i.iob_in = 8'hFF;

    snkwave_0_i      = '0;
    snkwave_0_i.rst  = reset;
    snkwave_0_i.ce   = wave_ce;
    snkwave_0_i.wr   = s_wstb && s_dec == S_PSG && s_a[2:1] != 2'b00;
    snkwave_0_i.a    = s_a[2:0];
    snkwave_0_i.din  = s_do;
end

// mix as the reference driver: AY 0.35 each (legacy output scale), wave 0.30 (4-bit level centred, full scale 1.0)
wire signed [18:0] ay_sum = {ay8910_0_o.mix[17], ay8910_0_o.mix} + {ay8910_1_o.mix[17], ay8910_1_o.mix};
wire signed [16:0] wave_v = {1'b0, snkwave_0_o.dout, 12'd0} - 17'sd32768;
wire signed [26:0] ay_x   = {{8{ay_sum[18]}}, ay_sum};
wire signed [26:0] wave_x = {{10{wave_v[16]}}, wave_v};
wire signed [26:0] mix_w  = ay_x * 27'sd45 + wave_x * 27'sd38;
wire signed [19:0] mix_s  = mix_w[26:7];
assign audio = (mix_s > 20'sd32767) ? 16'sh7FFF : (mix_s < 20'shF8000) ? 16'sh8000 : mix_s[15:0];

/////////////////////////////  hiscore (main CPU addresses, port A while paused)  /////////////////////////////

wire [3:0] hs_dec = main_dec(grp, hs_address);
logic [3:0] hs_sel;
always_ff @(posedge clk) hs_sel <= hs_dec;
always_comb begin
    case (hs_sel)
        D_SPR:   hs_data_out = pr_o[0].a_q;
        D_BG:    hs_data_out = pr_o[1].a_q;
        D_TX:    hs_data_out = pr_o[2].a_q;
        D_FG:    hs_data_out = pr_o[3].a_q;
        D_SH:    hs_data_out = pr_o[4].a_q;
        D_SH2:   hs_data_out = pr_o[5].a_q;
        default: hs_data_out = 8'hFF;
    endcase
end

/////////////////////////////  video  /////////////////////////////

logic [10:0] spr_a, bgv_a, fgv_a, txv_a;
logic  [9:0] bgl_wa, fgl_wa, txl_wa, spl_wa, dsp_ra;
logic  [7:0] bgl_wd, fgl_wd, txl_wd, spl_wd, sph_wd;
logic        bgl_we, fgl_we, txl_we, spl_we, sph_we, spl_clr;

marvins_video video
(
    .clk(clk), .reset(reset), .cc(cc), .flip(crt_flip ^ flip), .h_adj(h_adj), .v_adj(v_adj),
    .bg_sx(bg_sx), .bg_sy(bg_sy), .fg_sx(fg_sx), .fg_sy(fg_sy), .sp_sx(sp_sx), .sp_sy(sp_sy),
    .bg_bank(bg_bank), .fg_bank(fg_bank), .split(split),
    .tx_kb(kb_tx), .fg_kb(kb_fg), .pal_kb(kb_pal), .bg_kb(kb_bg), .sp_kb(kb_s16),
    .spr_a(spr_a), .spr_q(pr_o[0].b_q), .bgv_a(bgv_a), .bgv_q(pr_o[1].b_q), .fgv_a(fgv_a), .fgv_q(pr_o[3].b_q),
    .txv_a(txv_a), .txv_q(pr_o[2].b_q),
    .rom_a(rom1_a), .rom_d(rom1_d),
    .rr_req(rr_req), .rr_addr(rr_addr), .rr_gnt(rr_gnt), .rr_rdy(rr_rdy), .rr_q(rr_q),
    .bgl_wa(bgl_wa), .bgl_wd(bgl_wd), .bgl_we(bgl_we),
    .fgl_wa(fgl_wa), .fgl_wd(fgl_wd), .fgl_we(fgl_we),
    .txl_wa(txl_wa), .txl_wd(txl_wd), .txl_we(txl_we),
    .spl_wa(spl_wa), .spl_wd(spl_wd), .spl_we(spl_we), .sph_wd(sph_wd), .sph_we(sph_we),
    .dsp_ra(dsp_ra), .spl_clr(spl_clr),
    .bgl_q(pr_o[9].b_q), .fgl_q(pr_o[10].b_q), .txl_q(pr_o[6].b_q), .spl_q(pr_o[7].b_q), .sph_q(pr_o[8].b_q),
    .vbl_start(vbl_start),
    .video_r(video_r), .video_g(video_g), .video_b(video_b), .video_hs(video_hs), .video_vs(video_vs),
    .video_hblank(video_hblank), .video_vblank(video_vblank)
);

assign ddr_byte_en   = 1'b0;
assign ddr_byte_addr = 25'd0;

/////////////////////////////  RAM pool  /////////////////////////////

function automatic [15:0] ram_off(input logic [3:0] d, input logic [15:0] a);
    ram_off = d == D_SPR ? {4'd0, a[11:0]} : {5'd0, a[10:0]};
endfunction

wire [15:0] m_ra  = ram_off(m_dec, m_a);
wire [15:0] b_ra  = ram_off(b_dec, b_a);
wire [15:0] hs_ra = ram_off(hs_dec, hs_address);

function automatic [3:0] blk_dec(input int k);
    case (k)
        0:       blk_dec = D_SPR;
        1:       blk_dec = D_BG;
        2:       blk_dec = D_TX;
        3:       blk_dec = D_FG;
        4:       blk_dec = D_SH;
        default: blk_dec = D_SH2;
    endcase
endfunction

always_comb begin
    pr_i = '0;

    // CPU RAM blocks 0-5, port A: hiscore while paused, else the slot owner (main 0, sub 1)
    for (int k = 0; k < 6; k = k + 1) begin : cpu_ram
        logic [3:0] d;
        d = blk_dec(k);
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

    // CPU RAM blocks, port B: video reads
    pr_i[0].b_addr = {5'd0, spr_a};
    pr_i[1].b_addr = {5'd0, bgv_a};
    pr_i[2].b_addr = {5'd0, txv_a};
    pr_i[3].b_addr = {5'd0, fgv_a};

    // sound RAM e000 (2K, port A in slot 2; the sound CPU's read address is held through slot 3) and the tx line
    // buffer in the upper 2K (port A in slots 0 / 1, display on port B)
    if (ph[1]) begin
        pr_i[6].a_addr = {5'd0, s_a[10:0]};
        pr_i[6].a_d    = s_do;
        pr_i[6].a_we   = ph == 2'd2 && s_mreq && s_wr && s_dec == S_RAM && !reset;
    end else begin
        pr_i[6].a_addr = {6'd2, txl_wa};
        pr_i[6].a_d    = txl_wd;
        pr_i[6].a_we   = txl_we;
    end
    pr_i[6].b_addr = {6'd2, dsp_ra};

    // line buffers: 7 / 8 sprites lo / hi, 9 bg, 10 fg
    pr_i[7].a_addr  = {6'd0, spl_wa};
    pr_i[7].a_d     = spl_wd;
    pr_i[7].a_we    = spl_we;
    pr_i[7].b_addr  = {6'd0, dsp_ra};
    pr_i[7].b_we    = spl_clr;
    pr_i[8].a_addr  = {6'd0, spl_wa};
    pr_i[8].a_d     = sph_wd;
    pr_i[8].a_we    = sph_we;
    pr_i[8].b_addr  = {6'd0, dsp_ra};
    pr_i[8].b_we    = spl_clr;
    pr_i[9].a_addr  = {6'd0, bgl_wa};
    pr_i[9].a_d     = bgl_wd;
    pr_i[9].a_we    = bgl_we;
    pr_i[9].b_addr  = {6'd0, dsp_ra};
    pr_i[10].a_addr = {6'd0, fgl_wa};
    pr_i[10].a_d    = fgl_wd;
    pr_i[10].a_we   = fgl_we;
    pr_i[10].b_addr = {6'd0, dsp_ra};
end

endmodule
