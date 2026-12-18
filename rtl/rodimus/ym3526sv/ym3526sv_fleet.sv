// Copyright (C) 2026 Rodimus
// ym3526sv on the fleet master bus types (chip_pool_pkg::ym3526_i_t / ym3526_o_t; proposed in
// verify/pool_type_proposal.sv). TYPE / QLOG2 as in ym3526sv (0 = YM3526, 1 = YM3812, 2 = chosen at run time by
// i.opl2, taken while i.rst is high, 3 = Y8950; bus event queue depth 2 ** QLOG2). Fields are assigned one by one
// (Quartus 17: no whole-struct outputs driven from a sub-instance). Needs the 2026-12-13 superset types (Y8950 fields).

module ym3526sv_fleet #(
    parameter int TYPE  = 0,
    parameter int QLOG2 = 4
) (
    input  logic                       clk,
    input  chip_pool_pkg::ym3526_i_t   i,
    output chip_pool_pkg::ym3526_o_t   o
);

logic        [7:0] dout;
logic              irq_n;
logic signed [15:0] snd;
logic              sample_ce, ovf;
logic              mem_req, mem_we, kb_we, io_we;
logic       [20:0] mem_a;
logic        [7:0] mem_wd, kb_out;
logic        [3:0] io_out, io_dir;

ym3526sv #(.TYPE(TYPE), .QLOG2(QLOG2)) chip (
    .clk(clk), .rst(i.rst), .opl2(i.opl2), .ce(i.ce),
    .cs_n(i.cs_n), .we_n(i.we_n), .rd_n(i.rd_n), .a0(i.a0), .din(i.din), .dout(dout), .irq_n(irq_n), .ic_n(i.ic_n),
    .snd(snd), .sample_ce(sample_ce), .ovf(ovf),
    .mem_req(mem_req), .mem_we(mem_we), .mem_a(mem_a), .mem_wd(mem_wd), .mem_ack(i.mem_ack), .mem_rd(i.mem_rd),
    .kb_in(i.kb_in), .kb_out(kb_out), .kb_we(kb_we), .io_in(i.io_in), .io_out(io_out), .io_dir(io_dir), .io_we(io_we)
);

assign o.dout      = dout;
assign o.irq_n     = irq_n;
assign o.snd       = snd;
assign o.sample_ce = sample_ce;
assign o.ovf       = ovf;
assign o.mem_req   = mem_req;
assign o.mem_we    = mem_we;
assign o.mem_a     = mem_a;
assign o.mem_wd    = mem_wd;
assign o.kb_out    = kb_out;
assign o.kb_we     = kb_we;
assign o.io_out    = io_out;
assign o.io_dir    = io_dir;
assign o.io_we     = io_we;

endmodule
