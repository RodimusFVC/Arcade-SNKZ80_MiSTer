// SNKZ80 full-board sim. The shared driver (load, run, PPM capture, input map) is common/mister_sim.h;
// this file is the board_tb port wiring.
#include "Vboard_tb.h"
#include "common/mister_sim.h"

struct Core : ms::Board<Vboard_tb, Core> {
    static constexpr int  ports = 8, map_at = 20, W = 400, H = 270;   // PORT_SLOTS = 8
    static constexpr long clk_hz = 53600000;                  // rtl/pll set 0 (ikari board); the test card runs at 20 MHz on HW
    // as on MiSTer: index 0 (ROMs) is downloaded before index 1 sets the variant, so load with variant 0
    void pre_load(Vboard_tb *t, const ms::Bytes &cfg) { t->variant = 0; t->core_byte = cfg[2]; t->flags2 = cfg[3]; }
    void post_load(Vboard_tb *t, const ms::Bytes &cfg)
    {
        t->variant = cfg[0];
        for (int i = 0; i < 4; i++) t->game_cfg[i] = 0;
        for (int i = 0; i < 16 && 84 + i < (int)cfg.size(); i++) t->game_cfg[i / 4] |= (uint32_t)cfg[84 + i] << (8 * (i % 4));   // core bytes at CFG_AT 84
    }
    void in_ports(Vboard_tb *t, const int *p)
    {
        t->in0 = p[0]; t->in1 = p[1]; t->in2 = p[2]; t->in3 = p[3]; t->in4 = p[4]; t->in5 = p[5]; t->in6 = p[6]; t->in7 = p[7];
    }
};

int main(int argc, char **argv) { Core c; return ms::run<Vboard_tb>(argc, argv, "testcard", c); }
