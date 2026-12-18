#!/usr/bin/env python3
"""Generate MRAs for the SNKZ80 core straight from MAME source. Engine: RodimusCoresMaster_MiSTer/tools/mra_lib.py
(its docstring has the release layout, the ioctl index map and the game-ID block).

Usage:
    gen_mra.py <releases_dir> [set ...]      (no sets: every supported set)
    gen_mra.py --check                       every GAME() in DRIVERS accounted for, every ROM_START parsed
    gen_mra.py --rom-budget                  block-RAM pages the index-0 map touches (passaudit 5c)

Index 0 (ROMs), packed per set by index0():
    0x00000 .. ROM_STORE-1   block-RAM store (dispatcher "Shared ROM blocks"): maincpu, sub, audiocpu, tx_tiles,
                             fg_tiles, proms, each packed after the previous one at 1 KB granularity
    ROM_STORE ..             DDR3 only (ROM_OFFCHIP, top level ROM_DDR = 1): bg_tiles, sp16_tiles, sp32_tiles, ym2,
                             packed the same way from ROM_STORE
    CPU regions are cut to 0xC000: every CPU map decodes ROM at 0x0000-0xBFFF only (64 KB dumps carry an unreachable
    top 16 KB).
Game-ID block core bytes (CFG_AT = 84 with PORT_SLOTS = 8):
    84..89   BRAM bases in KB: maincpu, sub, audiocpu, tx_tiles, fg_tiles, proms
    90..97   DDR3 bases in KB from ROM_STORE, 16-bit little endian: bg_tiles, sp16_tiles, sp32_tiles, ym2
    98       IN0 bit mask of the sound-busy line (sound_busy_r, or the latch's pending_r: LATCH_PENDING_IN0; 0 = none):
             the board ORs the sound CPU's busy flag into those bits (ikari 0x01, ikaria family 0x20, marvins 0x40)
Variants: one per MAME machine config (VARIANTS); the dispatcher groups them into boards.
"""
import re
import sys
sys.path.insert(0, "/Work/Projects/RodimusCoresMaster_MiSTer/tools")
import mra_lib

VARIANTS = ["marvins", "vangrd2", "madcrush", "jcross", "sgladiat", "hal21", "tnk3", "aso", "athena", "fitegolf",
            "fitegolf2", "countryc", "ikari", "victroad", "bermudat", "psychos", "gwar", "gwara", "chopper1",
            "choppera", "tdfever", "tdfever2"]

BRAM_REGIONS = {"maincpu": 0xC000, "sub": 0xC000, "audiocpu": 0xC000, "tx_tiles": 0x8000, "fg_tiles": 0x2000,
                "proms": 0x1400}
DDR_REGIONS = {"bg_tiles": 0x60000, "sp16_tiles": 0x40000, "sp32_tiles": 0x80000, "ym2": 0x40000}
ROM_STORE = 0x2E000
WINDOW = 0x100000
KB = 0x400
P4 = [("IN0",), ("IN1",), ("IN2",), ("IN3",), ("IN4",), ("IN5",), ("DSW1",), ("DSW2",)]


class Core(mra_lib.Core):
    RBF = "SNKZ80"
    DRIVERS = ["snk.cpp"]
    MACRO_HEADERS = []
    CLK_HZ, FRAME_HZ = 20_000_000, 60.0
    ART_NATIVE = (288, 216)
    ART_NATIVE_BY = {"psychos": (400, 224), "gwar": (400, 224)}
    WIDE_MACHINES = {"bermudat", "psychos", "gwar", "gwara", "chopper1", "choppera", "tdfever", "tdfever2"}
    REGIONS = {r: (i * WINDOW, n) for i, (r, n) in enumerate({**BRAM_REGIONS, **DDR_REGIONS}.items())}
    REGION_TRUNCATE = {(m, r) for m in VARIANTS for r in ("maincpu", "sub", "audiocpu")}
    IGNORED_REGIONS = {"rjproms", "plds", "pals", "bootleg_proms"}
    ROM_OFFCHIP = {r: "tile / sprite / ADPCM ROM: up to 1.3 MB per set, read in rows / bytes through ddr_rom"
                   for r in DDR_REGIONS}
    SUPPORTED = {(m, "empty_init"): i + 1 for i, m in enumerate(VARIANTS)}
    SKIP = {n: "joystick-hack fields PORT_BIT( 0x21, 0x01, ... ): mra_lib parses a numeric PORT_BIT default as 0, so "
               "the idle byte would be wrong (master gap: mra_lib parse_inputs); port_fixup already splits the fields"
            for n in ("tnk3b", "ikarijpb", "ikariram")}
    # table-init frames measured in MAME 2026-12-17 (write tap + per-frame poll, 40 s, no inputs; per hiscore.dat layout,
    # the other sets of a layout reuse it). vangrd2: the table is final at 14; its f620,3 range is a scratch the game
    # rewrites every frame. psychos: the table is written through the sub CPU (shared RAM), init from the poll.
    # ikari / victroad / bermudat / worldwar / chopper rewrite the table once more with identical default bytes later
    # (f1213 / 850 / 2388 / 667 / 1487): if restored scores vanish on HW, that rewrite is the first suspect.
    CATEGORY_BY_PARENT = {"marvins": "Maze", "vangrd2": "Shooter", "madcrash": "Driving", "jcross": "Driving",
                          "sgladiat": "Fighter", "hal21": "Shooter", "aso": "Shooter", "tnk3": "Shooter",
                          "athena": "Platform", "fitegolf": "Sports", "countryc": "Sports", "ikari": "Shooter",
                          "victroad": "Shooter", "bermudat": "Shooter", "worldwar": "Shooter", "psychos": "Platform",
                          "gwar": "Shooter", "chopper": "Shooter", "tdfever": "Sports", "fsoccer": "Sports"}
    HISCORE_INIT_FRAME = {"marvins": 36, "vangrd2": 14, "madcrash": 36, "jcross": 2, "sgladiat": 32, "hal21": 15,
                          "aso": 270, "alphamis": 274, "tnk3": 684, "athena": 260, "fitegolf": 276, "ikari": 340,
                          "victroad": 340, "bermudat": 218, "worldwar": 218, "bermudata": 218, "psychos": 190,
                          "gwar": 268, "chopper": 268, "tdfever": 290, "tdfever2b": 290,
                          "fsoccerb": 180}
    # arian: its hiscore.dat entry's second range is a 5-digit address (ee77a), outside the Z80's 64K
    HISCORE_SKIP = {"arian"}
    # IN0 bits = the sound latch's pending_r (PORT_READ_LINE_DEVICE_MEMBER("soundlatch", ...): mra_lib leaves its
    # custom name empty), per INPUT_PORTS set (snk.cpp IN0): marvins 0x40, vangrd2 0x20, madcrash (+ madcrush) 0x20 | 0x40
    LATCH_PENDING_IN0 = {"marvins": 0x40, "vangrd2": 0x20, "madcrash": 0x60}
    FOUR_PLAYERS = True
    PORT_SLOTS = 8
    PORTS = [("IN0",), ("IN1",), ("IN2",), ("IN3",), ("DSW1",), ("DSW2",)]
    PORTS_BY_MACHINE = {"tdfever": P4, "tdfever2": P4,
                        "countryc": [("IN0",), ("TRACKBALLX1",), ("TRACKBALLY1",), ("IN3",), ("DSW1",), ("DSW2",),
                                     ("TRACKBALLX2",), ("TRACKBALLY2",)]}
    ROT_IDS = {1: 24, 2: 28}

    # TouchDown Fever, owner layout 2026-12-17: the five start options start one mode each (main-CPU code 0B2F; manual
    # fig. 10; select screens: C = P1 vs P3), owner layout 2026-12-17 (revised): pad 1 Start = A (P1 vs Comp), pad 2
    # Start = B (P1 + P2 vs Comp), pad 3 Start = C (P1 vs P3), pad 3 Button 5 (Y) = D (P1 + P2 vs P3), pad 4 Start = E
    # (P1 + P2 vs P3 + P4). The knobs (IN6-IN9, IPT_DIAL) are counted at the top level from Button 3 / 4 (L / R) of
    # each pad, not through the input map. The input map keeps the standard ids (START3 85, START4 86); START5 has no
    # fleet id and gets core id 50. The pad layout is the top level's wire (td sets: id 86 = pad 3 Button 5, id 50 =
    # pad 4 Start).
    TD_STARTS = {("START5", 0): 50}
    CTL_BY_MACHINE = {"tdfever": TD_STARTS, "tdfever2": TD_STARTS}
    # one name list serves every pad: Start = the pad's own mode (pad 1 A, 2 B, 3 C, 4 E), Button 5 = Start D (only
    # pad 3's is wired)
    TD_BUTTONS = ("Run,Pass,Turn Left,Turn Right,Coin,Start (Mode by Pad),-,Pause,1P+2P vs 3P,-,-",
                  "A,B,L,R,Select,Start,X,Y")

    def positional_id(self, g, tag, f):
        return self.ROT_IDS.get(f["player"])

    # Rotary sets (a positional field in the ports): owner pad layout 2026-12-13. Rotate left / right = the Button 3 /
    # Button 4 slots (the top level's ROT_L_BTN / ROT_R_BTN) on L / R; 2P Start -> X, Pause -> Y; Button 1 / 2 stay on
    # A / B, Coin = Select, Start 1P = Start. Every other set keeps the engine's standard layout.
    ROT_KEYS = {"Rotate Left": "L", "Rotate Right": "R", "Coin": "Select", "Start 1P": "Start", "Start 2P": "X",
                "Pause": "Y"}

    # owner 2026-12-13: second button name per set (others keep the engine's name)
    BUTTON2_NAME = {n: "Grenade" for n in ("ikari", "ikaria", "ikaria2", "ikarinc", "ikarijp", "ikarijpb", "ikariram")}

    def rotary(self, g):
        ports = self.ports(g)
        tags = [p[0] for p in self.PORTS_BY_MACHINE.get(g["machine"], self.PORTS)]
        return any(f.get("type") in self.POSITIONAL_TYPES for t in tags for f in ports.get(t, []))

    # Ikari Warriors: two players at once (MAME carries no player mode; the engine default says alternating)
    PLAYERS_BY_PARENT = {"ikari": "2 (simultaneous)"}

    def players_text(self, g, n):
        return self.PLAYERS_BY_PARENT.get(g["parent"] or g["name"], super().players_text(g, n))

    def special_controls(self, g, text):
        # ids 24-31 are the rotary nibble here, not the engine's trackball ids
        return "rotary joystick" if self.rotary(g) else "" if text == "trackball" and g["machine"] != "countryc" else text

    def mra(self, g, games, with_art=False):
        t = super().mra(g, games, with_art)
        m = re.search(r'<buttons names="([^"]*)" default="([^"]*)"/>', t)
        names = m.group(1).split(",")
        if g["name"] in self.BUTTON2_NAME and names[1] != "-":
            names[1] = self.BUTTON2_NAME[g["name"]]
            t = t[:m.start(1)] + ",".join(names) + t[m.end(1):]
            m = re.search(r'<buttons names="([^"]*)" default="([^"]*)"/>', t)
        if g["machine"] in self.CTL_BY_MACHINE:
            names, pad = self.TD_BUTTONS
            return t[:m.start()] + f'<buttons names="{names}" default="{pad}"/>' + t[m.end():]
        if not self.rotary(g):
            return t
        if names[2:8] != ["-", "-", "Coin", "Start 1P", "Start 2P", "Pause"] or any(n != "-" for n in names[8:]):
            raise SystemExit(f'{g["name"]}: rotary pad layout needs free Button 3 / 4 slots and no Button 5 / 6 / Rack '
                             f'Test: {m.group(1)}')
        names[2:4] = ["Rotate Left", "Rotate Right"]
        keys = dict(self.ROT_KEYS, **{n: k for n, k in zip(names[:2], ("A", "B")) if n != "-"})
        pad = ",".join(keys[n] for n in names if n != "-")
        return t[:m.start()] + f'<buttons names="{",".join(names)}" default="{pad}"/>' + t[m.end():]

    def port_fixup(self, g, ports):
        bonus = 0
        for f in ports.get("BONUS", []):
            if f["kind"] == "dip":
                bonus |= f["default"] & f["mask"]
        for tag in list(ports):
            out = []
            for f in ports[tag]:
                c = f.get("custom") or ""
                if f.get("type") == "CUSTOM" and c.startswith("snk_bonus_r"):
                    f = dict(f, default=bonus & f["mask"])
                elif f.get("type") == "CUSTOM" and c.startswith("gwar_rotary<"):
                    rot = next(x for x in ports[f"P{int(c[12]) + 1}ROT"] if x.get("type") == "POSITIONAL")
                    f = dict(rot, mask=rot["mask"] << 4, default=(rot["default"] << 4) & 0xF0)
                elif f.get("type") == "CUSTOM" and c.startswith("gwarb_rotary<"):
                    f = dict(f, default=0xF0)
                elif f.get("type") in ("TRACKBALL_X", "TRACKBALL_Y") and tag.startswith("TRACKBALL"):
                    continue
                if f["kind"] == "input" and f.get("type", "").startswith("JOYSTICK") and f["mask"] & (f["mask"] - 1):
                    out += [dict(f, mask=1 << b, default=f["default"] & (1 << b)) for b in range(8) if f["mask"] >> b & 1]
                    continue
                out.append(f)
            ports[tag] = out
        return ports

    # hiscore.v counts START_WAIT in CLK_SYS cycles, and CLK_SYS follows the board (top level clk_set): 53.6 MHz for
    # variants 1-14 (marvins / tnk3 / ikari boards), 48 MHz for 15-22 (gwar / tdfever boards)
    def hiscore_xml(self, g):
        self.CLK_HZ = 53_600_000 if VARIANTS.index(g["machine"]) + 1 <= 14 else 48_000_000
        return super().hiscore_xml(g)

    def index0(self, segs, g, variant):
        out, tail = [], []
        for regions, start, width in ((BRAM_REGIONS, 0, 1), (DDR_REGIONS, ROM_STORE, 2)):
            pos = start
            for r in regions:
                w = self.REGIONS[r][0]
                rs = [s for s in segs if s.get("region") == r]
                ext = max((s["addr"] + s["len"] - w for s in rs), default=0)
                ext = -(-ext // KB) * KB
                out += [dict(s, addr=pos + s["addr"] - w) for s in rs]
                tail += list(((pos - start) // KB).to_bytes(width, "little"))
                pos += ext
            if start == 0 and pos > ROM_STORE:
                raise SystemExit(f'{g["name"]}: {pos:#x} bytes of block-RAM regions, store is {ROM_STORE:#x}')
        ports = self.ports(g)
        busy = sum(f["mask"] for f in ports.get("IN0", []) if (f.get("custom") or "") == "sound_busy_r")
        tail.append((busy | self.LATCH_PENDING_IN0.get(g["inputs"], 0)) & 0xFF)
        return sorted(out, key=lambda s: s["addr"]), tail


if __name__ == "__main__":
    Core().main(sys.argv)
