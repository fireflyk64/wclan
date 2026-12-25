#!/bin/bash
# web/wclan.com of dos/wclan.asm (nasm).  The result is committed: the page is served as it lies.
set -euo pipefail
cd "$(dirname "$0")/.."
nasm -f bin -w-reloc-abs-word -o web/wclan.com dos/wclan.asm
ls -l web/wclan.com
