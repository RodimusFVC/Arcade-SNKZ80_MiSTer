//============================================================================
//  ikari_board.sv - SNK A5004 board (Ikari Warriors; Victory Road with the Y8950 slot): CPUs, memory, I/O, sound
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
//  clk = 53.6 MHz (4 x 13.4 MHz). cc = 16-clock phase counter:
//    main CPU ce at cc 15, sub CPU ce at cc 7 (3.35 MHz each); pixel ce at cc[2:0] 7 (6.7 MHz);
//    sound CPU + both FM chips: 4 MHz from frac_cen 5 / 67 (the sound board's own 8 MHz crystal / 2).
//  Memory slots (cc[1:0]), one 4-clock round: pool port A and rom0 serve 0 main, 1 sub, 2 sound; the hard-flag
//  scanner reads block 0 port A in slots 2 / 3. Each slot reads the slot owner's current address and latches the
//  data one clock later, so every CPU sees data for its address within 6 clocks (its next ce is 13+ away); a CPU
//  write is applied in its slot for as long as its /WR is low. Main and sub share one RAM set, as the board's
//  time-division bus does. While paused, the hiscore port owns port A of blocks 0 / 1 / 2.
//  Pool blocks: 0 sprite + work e000-f7ff, 1 bg vram d000-d7ff (mirror d800), 2 tx vram + work f800-ffff,
//  3 bg line, 4 tx line, 6 sound RAM c000-cfff, 7 / 8 sprite line lo / hi. 5, 9, 10 unused.
//  Hard flags: the board's bounds check of 16x16 sprite entries 0-49 against the hf position. A scanner recomputes
//  all 50 flags from sprite RAM continuously; a CPU read of ce00-ceff waits (ce held) until a full pass has run
//  with no write to the inputs since it started.
//  game_cfg byte 14 = IN0 bit mask of the sound-busy flag (0x01 JAMMA sets, 0x20 22-way sets).
//  ym3526_2 = the Y8950 (victroad, variant 14): ADPCM from the ym2 region in DDR3 through the byte port (game_cfg
//  bytes 12-13 = its base in KB from STORE_DDR; read only, writes acknowledged and dropped).
//============================================================================

module ikari_board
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

wire        is_vr    = variant == 8'd14;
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

localparam logic [24:0] STORE_DDR = 25'h2E000;   // index-0 byte address of the DDR3-only regions

/////////////////////////////  clocks  /////////////////////////////

logic [3:0] cc;
always_ff @(posedge clk) cc <= cc + 4'd1;
wire  [1:0] ph = cc[1:0];
assign ce_pix = cc[2:0] == 3'd7;

logic [4:0] p_hold;
always_ff @(posedge clk) p_hold <= pause ? 5'd20 : (p_hold != 5'd0) ? p_hold - 5'd1 : 5'd0;
wire run = !pause && p_hold == 5'd0;

wire [0:0] snd_tick;
frac_cen #(.W(1)) snd_cen (.clk(clk), .n(10'd5), .m(10'd67), .cen(snd_tick));

logic m_stall, s_stall;
wire  m_ce   = cc == 4'd15 && run && !m_stall;
wire  b_ce   = cc == 4'd7 && run && !s_stall;
wire  snd_ce = snd_tick[0] && run;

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

// main / sub map: 0000-bfff ROM, c000-cfff I/O, d000-dfff bg vram (2K mirrored), e000-f7ff sprite + work, f800-ffff tx
localparam logic [2:0] D_ROM = 3'd0, D_IO = 3'd1, D_BG = 3'd2, D_SPR = 3'd3, D_TX = 3'd4;
function automatic [2:0] cpu_dec(input logic [15:0] a);
    if (a[15:14] != 2'b11)      cpu_dec = D_ROM;
    else if (a[13:12] == 2'b00) cpu_dec = D_IO;
    else if (a[13:12] == 2'b01) cpu_dec = D_BG;
    else if (a[12:11] == 2'b11) cpu_dec = D_TX;
    else                        cpu_dec = D_SPR;
endfunction

wire [2:0] m_dec = cpu_dec(m_a);
wire [2:0] b_dec = cpu_dec(b_a);

/////////////////////////////  video registers  /////////////////////////////

logic [8:0] bg_sx, bg_sy, s16_sx, s16_sy, s32_sx, s32_sy, hf_x, hf_y;
logic       tx_bank, tx_pal;

wire m_io_w = m_wstb && m_dec == D_IO;
wire b_io_w = b_wstb && b_dec == D_IO;

always_ff @(posedge clk) begin
    if (reset) begin
        bg_sx <= 9'd0;  bg_sy <= 9'd0;
        s16_sx <= 9'd0; s16_sy <= 9'd0;
        s32_sx <= 9'd0; s32_sy <= 9'd0;
        hf_x <= 9'd0;   hf_y <= 9'd0;
        tx_bank <= 1'b0; tx_pal <= 1'b0;
    end else begin
        if (m_io_w) case (m_a[11:7])
            5'h10: bg_sy[7:0]  <= m_do;
            5'h11: bg_sx[7:0]  <= m_do;
            5'h12: begin bg_sx[8] <= m_do[1]; bg_sy[8] <= m_do[0]; end
            5'h14: s16_sy[7:0] <= m_do;
            5'h15: s16_sx[7:0] <= m_do;
            5'h16: s32_sy[7:0] <= m_do;
            5'h17: s32_sx[7:0] <= m_do;
            5'h1A: begin s32_sx[8] <= m_do[5]; s16_sx[8] <= m_do[4]; s32_sy[8] <= m_do[3]; s16_sy[8] <= m_do[2]; end
            default: ;
        endcase
        if (m_io_w) case (m_a[11:7])
            5'h13: begin tx_bank <= m_do[4]; tx_pal <= m_do[0]; end
            5'h18: hf_y[7:0] <= m_do;
            5'h19: hf_x[7:0] <= m_do;
            5'h1B: begin hf_x[8] <= m_do[7]; hf_y[8] <= m_do[6]; end
            default: ;
        endcase
        else if (b_io_w) case (b_a[11:7])
            5'h13: begin tx_bank <= b_do[4]; tx_pal <= b_do[0]; end
            5'h18: hf_y[7:0] <= b_do;
            5'h19: hf_x[7:0] <= b_do;
            5'h1B: begin hf_x[8] <= b_do[7]; hf_y[8] <= b_do[6]; end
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
        if (b_mreq && b_rd && b_dec == D_IO && b_a[11:8] == 4'h0) m_nmi <= 1'b1;
        else if (m_io_w && m_a[11:8] == 4'h7) m_nmi <= 1'b0;
        if (m_mreq && m_rd && m_dec == D_IO && m_a[11:8] == 4'h7) b_nmi <= 1'b1;
        else if (b_io_w && b_a[11:8] == 4'h0) b_nmi <= 1'b0;
    end
end

/////////////////////////////  hard flags  /////////////////////////////

logic [49:0] hf_flag;
logic  [5:0] hf_n;
logic        hf_b, hf_arm;
logic  [7:0] hf_yb, hf_xb;
logic        hf_dirty, hf_fresh;
logic  [2:0] hf_age;

wire [12:0] hf_a = {5'h08, hf_n, 2'b00} | (hf_b ? 13'd3 : (ph == 2'd3 ? 13'd2 : 13'd0));

wire       m_spr_w = m_wact && m_dec == D_SPR && m_a[12:8] == 5'h08;
wire       b_spr_w = b_wact && b_dec == D_SPR && b_a[12:8] == 5'h08;
wire       hf_ev   = (ph == 2'd0 && m_spr_w) || (ph == 2'd1 && b_spr_w) ||
                     (m_io_w && (m_a[11:7] == 5'h18 || m_a[11:7] == 5'h19 || m_a[11:7] == 5'h1B)) ||
                     (b_io_w && (b_a[11:7] == 5'h18 || b_a[11:7] == 5'h19 || b_a[11:7] == 5'h1B));

wire [8:0] hf_dx = {pr_o[0].a_q[7], hf_xb} - hf_x;
wire [8:0] hf_dy = {pr_o[0].a_q[4], hf_yb} - hf_y;
wire       hf_in = hf_dx > 9'h020 && hf_dx <= 9'h1E0 && hf_dy > 9'h020 && hf_dy <= 9'h1E0;

always_ff @(posedge clk) begin
    if (reset || pause) begin
        hf_n     <= 6'd0;
        hf_b     <= 1'b0;
        hf_arm   <= 1'b0;
        hf_dirty <= 1'b0;
        hf_fresh <= 1'b0;
    end else begin
        if (hf_ev) begin
            hf_dirty <= 1'b1;
            hf_fresh <= 1'b0;
        end
        if (ph == 2'd2) hf_arm <= 1'b1;
        if (hf_arm && !hf_b && ph == 2'd3) hf_yb <= pr_o[0].a_q;
        if (hf_arm && !hf_b && ph == 2'd0) begin
            hf_xb  <= pr_o[0].a_q;
            hf_b   <= 1'b1;
            hf_arm <= 1'b0;
        end
        if (hf_arm && hf_b && ph == 2'd3) begin
            hf_flag[hf_n] <= !hf_in;
            hf_b   <= 1'b0;
            hf_arm <= 1'b0;
            if (hf_n == 6'd49) begin
                hf_n     <= 6'd0;
                hf_fresh <= !hf_dirty && !hf_ev;
                hf_dirty <= hf_ev;
            end else
                hf_n <= hf_n + 6'd1;
        end
    end
    hf_age <= !hf_fresh ? 3'd0 : (hf_age == 3'd7) ? hf_age : hf_age + 3'd1;
end

wire hf_ok = hf_fresh && hf_age == 3'd7;
assign m_stall = m_mreq && m_rd && m_dec == D_IO && m_a[11:8] == 4'hE && !hf_ok;
assign s_stall = b_mreq && b_rd && b_dec == D_IO && b_a[11:8] == 4'hE && !hf_ok;

function automatic [7:0] hf_byte(input logic [2:0] k, input logic [49:0] f);
    case (k)
        3'd0:    hf_byte = f[7:0];
        3'd1:    hf_byte = f[15:8];
        3'd2:    hf_byte = f[23:16];
        3'd3:    hf_byte = f[31:24];
        3'd4:    hf_byte = f[39:32];
        3'd5:    hf_byte = f[47:40];
        3'd7:    hf_byte = {2'b00, f[49], f[48], 2'b00, f[49], f[48]};
        default: hf_byte = 8'hFF;
    endcase
endfunction

/////////////////////////////  sound status / latch  /////////////////////////////

logic [7:0] snd_latch;
logic [3:0] snd_st;
logic       ym_a_irq_d, ym_b_irq_d;

wire ym_b_irq_n = is_vr ? ym3526_2_o.irq_n : ym3526_1_o.irq_n;
wire latch_w    = m_io_w && m_a[11:8] == 4'h4;
wire st_w       = s_wstb && s_a[15:11] == 5'b11111;

always_ff @(posedge clk) begin
    ym_a_irq_d <= ym3526_0_o.irq_n;
    ym_b_irq_d <= ym_b_irq_n;
    if (reset) begin
        snd_st    <= 4'd0;
        snd_latch <= 8'd0;
    end else begin : snd_upd
        logic [3:0] st;
        st = snd_st;
        if (st_w) st = st & s_do[7:4];
        if (ym_a_irq_d && !ym3526_0_o.irq_n) st[0] = 1'b1;
        if (ym_b_irq_d && !ym_b_irq_n) st[1] = 1'b1;
        if (latch_w) st[3:2] = 2'b11;
        snd_st <= st;
        if (latch_w) snd_latch <= m_do;
    end
end

/////////////////////////////  CPU read data  /////////////////////////////

wire [7:0] in0 = (in_ports[7:0] & ~busy_msk) | (snd_st[2] ? busy_msk : 8'h00);

function automatic [7:0] main_io(input logic [15:0] a, input logic [63:0] ip, input logic [7:0] i0, input logic [49:0] f);
    case (a[11:8])
        4'h0:    main_io = i0;
        4'h1:    main_io = ip[15:8];
        4'h2:    main_io = ip[23:16];
        4'h3:    main_io = ip[31:24];
        4'h5:    main_io = ip[39:32];
        4'h6:    main_io = ip[47:40];
        4'hE:    main_io = hf_byte(a[7:5], f);
        default: main_io = 8'hFF;
    endcase
endfunction

wire [7:0] m_io_q = main_io(m_a, in_ports, in0, hf_flag);
wire [7:0] b_io_q = b_a[11:8] == 4'hE ? hf_byte(b_a[7:5], hf_flag) : 8'hFF;

// sound map: 0000-bfff ROM, c000-cfff RAM, e000 latch, e800 / ec00 FM 1, f000 / f400 FM 2, f800 status
wire [7:0] ym_b_dout = is_vr ? ym3526_2_o.dout : ym3526_1_o.dout;
logic [7:0] s_io_q;
always_comb case (s_a[15:11])
    5'b11100: s_io_q = snd_latch;
    5'b11101: s_io_q = ym3526_0_o.dout;
    5'b11110: s_io_q = ym_b_dout;
    5'b11111: s_io_q = {4'h0, snd_st};
    default:  s_io_q = 8'hFF;
endcase
wire s_rom = s_a[15:14] != 2'b11;
wire s_ram = s_a[15:12] == 4'hC;

logic [2:0] m_sel, b_sel;
logic       s_sel_rom, s_sel_ram;
logic [7:0] m_ioq_r, b_ioq_r, s_ioq_r;
logic [7:0] m_lat, b_lat, s_lat;

function automatic [7:0] cpu_q(input logic [2:0] sel, input logic [7:0] rom, input logic [7:0] q_spr,
                               input logic [7:0] q_bg, input logic [7:0] q_tx, input logic [7:0] io);
    case (sel)
        D_ROM:   cpu_q = rom;
        D_BG:    cpu_q = q_bg;
        D_SPR:   cpu_q = q_spr;
        D_TX:    cpu_q = q_tx;
        default: cpu_q = io;
    endcase
endfunction

always_ff @(posedge clk) begin
    case (ph)
        2'd0: begin
            m_sel   <= m_dec;
            m_ioq_r <= m_io_q;
            s_lat   <= s_sel_rom ? rom0_d : s_sel_ram ? pr_o[6].a_q : s_ioq_r;
        end
        2'd1: begin
            b_sel   <= b_dec;
            b_ioq_r <= b_io_q;
            m_lat   <= cpu_q(m_sel, rom0_d, pr_o[0].a_q, pr_o[1].a_q, pr_o[2].a_q, m_ioq_r);
        end
        2'd2: begin
            s_sel_rom <= s_rom;
            s_sel_ram <= s_ram;
            s_ioq_r   <= s_io_q;
            b_lat     <= cpu_q(b_sel, rom0_d, pr_o[0].a_q, pr_o[1].a_q, pr_o[2].a_q, b_ioq_r);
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
    ym3526_0_i.mem_ack = 1'b0;
    ym3526_0_i.mem_rd  = 8'd0;
    ym3526_0_i.kb_in   = 8'd0;
    ym3526_0_i.io_in   = 4'd0;

    ym3526_1_i       = '0;
    ym3526_1_i.rst   = reset || is_vr;
    ym3526_1_i.ce    = snd_ce;
    ym3526_1_i.cs_n  = !(ym_b_cs && !is_vr);
    ym3526_1_i.we_n  = !s_wr;
    ym3526_1_i.rd_n  = !s_rd;
    ym3526_1_i.a0    = s_a[10];
    ym3526_1_i.din   = s_do;
    ym3526_1_i.ic_n  = 1'b1;
    ym3526_1_i.mem_ack = 1'b0;
    ym3526_1_i.mem_rd  = 8'd0;
    ym3526_1_i.kb_in   = 8'd0;
    ym3526_1_i.io_in   = 4'd0;

    ym3526_2_i       = '0;
    ym3526_2_i.rst   = reset || !is_vr;
    ym3526_2_i.ce    = snd_ce;
    ym3526_2_i.cs_n  = !(ym_b_cs && is_vr);
    ym3526_2_i.we_n  = !s_wr;
    ym3526_2_i.rd_n  = !s_rd;
    ym3526_2_i.a0    = s_a[10];
    ym3526_2_i.din   = s_do;
    ym3526_2_i.ic_n  = 1'b1;
    ym3526_2_i.mem_ack = ym3526_2_o.mem_req && (ym3526_2_o.mem_we || ddr_byte_rdy);
    ym3526_2_i.mem_rd  = ddr_byte_q;
    ym3526_2_i.kb_in   = 8'd0;
    ym3526_2_i.io_in   = 4'd0;

    ay8910_0_i     = '0;
    ay8910_0_i.rst = 1'b1;
    ay8910_1_i     = '0;
    ay8910_1_i.rst = 1'b1;
end

wire signed [15:0] ym_b_snd = is_vr ? ym3526_2_o.snd : ym3526_1_o.snd;
// 2 x (FM1 + FM2), saturated: the level of the reference recording (each chip at gain 2 into one speaker)
wire signed [16:0] mix      = {ym3526_0_o.snd[15], ym3526_0_o.snd} + {ym_b_snd[15], ym_b_snd};
wire        [17:0] mix2     = {mix, 1'b0};
assign audio = (mix2[17:15] == 3'b000 || mix2[17:15] == 3'b111) ? mix2[15:0] : (mix2[17] ? 16'h8000 : 16'h7FFF);

/////////////////////////////  hiscore (main CPU addresses, port A while paused)  /////////////////////////////

wire [2:0] hs_dec = cpu_dec(hs_address);
logic [2:0] hs_sel;
always_ff @(posedge clk) hs_sel <= hs_dec;
assign hs_data_out = hs_sel == D_SPR ? pr_o[0].a_q : hs_sel == D_BG ? pr_o[1].a_q : hs_sel == D_TX ? pr_o[2].a_q : 8'hFF;

/////////////////////////////  video  /////////////////////////////

logic [12:0] spr_a;
logic [10:0] bgv_a, txv_a;
logic  [9:0] bgl_wa, bgl_ra, txl_wa, txl_ra, spl_wa, spl_ra;
logic  [7:0] bgl_wd, txl_wd, spl_wd, sph_wd;
logic        bgl_we, txl_we, spl_we, sph_we, spl_clr;

ikari_video video
(
    .clk(clk), .reset(reset), .cc(cc), .crt_flip(crt_flip), .h_adj(h_adj), .v_adj(v_adj),
    .bg_sx(bg_sx), .bg_sy(bg_sy), .s16_sx(s16_sx), .s16_sy(s16_sy), .s32_sx(s32_sx), .s32_sy(s32_sy),
    .tx_bank(tx_bank), .tx_pal(tx_pal),
    .tx_kb(kb_tx), .pal_kb(kb_pal), .bg_kb(kb_bg), .s16_kb(kb_s16), .s32_kb(kb_s32),
    .spr_a(spr_a), .spr_q(pr_o[0].b_q), .bgv_a(bgv_a), .bgv_q(pr_o[1].b_q), .txv_a(txv_a), .txv_q(pr_o[2].b_q),
    .rom_a(rom1_a), .rom_d(rom1_d),
    .rr_req(rr_req), .rr_addr(rr_addr), .rr_gnt(rr_gnt), .rr_rdy(rr_rdy), .rr_q(rr_q),
    .bgl_wa(bgl_wa), .bgl_wd(bgl_wd), .bgl_we(bgl_we), .bgl_ra(bgl_ra), .bgl_q(pr_o[3].b_q),
    .txl_wa(txl_wa), .txl_wd(txl_wd), .txl_we(txl_we), .txl_ra(txl_ra), .txl_q(pr_o[4].b_q),
    .spl_wa(spl_wa), .spl_wd(spl_wd), .spl_we(spl_we), .sph_wd(sph_wd), .sph_we(sph_we),
    .spl_ra(spl_ra), .spl_clr(spl_clr), .spl_q(pr_o[7].b_q), .sph_q(pr_o[8].b_q),
    .vbl_start(vbl_start),
    .video_r(video_r), .video_g(video_g), .video_b(video_b), .video_hs(video_hs), .video_vs(video_vs),
    .video_hblank(video_hblank), .video_vblank(video_vblank)
);

// Y8950 ADPCM memory (victroad): the ym2 region in DDR3 through the byte port
wire [24:0] ym_mem_a = STORE_DDR + {kb_ym2[14:0], 10'd0} + {4'd0, ym3526_2_o.mem_a};
assign ddr_byte_en   = is_vr && ym3526_2_o.mem_req && !ym3526_2_o.mem_we;
assign ddr_byte_addr = ym_mem_a;

/////////////////////////////  RAM pool  /////////////////////////////

logic [15:0] m_ra, b_ra;
always_comb begin
    m_ra = m_dec == D_SPR ? {3'd0, m_a[12:0]} : {5'd0, m_a[10:0]};
    b_ra = b_dec == D_SPR ? {3'd0, b_a[12:0]} : {5'd0, b_a[10:0]};
end
wire [15:0] hs_ra = hs_dec == D_SPR ? {3'd0, hs_address[12:0]} : {5'd0, hs_address[10:0]};

always_comb begin
    pr_i = '0;

    // CPU RAM blocks, port A: hiscore while paused, else the slot owner (slots 2 / 3: block 0 = hard-flag scanner)
    for (int k = 0; k < 3; k = k + 1) begin : cpu_ram
        logic [2:0] d;
        d = k == 0 ? D_SPR : k == 1 ? D_BG : D_TX;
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
    if (!pause && ph[1]) pr_i[0].a_addr = {3'd0, hf_a};

    // CPU RAM blocks, port B: video reads
    pr_i[0].b_addr = {3'd0, spr_a};
    pr_i[1].b_addr = {5'd0, bgv_a};
    pr_i[2].b_addr = {5'd0, txv_a};

    // line buffers
    pr_i[3].a_addr = {6'd0, bgl_wa};
    pr_i[3].a_d    = bgl_wd;
    pr_i[3].a_we   = bgl_we;
    pr_i[3].b_addr = {6'd0, bgl_ra};
    pr_i[4].a_addr = {6'd0, txl_wa};
    pr_i[4].a_d    = txl_wd;
    pr_i[4].a_we   = txl_we;
    pr_i[4].b_addr = {6'd0, txl_ra};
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

    // sound RAM c000-cfff, port A in slot 2
    pr_i[6].a_addr = {4'd0, s_a[11:0]};
    pr_i[6].a_d    = s_do;
    pr_i[6].a_we   = ph == 2'd2 && s_wact && s_ram && !reset;
end

endmodule
