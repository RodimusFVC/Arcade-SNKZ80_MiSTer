//============================================================================
//  gwar_video.sv - SNK A6003 / A6004 board family (Bermuda Triangle, World Wars, Psycho Soldier, Guerrilla War,
//  Chopper I) video: raster, layer renderers, colour output
//  Copyright (C) 2026 Rodimus
//
//  Based on MAME snk_v.cpp (Ernesto Corvi, Tim Lindquist, Carlos A. Lozano, Bryan McPhail, Jarek Parchanski, Nicola Salmoria, Tomasz Slanina, Phil Stroffolino, Acho A. Tang, Victor Trucco, BSD-3-Clause)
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
//  clk = 48 MHz (3 x the 16 MHz video crystal). cc = 12-clock phase counter; pixel phase pp = cc mod 6, ce_pix at
//  pp 5 (8 MHz). Raster 512 x 264, visible 400 x 224 (totals assumed: no A6003 / A6004 schematic).
//  Layers, back to front: bg (16x16, 4bpp packed, 32 x 32 map by columns, DDR3), sprites in the order sp16 below the
//  split point (palette bank + 8; with split 0 the whole list), sp32, sp16 from the split point (16x16 / 32x32, 4bpp planar, DDR3), tx (8x8, 4bpp
//  packed, 50 x 32 map by columns, ROM store, pen 15 clear). Sprite pen 15 clear, no shadows on these games.
//  Palette (3 x 1K x 4 PROMs): tx 0x000 + bank x 16, sp16 0x100, sp32 0x200, bg 0x300 + colour x 16.
//  Every visible line is rendered one line ahead into line buffers (two halves = line parity): bg, tx, sprites lo
//  ({colour, pen}) / hi ({.., drawn, sp32}). The display reads them in raster order and clears the sprite half shown.
//  flip (= CRT flip ^ the game's flip bit): the renderers write the mirrored line (line 223 - d, x 399 - x).
//  CPU RAM port B (sprite RAM, bg / tx vram) is read only in CPU slots 2 / 3.
//  DDR3 rows (rom_rows clients): 0 bg tile rows (8 bytes = one 16-pixel row), 1 sprite planes 0 then 1, 2 sprite
//  planes 2 then 3 (sp16: 8 bytes = 4 rows, sp32: 8 bytes = 2 rows). Display output one pixel phase after the
//  palette reads, with blanking and syncs delayed to match.
//============================================================================

module gwar_video
(
    input  logic        clk,
    input  logic        reset,
    input  logic  [3:0] cc,
    input  logic        flip,
    input  logic  [3:0] h_adj,
    input  logic  [3:0] v_adj,

    input  logic        psychos,        // bg colour = {tx bank bit 7, attr[6:4]}
    input  logic        s16_big,        // sp16 region 0x40000 (plane stride 0x10000), else 0x20000
    input  logic  [8:0] bg_sx,
    input  logic  [8:0] bg_sy,
    input  logic  [8:0] s16_sx,
    input  logic  [8:0] s16_sy,
    input  logic  [8:0] s32_sx,
    input  logic  [8:0] s32_sy,
    input  logic  [7:0] split,
    input  logic  [7:0] tx_bank,        // [3:0] palette, [5:4] tile bank, [7] psychos bg palette bank

    input  logic  [7:0] tx_kb,
    input  logic  [7:0] pal_kb,
    input  logic [15:0] bg_kb,
    input  logic [15:0] s16_kb,
    input  logic [15:0] s32_kb,

    output logic [12:0] spr_a,
    input  logic  [7:0] spr_q,
    output logic [10:0] bgv_a,
    input  logic  [7:0] bgv_q,
    output logic [10:0] txv_a,
    input  logic  [7:0] txv_q,

    output logic [17:0] rom_a,
    input  logic  [7:0] rom_d,

    output logic  [3:0]       rr_req,
    output logic  [3:0][24:0] rr_addr,
    input  logic  [3:0]       rr_gnt,
    input  logic  [3:0]       rr_rdy,
    input  logic  [63:0]      rr_q,

    output logic  [9:0] bgl_wa,
    output logic  [7:0] bgl_wd,
    output logic        bgl_we,
    output logic  [9:0] txl_wa,
    output logic  [7:0] txl_wd,
    output logic        txl_we,
    output logic  [9:0] spl_wa,
    output logic  [7:0] spl_wd,
    output logic        spl_we,
    output logic  [7:0] sph_wd,
    output logic  [9:0] dsp_ra,
    output logic        spl_clr,
    input  logic  [7:0] bgl_q,
    input  logic  [7:0] txl_q,
    input  logic  [7:0] spl_q,
    input  logic  [7:0] sph_q,

    output logic        vbl_start,

    output logic  [7:0] video_r,
    output logic  [7:0] video_g,
    output logic  [7:0] video_b,
    output logic        video_hs,
    output logic        video_vs,
    output logic        video_hblank,
    output logic        video_vblank
);

localparam logic [8:0]  H_TOT = 9'd511;     // last column
localparam logic [8:0]  V_TOT = 9'd263;     // last line
localparam logic [8:0]  H_VIS = 9'd400;
localparam logic [8:0]  V_VIS = 9'd224;
localparam logic [24:0] STORE = 25'h2E000;

wire [1:0] ph = cc[1:0];
wire [3:0] cc6 = cc - 4'd6;
wire [2:0] pp = cc >= 4'd6 ? cc6[2:0] : cc[2:0];
wire       ce = pp == 3'd5;

/////////////////////////////  raster  /////////////////////////////

logic [8:0] hc, vc;
logic       line_go;

always_ff @(posedge clk) begin
    line_go   <= 1'b0;
    vbl_start <= 1'b0;
    if (reset) begin
        hc <= 9'd0;
        vc <= 9'd0;
    end else if (ce) begin
        if (hc == H_TOT) begin
            hc      <= 9'd0;
            vc      <= (vc == V_TOT) ? 9'd0 : vc + 9'd1;
            line_go <= 1'b1;
            if (vc == V_VIS - 9'd1) vbl_start <= 1'b1;
        end else
            hc <= hc + 9'd1;
    end
end

// line being prepared: the next visible line (the last line prepares line 0)
wire       tgt_ok = (vc == V_TOT) || (vc < V_VIS - 9'd1);
wire [8:0] tgt    = (vc == V_TOT) ? 9'd0 : vc + 9'd1;
wire [7:0] tgt_my = flip ? 8'd223 - tgt[7:0] : tgt[7:0];
wire       go     = line_go && tgt_ok && !reset;

logic       r_half, r_flip;
logic [7:0] r_my, r_txb;
logic [6:0] r_split;
always_ff @(posedge clk) if (line_go) begin
    r_half  <= tgt[0];
    r_flip  <= flip;
    r_my    <= tgt_my;
    r_txb   <= tx_bank;
    r_split <= split > 8'd64 ? 7'd64 : split[6:0];
end

function automatic [8:0] mirror_x(input logic f, input logic [8:0] x);
    mirror_x = f ? 9'd399 - x : x;
endfunction

/////////////////////////////  DDR3 row clients  /////////////////////////////

logic       b_req;
logic [1:0] s_req;
logic [3:0] rq_wait;
logic [3:0] take;
logic [3:0] outst [4];
logic [3:0] skip  [4];

wire  [3:0] rq_pulse = {1'b0, s_req, b_req};
assign rr_req = rq_pulse;

always_ff @(posedge clk) begin
    for (int i = 0; i < 4; i = i + 1) begin
        if (reset) begin
            outst[i]   <= 4'd0;
            skip[i]    <= 4'd0;
            rq_wait[i] <= 1'b0;
        end else begin
            outst[i] <= outst[i] + {3'd0, rq_pulse[i]} - {3'd0, rr_rdy[i]};
            if (line_go)
                skip[i] <= outst[i] + {3'd0, rq_pulse[i]} - {3'd0, rr_rdy[i]};
            else if (rr_rdy[i] && skip[i] != 4'd0)
                skip[i] <= skip[i] - 4'd1;
            if (rq_pulse[i]) rq_wait[i] <= 1'b1;
            else if (rr_gnt[i]) rq_wait[i] <= 1'b0;
        end
    end
end

always_comb
    for (int i = 0; i < 4; i = i + 1) take[i] = rr_rdy[i] && skip[i] == 4'd0 && !line_go;

/////////////////////////////  bg renderer (16x16 tiles, 4bpp packed, DDR3)  /////////////////////////////

localparam logic [1:0] B_IDLE = 2'd0, B_VR = 2'd1, B_REQ = 2'd2;

logic  [1:0] b_st;
logic  [4:0] b_k;
logic        b_arm;
logic  [7:0] b_code;
logic  [8:0] b_sxo;
logic  [8:0] b_sy;
logic  [2:0] b_wp, b_ap, b_dp;
logic  [4:0] be_k   [4];
logic  [3:0] be_col [4];
logic [63:0] be_row [4];
logic  [3:0] b_px;
logic [24:0] b_addr, b_next;

wire  [4:0] b_tc = b_sxo[8:4] + b_k;
assign bgv_a = {b_tc, b_sy[8:4], ph == 2'd3};

wire  [2:0] b_cnt  = b_wp - b_dp;
wire [24:0] b_base = STORE + {bg_kb[14:0], 10'd0};
wire [10:0] b_tile = {bgv_q[2:0], b_code};
wire  [3:0] b_col  = psychos ? {r_txb[7], bgv_q[6:4]} : bgv_q[7:4];

always_ff @(posedge clk) begin
    b_req <= 1'b0;
    if (reset || line_go) begin
        b_st  <= B_IDLE;
        b_arm <= 1'b0;
        b_wp  <= 3'd0;
    end
    if (reset) b_addr <= 25'd0;
    if (go) begin
        b_st  <= B_VR;
        b_k   <= 5'd0;
        b_sxo <= bg_sx - 9'd16;
        b_sy  <= {1'b0, tgt_my} + bg_sy;
    end else if (!reset && !line_go) begin
        case (b_st)
            B_VR: begin
                if (ph == 2'd2) b_arm <= 1'b1;
                if (b_arm && ph == 2'd3) b_code <= bgv_q;
                if (b_arm && ph == 2'd0) begin
                    b_arm <= 1'b0;
                    be_k[b_wp[1:0]]   <= b_k;
                    be_col[b_wp[1:0]] <= b_col;
                    b_next <= b_base + {7'd0, b_tile, b_sy[3:0], 3'd0};
                    b_st   <= B_REQ;
                end
            end
            B_REQ:
                if (!rq_wait[0] && !b_req && b_cnt < 3'd3) begin
                    b_req  <= 1'b1;
                    b_addr <= b_next;
                    b_wp <= b_wp + 3'd1;
                    b_k  <= b_k + 5'd1;
                    b_st <= (b_k == 5'd25) ? B_IDLE : B_VR;
                end
            default: ;
        endcase
    end
end

assign rr_addr[0] = b_addr;

logic [9:0] b_x;
always_comb b_x = {be_k[b_dp[1:0]], 4'd0} + {6'd0, b_px} - {6'd0, b_sxo[3:0]};

wire [63:0] b_row = be_row[b_dp[1:0]];
logic [3:0] b_pen;
always_comb begin
    b_pen = 4'd0;
    for (int i = 0; i < 16; i = i + 1)
        if (b_px == i[3:0]) b_pen = b_row[i * 4 +: 4];
end

always_ff @(posedge clk) begin
    bgl_we <= 1'b0;
    if (reset || line_go) begin
        b_ap <= 3'd0;
        b_dp <= 3'd0;
        b_px <= 4'd0;
    end else begin
        if (take[0]) begin
            be_row[b_ap[1:0]] <= rr_q;
            b_ap <= b_ap + 3'd1;
        end
        if (b_dp != b_ap) begin
            if (b_x < {1'b0, H_VIS}) begin
                bgl_we <= 1'b1;
                bgl_wa <= {r_half, mirror_x(r_flip, b_x[8:0])};
                bgl_wd <= {be_col[b_dp[1:0]], b_pen};
            end
            b_px <= b_px + 4'd1;
            if (b_px == 4'd15) b_dp <= b_dp + 3'd1;
        end
    end
end

/////////////////////////////  tx renderer (8x8 tiles, 4bpp packed, ROM store)  /////////////////////////////

localparam logic [1:0] T_IDLE = 2'd0, T_VR = 2'd1, T_ROM = 2'd2, T_DRAW = 2'd3;

logic  [1:0] t_st;
logic  [5:0] t_col;
logic        t_arm;
logic  [7:0] t_code;
logic  [2:0] t_rb;
logic        t_cap;
logic  [1:0] t_capb;
logic  [7:0] t_b0, t_b1, t_b2, t_b3;
logic  [2:0] t_px;

assign txv_a = {t_col, r_my[7:3]};

wire        rom_t_ok = !(pp == 3'd2 || pp == 3'd3 || pp == 3'd4);
wire [17:0] t_rom_a  = {tx_kb, 10'd0} + {3'd0, r_txb[5:4], t_code, r_my[2:0], t_rb[1:0]};

logic [7:0] t_byte;
always_comb case (t_px[2:1])
    2'd0: t_byte = t_b0;
    2'd1: t_byte = t_b1;
    2'd2: t_byte = t_b2;
    default: t_byte = t_b3;
endcase
wire [3:0] t_pen = t_px[0] ? t_byte[7:4] : t_byte[3:0];
wire [8:0] t_x   = {t_col, t_px};

always_ff @(posedge clk) begin
    txl_we <= 1'b0;
    t_cap  <= 1'b0;
    if (t_cap) case (t_capb)
        2'd0: t_b0 <= rom_d;
        2'd1: t_b1 <= rom_d;
        2'd2: t_b2 <= rom_d;
        default: t_b3 <= rom_d;
    endcase
    if (reset || line_go) begin
        t_st  <= T_IDLE;
        t_arm <= 1'b0;
    end
    if (go) begin
        t_st  <= T_VR;
        t_col <= 6'd0;
    end else if (!reset && !line_go) begin
        case (t_st)
            T_VR: begin
                if (ph == 2'd2) t_arm <= 1'b1;
                if (t_arm && ph == 2'd3) begin
                    t_arm  <= 1'b0;
                    t_code <= txv_q;
                    t_rb   <= 3'd0;
                    t_st   <= T_ROM;
                end
            end
            T_ROM:
                if (t_rb == 3'd4) begin
                    if (!t_cap) begin
                        t_px <= 3'd0;
                        t_st <= T_DRAW;
                    end
                end else if (rom_t_ok) begin
                    t_cap  <= 1'b1;
                    t_capb <= t_rb[1:0];
                    t_rb   <= t_rb + 3'd1;
                end
            T_DRAW: begin
                txl_we <= 1'b1;
                txl_wa <= {r_half, mirror_x(r_flip, t_x)};
                txl_wd <= {r_txb[3:0], t_pen};
                t_px   <= t_px + 3'd1;
                if (t_px == 3'd7) begin
                    t_col <= t_col + 6'd1;
                    t_st  <= (t_col == 6'd49) ? T_IDLE : T_VR;
                end
            end
            default: ;
        endcase
    end
end

/////////////////////////////  sprite renderer (16x16 / 32x32, 4bpp planar, DDR3)  /////////////////////////////
// Entry order: sp16 0 .. split-1 (colour bank 8), sp32 0-31, sp16 split .. 63. Per hit: client 1 planes 0 then 1,
// client 2 planes 2 then 3; each client answers in order, so arrival n of a client = sprite n / 2, plane n & 1.

localparam logic [2:0] S_IDLE = 3'd0, S_Y = 3'd1, S_HIT = 3'd2, S_T = 3'd3, S_ISS = 3'd4, S_ISS2 = 3'd5,
                       S_NEXT = 3'd6;

logic  [2:0] s_st;
logic  [1:0] s_grp;             // 0 sp16 below the split, 1 sp32, 2 sp16 from the split
logic  [6:0] s_i;
logic        s_arm;
logic  [7:0] s_y, s_at, s_tl;
logic  [4:0] s_row;
logic  [2:0] s_wp, s_dp;
logic  [3:0] s_n1, s_n2;
logic  [8:0] sd_sx  [4];
logic  [3:0] sd_col [4];
logic        sd_big [4];
logic        sd_odd [4];
logic  [1:0] sd_off [4];
logic [31:0] sp_p0  [4];
logic [31:0] sp_p1  [4];
logic [31:0] sp_p2  [4];
logic [31:0] sp_p3  [4];
logic [24:0] s_pa1, s_pa2;
logic [24:0] s_na0, s_na1, s_na2, s_na3;
logic  [4:0] s_px;

wire        s_big  = s_grp == 2'd1;
wire [12:0] s_ent  = s_big ? {6'd0, s_i[4:0], 2'b00} : {5'd8, s_i[5:0], 2'b00};   // sp32 e000, sp16 e800
assign spr_a = s_ent | (s_st == S_T ? (ph == 2'd3 ? 13'd2 : 13'd1) : (ph == 2'd3 ? 13'd3 : 13'd0));

wire  [8:0] s_size = s_big ? 9'd32 : 9'd16;
wire  [8:0] s_sy   = {s_at[4], s_y} + 9'd1 - s_size - (s_big ? s32_sy : s16_sy);
wire  [8:0] s_r    = {1'b0, r_my} - s_sy;
wire        s_hit  = s_big ? s_r[8:5] == 4'd0 : s_r[8:4] == 5'd0;
wire  [8:0] s_sx   = {s_at[7], spr_q} - 9'd9 - (s_big ? s32_sx : s16_sx);
wire  [2:0] s_cnt  = s_wp - s_dp;

// row address of plane 0 and the plane stride
// tile number wraps at the region size (0x20000 = 1024 tiles, 0x40000 = 2048), as the reference's decode does
wire [24:0] s16_b  = STORE + {s16_kb[14:0], 10'd0} + {9'd0, s16_big & s_at[6], s_at[5], s_at[3], s_tl, s_row[3:2], 3'd0};
wire [24:0] s32_b  = STORE + {s32_kb[14:0], 10'd0} + {8'd0, s_at[6:5], s_tl, s_row[4:1], 3'd0};
wire [24:0] s_b    = s_big ? s32_b : s16_b;
wire [24:0] s_strd = s_big ? 25'h20000 : s16_big ? 25'h10000 : 25'h08000;

always_ff @(posedge clk) begin
    s_req <= 2'b00;
    if (reset || line_go) begin
        s_st  <= S_IDLE;
        s_arm <= 1'b0;
        s_wp  <= 3'd0;
    end
    if (reset) begin
        s_pa1 <= 25'd0;
        s_pa2 <= 25'd0;
    end
    if (go) begin
        s_st  <= S_Y;
        s_i   <= 7'd0;
        s_grp <= split == 8'd0 ? 2'd1 : 2'd0;
    end else if (!reset && !line_go) begin
        case (s_st)
            S_Y: begin
                if (ph == 2'd2) s_arm <= 1'b1;
                if (s_arm && ph == 2'd3) s_y <= spr_q;
                if (s_arm && ph == 2'd0) begin
                    s_arm <= 1'b0;
                    s_at  <= spr_q;
                    s_st  <= S_HIT;
                end
            end
            S_HIT: begin
                s_row <= s_r[4:0];
                s_st  <= s_hit ? S_T : S_NEXT;
            end
            S_T: begin
                if (ph == 2'd2) s_arm <= 1'b1;
                if (s_arm && ph == 2'd3) s_tl <= spr_q;
                if (s_arm && ph == 2'd0) begin
                    s_arm <= 1'b0;
                    sd_sx[s_wp[1:0]]  <= s_sx;
                    sd_col[s_wp[1:0]] <= s_big ? s_at[3:0] : {s_grp == 2'd0 || r_split == 7'd0, s_at[2:0]};   // bank 8: a list from entry 0
                    sd_big[s_wp[1:0]] <= s_big;
                    sd_odd[s_wp[1:0]] <= s_row[0];
                    sd_off[s_wp[1:0]] <= s_row[1:0];
                    s_na0 <= s_b;
                    s_na1 <= s_b + s_strd;
                    s_na2 <= s_b + {s_strd[23:0], 1'b0};
                    s_na3 <= s_b + {s_strd[23:0], 1'b0} + s_strd;
                    s_st  <= S_ISS;
                end
            end
            S_ISS:
                if (rq_wait[2:1] == 2'b00 && s_req == 2'b00 && s_cnt < 3'd3) begin
                    s_req <= 2'b11;
                    s_pa1 <= s_na0;
                    s_pa2 <= s_na2;
                    s_st  <= S_ISS2;
                end
            S_ISS2:
                if (rq_wait[2:1] == 2'b00 && s_req == 2'b00) begin
                    s_req <= 2'b11;
                    s_pa1 <= s_na1;
                    s_pa2 <= s_na3;
                    s_wp  <= s_wp + 3'd1;
                    s_st  <= S_NEXT;
                end
            S_NEXT: begin
                s_st <= S_Y;
                case (s_grp)
                    2'd0: if (s_i + 7'd1 >= r_split) begin s_grp <= 2'd1; s_i <= 7'd0; end
                          else s_i <= s_i + 7'd1;
                    2'd1: if (s_i == 7'd31) begin
                              s_grp <= 2'd2;
                              s_i   <= r_split;
                              if (r_split >= 7'd64) s_st <= S_IDLE;
                          end else s_i <= s_i + 7'd1;
                    default: if (s_i == 7'd63) s_st <= S_IDLE;
                             else s_i <= s_i + 7'd1;
                endcase
            end
            default: ;
        endcase
    end
end

assign rr_addr[1] = s_pa1;
assign rr_addr[2] = s_pa2;
assign rr_addr[3] = 25'd0;

// one plane row as a 32-bit word with pixel p at bit 31 - p (sp16: in the top half)
function automatic [31:0] pick(input logic [63:0] row, input logic big, input logic odd, input logic [1:0] off);
    if (big)
        pick = odd ? row[63:32] : row[31:0];
    else case (off)
        2'd0:    pick = {row[15:0], 16'd0};
        2'd1:    pick = {row[31:16], 16'd0};
        2'd2:    pick = {row[47:32], 16'd0};
        default: pick = {row[63:48], 16'd0};
    endcase
endfunction

wire  [1:0] s_sl1 = s_n1[2:1];
wire  [1:0] s_sl2 = s_n2[2:1];
wire [31:0] s_w1  = pick(rr_q, sd_big[s_sl1], sd_odd[s_sl1], sd_off[s_sl1]);
wire [31:0] s_w2  = pick(rr_q, sd_big[s_sl2], sd_odd[s_sl2], sd_off[s_sl2]);

wire        s_ready = s_dp != s_wp && s_n1[3:1] != s_dp && s_n2[3:1] != s_dp;
wire  [1:0] s_ds    = s_dp[1:0];
wire  [4:0] s_bit   = 5'd31 - s_px;
wire  [3:0] s_pen   = {sp_p3[s_ds][s_bit], sp_p2[s_ds][s_bit], sp_p1[s_ds][s_bit], sp_p0[s_ds][s_bit]};
wire  [8:0] s_x     = sd_sx[s_ds] + {4'd0, s_px};
wire        s_last  = sd_big[s_ds] ? s_px == 5'd31 : s_px == 5'd15;

always_ff @(posedge clk) begin
    spl_we <= 1'b0;
    if (reset || line_go) begin
        s_n1 <= 4'd0;
        s_n2 <= 4'd0;
        s_dp <= 3'd0;
        s_px <= 5'd0;
    end else begin
        if (take[1]) begin
            if (s_n1[0]) sp_p1[s_sl1] <= s_w1; else sp_p0[s_sl1] <= s_w1;
            s_n1 <= s_n1 + 4'd1;
        end
        if (take[2]) begin
            if (s_n2[0]) sp_p3[s_sl2] <= s_w2; else sp_p2[s_sl2] <= s_w2;
            s_n2 <= s_n2 + 4'd1;
        end
        if (s_ready) begin
            spl_wa <= {r_half, mirror_x(r_flip, s_x)};
            spl_wd <= {sd_col[s_ds], s_pen};
            sph_wd <= {6'd0, 1'b1, sd_big[s_ds]};
            spl_we <= s_x < H_VIS && s_pen != 4'hF;
            s_px   <= s_last ? 5'd0 : s_px + 5'd1;
            if (s_last) s_dp <= s_dp + 3'd1;
        end
    end
end

/////////////////////////////  display  /////////////////////////////

wire vis = hc < H_VIS && vc < V_VIS;
assign dsp_ra  = {vc[0], hc};
assign spl_clr = vis && pp == 3'd3;

logic [9:0] d_idx;
logic [3:0] d_p0, d_p1, d_p2;

always_ff @(posedge clk) begin
    if (pp == 3'd1) begin
        if (txl_q[3:0] != 4'hF)
            d_idx <= {2'b00, txl_q};
        else if (sph_q[1])
            d_idx <= {sph_q[0] ? 2'b10 : 2'b01, spl_q};
        else
            d_idx <= {2'b11, bgl_q};
    end
    if (pp == 3'd3) d_p0 <= rom_d[3:0];
    if (pp == 3'd4) d_p1 <= rom_d[3:0];
    if (pp == 3'd5) d_p2 <= rom_d[3:0];
end

wire [17:0] pal_base = {pal_kb, 10'd0};
always_comb begin
    case (pp)
        3'd2:    rom_a = pal_base + {6'd0, 2'd0, d_idx};
        3'd3:    rom_a = pal_base + {6'd0, 2'd1, d_idx};
        3'd4:    rom_a = pal_base + {6'd0, 2'd2, d_idx};
        default: rom_a = t_rom_a;
    endcase
end

// colour DAC: the 1k / 2.2k / 4.7k / 10k ladder of the SNK boards of this period (A5004); A6003 / A6004 not traced
function automatic [7:0] dac(input logic [3:0] v);
    case (v)
        4'd0:  dac = 8'd0;    4'd1:  dac = 8'd14;   4'd2:  dac = 8'd31;   4'd3:  dac = 8'd45;
        4'd4:  dac = 8'd66;   4'd5:  dac = 8'd80;   4'd6:  dac = 8'd96;   4'd7:  dac = 8'd111;
        4'd8:  dac = 8'd144;  4'd9:  dac = 8'd159;  4'd10: dac = 8'd175;  4'd11: dac = 8'd189;
        4'd12: dac = 8'd210;  4'd13: dac = 8'd224;  4'd14: dac = 8'd241;  default: dac = 8'd255;
    endcase
endfunction

wire [8:0] hs_at = 9'd424 + {{5{h_adj[3]}}, h_adj};
wire [8:0] vs_at = 9'd240 + {{5{v_adj[3]}}, v_adj};

// the pixel of this hc leaves at the next pixel's phase 0 (after its blue PROM read): timing delayed to match
logic vis_d, hb_d, vb_d, hs_d, vs_d;
always_ff @(posedge clk) begin
    if (ce) begin
        vis_d <= vis;
        hb_d  <= hc >= H_VIS;
        vb_d  <= vc >= V_VIS;
        hs_d  <= hc >= hs_at && hc < hs_at + 9'd40;
        vs_d  <= vc >= vs_at && vc < vs_at + 9'd3;
    end
    if (pp == 3'd0) begin
        video_hblank <= hb_d;
        video_vblank <= vb_d;
        video_hs     <= hs_d;
        video_vs     <= vs_d;
        video_r      <= vis_d ? dac(d_p0) : 8'd0;
        video_g      <= vis_d ? dac(d_p1) : 8'd0;
        video_b      <= vis_d ? dac(d_p2) : 8'd0;
    end
end

endmodule
