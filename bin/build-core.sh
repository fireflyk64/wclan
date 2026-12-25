#!/bin/bash
# DOSBox Pure for the Miyoo Mini: bin/build-core.sh DIR -> DIR/dosbox_pure_libretro.so
# Cross-compiled on x86-64 Linux with Debian 10's GCC 8.3, unpacked into DIR (no root): what it links to is no newer
# than what the cores that Onion ships ask for.  Needs git, make, curl, python3, dpkg-deb.
set -euo pipefail
TAG=1.0-preview8 COMMIT=519226d15dea41c146048ae43e40bac772b923c4
DEBIAN=http://archive.debian.org/debian
mkdir -p "${1:?where to build}/deb" "$1/root"; cd "$1"
curl -sfL $DEBIAN/dists/buster/main/binary-amd64/Packages.xz | xz -d > Packages
python3 - > urls <<'P'
import re
packages = {}
for block in open("Packages").read().split("\n\n"):
    fields = dict(l.split(": ", 1) for l in block.split("\n") if ": " in l and l[0] != " ")
    if "Package" in fields: packages[fields["Package"]] = fields
todo, seen = ["g++-8-arm-linux-gnueabihf"], set()
while todo:
    p = todo.pop()
    if p in seen or p not in packages: continue
    seen.add(p); print(packages[p]["Filename"], packages[p]["SHA256"])
    for d in re.split(r"[,|]", packages[p].get("Depends", "")):
        name = d.strip().split(" ")[0].split(":")[0]
        if name and name != "libc6": todo.append(name)
P
while read -r file sum; do
  deb=deb/$(basename "$file"); [ -f "$deb" ] || curl -sfL -o "$deb" "$DEBIAN/$file"
  echo "$sum  $deb" | sha256sum -c --quiet; dpkg-deb -x "$deb" root
done < urls
[ -d dosbox-pure ] || git clone -q --depth 1 -b $TAG https://codeberg.org/schelling/dosbox-pure
[ "$(git -C dosbox-pure rev-parse HEAD)" = $COMMIT ]
R=$PWD/root; export LD_LIBRARY_PATH=$R/usr/lib/x86_64-linux-gnu PATH=$R/usr/bin:$PATH
make -C dosbox-pure -j"$(nproc)" platform=unix CORTEX_A7=1 ARM_NEON=1 ARM_HARDFLOAT=1 STRIP=arm-linux-gnueabihf-strip \
  CXX="arm-linux-gnueabihf-g++-8 --sysroot=$R" CC="arm-linux-gnueabihf-gcc-8 --sysroot=$R"
cp dosbox-pure/dosbox_pure_libretro.so .
