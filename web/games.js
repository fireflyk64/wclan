// The releases the patcher knows, by the SHA-256 of the program, and the hooks it writes into them.  A hook is
// CD 61 nn (int 61h and its number); dos/wclan.asm does what the bytes it replaces did (`was`, checked first).
export const GAMES = [
  {
    title: "Wing Commander",
    program: "WC.EXE",
    sha256: "c37d085909175abc95b4a51ffc884913c7d4ea52ba66ca932619ce1f67fa91ca",
    hooks: [
      { id: 1, at: "seg001:20E7", was: "3dffff", what: "the flight loop, once a frame after the keys (cmp ax,-1)" },
      { id: 2, at: "ovr143:2978", was: "558bec", what: "fireGunFromShip(ship, gun)" },
      { id: 3, at: "ovr143:0A99", was: "558bec", what: "do_damage(src, dst, quantity, vec*)" },
      { id: 4, at: "ovr163:13CF", was: "558bec", what: "the fighters' AI (ship), once a frame" },
      { id: 5, at: "seg001:2049", was: "558bec", what: "the flight loop's entry" },
      { id: 6, at: "ovr163:160E", was: "558bec", what: "the capital ships' AI (ship)" },
      { id: 7, at: "ovr143:1F15", was: "558bec", what: "delayedDespawn(by, ship)" },
    ],
  },
];
export const PATCHED = "WCLAN.BIN";   // (what dos/wclan.asm runs)
export const LAUNCHER = "WCLAN.COM";
