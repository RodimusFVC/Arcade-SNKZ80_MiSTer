//============================================================================
//  board_tb.sv - the real rtl/snkz80_dispatcher.sv driven from C++ (common/mister_sim.h).
//============================================================================
`default_nettype none

module board_tb #(parameter int DDR_LAT = 12)   // DDR3 row latency of the stand-in (make VFLAGS_EXTRA=-GDDR_LAT=n)
(
    input  wire        clk,
    input  wire        reset,
    input  wire  [7:0] in0, in1, in2, in3, in4, in5, in6, in7,
    input  wire [127:0] game_cfg,
    input  wire        crt_flip,
    input  wire  [7:0] variant,
    input  wire  [7:0] core_byte,
    input  wire  [7:0] flags2,

    input  wire [24:0] ioctl_addr,
    input  wire  [7:0] ioctl_dout,
    input  wire        ioctl_wr0,

    output wire  [7:0] video_r, video_g, video_b,
    output wire        video_hblank, video_vblank,
    output wire        ce_pix,
    output wire        video_hs, video_vs,
    output wire signed [15:0] audio,
    output wire signed [15:0] audio_r,

    output wire [15:0] cpu_addr,
    output wire        cpu_m1
);

    assign cpu_addr = 16'd0;
    assign cpu_m1   = 1'b0;

    // DDR3 index-0 image (top level ddr_rom, ROM_DDR = 1); harmless when the dispatcher ties its ddr_* ports off
    wire         row_req, row_rdy, byte_rdy;
    wire  [24:0] row_addr, byte_addr;
    wire  [63:0] row_q;
    wire   [7:0] byte_q;
    ddr_rom_sim #(.LAT(DDR_LAT)) ddr
    (
        .clk(clk), .ioctl_wr0(ioctl_wr0), .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout),
        .row_req(row_req), .row_addr(row_addr), .row_q(row_q), .row_rdy(row_rdy),
        .byte_addr(byte_addr), .byte_q(byte_q), .byte_rdy(byte_rdy)
    );

    snkz80_dispatcher dut
    (
        .clk(clk), .reset(reset), .pause(1'b0), .variant(variant), .core_byte(core_byte), .game_flags2(flags2), .game_cfg(game_cfg), .ce_pix(ce_pix),
        .in_ports({in7, in6, in5, in4, in3, in2, in1, in0}),
        .dials(28'd0),
        .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout), .ioctl_wr0(ioctl_wr0),
        .ddr_row_req(row_req), .ddr_row_addr(row_addr), .ddr_row_q(row_q), .ddr_row_rdy(row_rdy),
        .ddr_byte_en(), .ddr_byte_addr(byte_addr), .ddr_byte_q(byte_q), .ddr_byte_rdy(byte_rdy),
        .crt_flip(crt_flip), .h_adj(4'd0), .v_adj(4'd0),
        .video_r(video_r), .video_g(video_g), .video_b(video_b),
        .video_hs(video_hs), .video_vs(video_vs), .video_hblank(video_hblank), .video_vblank(video_vblank),
        .audio_l(audio), .audio_r(audio_r),
        .hs_address(16'd0), .hs_data_in(8'd0), .hs_data_out(), .hs_write(1'b0)
    );

    // ikari board line-engine probe (sim only): per rendered line, DDR3 rows requested and the clock (from the line
    // start) at which bg / tx / sprite engines were all done; lines still busy at the next line start = overrun.
    // Summary every 60 frames of the run and at the end.
    int ik_rows = 0, ik_rows_max = 0, ik_t = 0, ik_done_max = 0, ik_over = 0, ik_lines = 0, ik_sprites = 0;
    int ik_spr_max = 0, ik_frames = 0;
    logic ik_busy = 1'b0;
    wire  ik_done = dut.ikari.video.b_st == 3'd3 && dut.ikari.video.b_dp == dut.ikari.video.b_wp &&
                    dut.ikari.video.t_st == 3'd0 && dut.ikari.video.s_st == 3'd0 && dut.ikari.video.s_dp == dut.ikari.video.s_wp;
    always_ff @(posedge clk) if (variant == 8'd13 || variant == 8'd14) begin
        ik_t <= ik_t + 1;
        ik_rows <= ik_rows + int'($countones(dut.ikari.video.rq_pulse));
        if (dut.ikari.video.s_req[0]) ik_sprites <= ik_sprites + 1;
        if (ik_busy && ik_done) begin
            ik_busy <= 1'b0;
            if (ik_t > ik_done_max) ik_done_max <= ik_t;
        end
        if (dut.ikari.video.line_go) begin
            if (ik_busy) ik_over <= ik_over + 1;
            if (ik_rows > ik_rows_max) ik_rows_max <= ik_rows;
            if (ik_sprites > ik_spr_max) ik_spr_max <= ik_sprites;
            ik_rows <= 0;
            ik_sprites <= 0;
            ik_t <= 0;
            ik_busy <= dut.ikari.video.go;
            if (dut.ikari.video.go) ik_lines <= ik_lines + 1;
        end
        if (dut.ikari.video.vbl_start) ik_frames <= ik_frames + 1;
        if (dut.ikari.video.vbl_start && ik_frames % 60 == 59)
            $display("ikprobe lines %0d  rows/line max %0d  sprites/line max %0d  done-at max %0d clk (line = 3392)  overruns %0d",
                     ik_lines, ik_rows_max, ik_spr_max, ik_done_max, ik_over);
    end
    // +ymprobe: Y8950 ADPCM byte fetches per second on the ikari board (victroad, variant 14)
    int yp_en = 0;
    initial yp_en = $test$plusargs("ymprobe");
    int yp_n = 0;
    always_ff @(posedge clk) if (variant == 8'd14 && yp_en != 0) begin
        if (dut.ikari.ddr_byte_en && dut.ddr_byte_rdy) yp_n <= yp_n + 1;
        if (dut.ikari.video.vbl_start && ik_frames % 60 == 59) begin
            $display("ymprobe f%0d adpcm byte reads %0d  last addr %07X", ik_frames + 1, yp_n, dut.ikari.ddr_byte_addr);
            yp_n <= 0;
        end
    end
    // +ikhf: log every main-CPU hard-flag read (ce00-ceff) at the end of the read: value the CPU got, hf x / y
    int ik_hf = 0;
    initial ik_hf = $test$plusargs("ikhf");
    logic ik_hrd_d = 1'b0;
    wire  ik_hrd = !dut.z80_0_o.mreq_n && !dut.z80_0_o.rd_n && dut.z80_0_o.a[15:8] == 8'hCE;
    logic [15:0] ik_hra;
    logic  [7:0] ik_hrv;
    always_ff @(posedge clk) if (variant == 8'd13) begin
        ik_hrd_d <= ik_hrd;
        if (ik_hrd) begin ik_hra <= dut.z80_0_o.a; ik_hrv <= dut.ikari.m_lat; end
        if (ik_hf != 0 && ik_hrd_d && !ik_hrd)
            $display("ikhf f%0d R %04X %02X  hf %03X %03X", ik_frames, ik_hra, ik_hrv, dut.ikari.hf_x, dut.ikari.hf_y);
    end

    // +ikdump=<n>: at the n-th ikari vblank start write pool blocks 0 / 1 / 2 (sprite + work, bg vram, tx vram) as hex
    int ik_dump = -1;
    initial if (!$value$plusargs("ikdump=%d", ik_dump)) ik_dump = -1;
    always_ff @(posedge clk) if (dut.ikari.video.vbl_start && ik_frames == ik_dump) begin
        $writememh("ikdump_b0.hex", dut.rpool[0].ram.mem);
        $writememh("ikdump_b1.hex", dut.rpool[1].ram.mem);
        $writememh("ikdump_b2.hex", dut.rpool[2].ram.mem);
        $display("ikdump at ikari frame %0d", ik_frames);
    end
    // FM activity per pool slot: samples with |snd| > 256, and the peak
    int ik_fm0 = 0, ik_fm1 = 0, ik_pk0 = 0, ik_pk1 = 0;
    always_ff @(posedge clk) if (variant == 8'd13 && dut.ym3526_0_o.sample_ce) begin
        if (dut.ym3526_0_o.snd > 16'sd256 || dut.ym3526_0_o.snd < -16'sd256) ik_fm0 <= ik_fm0 + 1;
        if (int'(dut.ym3526_0_o.snd) > ik_pk0) ik_pk0 <= int'(dut.ym3526_0_o.snd);
    end
    always_ff @(posedge clk) if (variant == 8'd13 && dut.ym3526_1_o.sample_ce) begin
        if (dut.ym3526_1_o.snd > 16'sd256 || dut.ym3526_1_o.snd < -16'sd256) ik_fm1 <= ik_fm1 + 1;
        if (int'(dut.ym3526_1_o.snd) > ik_pk1) ik_pk1 <= int'(dut.ym3526_1_o.snd);
    end
    final if (ik_lines != 0)
        $display("ikprobe FM ym3526_0: %0d active samples, peak %0d   ym3526_1: %0d active samples, peak %0d",
                 ik_fm0, ik_pk0, ik_fm1, ik_pk1);
    final if (ik_lines != 0)
        $display("ikprobe END lines %0d  rows/line max %0d  sprites/line max %0d  done-at max %0d clk (line = 3392)  overruns %0d",
                 ik_lines, ik_rows_max, ik_spr_max, ik_done_max, ik_over);

endmodule
`default_nettype wire
