#!/bin/zsh
# test-fast.sh [OUT_DIR] [COUNT]: builds and runs the checks of the ARM fast code:
#   test_fast: the fast helpers on every input where it counts (vfix, vftoi, flags, clip, FIZ clean-up). Needs FEAT_AFP for FIZ.
#   patches: runtime/vif.patch and gif.patch still apply to the REFERENCE files, and the patched files compile.
#   test_unpack: the two UNPACK codes PS2_VIFGIF picks between, every table entry: new (runtime/vif_neon.hpp) against old
#                (the plain loop and tables of the REFERENCE vif.cpp itself, taken out of it here).
# REFERENCE = the ps2-native-recomp tree the retail build uses.
F=${0:A:h:h}; R=${REFERENCE:-/Users/subs/Test/NFS/PS2-maintainer/upstream/hp2/.local/ps2-native-recomp}/runtime; out=${1:-${TMPDIR:-/tmp}}
clang++ -std=c++20 -O2 -ffp-contract=off -DPS2_VU_ARM_FAST=1 -Dps2=hp2_ps2 -Dvuops=vuops_fast -I$F -I$R/include -I$R/src \
  $F/tests/test_fast.cpp $F/tests/stubs.cpp -o $out/test_fast && $out/test_fast ${2:-20000000}; rc=$?; rm -f $out/test_fast
[ $rc = 0 ] || exit $rc

# The patches: apply to a copy, then compile the copy (syntax only), as VU1Fast.cmake does.
for p in "src/gs/gif.cpp gif.patch $R/src/gs" "src/vif.cpp vif.patch $R/src"; do
  p=(${=p}); copy=$out/vu1fast_${p[1]:t}
  if ! patch -s -f -o $copy $R/${p[1]} -i $F/runtime/${p[2]} >/dev/null; then echo "patches: runtime/${p[2]} does not apply"; rm -f $copy $copy.rej $copy.orig; exit 1; fi
  clang++ -std=gnu++20 -fsyntax-only -w -I${p[3]} -I$R/src -I$R/include -I$F/runtime $copy; rc=$?; rm -f $copy
  [ $rc = 0 ] || { echo "patches: the patched ${p[1]} does not compile"; exit $rc; }
done
echo "patches: gif.patch and vif.patch apply and compile"

# vif.cpp's own plain UNPACK: the #else part of the second "#if defined(__SSE4_1__)" (the first is the include), and the tables.
awk '/^#if defined\(__SSE4_1__\)/ { blk++; inb = 1; ine = 0; next }
     inb && /^#else/ { ine = 1; next }
     inb && /^#endif/ { inb = 0; ine = 0; next }
     inb && ine && blk == 2 { print; next }
     /^using FastUnpack/ { tab = 1 }
     tab { print }
     tab && /kFastUnpack\[4\]/ { tab = 0 }' $R/src/vif.cpp > $out/plain_unpack.inc
if ! grep -q 'void unpack_fast' $out/plain_unpack.inc || ! grep -q 'kFastUnpack\[4\]' $out/plain_unpack.inc; then
  echo "test_unpack: could not find the plain UNPACK in $R/src/vif.cpp (it changed; update this script)"; rm -f $out/plain_unpack.inc; exit 1
fi
clang++ -std=c++20 -O2 -I$out $F/tests/test_unpack.cpp -o $out/test_unpack && $out/test_unpack; rc=$?; rm -f $out/test_unpack $out/plain_unpack.inc; exit $rc
