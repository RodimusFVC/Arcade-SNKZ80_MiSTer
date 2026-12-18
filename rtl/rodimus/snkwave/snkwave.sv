//============================================================================
//  snkwave.sv - SNK wave generator (A2003 sound board TTL circuit: one voice, 8 x 3-bit programmable waveform)
//  Copyright (C) 2026 Rodimus
//
//  Based on MAME devices/sound/snkwave.cpp (Nicola Salmoria, BSD-3-Clause) and the A2003UC03-01 sound schematic
//
//  Registers (sound CPU 0x8002-0x8007, a = A2..A0; a 0 / 1 are not this circuit):
//    a 2  F1  freq[11:6] = din[7:2]          a 4-7  W3-W6  sample 2k = din[6:4], sample 2k+1 = din[2:0]
//    a 3  F2  freq[5:0]  = din[5:0]
//  Every ce (8 MHz) the 12-bit counter counts up and reloads freq after 0xFFF; leaving 0xFFF clocks the 4-bit step
//  counter, so freq = 0xFFF stops it (output holds). Steps 0-7 play samples 0-7 as 8 + s, steps 8-15 play samples
//  7-0 as 7 - s. dout = the 4-bit DAC code (A2003 ladder: linear within 0.05 LSB).
//============================================================================

module snkwave
(
    input  logic       clk,
    input  logic       rst,         // synchronous, high: registers, counter and step cleared
    input  logic       ce,          // chip clock enable, 8 MHz
    input  logic       wr,          // register write, one clock
    input  logic [2:0] a,
    input  logic [7:0] din,
    output logic [3:0] dout
);

logic  [5:0] f1, f2;
logic [23:0] wv;                    // W3 = [5:0] .. W6 = [23:18]; per register {even sample, odd sample}
logic [11:0] cnt;
logic  [3:0] step;

wire [11:0] freq = {f1, f2};

always_ff @(posedge clk) begin
    if (rst) begin
        f1   <= 6'd0;
        f2   <= 6'd0;
        wv   <= 24'd0;
        cnt  <= 12'd0;
        step <= 4'd0;
    end else begin
        if (wr) begin
            case (a)
                3'd2:    f1 <= din[7:2];
                3'd3:    f2 <= din[5:0];
                3'd4:    wv[5:0]   <= {din[6:4], din[2:0]};
                3'd5:    wv[11:6]  <= {din[6:4], din[2:0]};
                3'd6:    wv[17:12] <= {din[6:4], din[2:0]};
                3'd7:    wv[23:18] <= {din[6:4], din[2:0]};
                default: ;
            endcase
        end
        if (ce) begin
            if (cnt == 12'hFFF) begin
                cnt <= freq;
                if (freq != 12'hFFF) step <= step + 4'd1;
            end else
                cnt <= cnt + 12'd1;
        end
    end
end

wire [2:0] idx = step[2:0] ^ {3{step[3]}};
wire [5:0] reg_q = wv[6 * idx[2:1] +: 6];
wire [2:0] smp = idx[0] ? reg_q[2:0] : reg_q[5:3];

assign dout = {~step[3], smp ^ {3{step[3]}}};

endmodule
