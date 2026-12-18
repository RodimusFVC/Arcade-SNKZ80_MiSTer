// snkwave on the fleet pool bus types (chip_pool_pkg::snkwave_i_t / _o_t).
// Fields are assigned one by one (Quartus 17: no whole-struct outputs driven from a sub-instance).
// Copyright (C) 2026 Rodimus

module snkwave_fleet (
    input  logic                      clk,
    input  chip_pool_pkg::snkwave_i_t i,
    output chip_pool_pkg::snkwave_o_t o
);

logic [3:0] dout;

snkwave u (.clk(clk), .rst(i.rst), .ce(i.ce), .wr(i.wr), .a(i.a), .din(i.din), .dout(dout));

assign o.dout = dout;

endmodule
