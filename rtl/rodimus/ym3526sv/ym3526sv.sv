// Copyright (C) 2026 Rodimus
// ym3526sv: Yamaha YM3526 (OPL) / YM3812 (OPL2) FM synthesizer, 9 channels x 2 operators, rhythm mode, AM / PM LFOs,
// timers A / B with IRQ and status register, CSM.
// Based on MAME ymopl.cpp, ymfm_mame.h, ymfm_opl.cpp, ymfm_fm.ipp, ymfm_fm.h (Aaron Giles, BSD-3-Clause)
//
// One output sample per 72 chip clocks (ce). At each sample the 18 operators are computed one after another by one
// shared datapath (<= 120 clk; see README for the clock requirement and the timing contract). Data writes, /IC, timer A
// expiries (CSM) and sample ticks go through one queue in arrival order, so a register write lands in the first sample
// computed after it. The bus side (address latch, timers, status, IRQ) runs at the pins, in real time. No multipliers,
// no DSP blocks; the operator registers and the operator / channel state are small RAMs. The FM engine shared with our
// other Yamaha FM chips (Rodimus_Chips_MiSTer/fmsv): fmsv_rate / fmsv_eg (effective rates, key state + envelope),
// fmsv_op (operator output incl. the OPL2 waveforms; sine + power in one M10K ROM), fmsv_fp (YM3014 format).
//
// TYPE        0 = YM3526 (OPL), 1 = YM3812 (OPL2: register 01 bit 5 WSE + E0-F5 waveform select),
//             2 = YM3526 or YM3812 chosen at run time by the opl2 input (opl2 = 0 behaves as TYPE 0, opl2 = 1 as TYPE 1),
//             3 = Y8950 (MSX-Audio: the OPL + ADPCM-B with an external memory port, 4-bit I/O port, keyboard ports;
//             reads have side effects; ym3526sv_adpcmb at the end of this file). TYPE 0 / 1 / 2 leave the TYPE 3
//             ports unused (inputs tri0, outputs 0).
// opl2        TYPE 2 only (ignored otherwise): sampled while rst is high, the value in the last rst clk holds until the
//             next reset; changes outside rst have no effect. Power-up without a reset = opl2 0 (YM3526).

module ym3526sv #(
    parameter int TYPE  = 0,                    // 0 = YM3526 (OPL), 1 = YM3812 (OPL2), 2 = chosen at run time by opl2
    parameter int QLOG2 = 4                     // bus event queue depth = 2 ** QLOG2
) (
    input  logic               clk,
    input  logic               rst,             // power-on reset (synchronous, high)
    input  logic               opl2,            // TYPE 2: 1 = YM3812, 0 = YM3526 (taken while rst is high)
    input  logic               ce,              // chip clock enable (phiM), one pulse per chip clock
    input  logic               cs_n,            // /CS
    input  logic               we_n,            // /WR
    input  logic               rd_n,            // /RD (no side effects on the YM3526 / YM3812: dout is live)
    input  logic               a0,              // A0: 0 = address / status, 1 = data
    input  logic         [7:0] din,             // D7-D0 in
    output logic         [7:0] dout,            // D7-D0 out: status (A0 = 0), 0xFF (A0 = 1)
    output logic               irq_n,           // /IRQ
    input  logic               ic_n,            // /IC: a falling edge resets the chip (registers, voices, timers)
    output logic signed [15:0] snd,             // sound output (MAME stream value, full scale 32768)
    output logic               sample_ce,       // one clk when snd changes
    output logic               ovf,             // sticky: a bus event was lost (queue full; TYPE 3: memory contract)
    // TYPE 3 (Y8950) only
    output logic               mem_req,         // ADPCM memory request: held until the clk with mem_ack
    output logic               mem_we,          // 1 = write mem_wd to mem_a, 0 = read mem_a
    output logic        [20:0] mem_a,           // byte address (MAME: 21 bits)
    output logic         [7:0] mem_wd,
    input  tri0                mem_ack,         // request done (read: mem_rd taken in this clk)
    input  tri0          [7:0] mem_rd,
    input  tri0          [7:0] kb_in,           // keyboard IN0-IN7 (register 05)
    output logic         [7:0] kb_out,          // keyboard OUT0-OUT7 (register 06)
    output logic               kb_we,           // one clk after a write to register 06
    input  tri0          [3:0] io_in,           // I/O port IO0-IO3 as read (register 19)
    output logic         [3:0] io_out,          // I/O port output value (register 19 & register 18)
    output logic         [3:0] io_dir,          // register 18: 1 = output
    output logic               io_we            // one clk after a write to register 19
);

// ---------------------------------------------------------------------------------------------------------------
// constants
// ---------------------------------------------------------------------------------------------------------------
localparam bit DYN  = (TYPE == 2);              // chip chosen at run time by opl2
localparam bit Y8950 = (TYPE == 3);             // Y8950: ADPCM-B, ports, reads with side effects
localparam bit OPL2 = (TYPE == 1);
localparam int QN = 1 << QLOG2;
localparam logic [QLOG2:0] QFULL = {1'b1, {QLOG2{1'b0}}};   // QN as a count

// osel = 1: the chip is a YM3812 (constant for TYPE 0 / 1). TYPE 2: opl2 while rst is high, else the value latched then.
logic osel;
generate
    if (DYN) begin : g_dyn
        logic opl2_q = 1'b0;
        always_ff @(posedge clk) if (rst) opl2_q <= opl2;
        assign osel = rst ? opl2 : opl2_q;
    end else begin : g_fix
        assign osel = OPL2;
        wire unused_opl2 = opl2;
    end
endgenerate

localparam logic [3:0] S_IDLE = 4'd0;
localparam logic [3:0] S_GLB  = 4'd1;
localparam logic [3:0] S_C    = 4'd2;
localparam logic [3:0] S_K    = 4'd3;
localparam logic [3:0] S_E    = 4'd4;
localparam logic [3:0] S_P    = 4'd5;
localparam logic [3:0] S_O1   = 4'd6;
localparam logic [3:0] S_O2   = 4'd7;
localparam logic [3:0] S_O3   = 4'd8;
localparam logic [3:0] S_O4   = 4'd9;
localparam logic [3:0] S_O5   = 4'd10;
localparam logic [3:0] S_FIN  = 4'd11;

localparam logic [1:0] EG_RL = 2'd3;            // envelope state release (fmsv_eg; ymfm EG_RELEASE)

localparam logic [2:0] K_FM  = 3'd0;            // 2-op, modulator -> carrier
localparam logic [2:0] K_ADD = 3'd1;            // 2-op, modulator + carrier
localparam logic [2:0] K_BD  = 3'd2;            // rhythm channel 6: bass drum
localparam logic [2:0] K_HS  = 3'd3;            // rhythm channel 7: high hat + snare drum
localparam logic [2:0] K_TT  = 3'd4;            // rhythm channel 8: tom + top cymbal

// ---------------------------------------------------------------------------------------------------------------
// tables
// ---------------------------------------------------------------------------------------------------------------
// BEGIN GENERATED TABLES (verify/gen_tables.py; do not edit by hand)
// key scale level base per F-number bits 9:6 (block 7 values)
function automatic [5:0] ksl_base(input [3:0] a);
    case (a)
        4'd0: ksl_base = 6'h00;
        4'd1: ksl_base = 6'h18;
        4'd2: ksl_base = 6'h20;
        4'd3: ksl_base = 6'h25;
        4'd4: ksl_base = 6'h28;
        4'd5: ksl_base = 6'h2b;
        4'd6: ksl_base = 6'h2d;
        4'd7: ksl_base = 6'h2f;
        4'd8: ksl_base = 6'h30;
        4'd9: ksl_base = 6'h32;
        4'd10: ksl_base = 6'h33;
        4'd11: ksl_base = 6'h34;
        4'd12: ksl_base = 6'h35;
        4'd13: ksl_base = 6'h36;
        4'd14: ksl_base = 6'h37;
        4'd15: ksl_base = 6'h38;
        default: ksl_base = 6'h0;
    endcase
endfunction

// frequency multiple as an x.1 value (0.5, 1, 2, ... 10, 10, 12, 12, 15, 15)
function automatic [4:0] mult_x(input [3:0] a);
    case (a)
        4'd0: mult_x = 5'h01;
        4'd1: mult_x = 5'h02;
        4'd2: mult_x = 5'h04;
        4'd3: mult_x = 5'h06;
        4'd4: mult_x = 5'h08;
        4'd5: mult_x = 5'h0a;
        4'd6: mult_x = 5'h0c;
        4'd7: mult_x = 5'h0e;
        4'd8: mult_x = 5'h10;
        4'd9: mult_x = 5'h12;
        4'd10: mult_x = 5'h14;
        4'd11: mult_x = 5'h14;
        4'd12: mult_x = 5'h18;
        4'd13: mult_x = 5'h18;
        4'd14: mult_x = 5'h1e;
        4'd15: mult_x = 5'h1e;
        default: mult_x = 5'h0;
    endcase
endfunction

// vibrato step per eighth of the PM cycle (depth 1; depth 0 = this >>> 1)
function automatic signed [4:0] pm_step(input [2:0] a);
    case (a)
        3'd0: pm_step = 5'sd8;
        3'd1: pm_step = 5'sd4;
        3'd2: pm_step = 5'sd0;
        3'd3: pm_step = -5'sd4;
        3'd4: pm_step = -5'sd8;
        3'd5: pm_step = -5'sd4;
        3'd6: pm_step = 5'sd0;
        3'd7: pm_step = 5'sd4;
        default: pm_step = 5'sh0;
    endcase
endfunction
// END GENERATED TABLES

// key scale attenuation (0.75 dB units): base(fnum bits 9:6) - 8 * (7 - block), not below 0
function automatic [5:0] ksl_att(input [2:0] blk, input [3:0] f4);
    logic [6:0] b, s;
    b = {1'b0, ksl_base(f4)};
    s = {1'b0, ~blk, 3'b000};
    ksl_att = (b > s) ? (b[5:0] - s[5:0]) : 6'd0;
endfunction

// operator register offset of channel c's modulator (op = 0) / carrier (op = 1): 8 * (c / 3) + c % 3 (+ 3)
function automatic [4:0] op_off(input [3:0] c, input op);
    case (c)
        4'd0:    op_off = op ? 5'd3  : 5'd0;
        4'd1:    op_off = op ? 5'd4  : 5'd1;
        4'd2:    op_off = op ? 5'd5  : 5'd2;
        4'd3:    op_off = op ? 5'd11 : 5'd8;
        4'd4:    op_off = op ? 5'd12 : 5'd9;
        4'd5:    op_off = op ? 5'd13 : 5'd10;
        4'd6:    op_off = op ? 5'd19 : 5'd16;
        4'd7:    op_off = op ? 5'd20 : 5'd17;
        4'd8:    op_off = op ? 5'd21 : 5'd18;
        default: op_off = 5'd31;
    endcase
endfunction

// ---------------------------------------------------------------------------------------------------------------
// bus capture: a write happens when the /CS + /WR strobe ends, with A0 / D from its last clk
// ---------------------------------------------------------------------------------------------------------------
logic       stb, stb_q, a0_h, ic_q;
logic [7:0] d_h;
logic       ev_wr, ev_dw, ev_rs, ev_tk, ev_ex, push, pop, qacc;
logic       stbr, stbr_q, a0r_h, ev_rd, ev_rdd, ev_rds, ev_dwf, fm_a;
logic [6:0] cecnt;
logic [7:0] addr;                                // address latch (MAME m_address)
logic [19:0] qmem [0:QN-1];
logic [QLOG2-1:0] qw, qr;
logic [QLOG2:0]   qcnt;
logic [19:0] qhead;
logic [3:0]  st;
logic        [7:0] ab_rdat;                   // TYPE 3: ADPCM-B unit (ym3526sv_adpcmb)
logic              ab_eos, ab_brdy, ab_play, ab_err, ab_pop, ab_feos, ab_fbrdy;
logic signed [12:0] ab_out;

assign stb   = ~cs_n & ~we_n;
assign ev_wr = stb_q & ~stb;
assign ev_dw = ev_wr & a0_h;
assign ev_rs = ic_q & ~ic_n;
assign ev_tk = ce & (cecnt == 7'd71);
// TYPE 3: a read happens when the /CS + /RD strobe (with /WR high) ends, with A0 of its last clk; data writes to the
// ADPCM-B / port registers (06, 07, 09-12, 15-19) do not reach the FM engine (y8950::write_data), all others do
assign stbr   = Y8950 & ~cs_n & ~rd_n & we_n;
assign ev_rd  = stbr_q & ~stbr;
assign ev_rdd = ev_rd & a0r_h;
assign ev_rds = ev_rd & ~a0r_h;
assign fm_a   = ~((addr == 8'h06) || (addr == 8'h07) || ((addr >= 8'h09) && (addr <= 8'h12)) || ((addr >= 8'h15) && (addr <= 8'h19)));
assign ev_dwf = ev_dw & (~Y8950 | fm_a);
assign push  = ev_rs | ev_dwf | ev_tk | ev_ex;
assign pop   = (st == S_IDLE) && (qcnt != 0);
assign qacc  = push && ((qcnt != QFULL) || pop);
assign qhead = qmem[qr];

always_ff @(posedge clk) begin
    if (rst) begin
        stb_q <= 1'b0;
        stbr_q <= 1'b0;
        a0r_h <= 1'b0;
        ic_q  <= 1'b1;
        a0_h  <= 1'b0;
        d_h   <= 8'd0;
        cecnt <= 7'd0;
        addr  <= 8'd0;
        qw    <= '0;
        qr    <= '0;
        qcnt  <= '0;
        ovf   <= 1'b0;
    end else begin
        stb_q <= stb;
        stbr_q <= stbr;
        ic_q  <= ic_n;
        if (stb) begin
            a0_h <= a0;
            d_h  <= din;
        end
        if (stbr)
            a0r_h <= a0;
        if (ev_wr && !a0_h)
            addr <= d_h;
        if (ce)
            cecnt <= (cecnt == 7'd71) ? 7'd0 : cecnt + 7'd1;
        if (qacc) begin
            qmem[qw] <= {ev_rs, ev_dwf, ev_ex, ev_tk, addr, d_h};
            qw <= qw + 1'b1;
        end else if (push)
            ovf <= 1'b1;
        if (ab_err)                              // TYPE 3: ADPCM memory / output contract (ym3526sv_adpcmb)
            ovf <= 1'b1;
        if (pop)
            qr <= qr + 1'b1;
        if (qacc && !pop)
            qcnt <= qcnt + 1'b1;
        else if (!qacc && pop)
            qcnt <= qcnt - 1'b1;
    end
end

// ---------------------------------------------------------------------------------------------------------------
// timers, status, IRQ (bus side, real time). Order inside one clk: /IC, the write, then the chip clock of that clk
// (a timer expires on its period's last ce; its effects are seen from the next clk on).
// ---------------------------------------------------------------------------------------------------------------
logic [7:0]  r02, r03, r04;                      // timer A value, timer B value, mode
logic        fa, fb, ra, rb;                     // timer flags (status bits 6 / 5), timers running
logic [16:0] ca;                                 // timer A: chip clocks left
logic [18:0] cb;                                 // timer B: chip clocks left
logic [3:0]  tclk;                               // samples so far, low 4 bits (MAME m_total_clocks & 15)
logic [7:0]  n_r02, n_r03, n_r04;
logic        n_fa, n_fb, n_ra, n_rb;
logic [16:0] n_ca;
logic [18:0] n_cb;
logic [7:0]  w02, w03;                           // timer values after this clk's /IC and write
logic [8:0]  ta_p;                               // 256 - timer A value
logic [12:0] tb_p, tb_pd;                        // 16 * (256 - timer B value), minus the free-running x16 phase
logic        st_a, st_b, irq;

always_comb begin
    w02 = ev_rs ? 8'd0 : r02;
    w03 = ev_rs ? 8'd0 : r03;
    if (ev_dw && addr == 8'h02)
        w02 = d_h;
    if (ev_dw && addr == 8'h03)
        w03 = d_h;
    ta_p  = {w02 == 8'd0, ~w02 + 8'd1};
    tb_p  = {w03 == 8'd0, ~w03 + 8'd1, 4'd0};
    tb_pd = tb_p - {9'd0, tclk};
end

always_comb begin
    n_r02 = r02;
    n_r03 = r03;
    n_r04 = r04;
    n_fa  = fa;
    n_fb  = fb;
    n_ra  = ra;
    n_rb  = rb;
    n_ca  = ca;
    n_cb  = cb;
    ev_ex = 1'b0;
    if (ev_rs) begin                             // device_reset: status 0, registers 0, mode write 0 (timers off)
        n_r02 = 8'd0;
        n_r03 = 8'd0;
        n_r04 = 8'd0;
        n_fa  = 1'b0;
        n_fb  = 1'b0;
        n_ra  = 1'b0;
        n_rb  = 1'b0;
    end
    n_r02 = w02;
    n_r03 = w03;
    if (ev_dw) begin
        if (addr == 8'h04) begin                 // engine_mode_write
            n_r04 = d_h[7] ? (n_r04 | 8'h80) : d_h;
            if (d_h[7]) begin                    // IRQ reset: all flags, timers untouched
                n_fa = 1'b0;
                n_fb = 1'b0;
            end else begin
                if (d_h[6])
                    n_fa = 1'b0;
                if (d_h[5])
                    n_fb = 1'b0;
                if (!d_h[1])
                    n_rb = 1'b0;
                else if (!n_rb) begin            // timer B: period 16 * (256 - value) - (samples & 15)
                    n_rb = 1'b1;
                    n_cb = {tb_pd, 6'd0} + {3'd0, tb_pd, 3'd0};
                end
                if (!d_h[0])
                    n_ra = 1'b0;
                else if (!n_ra) begin            // timer A: period 4 * (256 - value) samples
                    n_ra = 1'b1;
                    n_ca = {ta_p, 8'd0} + {3'd0, ta_p, 5'd0};
                end
            end
        end
    end
    if (ev_rds) begin                            // TYPE 3 status read: y8950::read_status() clears masked flags
        n_fa = n_fa & ~n_r04[6];
        n_fb = n_fb & ~n_r04[5];
    end
    if (ce) begin
        if (n_ra) begin
            if (n_ca == 17'd1) begin             // expiry: flag, CSM check (queue), re-arm from the expiry
                ev_ex = 1'b1;
                n_fa  = 1'b1;
                n_ca  = {ta_p, 8'd0} + {3'd0, ta_p, 5'd0};
            end else
                n_ca = n_ca - 17'd1;
        end
        if (n_rb) begin
            if (n_cb == 19'd1) begin
                n_fb = 1'b1;
                n_cb = {tb_p, 6'd0} + {3'd0, tb_p, 3'd0};
            end else
                n_cb = n_cb - 19'd1;
        end
    end
end

always_ff @(posedge clk) begin
    if (rst) begin
        r02  <= 8'd0;
        r03  <= 8'd0;
        r04  <= 8'd0;
        fa   <= 1'b0;
        fb   <= 1'b0;
        ra   <= 1'b0;
        rb   <= 1'b0;
        ca   <= 17'd0;
        cb   <= 19'd0;
        tclk <= 4'd0;
    end else begin
        r02 <= n_r02;
        r03 <= n_r03;
        r04 <= n_r04;
        fa  <= n_fa;
        fb  <= n_fb;
        ra  <= n_ra;
        rb  <= n_rb;
        ca  <= n_ca;
        cb  <= n_cb;
        if (ev_tk)
            tclk <= tclk + 4'd1;
    end
end

assign st_a  = fa & ~r04[6];
assign st_b  = fb & ~r04[5];
// IRQ: the timer flags (TYPE 0 / 1 / 2: only those; TYPE 3: see "IRQ SOURCES" in g_y8950)
assign irq_n = ~irq;

// ---------------------------------------------------------------------------------------------------------------
// TYPE 3: ADPCM-B, memory port, I/O and keyboard ports
// ---------------------------------------------------------------------------------------------------------------
generate
    if (Y8950) begin : g_y8950
        ym3526sv_adpcmb u_ab (
            .clk(clk), .rst(rst), .ev_rs(ev_rs), .ev_dw(ev_dw), .ev_rd(ev_rdd), .ev_tk(ev_tk), .addr(addr), .wd(d_h),
            .w04(ev_dw && addr == 8'h04), .rds(ev_rds), .msk_eos(n_r04[4]), .msk_brdy(n_r04[3]), .f_eos(ab_feos), .f_brdy(ab_fbrdy),
            .rdat(ab_rdat), .s_eos(ab_eos), .s_brdy(ab_brdy), .s_play(ab_play), .pop(ab_pop), .aout(ab_out), .err(ab_err),
            .mem_req(mem_req), .mem_we(mem_we), .mem_a(mem_a), .mem_wd(mem_wd), .mem_ack(mem_ack), .mem_rd(mem_rd),
            .kb_in(kb_in), .kb_out(kb_out), .kb_we(kb_we), .io_in(io_in), .io_out(io_out), .io_dir(io_dir), .io_we(io_we)
        );
        // -------------------------------------------------------------------------------------------------------
        // IRQ SOURCES -- owner decision 2026-12-13 (second deliberate deviation from MAME): the datasheet's /IRQ "from
        // two timers and ADPCM / memory control"; the semantics the datasheet leaves open are the owner's assumption:
        // the (verified) OPL timer-flag rules extended to EOS / BUF RDY (ym3526sv_adpcmb fe / fb): a flag is set when
        // its ADPCM-B condition rises (masked or not), shown in the status / INT / /IRQ only while its mask (04 bit 4 /
        // 3) is off; cleared by writing 04 with its mask bit set (bit 7 clear; as bits 6 / 5 reset T1 / T2), by IRQ
        // RST (04 bit 7: all four flags), by a status read while masked (as the Y8950's timer flags), and when its
        // ADPCM-B condition clears; /IRQ = INT = any unmasked flag (level); power-on and /IC: BUF RDY flag 1, EOS 0.
        // Fallback (owner): if hardware disagrees, set IRQ_DS = 0 = MAME (timer-only /IRQ, live EOS / BUF RDY in the
        // status) and say so in STATUS.md. The timer flags follow MAME on every TYPE.
        // -------------------------------------------------------------------------------------------------------
        localparam bit IRQ_DS = 1'b1;
        logic s_eos, s_brdy;
        assign s_eos  = (IRQ_DS ? ab_feos : ab_eos) & ~r04[4];
        assign s_brdy = (IRQ_DS ? ab_fbrdy : ab_brdy) & ~r04[3];
        assign irq    = st_a | st_b | (IRQ_DS & (s_eos | s_brdy));
        // status: {IRQ, T1, T2, EOS, BUF RDY, 0, 0, PCM BSY}, flags hidden by their mask bits in register 04 (no | 0x06)
        assign dout = a0 ? ab_rdat : {irq, st_a, st_b, s_eos, s_brdy, 2'b00, ab_play};
    end else begin : g_opl
        assign ab_rdat = 8'hff;
        assign ab_eos  = 1'b0;
        assign ab_brdy = 1'b0;
        assign ab_play = 1'b0;
        assign ab_out  = 13'sd0;
        assign ab_err  = 1'b0;
        assign mem_req = 1'b0;
        assign mem_we  = 1'b0;
        assign mem_a   = 21'd0;
        assign mem_wd  = 8'd0;
        assign kb_out  = 8'd0;
        assign kb_we   = 1'b0;
        assign io_out  = 4'd0;
        assign io_dir  = 4'd0;
        assign io_we   = 1'b0;
        assign ab_feos  = 1'b0;
        assign ab_fbrdy = 1'b0;
        wire unused_y = ^{mem_ack, mem_rd, kb_in, io_in, ab_pop, ab_rdat, ab_eos, ab_brdy, ab_play, ev_rdd, ab_feos, ab_fbrdy};
        assign irq  = st_a | st_b;
        assign dout = a0 ? 8'hff : {irq, st_a, st_b, 5'b00110};
    end
endgenerate

// ---------------------------------------------------------------------------------------------------------------
// synthesizer state
// ---------------------------------------------------------------------------------------------------------------
// registers (only the bits the synthesizer uses are kept)
logic       wse;                                 // 01 bit 5: waveform select enable (OPL2)
logic [1:0] r08;                                 // 08 bit 7 CSM, bit 6 note select
logic [7:0] rbd;                                 // BD AM depth, PM depth, rhythm, rhythm keys
logic [7:0] ra0 [0:8];                           // A0-A8 F-number low
logic [5:0] rb0 [0:8];                           // B0-B8 key, block, F-number bits 9:8
logic [3:0] rc0 [0:8];                           // C0-C8 feedback, connection

// globals
logic [13:0] egcnt;                              // envelope counter (sample count)
logic [23:0] lfsr;                               // noise
logic [13:0] amc;                                // AM LFO counter, 0..13439
logic [12:0] pmc;                                // PM LFO counter
logic [13:0] am_tri;                             // AM LFO triangle: counter, or 13503 - counter (low 8 bits fraction)
logic [5:0]  lfo_am;
logic signed [4:0] lfo_pm;
logic        modified;                           // a register was written since the last prepare
logic [12:0] pcount;                             // samples since the last prepare
logic [8:0]  active;                             // channels that produce output
logic        prep;                               // this sample prepares (key changes, active mask)
logic        csm_pend;                           // CSM key-on source (all operators), cleared by a prepare
logic        csm_after;                          // a timer A expiry queued right after this sample's tick
logic        csm_do;                             // ... and CSM was on: key-on source set in the next idle clk

// operator registers 20-35 / 40-55 / 60-75 / 80-95 / E0-F5, indexed by the register offset (address bits 4:0)
(* ramstyle = "MLAB, no_rw_check" *) logic [7:0] m20 [0:31];
(* ramstyle = "MLAB, no_rw_check" *) logic [7:0] m40 [0:31];
(* ramstyle = "MLAB, no_rw_check" *) logic [7:0] m60 [0:31];
(* ramstyle = "MLAB, no_rw_check" *) logic [7:0] m80 [0:31];
(* ramstyle = "MLAB, no_rw_check" *) logic [1:0] me0 [0:31];
logic [31:0] f20, f40, f60, f80, fe0;            // 1 = entry holds its reset value (0)
logic [7:0]  q20, q40, q60, q80;
logic [1:0]  qe0;
logic [4:0]  bf_q;
logic        bk_we;
logic [2:0]  bk_sel;
logic [4:0]  bk_a;
logic [7:0]  bk_d;

// operator state RAM: phase (20) | attenuation (10) | envelope state (2) | key (1), indexed by register offset
(* ramstyle = "MLAB, no_rw_check" *) logic [32:0] opmem [0:31];
logic [4:0]  op_ra, op_wa;
logic [32:0] op_rq, op_wd;
logic        op_we, op_rf;
logic [31:0] opflag;                             // 1 = entry holds its reset value

// channel RAM: feedback[1] (14) | feedback_in (14); feedback[0] is always the previous sample's feedback[1]
(* ramstyle = "MLAB, no_rw_check" *) logic [27:0] chmem [0:15];
logic [3:0]  ch_ra, ch_wa;
logic [27:0] ch_rq, ch_wd;
logic        ch_we, ch_rf;
logic [15:0] chflag;

assign bk_we  = pop && qhead[18];
assign bk_sel = qhead[15:13];
assign bk_a   = qhead[12:8];
assign bk_d   = qhead[7:0];

always_ff @(posedge clk) begin
    if (bk_we && bk_sel == 3'd1)
        m20[bk_a] <= bk_d;
    if (bk_we && bk_sel == 3'd2)
        m40[bk_a] <= bk_d;
    if (bk_we && bk_sel == 3'd3)
        m60[bk_a] <= bk_d;
    if (bk_we && bk_sel == 3'd4)
        m80[bk_a] <= bk_d;
    if (osel && bk_we && bk_sel == 3'd7)
        me0[bk_a] <= bk_d[1:0];
    q20 <= m20[op_ra];
    q40 <= m40[op_ra];
    q60 <= m60[op_ra];
    q80 <= m80[op_ra];
    qe0 <= me0[op_ra];
    if (op_we)
        opmem[op_wa] <= op_wd;
    op_rq <= opmem[op_ra];
    if (ch_we)
        chmem[ch_wa] <= ch_wd;
    ch_rq <= chmem[ch_ra];
end

// sequencer
logic [3:0]  ch_cur;
logic        opi;                                // 0 = modulator, 1 = carrier
logic [2:0]  okind;
logic        pass7;                              // the deferred rhythm channel 7 output pass
logic [8:0]  act_new;
logic [1:0]  actb;
logic signed [17:0] acc;

// working operator
logic [19:0] w_ph;
logic [9:0]  w_att;
logic [1:0]  w_st;
logic        w_key;

// cached operator values
logic [19:0] c_step;
logic [9:0]  c_tl;
logic [3:0]  c_sl4;
logic [5:0]  c_ar, c_dr, c_sr, c_rr;
logic        c_am;
logic [1:0]  c_ws;
logic [2:0]  c_fb;
logic        c_alg;

// channel feedback values (after this sample's shift)
logic signed [13:0] f0n, f1n, fin;

// per-operator values for the output stage
logic [9:0]  o_att0, o_att1, o_ph0, o_ph1, o_tl0, o_tl1;
logic        o_am0, o_am1;
logic [1:0]  o_ws0, o_ws1;
// rhythm channel 7, held for its output after channel 8
logic [9:0]  h_att0, h_att1, h_tl0, h_tl1;
logic        h_am0, h_am1, h_b8, h_act;
logic [1:0]  h_ws0, h_ws1;
logic [2:0]  p13;                                // operator 13 (channel 7 modulator) phase bits 7, 3, 2
logic        psel;
logic signed [12:0] va;                          // first rhythm voice / 2

// operator output (fmsv_op: two clks after its inputs)
logic signed [13:0] v2;

// ---------------------------------------------------------------------------------------------------------------
// operator cache: everything the operator / channel registers decide (ymfm cache_operator_data)
// ---------------------------------------------------------------------------------------------------------------
logic        rhy;
logic [7:0]  b20, b40, b60, b80;
logic [1:0]  be0;
logic [9:0]  cfn;
logic [2:0]  cblk;
logic [3:0]  ckc, cksr;
logic [4:0]  cmx;
logic [1:0]  cksl;
logic signed [4:0] cpm;
logic signed [7:0] cpm8, cpmf, cpmh;
logic [11:0] cf12;
logic [16:0] cps;
logic [19:0] cps20, cprod;
logic [3:0]  cmk;
logic [19:0] cstep;
logic [5:0]  cka;
logic [9:0]  ctl;
logic [3:0]  csl4;
logic [5:0]  car, cdr, crr, csr;
logic [1:0]  cws;

always_comb begin
    rhy  = rbd[5];
    b20  = bf_q[0] ? 8'd0 : q20;
    b40  = bf_q[1] ? 8'd0 : q40;
    b60  = bf_q[2] ? 8'd0 : q60;
    b80  = bf_q[3] ? 8'd0 : q80;
    be0  = bf_q[4] ? 2'd0 : qe0;
    cfn  = {rb0[ch_cur][1:0], ra0[ch_cur]};
    cblk = rb0[ch_cur][4:2];
    ckc  = {cblk, r08[0] ? cfn[8] : cfn[9]};     // keycode: block + fnum bit 9 (note select: bit 8)
    cmx  = mult_x(b20[3:0]);
    // phase step: fnum << 2 + PM * fnum bits 9:7 / 2, 12 bits; << block >> 2; * multiple >> 1
    cpm  = b20[6] ? (rbd[6] ? lfo_pm : (lfo_pm >>> 1)) : 5'sd0;
    cpm8 = {{3{cpm[4]}}, cpm};
    cpmf = (cfn[7] ? cpm8 : 8'sd0) + (cfn[8] ? (cpm8 <<< 1) : 8'sd0) + (cfn[9] ? (cpm8 <<< 2) : 8'sd0);
    cpmh = cpmf >>> 1;
    cf12 = {cfn, 2'b00} + {{4{cpmh[7]}}, cpmh};
    case (cblk)
        3'd0:    cps = {7'd0, cf12[11:2]};
        3'd1:    cps = {6'd0, cf12[11:1]};
        3'd2:    cps = {5'd0, cf12};
        3'd3:    cps = {4'd0, cf12, 1'b0};
        3'd4:    cps = {3'd0, cf12, 2'b00};
        3'd5:    cps = {2'd0, cf12, 3'b000};
        3'd6:    cps = {1'b0, cf12, 4'b0000};
        default: cps = {cf12, 5'b00000};
    endcase
    cps20 = {3'd0, cps};
    cmk   = cmx[4:1];
    cprod = (cmk[0] ? cps20 : 20'd0) + (cmk[1] ? (cps20 << 1) : 20'd0) + (cmk[2] ? (cps20 << 2) : 20'd0)
          + (cmk[3] ? (cps20 << 3) : 20'd0);
    cstep = (cmx == 5'd1) ? {4'd0, cps[16:1]} : cprod;
    // total level x 8 + key scale level (register bits 7:6 swapped: 01 = x4, 10 = x2, 11 = x8)
    cksl = {b40[6], b40[7]};
    cka  = ksl_att(cblk, cfn[9:6]);
    if (cksl == 2'd0)
        ctl = {1'b0, b40[5:0], 3'b000};
    else
        ctl = {1'b0, b40[5:0], 3'b000} + ({4'd0, cka} << cksl);
    // sustain level (fmsv_eg: 15 means 31), key-scale rate
    csl4 = b80[7:4];
    cksr = b20[4] ? ckc : {2'b00, ckc[3:2]};
    cws  = (osel && wse) ? be0 : 2'd0;
end

// rates: register rate x 4 + the key-scale rate; EG type (register 20 bit 5) holds the sustain level (rate 0)
fmsv_rate u_rar (.raw({b60[7:4], 2'b00}), .ksr({1'b0, cksr}), .rate(car));
fmsv_rate u_rdr (.raw({b60[3:0], 2'b00}), .ksr({1'b0, cksr}), .rate(cdr));
fmsv_rate u_rrr (.raw({b80[3:0], 2'b00}), .ksr({1'b0, cksr}), .rate(crr));

assign csr = b20[5] ? 6'd0 : crr;

// ---------------------------------------------------------------------------------------------------------------
// key state (applied only on a prepare; S_K) and envelope step (S_E): fmsv_eg, the cached rates held from S_C
// ---------------------------------------------------------------------------------------------------------------
logic        rk, kon;
logic        k_key, k_phz, k_act, e_invn, e_dpn, e_phz2;
logic [9:0]  e_att;
logic [1:0]  e_st;

always_comb begin
    case ({ch_cur, opi})
        5'd12, 5'd13: rk = rbd[4];               // bass drum: operators 12, 15
        5'd14:        rk = rbd[0];               // high hat: operator 13
        5'd15:        rk = rbd[3];               // snare drum: operator 16
        5'd16:        rk = rbd[2];               // tom: operator 14
        5'd17:        rk = rbd[1];               // top cymbal: operator 17
        default:      rk = 1'b0;
    endcase
    kon = rb0[ch_cur][5] | (rbd[5] & rk) | csm_pend;
end

fmsv_eg #(.HELD(1)) u_eg (
    .clk(clk), .att(w_att), .st(w_st), .key(w_key), .inv(1'b0), .dp(1'b0), .prep(prep), .keyin(kon), .ar(c_ar), .dr(c_dr), .sr(c_sr),
    .rr(c_rr), .sl4(c_sl4), .ssg(4'd0), .key_n(k_key), .phz(k_phz), .act(k_act), .egclk(1'b1), .egc(egcnt), .att_n(e_att),
    .st_n(e_st), .inv_n(e_invn), .dp_n(e_dpn), .phz2(e_phz2)
);

// ---------------------------------------------------------------------------------------------------------------
// output datapath: the operator index, envelope inputs and waveform per output state, into fmsv_op
// ---------------------------------------------------------------------------------------------------------------
logic        vsel;
logic [9:0]  vidx;
logic [9:0]  vatt, vtl;
logic        vam;
logic [1:0]  vws;
logic [9:0]  vam10;
logic signed [14:0] fsum;
logic [9:0]  fmod10;
logic [9:0]  h1n10, hv210;

always_comb begin
    // modulator self-feedback: (f0 + f1) >> (10 - feedback), low 10 bits
    fsum = {f0n[13], f0n} + {f1n[13], f1n};
    case (c_fb)
        3'd1:    fmod10 = {{4{fsum[14]}}, fsum[14:9]};
        3'd2:    fmod10 = {{3{fsum[14]}}, fsum[14:8]};
        3'd3:    fmod10 = {{2{fsum[14]}}, fsum[14:7]};
        3'd4:    fmod10 = {fsum[14], fsum[14:6]};
        3'd5:    fmod10 = fsum[14:5];
        3'd6:    fmod10 = fsum[13:4];
        3'd7:    fmod10 = fsum[12:3];
        default: fmod10 = 10'd0;
    endcase
    h1n10 = f1n[10:1];                           // FM carrier input: last sample's modulator value / 2
    hv210 = c_alg ? 10'd0 : v2[10:1];            // bass drum carrier input: this sample's modulator / 2
    case (st)
        S_O1: begin
            vsel = 1'b0;
            if (okind == K_HS)                   // high hat
                vidx = {psel, ((lfsr[23] ^ psel) ? 9'h034 : 9'h0d0)};
            else if (okind == K_TT)              // tom
                vidx = o_ph0;
            else
                vidx = o_ph0 + fmod10;
        end
        S_O2: begin
            vsel = 1'b1;
            if (okind == K_HS)                   // snare drum
                vidx = (h_b8 ? 10'h200 : 10'h100) ^ {1'b0, lfsr[23], 8'h00};
            else if (okind == K_TT)              // top cymbal
                vidx = {psel, 9'h100};
            else if (okind == K_FM)
                vidx = o_ph1 + h1n10;
            else
                vidx = o_ph1;
        end
        default: begin                           // S_O3: bass drum carrier
            vsel = 1'b1;
            vidx = o_ph1 + hv210;
        end
    endcase
    vatt = vsel ? o_att1 : o_att0;
    vtl  = vsel ? o_tl1 : o_tl0;
    vam  = vsel ? o_am1 : o_am0;
    vws  = vsel ? o_ws1 : o_ws0;
    vam10 = vam ? {4'd0, lfo_am} : 10'd0;
end

fmsv_op u_op (
    .clk(clk), .idx(vidx), .ws(vws), .att(vatt), .inv(1'b0), .tl(vtl), .am(vam10), .noise(1'b0), .nst(1'b0), .val(v2)
);

// channel results (operator values >> 1; rhythm channels x 2), widened to the accumulator
logic signed [12:0] t2, tf;
logic signed [13:0] tsum;
logic signed [17:0] add_fm, add_add, add_r, add_b;

always_comb begin
    t2      = v2[13:1];
    tf      = f1n[13:1];
    tsum    = {va[12], va} + {t2[12], t2};
    add_fm  = {{5{t2[12]}}, t2};
    add_add = {{5{t2[12]}}, t2} + {{5{tf[12]}}, tf};
    add_r   = {{3{tsum[13]}}, tsum, 1'b0};
    add_b   = {{4{t2[12]}}, t2, 1'b0};
end

// output: MAME's roundtrip_fp (YM3014 3.10 floating point), fmsv_fp
logic signed [19:0] acc20;
logic signed [15:0] fp_o;
logic        unused_bits;

assign acc20 = {{2{acc[17]}}, acc} + {{7{ab_out[12]}}, ab_out};
assign ab_pop = (st == S_FIN);

fmsv_fp u_fp (.x(acc20), .y(fp_o));

// bits computed but not needed (the low bits of the feedback sum, the unused register bits)
assign unused_bits = ^{fsum[2:0], rd_n, e_invn, e_dpn, e_phz2, f20[31:22], f40[31:22], f60[31:22], f80[31:22], fe0[31:22], opflag[31:22],
                       chflag[15:9], am_tri[13], am_tri[6:0], cps20[19:17]};

// ---------------------------------------------------------------------------------------------------------------
// RAM ports
// ---------------------------------------------------------------------------------------------------------------
logic [19:0] p_ph;
logic        go_out, endc;
logic [2:0]  kind;

always_comb begin
    p_ph  = w_ph + c_step;
    if (st == S_GLB)
        op_ra = op_off(4'd0, 1'b0);
    else if (st == S_P && !opi)
        op_ra = op_off(ch_cur, 1'b1);
    else
        op_ra = op_off(ch_cur + 4'd1, 1'b0);
    op_we = (st == S_P);
    op_wa = op_off(ch_cur, opi);
    op_wd = {p_ph, w_att, w_st, w_key};
    ch_ra = (st == S_GLB) ? 4'd0 : ch_cur + 4'd1;
    ch_wa = ch_cur;
    ch_wd = {f1n, fin};
    // this channel's output path
    go_out = prep ? (actb[0] | actb[1]) : active[ch_cur];
    if (rhy && ch_cur == 4'd6)
        kind = K_BD;
    else if (rhy && ch_cur == 4'd7)
        kind = K_HS;
    else if (rhy && ch_cur == 4'd8)
        kind = K_TT;
    else
        kind = c_alg ? K_ADD : K_FM;
    // the channel is done (state written back, next channel or the end)
    endc = (st == S_P && opi && (!go_out || kind == K_HS)) || (st == S_O4 && okind != K_BD && !pass7) || (st == S_O5);
    ch_we = endc;
end

// ---------------------------------------------------------------------------------------------------------------
// sequencer
// ---------------------------------------------------------------------------------------------------------------
logic        csm_aw;                             // register 08 bit 7 after this queue entry's write (CSM check)

always_comb begin
    am_tri = (amc < 14'd6720) ? amc : (14'd13503 - amc);
    csm_aw = qhead[19] ? 1'b0 : r08[1];
    if (qhead[18] && qhead[15:8] == 8'h08)
        csm_aw = qhead[7];
end

always_ff @(posedge clk) begin
    sample_ce <= 1'b0;
    if (rst) begin
        st        <= S_IDLE;
        wse       <= 1'b0;
        r08       <= 2'd0;
        rbd       <= 8'd0;
        for (int i = 0; i < 9; i = i + 1) begin
            ra0[i] <= 8'd0;
            rb0[i] <= 6'd0;
            rc0[i] <= 4'd0;
        end
        f20       <= '1;
        f40       <= '1;
        f60       <= '1;
        f80       <= '1;
        fe0       <= '1;
        egcnt     <= 14'd0;
        lfsr      <= 24'd1;
        amc       <= 14'd0;
        pmc       <= 13'd0;
        lfo_am    <= 6'd0;
        lfo_pm    <= 5'sd0;
        modified  <= 1'b1;
        pcount    <= 13'd0;
        active    <= 9'h1ff;
        prep      <= 1'b0;
        csm_pend  <= 1'b0;
        csm_after <= 1'b0;
        csm_do    <= 1'b0;
        opflag    <= '1;
        chflag    <= '1;
        ch_cur    <= 4'd0;
        opi       <= 1'b0;
        pass7     <= 1'b0;
        snd       <= 16'sd0;
    end else begin
        if (op_we)
            opflag[op_wa] <= 1'b0;
        if (ch_we)
            chflag[ch_wa] <= 1'b0;
        op_rf <= opflag[op_ra];
        ch_rf <= chflag[ch_ra];
        bf_q  <= {fe0[op_ra], f80[op_ra], f60[op_ra], f40[op_ra], f20[op_ra]};

        case (st)
            S_IDLE: begin
                csm_do <= 1'b0;
                if (csm_do) begin                        // the expiry right after the last tick comes first
                    csm_pend <= 1'b1;
                    modified <= 1'b1;
                end
                if (pop) begin
                    if (qhead[19]) begin                 // /IC: registers and voices reset
                        wse <= 1'b0;
                        r08 <= 2'd0;
                        rbd <= 8'd0;
                        for (int i = 0; i < 9; i = i + 1) begin
                            ra0[i] <= 8'd0;
                            rb0[i] <= 6'd0;
                            rc0[i] <= 4'd0;
                        end
                        f20      <= '1;
                        f40      <= '1;
                        f60      <= '1;
                        f80      <= '1;
                        fe0      <= '1;
                        opflag   <= '1;
                        chflag   <= '1;
                        csm_pend <= 1'b0;
                        modified <= 1'b1;
                    end
                    if (qhead[18]) begin                 // data write (address from the latch at the pins)
                        modified <= 1'b1;
                        case (qhead[15:13])
                            3'd1: f20[qhead[12:8]] <= 1'b0;
                            3'd2: f40[qhead[12:8]] <= 1'b0;
                            3'd3: f60[qhead[12:8]] <= 1'b0;
                            3'd4: f80[qhead[12:8]] <= 1'b0;
                            3'd7: fe0[qhead[12:8]] <= 1'b0;
                            default: ;
                        endcase
                        if (osel && qhead[15:8] == 8'h01)
                            wse <= qhead[5];
                        if (qhead[15:8] == 8'h08)
                            r08 <= qhead[7:6];
                        if (qhead[15:8] == 8'hbd)
                            rbd <= qhead[7:0];
                        if (qhead[15:12] == 4'ha && qhead[11:8] < 4'd9)
                            ra0[qhead[11:8]] <= qhead[7:0];
                        if (qhead[15:12] == 4'hb && qhead[11:8] < 4'd9)
                            rb0[qhead[11:8]] <= qhead[5:0];
                        if (qhead[15:12] == 4'hc && qhead[11:8] < 4'd9)
                            rc0[qhead[11:8]] <= qhead[3:0];
                    end
                    if (qhead[16]) begin                 // sample tick (a timer expiry in its clk comes after it)
                        csm_after <= qhead[17];
                        st        <= S_GLB;
                    end else if (qhead[17] && csm_aw) begin   // timer A expiry in CSM mode
                        csm_pend <= 1'b1;
                        modified <= 1'b1;
                    end
                end
            end

            S_GLB: begin
                prep     <= modified || (pcount >= 13'd4096);
                pcount   <= (modified || (pcount >= 13'd4096)) ? 13'd0 : pcount + 13'd1;
                modified <= 1'b0;
                egcnt    <= egcnt + 14'd1;
                lfsr     <= {lfsr[22:0], lfsr[22] ^ lfsr[8] ^ lfsr[7] ^ lfsr[0]};
                amc      <= (amc >= 14'd13439) ? 14'd0 : amc + 14'd1;
                lfo_am   <= rbd[7] ? am_tri[12:7] : {2'b00, am_tri[12:9]};
                pmc      <= pmc + 13'd1;
                lfo_pm   <= pm_step(pmc[12:10]);
                acc      <= 18'sd0;
                ch_cur   <= 4'd0;
                opi      <= 1'b0;
                pass7    <= 1'b0;
                st       <= S_C;
            end

            S_C: begin
                if (op_rf) begin
                    w_ph  <= 20'd0;
                    w_att <= 10'h3ff;
                    w_st  <= EG_RL;
                    w_key <= 1'b0;
                end else begin
                    w_ph  <= op_rq[32:13];
                    w_att <= op_rq[12:3];
                    w_st  <= op_rq[2:1];
                    w_key <= op_rq[0];
                end
                c_step <= cstep;
                c_tl   <= ctl;
                c_sl4  <= csl4;
                c_ar   <= car;
                c_dr   <= cdr;
                c_sr   <= csr;
                c_rr   <= crr;
                c_am   <= b20[7];
                c_ws   <= cws;
                if (!opi) begin
                    c_fb  <= rc0[ch_cur][3:1];
                    c_alg <= rc0[ch_cur][0];
                    if (ch_rf) begin
                        f0n <= 14'sd0;
                        f1n <= 14'sd0;
                        fin <= 14'sd0;
                    end else begin
                        f0n <= ch_rq[27:14];            // feedback[0] = old feedback[1]
                        f1n <= ch_rq[13:0];             // feedback[1] = old feedback_in
                        fin <= ch_rq[13:0];
                    end
                end
                st <= S_K;
            end

            S_K: begin                                   // key state (fmsv_eg stage 1)
                if (k_phz)
                    w_ph <= 20'd0;
                w_key <= k_key;
                actb[opi] <= k_act;
                st <= S_E;
            end

            S_E: begin
                w_att <= e_att;
                w_st  <= e_st;
                st    <= S_P;
            end

            S_P: begin
                if (!opi) begin
                    o_att0 <= w_att;
                    o_ph0  <= p_ph[19:10];
                    o_tl0  <= c_tl;
                    o_am0  <= c_am;
                    o_ws0  <= c_ws;
                    if (ch_cur == 4'd7) begin
                        p13  <= {p_ph[17], p_ph[13], p_ph[12]};
                        h_b8 <= p_ph[18];
                    end
                    opi <= 1'b1;
                    st  <= S_C;
                end else begin
                    o_att1 <= w_att;
                    o_ph1  <= p_ph[19:10];
                    o_tl1  <= c_tl;
                    o_am1  <= c_am;
                    o_ws1  <= c_ws;
                    if (ch_cur == 4'd8)
                        psel <= (p13[0] ^ p13[2]) | p13[1] | (p_ph[15] ^ p_ph[13]);
                    act_new[ch_cur] <= actb[0] | actb[1];
                    okind <= kind;
                    if (kind == K_HS) begin             // rhythm channel 7: output after channel 8 (phase select)
                        h_att0 <= o_att0;
                        h_tl0  <= o_tl0;
                        h_am0  <= o_am0;
                        h_ws0  <= o_ws0;
                        h_att1 <= w_att;
                        h_tl1  <= c_tl;
                        h_am1  <= c_am;
                        h_ws1  <= c_ws;
                        h_act  <= go_out;
                    end else if (go_out)
                        st <= S_O1;
                end
            end

            S_O1: st <= S_O2;
            S_O2: st <= S_O3;

            S_O3: begin
                if (okind == K_HS || okind == K_TT)
                    va <= v2[13:1];
                else
                    fin <= v2;
                st <= S_O4;
            end

            S_O4: begin
                case (okind)
                    K_FM:    acc <= acc + add_fm;
                    K_ADD:   acc <= acc + add_add;
                    K_BD:    ;
                    default: acc <= acc + add_r;
                endcase
                if (okind == K_BD)
                    st <= S_O5;
                else if (pass7)
                    st <= S_FIN;
            end

            S_O5: acc <= acc + add_b;

            S_FIN: begin
                snd       <= fp_o;
                sample_ce <= 1'b1;
                if (prep)
                    active <= act_new;
                if (prep)
                    csm_pend <= 1'b0;
                csm_do <= csm_after && r08[1];
                st <= S_IDLE;
            end

            default: st <= S_IDLE;
        endcase

        // the end of a channel: next channel, the held channel 7 rhythm output, or the end of the sample
        if (endc) begin
            if (ch_cur == 4'd8) begin
                if (rhy && h_act) begin
                    o_att0 <= h_att0;
                    o_tl0  <= h_tl0;
                    o_am0  <= h_am0;
                    o_ws0  <= h_ws0;
                    o_att1 <= h_att1;
                    o_tl1  <= h_tl1;
                    o_am1  <= h_am1;
                    o_ws1  <= h_ws1;
                    okind  <= K_HS;
                    pass7  <= 1'b1;
                    st     <= S_O1;
                end else
                    st <= S_FIN;
            end else begin
                ch_cur <= ch_cur + 4'd1;
                opi    <= 1'b0;
                st     <= S_C;
            end
        end
    end
end

endmodule

// ---------------------------------------------------------------------------------------------------------------
// ym3526sv_adpcmb: the Y8950's ADPCM-B unit, its external memory port, the 4-bit I/O port and the keyboard ports
// (TYPE 3 only; instantiated by ym3526sv). MAME ymfm_adpcm.cpp adpcm_b_channel / adpcm_b_registers and ymfm_opl.cpp
// y8950::write_data / read_data, at the pins and in real time: every event of a clk is applied in that clk, in the
// order: memory read data arriving, /IC, the write or the read, the sample tick. The memory port works on its own
// (requests complete later); the data a pending read brings is merged when it arrives (see README "Y8950").
// ---------------------------------------------------------------------------------------------------------------
/* verilator lint_off DECLFILENAME */
module ym3526sv_adpcmb (
    input  logic               clk,
    input  logic               rst,
    input  logic               ev_rs,           // /IC falling edge in this clk (y8950::reset: ADPCM-B registers + channel)
    input  logic               ev_dw,           // data write in this clk (to the address in addr)
    input  logic               ev_rd,           // data-port read (A0 = 1) in this clk
    input  logic               ev_tk,           // sample tick in this clk (adpcm_b_channel::clock)
    input  logic         [7:0] addr,            // address latch
    input  logic         [7:0] wd,              // data of the write
    input  logic               w04,             // the write is to register 04 (IRQ RST / flag resets in wd)
    input  logic               rds,             // status read in this clk
    input  logic               msk_eos,         // register 04 bit 4 after this clk's write (EOS mask)
    input  logic               msk_brdy,        // register 04 bit 3 after this clk's write (BUF RDY mask)
    output logic               f_eos,           // IRQ SOURCES (ym3526sv): latched EOS interrupt flag
    output logic               f_brdy,          // IRQ SOURCES (ym3526sv): latched BUF RDY interrupt flag
    output logic         [7:0] rdat,            // data-port read value (DATA-PORT READ MAP below)
    output logic               s_eos,           // status bit 4 EOS
    output logic               s_brdy,          // status bit 3 BUF RDY
    output logic               s_play,          // status bit 0 PCM BSY (playing)
    input  logic               pop,             // the sample computation takes the oldest ADPCM output
    output logic signed [12:0] aout,            // ADPCM output of that tick (level applied, ymfm rshift 3)
    output logic               err,             // sticky: memory / sample contract violated (see README)
    output logic               mem_req,
    output logic               mem_we,
    output logic        [20:0] mem_a,
    output logic         [7:0] mem_wd,
    input  logic               mem_ack,
    input  logic         [7:0] mem_rd,
    input  logic         [7:0] kb_in,
    output logic         [7:0] kb_out,
    output logic               kb_we,
    input  logic         [3:0] io_in,
    output logic         [3:0] io_out,
    output logic         [3:0] io_dir,
    output logic               io_we
);

localparam logic [14:0] STEP_MIN = 15'd127;
localparam logic [14:0] STEP_MAX = 15'd24576;

// buffer append (ymfm append_buffer_byte): data << (24 - 4 * nibbles), the shift count taken mod 32
function automatic [31:0] ab_app(input [31:0] b, input [2:0] n, input [7:0] d);
    logic [4:0] s;
    s      = 5'd24 - {n, 2'b00};
    ab_app = b | ({24'd0, d} << s);
endfunction

// ymfm advance_address: {end hit, next address}; at the last byte of a unit: the end address stops (address kept),
// the limit (0xFFFF on the Y8950: ADPCM-B registers 0x0C / 0x0D are never written) wraps to 0
function automatic [24:0] ab_adv(input [23:0] c, input u5, input [15:0] ue);
    logic        lo;
    logic [21:0] un;
    lo = u5 ? (c[4:0] == 5'h1f) : (c[1:0] == 2'b11);
    un = u5 ? {3'd0, c[23:5]} : c[23:2];
    if (lo && (un == {6'd0, ue}))
        ab_adv = {1'b1, c};
    else if (lo && (un == 22'h00ffff))
        ab_adv = {1'b0, 24'd0};
    else
        ab_adv = {1'b0, c + 24'd1};
endfunction

// step scale x 64: 0.9, 0.9, 0.9, 0.9, 1.2, 1.6, 2.0, 2.4
function automatic [7:0] ab_scale(input [2:0] a);
    case (a)
        3'd4:    ab_scale = 8'd77;
        3'd5:    ab_scale = 8'd102;
        3'd6:    ab_scale = 8'd128;
        3'd7:    ab_scale = 8'd153;
        default: ab_scale = 8'd57;
    endcase
endfunction

// pending memory read data placed into the buffer: (data << sh) & 0xFFFFFFFF, sh 0..63
function automatic [31:0] ab_put(input [7:0] d, input [5:0] sh);
    ab_put = sh[5] ? 32'd0 : ({24'd0, d} << sh[4:0]);
endfunction

// registers (ADPCM-B register: Y8950 address): 00: 07 (only the bits ymfm reads), 01: 08 bits 1:0, 02 / 03: 09 / 0A,
// 04 / 05: 0B / 0C, 08: 0F, 09 / 0A: 10 / 11, 0B: 12
logic        exe, rec, ext, rep, rsf;           // 07 bit 7 START, 6 REC, 5 MEMDATA, 4 REPEAT, 0 RESET
logic [1:0]  r1;                                // 08 bit 1 64K (8-bit DRAM), bit 0 ROM
logic [15:0] sta, stp, dn;                      // start, stop (end), delta-N
logic [7:0]  cpd, lvl;                          // CPU data / buffer, level
// channel state
logic        eos, brdy, play, drain, iplay, supp;   // status: EOS, BRDY, PLAYING, internal drain / playing / suppress
logic [31:0] buff;                              // nibble buffer, left-justified
logic [2:0]  nib;                               // nibbles in it
logic [15:0] pos;                               // fractional position
logic [23:0] cur;                               // current address
logic        curl;                              // 1 = ymfm LATCH_ADDRESS (latch at the next access)
logic signed [15:0] acc, aout_c, prv;           // accumulator, output, previous output
logic [14:0] step;                              // ADPCM step
// memory: one read and one write slot; a read slot carries where its byte goes when it arrives
logic        rv, rpb, rpc;                      // read pending; its byte still goes into the buffer / CPU data
logic [20:0] ra;
logic [5:0]  rsh;                               // buffer bit position of the pending byte (0..63; >= 32 = gone)
logic        wv;                                // write pending
logic [20:0] wa;
logic [7:0]  wdt;
logic        preq, pwe;                         // port: a request in flight (read / write)
logic [20:0] pa;
logic [7:0]  pwd;
// ports
logic [3:0]  ddr, iout;
logic [7:0]  kbo;
// interrupt flags (IRQ SOURCES in ym3526sv): EOS / BUF RDY, OPL-style latches
logic        fe, fb;
logic        a_fe, a_fb, w_fe, w_fb, x_eos, x_brdy, n_fe, n_fb;

// ---------------------------------------------------------------------------------------------------------------
// next state
// ---------------------------------------------------------------------------------------------------------------
logic        arr;
// stage A: arrival + /IC
logic        a_exe, a_rec, a_ext, a_rep, a_rsf;
logic [1:0]  a_r1;
logic [15:0] a_sta, a_stp, a_dn;
logic [7:0]  a_cpd, a_lvl;
logic        a_eos, a_brdy, a_play, a_drain, a_iplay, a_supp;
logic [31:0] a_buf;
logic [2:0]  a_nib;
logic [15:0] a_pos;
logic [23:0] a_cur;
logic        a_curl;
logic signed [15:0] a_acc, a_out, a_prv;
logic [14:0] a_step;
logic        a_rv, a_rpb, a_rpc, a_wv;
// stage W: the write's register and light channel effects (w_*), or a heavy access (hv)
logic        w_exe, w_rec, w_ext, w_rep, w_rsf;
logic [1:0]  w_r1;
logic [15:0] w_sta, w_stp, w_dn;
logic [7:0]  w_cpd, w_lvl;
logic        w_eos, w_brdy, w_play, w_drain, w_iplay, w_supp;
logic [31:0] w_buf;
logic [2:0]  w_nib;
logic [15:0] w_pos;
logic [23:0] w_cur;
logic        w_curl;
logic signed [15:0] w_acc, w_out;
logic [14:0] w_step;
logic        w_rpb, w_rpc;
logic        hv, wrec;
logic [7:0]  n_kbo;
logic [3:0]  n_ddr, n_iout;
logic        n_kbw, n_iow;
// shared address logic (on the registers after the write)
logic        sh5;
logic [23:0] ssh, latv;
logic [24:0] advA, advL;
// heavy: write_ram / read_ram
logic        h_eos, h_brdy, h_drain, h_supp, h_curl, xrd;
logic [31:0] h_buf;
logic [2:0]  h_nib;
logic [23:0] h_cur, h_cin;
logic [24:0] h_adv;
logic        h_rnew, h_wnew, h_cons;
logic [20:0] h_ra, h_wa;
logic [5:0]  h_rsh;
// tick
logic        t_eos, t_brdy, t_iplay, t_curl, tcar, t_cons;
logic [31:0] t_buf;
logic [2:0]  t_nib;
logic [15:0] t_pos;
logic [23:0] t_cur, t_cin;
logic [24:0] t_adv;
logic signed [15:0] t_acc, t_out, t_prv;
logic [14:0] t_step;
logic        t_rnew;
logic [20:0] t_ra;
logic [5:0]  t_rsh;
logic [4:0]  t_sh5b;
// decode of the buffer's top nibble
logic [3:0]  dnib, dodd;
logic [18:0] dprod;
logic [15:0] ddel;
logic signed [17:0] dsum;
logic signed [15:0] dacc;
logic [22:0] dsp;
logic [16:0] dsp6;
logic [14:0] dstep;
// read value (DATA-PORT READ MAP)
logic [31:0] rb1;
logic [2:0]  rn1;
logic [7:0]  rtop;
// next
logic        n_exe, n_rec, n_ext, n_rep, n_rsf;
logic [1:0]  n_r1;
logic [15:0] n_sta, n_stp, n_dn;
logic [7:0]  n_cpd, n_lvl;
logic        n_eos, n_brdy, n_play, n_drain, n_iplay, n_supp;
logic [31:0] n_buf;
logic [2:0]  n_nib;
logic [15:0] n_pos;
logic [23:0] n_cur;
logic        n_curl;
logic signed [15:0] n_acc, n_out, n_prv;
logic [14:0] n_step;
logic        n_rv, n_rpb, n_rpc, n_wv;
logic [20:0] n_ra, n_wa;
logic [5:0]  n_rsh;
logic [7:0]  n_wdt;
logic        n_err;

// decode (adpcm_b_channel::clock): delta = (2 * n + 1) * step / 8, accumulator clamped to 16 bits; step x scale / 64
// clamped to 127..24576
always_comb begin
    dnib  = buff[31:28];
    dodd  = {dnib[2:0], 1'b1};
    dprod = {15'd0, dodd} * {4'd0, step};
    ddel  = dprod[18:3];
    dsum  = {acc[15], acc[15], acc} + (dnib[3] ? -$signed({2'b00, ddel}) : $signed({2'b00, ddel}));
    if (dsum > 18'sd32767)
        dacc = 16'sd32767;
    else if (dsum < -18'sd32768)
        dacc = -16'sd32768;
    else
        dacc = dsum[15:0];
    dsp   = {8'd0, step} * {15'd0, ab_scale(dnib[2:0])};
    dsp6  = dsp[22:6];
    if (dsp6 < {2'b00, STEP_MIN})
        dstep = STEP_MIN;
    else if (dsp6 > {2'b00, STEP_MAX})
        dstep = STEP_MAX;
    else
        dstep = dsp6[14:0];
end

always_comb begin
    arr = preq && !pwe && mem_ack;
    // ---- stage A: memory read data arriving (requested earlier), then /IC (y8950::reset -> adpcm_b_engine::reset)
    {a_exe, a_rec, a_ext, a_rep, a_rsf} = {exe, rec, ext, rep, rsf};
    a_r1 = r1; a_sta = sta; a_stp = stp; a_dn = dn; a_cpd = cpd; a_lvl = lvl;
    {a_eos, a_brdy, a_play, a_drain, a_iplay, a_supp} = {eos, brdy, play, drain, iplay, supp};
    a_buf = buff; a_nib = nib; a_pos = pos; a_cur = cur; a_curl = curl;
    a_acc = acc; a_out = aout_c; a_prv = prv; a_step = step;
    a_rv = rv; a_rpb = rpb; a_rpc = rpc;
    a_wv = wv && !(preq && pwe && mem_ack);
    if (arr) begin
        if (rpb)
            a_buf = a_buf | ab_put(mem_rd, rsh);
        if (rpc)
            a_cpd = mem_rd;
        a_rv = 1'b0;
    end
    if (ev_rs) begin
        {a_exe, a_rec, a_ext, a_rep, a_rsf} = 5'd0;
        a_r1 = 2'd0; a_sta = 16'd0; a_stp = 16'd0; a_dn = 16'd0; a_cpd = 8'd0; a_lvl = 8'd0;
        {a_eos, a_brdy, a_play, a_drain, a_iplay, a_supp} = 6'b010000;
        a_buf = 32'd0; a_nib = 3'd0; a_pos = 16'd0; a_cur = 24'd0; a_curl = 1'b0;
        a_acc = 16'sd0; a_out = 16'sd0; a_prv = 16'sd0; a_step = STEP_MIN;
        a_rpb = 1'b0; a_rpc = 1'b0;
    end

    // ---- stage W: the write (y8950::write_data, adpcm_b_engine::write: register first, then the channel)
    {w_exe, w_rec, w_ext, w_rep, w_rsf} = {a_exe, a_rec, a_ext, a_rep, a_rsf};
    w_r1 = a_r1; w_sta = a_sta; w_stp = a_stp; w_dn = a_dn; w_cpd = a_cpd; w_lvl = a_lvl;
    {w_eos, w_brdy, w_play, w_drain, w_iplay, w_supp} = {a_eos, a_brdy, a_play, a_drain, a_iplay, a_supp};
    w_buf = a_buf; w_nib = a_nib; w_pos = a_pos; w_cur = a_cur; w_curl = a_curl;
    w_acc = a_acc; w_out = a_out; w_step = a_step;
    w_rpb = a_rpb; w_rpc = a_rpc;
    n_kbo = kbo; n_ddr = ddr; n_iout = iout; n_kbw = 1'b0; n_iow = 1'b0;
    hv   = 1'b0;
    wrec = 1'b0;
    if (ev_dw) begin
        case (addr)
            8'h04: if (wd[4]) w_eos = 1'b0;                       // IRQ control: bit 4 clears EOS
            8'h06: begin n_kbo = wd; n_kbw = 1'b1; end             // keyboard out
            8'h07: begin
                {w_exe, w_rec, w_ext, w_rep, w_rsf} = {wd[7], wd[6], wd[5], wd[4], wd[0]};
                if (wd[0]) begin                                   // reset: stop, hold the output, keep PLAYING
                    if (a_iplay)
                        w_eos = 1'b1;
                    w_brdy  = 1'b1;
                    w_iplay = 1'b0;
                end else begin
                    w_brdy  = 1'b1;
                    w_play  = 1'b0;
                    w_drain = 1'b0;
                    w_iplay = 1'b0;
                    w_supp  = 1'b0;
                    w_curl  = 1'b1;
                    if (wd[7]) begin                               // start
                        w_buf   = 32'd0;
                        w_nib   = 3'd0;
                        w_pos   = 16'd0;
                        w_acc   = 16'sd0;
                        w_step  = STEP_MIN;
                        w_out   = 16'sd0;
                        w_play  = 1'b1;
                        w_iplay = 1'b1;
                        w_eos   = 1'b0;
                        w_rpb   = 1'b0;                            // a byte still on its way no longer goes in
                    end
                end
            end
            8'h08: w_r1 = wd[1:0];
            8'h09: w_sta[7:0]  = wd;
            8'h0a: w_sta[15:8] = wd;
            8'h0b: w_stp[7:0]  = wd;
            8'h0c: w_stp[15:8] = wd;
            8'h0f: begin
                w_cpd = wd;
                w_rpc = 1'b0;                                      // a later CPU byte wins over a byte on its way
                if (a_exe) begin
                    if (!a_rec && !a_ext)
                        w_brdy = 1'b0;                             // CPU-driven playback: byte taken at the next fetch
                end else begin
                    hv   = 1'b1;                                   // record + external: write_ram, else read_ram
                    wrec = a_ext && a_rec;
                end
            end
            8'h10: w_dn[7:0]  = wd;
            8'h11: w_dn[15:8] = wd;
            8'h12: w_lvl = wd;
            8'h18: n_ddr = wd[3:0];                                // I/O direction
            8'h19: begin n_iout = wd[3:0] & ddr; n_iow = 1'b1; end // I/O data (output bits only)
            default: ;
        endcase
    end
    if (ev_rd && addr == 8'h0f && !a_exe && !a_rec && a_ext)
        hv = 1'b1;                                                 // a read of ADPCM memory (read_ram)

    // ---- shared address logic (registers after the write)
    sh5  = w_r1[0] | w_r1[1];                                      // ROM or 8-bit DRAM: 32-byte units, else 4
    ssh  = sh5 ? {3'd0, w_sta, 5'd0} : {6'd0, w_sta, 2'd0};
    latv = w_ext ? ssh : 24'd0;                                    // latch_addresses
    advA = ab_adv(w_cur, sh5, w_stp);
    advL = ab_adv(latv, sh5, w_stp);

    // ---- heavy: write_ram (record) and / or read_ram, on the state after the write
    h_eos = w_eos; h_brdy = w_brdy; h_drain = w_drain; h_supp = w_supp; h_curl = w_curl;
    h_buf = w_buf; h_nib = w_nib; h_cur = w_cur;
    h_rnew = 1'b0; h_wnew = 1'b0; h_cons = 1'b0;
    h_ra = 21'd0; h_wa = 21'd0; h_rsh = 6'd0;
    h_cin = 24'd0; h_adv = 25'd0;
    xrd = 1'b1;
    if (wrec) begin
        if (!w_supp) begin
            h_cin  = w_curl ? latv : w_cur;
            h_adv  = w_curl ? advL : advA;
            h_wnew = 1'b1;
            h_wa   = h_cin[20:0];
            h_brdy = 1'b1;
            h_curl = 1'b0;
            h_cur  = h_adv[23:0];
            if (h_adv[24]) begin                                   // end: EOS, back to latching; repeat suppresses
                h_eos  = 1'b1;
                h_curl = 1'b1;
                if (w_rep)
                    h_supp = 1'b1;
            end
        end
        xrd = h_supp;
        if (h_supp) begin
            h_buf = {8'd0, wd, 16'd0};
            h_nib = 3'd4;
        end
    end
    if (xrd) begin
        h_cons = 1'b1;
        if (h_curl) begin                                          // first read: pad to 2 bytes with the CPU data
            h_drain = 1'b0;
            if (h_nib < 3'd4) begin
                h_buf = ab_app(h_buf, h_nib, w_cpd);
                h_nib = h_nib + 3'd2;
                if (h_nib < 3'd4) begin
                    h_buf = ab_app(h_buf, h_nib, w_cpd);
                    h_nib = h_nib + 3'd2;
                end
            end
        end
        h_buf  = {h_buf[23:0], 8'd0};
        h_nib  = (h_nib > 3'd2) ? (h_nib - 3'd2) : 3'd0;
        h_brdy = 1'b1;
        if (h_drain) begin
            if (h_nib == 3'd0) begin                               // drained: end of sample
                h_eos   = 1'b1;
                h_drain = 1'b0;
                if (w_rep) begin                                   // repeat: a dummy byte, fetch from the start
                    h_buf  = ab_app(h_buf, 3'd0, w_cpd);
                    h_nib  = 3'd2;
                    h_cur  = ssh;
                    h_curl = 1'b0;
                    if (w_ext) begin
                        h_rnew = 1'b1;
                        h_ra   = ssh[20:0];
                        h_rsh  = 6'd16;
                        h_nib  = 3'd4;
                        h_cur  = advL[23:0];                       // (ext: ssh = latv)
                    end
                end else
                    h_curl = 1'b1;
            end
        end else begin                                             // request_data
            h_cin  = h_curl ? latv : h_cur;
            h_adv  = h_curl ? advL : advA;
            h_curl = 1'b0;
            h_cur  = h_cin;
            if (w_ext) begin
                h_rnew = 1'b1;
                h_ra   = h_cin[20:0];
                h_rsh  = {1'b0, 5'd24 - {h_nib, 2'b00}};
                h_nib  = h_nib + 3'd2;
                h_cur  = h_adv[23:0];
                if (h_adv[24])
                    h_drain = 1'b1;
            end
        end
    end

    // ---- tick (adpcm_b_channel::clock) on the state after the write (a heavy access implies START = 0: idle tick)
    t_eos = w_eos; t_brdy = w_brdy; t_iplay = w_iplay; t_curl = w_curl;
    t_buf = w_buf; t_nib = w_nib; t_pos = w_pos; t_cur = w_cur;
    t_acc = w_acc; t_out = w_out; t_prv = a_prv; t_step = w_step;
    t_rnew = 1'b0; t_ra = 21'd0; t_rsh = 6'd0; t_cons = 1'b0;
    t_cin = 24'd0; t_adv = 25'd0; t_sh5b = 5'd0;
    tcar = 1'b0;
    if (!w_exe || w_rec || !w_iplay) begin
        t_prv   = w_out;
        t_pos   = 16'd0;
        t_iplay = 1'b0;
    end else begin
        {tcar, t_pos} = {1'b0, w_pos} + {1'b0, w_dn};
        if (tcar) begin
            if (w_nib != 3'd0) begin
                t_cons = 1'b1;
                t_buf  = {w_buf[27:0], 4'd0};
                t_nib  = w_nib - 3'd1;
                t_acc  = dacc;
                t_step = dstep;
                t_prv  = w_out;
                t_out  = dacc;
                if (t_nib == 3'd0) begin                           // drained: repeat point or end of sample
                    t_acc  = 16'sd0;
                    t_step = STEP_MIN;
                    t_eos  = 1'b1;
                    if (!w_rep)
                        t_iplay = 1'b0;
                end
            end
            if (t_iplay && t_nib < 3'd3) begin                     // request_data
                t_cin  = w_curl ? latv : w_cur;
                t_adv  = w_curl ? advL : advA;
                t_curl = 1'b0;
                t_cur  = t_cin;
                if (!w_ext) begin                                  // CPU-driven: take the byte if one was written
                    if (!w_brdy) begin
                        t_buf = ab_app(t_buf, t_nib, w_cpd);
                        t_nib = t_nib + 3'd2;
                    end
                    t_brdy = 1'b1;
                end else begin
                    t_rnew = 1'b1;
                    t_ra   = t_cin[20:0];
                    t_sh5b = 5'd24 - {t_nib, 2'b00};
                    t_rsh  = {1'b0, t_sh5b};
                    t_nib  = t_nib + 3'd2;
                    t_cur  = t_adv[23:0];
                    if (t_adv[24]) begin                           // end: the last 3 nibbles are not played
                        t_buf = {t_buf[19:0], 12'd0};
                        t_nib = (t_nib > 3'd3) ? (t_nib - 3'd3) : 3'd0;
                        t_rsh = {1'b0, t_sh5b} + 6'd12;
                        if (w_rep)
                            t_cur = latv;
                    end
                end
            end
        end
    end

    // ---- select
    {n_exe, n_rec, n_ext, n_rep, n_rsf} = {w_exe, w_rec, w_ext, w_rep, w_rsf};
    n_r1 = w_r1; n_sta = w_sta; n_stp = w_stp; n_dn = w_dn; n_cpd = w_cpd; n_lvl = w_lvl;
    n_play = w_play; n_rpb = w_rpb; n_rpc = w_rpc;
    n_acc = w_acc; n_out = w_out; n_step = w_step; n_prv = a_prv;
    n_rv = a_rv; n_ra = ra; n_rsh = rsh;
    n_wv = a_wv; n_wa = wa; n_wdt = wdt;
    n_err = 1'b0;
    if (hv) begin
        n_eos = h_eos; n_brdy = h_brdy; n_drain = h_drain; n_supp = h_supp; n_curl = h_curl;
        n_buf = h_buf; n_nib = h_nib; n_cur = h_cur;
        n_iplay = w_iplay; n_pos = w_pos;
        if (ev_tk) begin                                           // idle tick
            n_prv   = w_out;
            n_pos   = 16'd0;
            n_iplay = 1'b0;
        end
        if (h_wnew) begin
            n_err = n_err | a_wv;
            n_wv  = 1'b1;
            n_wa  = h_wa;
            n_wdt = wd;
        end
        if (h_rnew) begin
            n_err = n_err | a_rv;
            n_rv  = 1'b1;
            n_ra  = h_ra;
            n_rsh = h_rsh;
            n_rpb = 1'b1;
            n_rpc = 1'b1;
        end
        if (h_cons && rv && rpb)                                   // the buffer was needed before its byte came
            n_err = 1'b1;                                          // (a byte must arrive at least 1 clk earlier)
    end else if (ev_tk) begin
        n_eos = t_eos; n_brdy = t_brdy; n_drain = w_drain; n_supp = w_supp; n_curl = t_curl;
        n_buf = t_buf; n_nib = t_nib; n_cur = t_cur;
        n_iplay = t_iplay; n_pos = t_pos;
        n_acc = t_acc; n_out = t_out; n_step = t_step; n_prv = t_prv;
        if (t_rnew) begin
            n_err = n_err | a_rv;
            n_rv  = 1'b1;
            n_ra  = t_ra;
            n_rsh = t_rsh;
            n_rpb = 1'b1;
            n_rpc = 1'b1;
        end
        if (t_cons && rv && rpb)                                   // (the decode reads the registered buffer)
            n_err = 1'b1;
    end else begin
        n_eos = w_eos; n_brdy = w_brdy; n_drain = w_drain; n_supp = w_supp; n_curl = w_curl;
        n_buf = w_buf; n_nib = w_nib; n_cur = w_cur;
        n_iplay = w_iplay; n_pos = w_pos;
    end
    if (!n_rv) begin
        n_rpb = 1'b0;
        n_rpc = 1'b0;
    end
end

// interrupt flags (IRQ SOURCES in ym3526sv: the OPL timer-flag rules), in the clk's event order: /IC (power-on values),
// the write to 04 (bit 7 IRQ RST: both; else bit 4 / 3 reset EOS / BUF RDY, as bits 6 / 5 reset T1 / T2), the write's
// or read's ADPCM-B flag changes (a rise sets the flag, masked or not; a fall clears it), a status read (clears the
// masked flags), the tick's ADPCM-B flag changes
always_comb begin
    a_fe = fe;
    a_fb = fb;
    if (ev_rs) begin
        a_fe = 1'b0;
        a_fb = 1'b1;
    end
    w_fe = a_fe;
    w_fb = a_fb;
    if (w04) begin
        if (wd[7] || wd[4])
            w_fe = 1'b0;
        if (wd[7] || wd[3])
            w_fb = 1'b0;
    end
    x_eos  = hv ? h_eos : w_eos;                                   // ADPCM-B flags after the write / read
    x_brdy = hv ? h_brdy : w_brdy;
    if (a_eos && !x_eos)
        w_fe = 1'b0;
    else if (!a_eos && x_eos)
        w_fe = 1'b1;
    if (a_brdy && !x_brdy)
        w_fb = 1'b0;
    else if (!a_brdy && x_brdy)
        w_fb = 1'b1;
    if (rds) begin
        w_fe = w_fe & ~msk_eos;
        w_fb = w_fb & ~msk_brdy;
    end
    n_fe = w_fe;                                                   // then the tick (n_* = after it)
    n_fb = w_fb;
    if (x_eos && !n_eos)
        n_fe = 1'b0;
    else if (!x_eos && n_eos)
        n_fe = 1'b1;
    if (x_brdy && !n_brdy)
        n_fb = 1'b0;
    else if (!x_brdy && n_brdy)
        n_fb = 1'b1;
end

assign f_eos  = fe;
assign f_brdy = fb;

// ---------------------------------------------------------------------------------------------------------------
// DATA-PORT READ MAP (A0 = 1) -- owner decision 2026-12-02: the datasheet (Yamaha No.85-10 p.7): readable 05 Key
// Board IN, 0F ADPCM-DATA (= ymfm adpcm_b_channel::read(8): ADPCM memory through read_ram, else 0), 19 I/O DATA,
// 1A PCM-DATA (ymfm: 0); everything else 0xFF. MAME's y8950::read_data reads ADPCM data at 09 instead of 0F (a typo).
// Fallback (owner 2026-12-13): if the datasheet map fails on hardware, change 8'h0f below to 8'h09 (and the heavy
// read condition `ev_rd && addr == 8'h0f` above) and say so in STATUS.md.
// ---------------------------------------------------------------------------------------------------------------
always_comb begin
    // the byte read_ram would return now: the buffer's top byte, padded with the CPU data on a first read
    rb1 = buff;
    rn1 = nib;
    if (curl && nib < 3'd4) begin
        rb1 = ab_app(rb1, rn1, cpd);
        rn1 = rn1 + 3'd2;
        if (rn1 < 3'd4)
            rb1 = ab_app(rb1, rn1, cpd);
    end
    rtop = rb1[31:24];
    case (addr)
        8'h05:   rdat = kb_in;
        8'h0f:   rdat = (!exe && !rec && ext) ? rtop : 8'h00;
        8'h19:   rdat = {4'd0, io_in};
        8'h1a:   rdat = 8'h00;
        default: rdat = 8'hff;
    endcase
end

// ---------------------------------------------------------------------------------------------------------------
// state, memory port (one request in flight; writes before reads), ports
// ---------------------------------------------------------------------------------------------------------------
always_ff @(posedge clk) begin
    kb_we <= 1'b0;
    io_we <= 1'b0;
    if (rst) begin
        {exe, rec, ext, rep, rsf} <= 5'd0;
        r1 <= 2'd0; sta <= 16'd0; stp <= 16'd0; dn <= 16'd0; cpd <= 8'd0; lvl <= 8'd0;
        {eos, brdy, play, drain, iplay, supp} <= 6'b010000;
        buff <= 32'd0; nib <= 3'd0; pos <= 16'd0; cur <= 24'd0; curl <= 1'b0;
        acc <= 16'sd0; aout_c <= 16'sd0; prv <= 16'sd0; step <= STEP_MIN;
        rv <= 1'b0; rpb <= 1'b0; rpc <= 1'b0; ra <= 21'd0; rsh <= 6'd0;
        wv <= 1'b0; wa <= 21'd0; wdt <= 8'd0;
        preq <= 1'b0; pwe <= 1'b0; pa <= 21'd0; pwd <= 8'd0;
        ddr <= 4'd0; iout <= 4'd0; kbo <= 8'd0;
        fe <= 1'b0; fb <= 1'b1;
    end else begin
        {exe, rec, ext, rep, rsf} <= {n_exe, n_rec, n_ext, n_rep, n_rsf};
        r1 <= n_r1; sta <= n_sta; stp <= n_stp; dn <= n_dn; cpd <= n_cpd; lvl <= n_lvl;
        {eos, brdy, play, drain, iplay, supp} <= {n_eos, n_brdy, n_play, n_drain, n_iplay, n_supp};
        buff <= n_buf; nib <= n_nib; pos <= n_pos; cur <= n_cur; curl <= n_curl;
        acc <= n_acc; aout_c <= n_out; prv <= n_prv; step <= n_step;
        rv <= n_rv; rpb <= n_rpb; rpc <= n_rpc; ra <= n_ra; rsh <= n_rsh;
        wv <= n_wv; wa <= n_wa; wdt <= n_wdt;
        ddr <= n_ddr; iout <= n_iout; kbo <= n_kbo;
        fe <= n_fe; fb <= n_fb;
        kb_we <= n_kbw;
        io_we <= n_iow;
        if (preq) begin
            if (mem_ack)
                preq <= 1'b0;                                      // done; low for at least one clk
        end else if (wv) begin
            preq <= 1'b1;
            pwe  <= 1'b1;
            pa   <= wa;
            pwd  <= wdt;
        end else if (rv) begin
            preq <= 1'b1;
            pwe  <= 1'b0;
            pa   <= ra;
        end
    end
end

assign mem_req = preq;
assign mem_we  = pwe;
assign mem_a   = pa;
assign mem_wd  = pwd;
assign kb_out  = kbo;
assign io_out  = iout;
assign io_dir  = ddr;
assign s_eos   = eos;
assign s_brdy  = brdy;
assign s_play  = play;

// ---------------------------------------------------------------------------------------------------------------
// output (adpcm_b_channel::output, from the state right after each tick): linear interpolation
// (prev x (0x10000 - pos) + out x pos) >> 16 = (prev << 16 + (out - prev) x pos) >> 16, then x level >> (8 + 3);
// two multiplies, pipelined over 3 clk; a 2-entry FIFO hands the values to the sample computation in tick order
// ---------------------------------------------------------------------------------------------------------------
logic               t1, t2, t3;
logic signed [33:0] m1, isum;
logic signed [15:0] p_prv, ip;
logic [7:0]         p_lvl;
logic signed [24:0] m2;
logic signed [12:0] fq [0:1];
logic               fw, fr;
logic [1:0]         fcnt;
logic               ferr, errq;

always_comb begin
    isum = $signed({p_prv[15], p_prv[15], p_prv, 16'd0}) + m1;
    ip   = isum[31:16];
    ferr = (t3 && fcnt == 2'd2 && !pop) || (pop && fcnt == 2'd0);
end

always_ff @(posedge clk) begin
    if (rst) begin
        t1    <= 1'b0;
        t2    <= 1'b0;
        t3    <= 1'b0;
        m1    <= 34'sd0;
        p_prv <= 16'sd0;
        p_lvl <= 8'd0;
        m2    <= 25'sd0;
        fw    <= 1'b0;
        fr    <= 1'b0;
        fcnt  <= 2'd0;
        errq  <= 1'b0;
    end else begin
        t1 <= ev_tk;                                               // the state after the tick
        t2 <= t1;
        t3 <= t2;
        if (t1) begin
            m1    <= $signed({aout_c[15], aout_c} - {prv[15], prv}) * $signed({1'b0, pos});
            p_prv <= prv;
            p_lvl <= lvl;
        end
        if (t2)
            m2 <= ip * $signed({1'b0, p_lvl});
        if (t3 && (fcnt != 2'd2 || pop)) begin
            fq[fw] <= m2[23:11];
            fw     <= ~fw;
        end
        if (pop && fcnt != 2'd0)
            fr <= ~fr;
        if (t3 && !pop && fcnt != 2'd2)
            fcnt <= fcnt + 2'd1;
        else if (!t3 && pop && fcnt != 2'd0)
            fcnt <= fcnt - 2'd1;
        errq <= errq | n_err | ferr;
    end
end

assign aout = (fcnt == 2'd0) ? 13'sd0 : fq[fr];
assign err  = errq;

wire unused_ab = ^{dprod[2:0], dsp[5:0], isum[33:32], isum[15:0], m2[24], m2[10:0]};

endmodule
/* verilator lint_on DECLFILENAME */
