//============================================================================
//  tnk3_video.sv - SNK A5001 family (T.N.K. III, ASO, Athena, Fighting Golf, Country Club; Jumping Cross,
//  Gladiator 1984, HAL21) video: raster, layer renderers, colour output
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
//  Pixel clock 6.7 MHz = clk / 8 (clk 53.6 MHz; cc[2:0] == 7 is ce_pix). Raster 424 x 264, visible 288 x 216: the
//  A5004 raster (same 13.4 MHz family; no A5001 schematic) with the reference driver's visible window (288 wide,
//  lines 8-223 of its 224-line frame).
//  Layers, back to front: bg (8x8 tiles, 4bpp packed, 64 x 64 map scanned by columns; Gladiator 64 x 32),
//  16x16 sprites (3bpp planar, entry 0 drawn first; pen 7 clear, pen 6 shadow = palette | 0x200 under it), tx (36 x 28,
//  side columns 0-1 / 34-35 from vram 0x400+, opaque; pen 15 clear elsewhere).
//  bg modes: 0 = one code byte per tile, bank (x 256) and palette (^ 8) from board registers (jcross, sgladiat, hal21,
//  aso); 1 = code + attribute byte per tile: code | attr[5:4] << 8, palette attr[3:0] ^ 8 (tnk3, athena, fitegolf,
//  countryc).
//  Sprite tile modes: 0 = 256 tiles, attr bit 5 = y flip; 1 = 512 tiles (attr bit 6 = tile bit 8), bit 5 = y flip;
//  2 = 1024 tiles (attr bit 6 = tile bit 8, bit 5 = tile bit 9, no flip).
//  Every visible line is rendered one line ahead into line buffers (RAM pool, two halves = line parity):
//    block 3 bg (DDR3 tile rows), block 9 tx (ROM store tiles), blocks 7 / 8 sprites lo / hi (DDR3 sprite rows).
//  The renderers write port A; the display reads port B in raster order and clears the sprite half it has shown.
//  flip (= CRT flip ^ the game's flip register): the renderers write the mirrored line (line 215 - d, x 287 - x).
//  Pool port B of the CPU RAM blocks (0 sprite RAM, 1 bg vram, 2 tx vram) is read only in CPU slots 2 / 3
//  (cc[1:0]); the CPUs write port A only in slots 0 / 1, so the two ports never touch one address in one clock.
//  Palette: 3 x 1K x 4 colour PROMs in the ROM store, read on rom port B in pixel phases 3 / 4 / 5; the 12 PROM bits
//  are scrambled onto R / G / B as the reference driver's tnk3 palette; colour DAC = the A5004 ladder.
//
//  DDR3 rows (rom_rows clients): 0 bg tile rows (8 bytes = 2 tile rows of 8 pixels), 1 / 2 / 3 sprite planes 0 / 1 / 2
//  (8 bytes = 4 tile rows of 16 pixels). A line start with rows still in flight drops those rows on arrival.
//============================================================================

module tnk3_video
(
    input  logic        clk,
    input  logic        reset,
    input  logic  [3:0] cc,
    input  logic        flip,
    input  logic  [3:0] h_adj,
    input  logic  [3:0] v_adj,

    input  logic        bg_mode,        // 1 = code + attribute bytes
    input  logic        bg_rows32,      // 64 x 32 map (8-bit y)
    input  logic  [8:0] bg_dx,
    input  logic  [9:0] bg_tmask,
    input  logic  [1:0] bg_bank,
    input  logic  [3:0] bg_pal,
    input  logic        sp_n50,         // 50 sprites (else 25)
    input  logic        sp_y8,          // 8-bit sprite y wrap
    input  logic  [1:0] sp_mode,
    input  logic  [1:0] sp_stride,      // plane stride 0 0x2000, 1 0x4000, 2 0x8000
    input  logic        sp_xadj,        // fitegolf2: sprites one pixel right
    input  logic        tx_bank,

    input  logic  [8:0] bg_sx,
    input  logic  [8:0] bg_sy,
    input  logic  [8:0] sp_sx,
    input  logic  [8:0] sp_sy,

    input  logic  [7:0] tx_kb,
    input  logic  [7:0] pal_kb,
    input  logic [15:0] bg_kb,
    input  logic [15:0] sp_kb,

    output logic [10:0] spr_a,
    input  logic  [7:0] spr_q,
    output logic [12:0] bgv_a,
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
    output logic  [9:0] bgl_ra,
    input  logic  [7:0] bgl_q,

    output logic  [9:0] txl_wa,
    output logic  [7:0] txl_wd,
    output logic        txl_we,
    output logic  [9:0] txl_ra,
    input  logic  [7:0] txl_q,

    output logic  [9:0] spl_wa,
    output logic  [7:0] spl_wd,
    output logic        spl_we,
    output logic  [7:0] sph_wd,
    output logic        sph_we,
    output logic  [9:0] spl_ra,
    output logic        spl_clr,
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

localparam logic [8:0]  H_TOT = 9'd424;
localparam logic [8:0]  V_TOT = 9'd264;
localparam logic [8:0]  H_VIS = 9'd288;
localparam logic [8:0]  V_VIS = 9'd216;
localparam logic [24:0] STORE = 25'h2E000;

wire [1:0] ph = cc[1:0];
wire [2:0] pp = cc[2:0];
wire       ce = pp == 3'd7;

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
        if (hc == H_TOT - 9'd1) begin
            hc      <= 9'd0;
            vc      <= (vc == V_TOT - 9'd1) ? 9'd0 : vc + 9'd1;
            line_go <= 1'b1;
            if (vc == V_VIS - 9'd1) vbl_start <= 1'b1;
        end else
            hc <= hc + 9'd1;
    end
end

// line being prepared: the next visible line (line V_TOT - 1 prepares line 0)
wire       tgt_ok = (vc == V_TOT - 9'd1) || (vc < V_VIS - 9'd1);
wire [8:0] tgt    = (vc == V_TOT - 9'd1) ? 9'd0 : vc + 9'd1;
wire [7:0] tgt_my = flip ? 8'd223 - tgt[7:0] : 8'd8 + tgt[7:0];
wire       go     = line_go && tgt_ok && !reset;

logic       r_half, r_flip;
logic [7:0] r_my;
always_ff @(posedge clk) if (line_go) begin
    r_half <= tgt[0];
    r_flip <= flip;
    r_my   <= tgt_my;
end

function automatic [8:0] mirror_x(input logic f, input logic [8:0] x);
    mirror_x = f ? 9'd287 - x : x;
endfunction

/////////////////////////////  DDR3 row clients  /////////////////////////////

logic       b_req;
logic [2:0] s_req;
logic [3:0] rq_wait;
logic [3:0] take;
logic [2:0] outst [4];
logic [2:0] skip  [4];

wire  [3:0] rq_pulse = {s_req, b_req};
assign rr_req = rq_pulse;

always_ff @(posedge clk) begin
    for (int i = 0; i < 4; i = i + 1) begin
        if (reset) begin
            outst[i]   <= 3'd0;
            skip[i]    <= 3'd0;
            rq_wait[i] <= 1'b0;
        end else begin
            outst[i] <= outst[i] + {2'd0, rq_pulse[i]} - {2'd0, rr_rdy[i]};
            if (line_go)
                skip[i] <= outst[i] + {2'd0, rq_pulse[i]} - {2'd0, rr_rdy[i]};
            else if (rr_rdy[i] && skip[i] != 3'd0)
                skip[i] <= skip[i] - 3'd1;
            if (rq_pulse[i]) rq_wait[i] <= 1'b1;
            else if (rr_gnt[i]) rq_wait[i] <= 1'b0;
        end
    end
end

always_comb
    for (int i = 0; i < 4; i = i + 1) take[i] = rr_rdy[i] && skip[i] == 3'd0 && !line_go;

/////////////////////////////  bg renderer (8x8 tiles, 4bpp packed, DDR3)  /////////////////////////////

localparam logic [1:0] B_IDLE = 2'd0, B_VR = 2'd1, B_REQ = 2'd2;

logic  [1:0] b_st;
logic  [5:0] b_k;
logic        b_arm;
logic  [7:0] b_code;
logic  [8:0] b_sxo;
logic  [8:0] b_sy;
logic  [2:0] b_wp, b_ap, b_dp;
logic  [5:0] be_k   [4];
logic  [3:0] be_col [4];
logic [31:0] be_row [4];
logic  [2:0] b_px;
logic [24:0] b_addr, b_next;

wire  [5:0] b_tc = b_sxo[8:3] + b_k;
always_comb begin
    if (bg_mode)        bgv_a = {b_tc, b_sy[8:3], ph == 2'd3};
    else if (bg_rows32) bgv_a = {2'b00, b_tc, b_sy[7:3]};
    else                bgv_a = {1'b0, b_tc, b_sy[8:3]};
end

wire  [2:0] b_cnt  = b_wp - b_dp;
wire [24:0] b_base = STORE + {bg_kb[14:0], 10'd0};

// tile code / palette of the entry being read (b_code = byte 0; bgv_q in slot 0 = attribute byte in mode 1)
wire  [9:0] b_c0   = {2'b00, b_code} + {bg_bank, 8'h00};
wire  [9:0] b_c1   = {bgv_q[5:4], b_code};
wire  [9:0] b_tile = (bg_mode ? b_c1 : b_c0) & bg_tmask;
wire  [3:0] b_col  = bg_mode ? (bgv_q[3:0] ^ 4'h8) : bg_pal;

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
        b_k   <= 6'd0;
        b_sxo <= bg_sx - bg_dx;
        b_sy  <= {1'b0, tgt_my} + bg_sy - 9'd8;
    end else if (!reset && !line_go) begin
        case (b_st)
            B_VR: begin
                if (ph == 2'd2) b_arm <= 1'b1;
                if (b_arm && ph == 2'd3) b_code <= bgv_q;
                if (b_arm && ph == 2'd0) begin
                    b_arm <= 1'b0;
                    be_k[b_wp[1:0]]   <= b_k;
                    be_col[b_wp[1:0]] <= b_col;
                    b_next <= b_base + {10'd0, b_tile, b_sy[2:1], 3'd0};
                    b_st   <= B_REQ;
                end
            end
            B_REQ:
                if (!rq_wait[0] && !b_req && b_cnt < 3'd3) begin
                    b_req  <= 1'b1;
                    b_addr <= b_next;
                    b_wp <= b_wp + 3'd1;
                    b_k  <= b_k + 6'd1;
                    b_st <= (b_k == 6'd36) ? B_IDLE : B_VR;
                end
            default: ;
        endcase
    end
end

assign rr_addr[0] = b_addr;

// arrivals and drawing: 8 pixels per row, one per clock
logic [9:0] b_x;
always_comb b_x = {1'b0, be_k[b_dp[1:0]], 3'd0} + {7'd0, b_px} - {7'd0, b_sxo[2:0]};

wire [31:0] b_row = be_row[b_dp[1:0]];
logic [3:0] b_pen;
always_comb begin
    b_pen = 4'd0;
    for (int i = 0; i < 8; i = i + 1)
        if (b_px == i[2:0]) b_pen = b_row[i * 4 +: 4];
end

always_ff @(posedge clk) begin
    bgl_we <= 1'b0;
    if (reset || line_go) begin
        b_ap <= 3'd0;
        b_dp <= 3'd0;
        b_px <= 3'd0;
    end else begin
        if (take[0]) begin
            be_row[b_ap[1:0]] <= b_sy[0] ? rr_q[63:32] : rr_q[31:0];
            b_ap <= b_ap + 3'd1;
        end
        if (b_dp != b_ap) begin
            if (b_x < {1'b0, H_VIS}) begin
                bgl_we <= 1'b1;
                bgl_wa <= {r_half, mirror_x(r_flip, b_x[8:0])};
                bgl_wd <= {be_col[b_dp[1:0]], b_pen};
            end
            b_px <= b_px + 3'd1;
            if (b_px == 3'd7) b_dp <= b_dp + 3'd1;
        end
    end
end

/////////////////////////////  tx renderer (8x8 tiles, 4bpp packed, ROM store)  /////////////////////////////

localparam logic [2:0] T_IDLE = 3'd0, T_VR = 3'd1, T_ROM = 3'd2, T_DRAW = 3'd3;

logic  [2:0] t_st;
logic  [5:0] t_col;
logic        t_arm;
logic  [7:0] t_code;
logic  [2:0] t_rb;
logic        t_cap;
logic  [1:0] t_capb;
logic  [7:0] t_b0, t_b1, t_b2, t_b3;
logic  [2:0] t_px;

wire [7:0] t_ty   = r_my - 8'd8;
wire [5:0] t_cc   = t_col - 6'd2;
wire       t_side = t_col < 6'd2 || t_col >= 6'd34;
assign txv_a = {t_side, t_cc[4:0], t_ty[7:3]};

wire        rom_tx_ok = !(pp == 3'd3 || pp == 3'd4 || pp == 3'd5);
wire [17:0] t_rom_a   = {tx_kb, 10'd0} + {4'd0, tx_bank, t_code, t_ty[2:0], t_rb[1:0]};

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
                end else if (rom_tx_ok) begin
                    t_cap  <= 1'b1;
                    t_capb <= t_rb[1:0];
                    t_rb   <= t_rb + 3'd1;
                end
            T_DRAW: begin
                txl_we <= 1'b1;
                txl_wa <= {r_half, mirror_x(r_flip, t_x)};
                txl_wd <= {t_side || t_pen != 4'hF, t_code[7:5], t_pen};
                t_px   <= t_px + 3'd1;
                if (t_px == 3'd7) begin
                    t_col <= t_col + 6'd1;
                    t_st  <= (t_col == 6'd35) ? T_IDLE : T_VR;
                end
            end
            default: ;
        endcase
    end
end

/////////////////////////////  sprite renderer (16x16, 3bpp planar, DDR3)  /////////////////////////////
// Lo byte = {0, colour, ~pen}: 0 = empty; hi byte bit 0 = shadow (palette half 0x200-0x3FF under it).

localparam logic [2:0] S_IDLE = 3'd0, S_Y = 3'd1, S_HIT = 3'd2, S_T = 3'd3, S_ISS = 3'd4, S_NEXT = 3'd5;

logic  [2:0] s_st;
logic  [5:0] s_i;
logic        s_arm;
logic  [7:0] s_y, s_at, s_tl;
logic  [3:0] s_row;
logic  [2:0] s_wp, s_dp;
logic  [2:0] s_ap0, s_ap1, s_ap2;
logic  [8:0] sd_sx  [4];
logic  [3:0] sd_col [4];
logic  [1:0] sd_off [4];
logic [15:0] sp_p0  [4];
logic [15:0] sp_p1  [4];
logic [15:0] sp_p2  [4];
logic [24:0] s_pa0, s_pa1, s_pa2;
logic [24:0] s_na0, s_na1, s_na2;
logic  [3:0] s_px;

assign spr_a = {3'd0, s_i, 2'b00} | (s_st == S_T ? (ph == 2'd3 ? 11'd2 : 11'd1) : (ph == 2'd3 ? 11'd3 : 11'd0));

wire  [8:0] s_sy   = {1'b0, s_y} + {s_at[4], 8'd0} - 9'd9 - sp_sy;
wire  [8:0] s_r    = {1'b0, r_my} - s_sy;
wire        s_hit  = sp_y8 ? s_r[7:4] == 4'd0 : s_r[8:4] == 5'd0;
wire        s_yfl  = sp_mode != 2'd2 && s_at[5];
wire  [8:0] s_sx   = sp_sx + 9'd285 + {8'd0, sp_xadj} - {1'b0, spr_q} + {s_at[7], 8'd0};
wire  [2:0] s_cnt  = s_wp - s_dp;
wire  [9:0] s_tile = {sp_mode == 2'd2 && s_at[5], sp_mode != 2'd0 && s_at[6], s_tl};

wire [24:0] s_b    = STORE + {sp_kb[14:0], 10'd0} + {10'd0, s_tile, s_row[3:2], 3'd0};
wire [24:0] s_strd = sp_stride == 2'd0 ? 25'h02000 : sp_stride == 2'd1 ? 25'h04000 : 25'h08000;
wire  [5:0] s_lastn = sp_n50 ? 6'd49 : 6'd24;

always_ff @(posedge clk) begin
    s_req <= 3'b000;
    if (reset || line_go) begin
        s_st  <= S_IDLE;
        s_arm <= 1'b0;
        s_wp  <= 3'd0;
    end
    if (reset) begin
        s_pa0 <= 25'd0;
        s_pa1 <= 25'd0;
        s_pa2 <= 25'd0;
    end
    if (go) begin
        s_st <= S_Y;
        s_i  <= 6'd0;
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
                s_row <= s_yfl ? ~s_r[3:0] : s_r[3:0];
                s_st  <= s_hit ? S_T : S_NEXT;
            end
            S_T: begin
                if (ph == 2'd2) s_arm <= 1'b1;
                if (s_arm && ph == 2'd3) s_tl <= spr_q;
                if (s_arm && ph == 2'd0) begin
                    s_arm <= 1'b0;
                    sd_sx[s_wp[1:0]]  <= s_sx;
                    sd_col[s_wp[1:0]] <= s_at[3:0];
                    sd_off[s_wp[1:0]] <= s_row[1:0];
                    s_na0 <= s_b;
                    s_na1 <= s_b + s_strd;
                    s_na2 <= s_b + {s_strd[23:0], 1'b0};
                    s_st  <= S_ISS;
                end
            end
            S_ISS:
                if (rq_wait[3:1] == 3'b000 && s_req == 3'b000 && s_cnt < 3'd3) begin
                    s_req <= 3'b111;
                    s_pa0 <= s_na0;
                    s_pa1 <= s_na1;
                    s_pa2 <= s_na2;
                    s_wp <= s_wp + 3'd1;
                    s_st <= S_NEXT;
                end
            S_NEXT: begin
                s_i  <= s_i + 6'd1;
                s_st <= (s_i == s_lastn) ? S_IDLE : S_Y;
            end
            default: ;
        endcase
    end
end

assign rr_addr[1] = s_pa0;
assign rr_addr[2] = s_pa1;
assign rr_addr[3] = s_pa2;

function automatic [15:0] pick16(input logic [63:0] row, input logic [1:0] off);
    case (off)
        2'd0:    pick16 = row[15:0];
        2'd1:    pick16 = row[31:16];
        2'd2:    pick16 = row[47:32];
        default: pick16 = row[63:48];
    endcase
endfunction

wire [1:0] s_off0 = sd_off[s_ap0[1:0]];
wire [1:0] s_off1 = sd_off[s_ap1[1:0]];
wire [1:0] s_off2 = sd_off[s_ap2[1:0]];

wire        s_ready = s_dp != s_wp && s_ap0 != s_dp && s_ap1 != s_dp && s_ap2 != s_dp;
wire [15:0] s_q0    = sp_p0[s_dp[1:0]];
wire [15:0] s_q1    = sp_p1[s_dp[1:0]];
wire [15:0] s_q2    = sp_p2[s_dp[1:0]];
wire  [2:0] s_pen   = {s_q2[s_px], s_q1[s_px], s_q0[s_px]};
wire  [8:0] s_x     = sd_sx[s_dp[1:0]] + {5'd0, s_px};

always_ff @(posedge clk) begin
    spl_we <= 1'b0;
    sph_we <= 1'b0;
    if (reset || line_go) begin
        s_ap0 <= 3'd0;
        s_ap1 <= 3'd0;
        s_ap2 <= 3'd0;
        s_dp  <= 3'd0;
        s_px  <= 4'd0;
    end else begin
        if (take[1]) begin
            sp_p0[s_ap0[1:0]] <= pick16(rr_q, s_off0);
            s_ap0 <= s_ap0 + 3'd1;
        end
        if (take[2]) begin
            sp_p1[s_ap1[1:0]] <= pick16(rr_q, s_off1);
            s_ap1 <= s_ap1 + 3'd1;
        end
        if (take[3]) begin
            sp_p2[s_ap2[1:0]] <= pick16(rr_q, s_off2);
            s_ap2 <= s_ap2 + 3'd1;
        end
        if (s_ready) begin
            spl_wa <= {r_half, mirror_x(r_flip, s_x)};
            if (s_x < H_VIS && s_pen != 3'd7) begin
                sph_we <= 1'b1;
                sph_wd <= {7'd0, s_pen == 3'd6};
                if (s_pen != 3'd6) begin
                    spl_we <= 1'b1;
                    spl_wd <= {1'b0, sd_col[s_dp[1:0]], ~s_pen};
                end
            end
            s_px <= s_px + 4'd1;
            if (s_px == 4'd15) s_dp <= s_dp + 3'd1;
        end
    end
end

/////////////////////////////  display  /////////////////////////////

wire       vis = hc < H_VIS && vc < V_VIS;
wire [9:0] dra = {vc[0], hc};
assign bgl_ra  = dra;
assign txl_ra  = dra;
assign spl_ra  = dra;
assign spl_clr = vis && pp == 3'd3;

logic [9:0] d_idx;
logic [3:0] d_p0, d_p1, d_p2;

// palette index: tx 0x180-0x1FF, sprites 0x000-0x07F, bg 0x080-0x17F; sprite shadow adds 0x200 (not over tx)
wire [8:0] d_bg = 9'h080 + {1'b0, bgl_q};

always_ff @(posedge clk) begin
    if (pp == 3'd2) begin
        if (txl_q[7])
            d_idx <= {3'b011, txl_q[6:0]};
        else if (spl_q[2:0] != 3'd0)
            d_idx <= {sph_q[0], 2'b00, spl_q[6:3], ~spl_q[2:0]};
        else
            d_idx <= {sph_q[0], d_bg};
    end
    if (pp == 3'd4) d_p0 <= rom_d[3:0];
    if (pp == 3'd5) d_p1 <= rom_d[3:0];
    if (pp == 3'd6) d_p2 <= rom_d[3:0];
end

wire [17:0] pal_base = {pal_kb, 10'd0};
always_comb begin
    case (pp)
        3'd3:    rom_a = pal_base + {6'd0, 2'd0, d_idx};
        3'd4:    rom_a = pal_base + {6'd0, 2'd1, d_idx};
        3'd5:    rom_a = pal_base + {6'd0, 2'd2, d_idx};
        default: rom_a = t_rom_a;
    endcase
end

// PROM bits -> 4-bit R / G / B (MSB .. LSB)
wire [3:0] d_r = {d_p0[3], d_p0[2], d_p0[1], d_p2[3]};
wire [3:0] d_g = {d_p0[0], d_p1[3], d_p1[2], d_p2[2]};
wire [3:0] d_b = {d_p1[1], d_p1[0], d_p2[1], d_p2[0]};

// colour DAC: 1k / 2.2k / 4.7k / 10k ladder (MSB .. LSB, A5004 board), weights from the conductances, full scale 255
function automatic [7:0] dac(input logic [3:0] v);
    case (v)
        4'd0:  dac = 8'd0;    4'd1:  dac = 8'd14;   4'd2:  dac = 8'd31;   4'd3:  dac = 8'd45;
        4'd4:  dac = 8'd66;   4'd5:  dac = 8'd80;   4'd6:  dac = 8'd96;   4'd7:  dac = 8'd111;
        4'd8:  dac = 8'd144;  4'd9:  dac = 8'd159;  4'd10: dac = 8'd175;  4'd11: dac = 8'd189;
        4'd12: dac = 8'd210;  4'd13: dac = 8'd224;  4'd14: dac = 8'd241;  default: dac = 8'd255;
    endcase
endfunction

wire [8:0] hs_at = 9'd304 + {{5{h_adj[3]}}, h_adj};
wire [8:0] vs_at = 9'd232 + {{5{v_adj[3]}}, v_adj};

always_ff @(posedge clk) if (ce) begin
    video_hblank <= hc >= H_VIS;
    video_vblank <= vc >= V_VIS;
    video_hs     <= hc >= hs_at && hc < hs_at + 9'd32;
    video_vs     <= vc >= vs_at && vc < vs_at + 9'd3;
    video_r      <= vis ? dac(d_r) : 8'd0;
    video_g      <= vis ? dac(d_g) : 8'd0;
    video_b      <= vis ? dac(d_b) : 8'd0;
end

endmodule
