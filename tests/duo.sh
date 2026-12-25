#!/bin/bash
# Two stock DOSBoxes, joined by IPXNET, fly the patched game against each other's packets:
#
#   tests/duo.sh SETUP.EXE|GAME_FOLDER [OUT]
#
# The same mission: the guest takes the wingman's place, so the two positions differ, and each game has the other
# player's ship where its wingman was, the wingman's AI held.  Each leaves its flight after 400 frames and prints what
# it counted (dos/wclan.asm); this checks the two reports.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
FROM=$1; OUT=${2:-$(mktemp -d)}; PORT=${PORT:-21313}; DOSBOX=${DOSBOX:-dosbox}
mkdir -p "$OUT"
rm -rf "$OUT"/{a,b}
node "$HERE/bin/patch.mjs" "$FROM" "$OUT/a"; cp -r "$OUT/a" "$OUT/b"
run() {    # NAME NET-COMMAND MISSION
    printf '[sdl]\noutput=surface\n[cpu]\ncycles=fixed 16000\n[ipx]\nipx=true\n[autoexec]\nmount c %s\nc:\n%s\nWCLAN /T400 Origin l s1 m%s > REPORT.TXT\nexit\n' \
        "$OUT/$1" "$2" "$3" > "$OUT/$1.conf"
    SDL_VIDEODRIVER=${SDL_VIDEODRIVER:-dummy} SDL_AUDIODRIVER=dummy timeout -k 5 "${LIMIT:-150}" \
        "$DOSBOX" -conf "$OUT/$1.conf" > "$OUT/$1.log" 2>&1
}
run a "ipxnet startserver $PORT" 0 & A=$!
sleep 2
run b "ipxnet connect 127.0.0.1 $PORT" 0 & B=$!
wait $A || echo "a: DOSBox ended with $?"
wait $B || echo "b: DOSBox ended with $?"
exec python3 - "$OUT" <<'P'
import re, sys
reports = []
for name in "ab":
    text = open(f"{sys.argv[1]}/{name}/REPORT.TXT", encoding="latin-1").read()
    r = dict(re.findall(r"(\w+)=([0-9A-F ]+?)\s*$", text, re.M))
    r["role"] = "host" if "you are the host" in text else "guest" if "you are the guest" in text else "none"
    print(name, r); reports.append(r)
a, b = reports
checks = {
    "one host, one guest": {a["role"], b["role"]} == {"host", "guest"},
    "both flew their frames": a.get("frames") == b.get("frames") == "400",
    "the positions differ": a.get("mine") != b.get("mine"),
    "each has the other's position": a.get("theirs") == b.get("mine") and b.get("theirs") == a.get("mine"),
    "nothing lost": all(r.get(k) == "0" for r in reports for k in ("lost", "late", "unsent")),
    "both in their seats": a.get("seat") == b.get("seat") == "1",
    "the other's ship put in place most frames": all(int(r.get("puppet_frames", 0)) > 300 for r in reports),
    "its AI held": all(int(r.get("thinks_held", 0)) > 300 for r in reports),
    "the host's ships placed on the guest": any(int(r.get("ships_placed", 0)) > 300 for r in reports if r["role"] == "guest"),
    "no event dropped": all(r.get("events_dropped") == "0" for r in reports),
}
for what, ok in checks.items(): print("ok  " if ok else "FAIL", what)
sys.exit(not all(checks.values()))
P
