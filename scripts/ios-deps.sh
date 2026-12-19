#!/usr/bin/env bash
# Build the third-party tools for iOS, as objects to link into the synthgui app (SYNTHGUI_STATIC_TOOLS, tools/embedded/):
# an iOS app starts no programs, so every tool a step names must be inside it (toolthread.h runs each on its thread).
#
#   scripts/ios-deps.sh [step ...]      steps: boost tcl cudd cadical  prjxray fasm2netlist nextpnr verilator sta  toolobjs
#                                       (default: all, in that order)
#   IOS_SDK=iphoneos IOS_ARCH=arm64 scripts/ios-deps.sh     for a device (default: the simulator, x86_64)
#
# The simulator is x86_64 because Qt's iOS libraries (Qt 6.9) hold arm64 for devices and x86_64 for the simulator, which
# runs under Rosetta on an Apple silicon Mac.  openFPGALoader is not built: an iOS app has no raw USB.
#
# Everything goes under build-ios/SDK-ARCH/ (IOSB=dir for another place):
#   src/         downloaded sources (Boost, Tcl), checked against their SHA-256
#   prefix/      the static iOS libraries: Boost, Tcl, CUDD, CaDiCaL
#   host/        what runs here during the build (nextpnr's bbasm)
#   build-deps/  the tools' builds, named as scripts/build-deps.sh names them, so scripts/tool-objects.sh reads them
#                (BUILD_DEPS=build-ios/SDK-ARCH/build-deps); build-deps/toolobjs/ is its output, for
#                -DSYNTHGUI_STATIC_TOOLS
# The chip databases are not rebuilt: they are data, the same on every system (build-deps/nextpnr/share, made by
# scripts/build-deps.sh nextpnr), and CMakeLists.txt copies them into the app (scripts/ios-data.cmake).
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
deps=$root/deps
SDK=${IOS_SDK:-iphonesimulator}
ARCH=${IOS_ARCH:-x86_64}
MINOS=${IOS_MIN:-16.0}
xb=${IOSB:-$root/build-ios/$SDK-$ARCH}
mkdir -p "$xb"
xb=$(cd "$xb" && pwd)
src=$xb/src prefix=$xb/prefix host=$xb/host bd=$xb/build-deps
mkdir -p "$src" "$prefix" "$host" "$bd"
jobs=${JOBS:-$(sysctl -n hw.ncpu)}
say() { printf '== %s\n' "$*"; }

sysroot=$(xcrun --sdk "$SDK" --show-sdk-path)
case $SDK in
    iphonesimulator) target=$ARCH-apple-ios$MINOS-simulator ;;
    *) target=$ARCH-apple-ios$MINOS ;;
esac
# the compilers, with the target in them, for autotools and makefiles: last, over the one Boost's b2 adds
# (--target=x86_64-apple-darwin)
mkdir -p "$host/bin"
for t in clang clang++; do
    printf '#!/bin/sh\nexec %s "$@" -target %s -isysroot %s\n' "$(xcrun -f $t)" "$target" "$sysroot" > "$host/bin/ios-$t"
    chmod +x "$host/bin/ios-$t"
done
CC=$host/bin/ios-clang CXX=$host/bin/ios-clang++
AR=$(xcrun -f ar) RANLIB=$(xcrun -f ranlib)

BOOST_VER=1.90.0
TCL_VER=8.6.16

# the CMake toolchain every CMake build here uses: iOS, this SDK and architecture, static libraries from prefix/
tc=$xb/toolchain.cmake
cat > "$tc" <<EOF
set(CMAKE_SYSTEM_NAME iOS)
set(CMAKE_OSX_SYSROOT $sysroot)
# cached: with an old cmake_minimum_required (prjxray) CMake's own empty cache entry would hide a plain variable
set(CMAKE_OSX_ARCHITECTURES $ARCH CACHE STRING "")
set(CMAKE_OSX_DEPLOYMENT_TARGET $MINOS CACHE STRING "")
set(CMAKE_FIND_ROOT_PATH $prefix)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE BOTH)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
set(CMAKE_MACOSX_BUNDLE OFF)
set(CMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED NO)
EOF
xcmake() { cmake -G Ninja -DCMAKE_TOOLCHAIN_FILE="$tc" -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 "$@"; }
# autotools: aarch64 for arm64, which older config.sub scripts (CUDD's) do not know
xconf() { "$@" --host=${ARCH/arm64/aarch64}-apple-darwin CC="$CC" CXX="$CXX" AR="$AR" RANLIB="$RANLIB" --prefix="$prefix"; }

# fetch URL SHA256 [NAME]: download into src/ once, checked
fetch() {
    local f=$src/${3:-$(basename "$1")}
    if [ ! -f "$f" ]; then curl -sSLf -o "$f.part" "$1" && mv "$f.part" "$f"; fi
    echo "$2  $f" | shasum -a 256 -c --quiet - || { rm -f "$f"; echo "checksum mismatch: $1" >&2; exit 1; }
}
unpack() { [ -d "$src/$2" ] || tar -C "$src" -xf "$src/$1"; }

# CaDiCaL's file.cpp includes macOS's libproc.h and sys/proc_info.h, which iOS has not, and uses nothing from them:
# empty ones, for CaDiCaL and for ABC's copy of it (in Verilator)
compat=$host/include/compat
mkdir -p "$compat/sys"
for h in libproc.h sys/proc_info.h; do echo '/* iOS: empty, see scripts/ios-deps.sh */' > "$compat/$h"; done

# ---------------------------------------------------------------- libraries

boost() {
    say Boost $BOOST_VER
    local d=boost_${BOOST_VER//./_}
    fetch https://archives.boost.io/release/$BOOST_VER/source/$d.tar.bz2 \
        49551aff3b22cbc5c5a9ed3dbc92f0e23ea50a0f7325b0d198b705e8ee3fc305
    unpack $d.tar.bz2 $d
    # b2 itself runs here; the libraries are compiled with the iOS compiler (its target and SDK are in the wrapper)
    (cd "$src/$d" &&
        { [ -x b2 ] || ./bootstrap.sh --with-libraries=program_options,iostreams,thread > "$xb/boost-bootstrap.log"; } &&
        echo "using clang : ios : $CXX : <archiver>$AR <ranlib>$RANLIB ;" > user-config.jam &&
        ./b2 -a -j"$jobs" --user-config=user-config.jam toolset=clang-ios target-os=darwin link=static variant=release \
            threading=multi -sNO_BZIP2=1 -sNO_ZLIB=1 -sNO_LZMA=1 -sNO_ZSTD=1 --build-dir="$xb/boost-build" \
            --prefix="$prefix" install > "$xb/boost.log" 2>&1) || { grep -m10 -B2 'error' "$xb/boost.log" >&2; exit 1; }
}

tcl() {
    say Tcl $TCL_VER
    fetch https://prdownloads.sourceforge.net/tcl/tcl$TCL_VER-src.tar.gz \
        91cb8fa61771c63c262efb553059b7c7ad6757afa5857af6265e4b0bdc2a14a5
    unpack tcl$TCL_VER-src.tar.gz tcl$TCL_VER
    mkdir -p "$xb/tcl"
    # static; no CoreFoundation notifier (the flow's sta reads a script and ends: no event loop); no loading of
    # extensions (tclLoadDyld.c uses NSLinkModule, which iOS has not; sta loads none)
    # (and no --enable-64bit, which adds this machine's -arch). TCL_LOAD_FROM_MEMORY, which configure sets for any
    # Darwin, makes tclLoadNone.c's TclpLoadMemoryGetBuffer disagree with tclInt.h's: it means nothing without loading
    # -fno-common: Apple's clang makes C's tentative definitions (tclObjMutex) common, which tool-objects.sh cannot make
    # local inside sta
    (cd "$xb/tcl" && xconf "$src/tcl$TCL_VER/unix/configure" --disable-shared --disable-corefoundation --disable-load \
            CFLAGS="-O2 -fno-common" > configure.log 2>&1 && sed -i '' 's/-DTCL_LOAD_FROM_MEMORY=1//' Makefile &&
        make -j"$jobs" libtcl8.6.a > make.log 2>&1 && make install-libraries install-headers > install.log 2>&1 &&
        cp libtcl8.6.a "$prefix/lib/") || { grep -m10 -B3 'error' "$xb/tcl/configure.log" "$xb/tcl/make.log" >&2; exit 1; }
}

cudd() {
    say CUDD
    # scripts/build-deps.sh builds deps/cudd in place, and configure will not build elsewhere from a configured tree:
    # its tracked files, in a copy. The generated autotools files must be newer than their sources (see build-deps.sh)
    rm -rf "$xb/cudd-src" "$xb/cudd" && mkdir -p "$xb/cudd-src" "$xb/cudd"
    git -C "$deps/cudd" archive HEAD | tar -x -C "$xb/cudd-src"
    (cd "$xb/cudd-src" && touch aclocal.m4 configure Makefile.in config.h.in)
    (cd "$xb/cudd" && xconf "$xb/cudd-src/configure" > configure.log 2>&1 &&
        make -j"$jobs" > make.log 2>&1 && make install > install.log 2>&1) ||
        { grep -m10 -B3 'error' "$xb/cudd/configure.log" "$xb/cudd/make.log" >&2; exit 1; }
}

cadical() {
    say CaDiCaL
    # its configure runs what it compiles, which cannot run here: the library is its sources compiled with the options
    # configure would choose (no build.hpp; no closefrom, which iOS lacks)
    git -C "$deps/fasm2netlist" submodule update --init third_party/cadical
    local s=$deps/fasm2netlist/third_party/cadical/src o=$xb/cadical f
    rm -rf "$o" && mkdir -p "$o" "$prefix/lib" "$prefix/include"
    for f in "$s"/*.cpp; do
        case $(basename "$f") in cadical.cpp|mobical.cpp) continue ;; esac
        echo "$CXX -std=c++11 -O3 -DNDEBUG -DNBUILD -DNCLOSEFROM -I$compat -c $f -o $o/$(basename "$f" .cpp).o"
    done > "$o/compile.sh"
    for f in "$s"/*.c; do [ -e "$f" ] && echo "$CC -O3 -DNDEBUG -DNBUILD -c $f -o $o/$(basename "$f" .c).o"; done >> "$o/compile.sh"
    tr '\n' '\0' < "$o/compile.sh" | xargs -0 -n1 -P "$jobs" sh -c
    rm -f "$prefix/lib/libcadical.a"
    "$AR" rcs "$prefix/lib/libcadical.a" "$o"/*.o
    cp "$s/cadical.hpp" "$prefix/include/"
}

# ---------------------------------------------------------------- the tools, from deps/

prjxray() {
    say prjxray xc7frames2bit
    git -C "$deps/prjxray" submodule update --init --recursive
    xcmake -S "$deps/prjxray" -B "$bd/prjxray" > "$bd/prjxray-configure.log"
    cmake --build "$bd/prjxray" --target xc7frames2bit --parallel "$jobs" > "$bd/prjxray.log" 2>&1 ||
        { grep -m10 -B2 'error' "$bd/prjxray.log" >&2; exit 1; }
}

fasm2netlist() {
    say fasm2netlist
    git -C "$deps/fasm2netlist" submodule update --init --recursive
    [ -f "$prefix/lib/libcadical.a" ] || cadical
    xcmake -S "$deps/fasm2netlist" -B "$bd/fasm2netlist" -DLVS_Z3=OFF -DCADICAL_ROOT="$prefix" > "$bd/fasm2netlist-configure.log"
    cmake --build "$bd/fasm2netlist" --target tileverilog lvs_equiv --parallel "$jobs" > "$bd/fasm2netlist.log" 2>&1 ||
        { grep -m10 -B2 'error' "$bd/fasm2netlist.log" >&2; exit 1; }
}

nextpnr() {
    say nextpnr-himbaechel
    git -C "$deps/nextpnr" submodule update --init --recursive
    [ -f "$prefix/lib/libboost_program_options.a" ] || boost
    # bbasm, for the chip databases, runs here (only the nextpnr-himbaechel target is built: the databases are data, and
    # come from the native build, scripts/build-deps.sh)
    if [ ! -f "$host/bba/bba-export.cmake" ]; then
        cmake -S "$deps/nextpnr/bba" -B "$host/bba" -G Ninja -DCMAKE_BUILD_TYPE=Release \
            -DBoost_ROOT="$(brew --prefix boost)" > /dev/null
        cmake --build "$host/bba" > /dev/null
    fi
    xcmake -S "$deps/nextpnr" -B "$bd/nextpnr" -DARCH=himbaechel -DHIMBAECHEL_UARCH=xilinx -DBUILD_GUI=OFF -DBUILD_PYTHON=OFF \
        -DHIMBAECHEL_XILINX_DEVICES=xc7a50t -DHIMBAECHEL_PRJXRAY_DB="$deps/prjxray-db" -DUSE_IPO=OFF \
        -DBoost_ROOT="$prefix" -DBoost_USE_STATIC_LIBS=ON -DEigen3_DIR="$(brew --prefix eigen)/share/eigen3/cmake" \
        -DBBA_IMPORT="$host/bba/bba-export.cmake" > "$bd/nextpnr-configure.log"
    cmake --build "$bd/nextpnr" --target nextpnr-himbaechel --parallel "$jobs" > "$bd/nextpnr.log" 2>&1 ||
        { grep -m10 -B2 'error' "$bd/nextpnr.log" >&2; exit 1; }
}

verilator() {
    say Verilator
    git -C "$deps/verilator" submodule update --init --recursive
    [ -f "$deps/verilator/configure" ] || (cd "$deps/verilator" && autoconf)
    mkdir -p "$bd/verilator"
    # system(), which iOS marks unavailable, is renamed synthgui_no_system: synthgui's says it cannot run commands
    # (toolthread.cpp). V3Os::system is renamed with it, consistently, as the header comes first in every file.
    mkdir -p "$host/include"
    cat > "$host/include/ios-no-system.h" <<'HDR'
/* scripts/ios-deps.sh: force-included into Verilator's iOS build */
#include <stdlib.h>
#ifdef __cplusplus
extern "C"
#endif
int synthgui_no_system(const char* command);
#define system synthgui_no_system
HDR
    # FlexLexer.h from the flex that makes the lexer, ahead of the Xcode toolchain's older one (flex 2.5)
    cp "$(dirname "$(command -v flex)")/../include/FlexLexer.h" "$host/include/"
    # only verilator_bin's objects are wanted (tool-objects.sh links them): no install, no coverage tool. Its own link
    # fails, wanting synthgui_no_system, which synthgui defines
    # ABC (libabc.a) builds inside its source: the iOS one in a copy, not over the Mac's (ABC_DIR, which Verilator's
    # makefiles and tool-objects.sh's dry run take from the environment), with the same system()
    rsync -a --exclude '*.o' --exclude '*.d' --exclude '*.a' "$deps/verilator/third_party/abc/" "$bd/abc/"
    export ABC_DIR=$bd/abc
    local abcflags="-DABC_USE_STDINT_H -I$host/include -I$compat -include $host/include/ios-no-system.h"
    (cd "$bd/verilator" && { [ -f Makefile ] || xconf "$deps/verilator/configure" CXXFLAGS="-O3 -I$host/include -include $host/include/ios-no-system.h" \
            > configure.log 2>&1; } &&
        make -j"$jobs" -C src ABC_ARCHFLAGS="$abcflags" "$ABC_DIR/libabc.a" > make.log 2>&1 &&
        { make -j"$jobs" -C src ../bin/verilator_bin >> make.log 2>&1 ||
            { grep -q 'ld: symbol(s) not found' make.log &&
                ! grep -E '^  "[^"]+", referenced from' make.log | grep -v '"_synthgui_no_system"'; }; }) ||
        { grep -m10 -B3 'error' "$bd/verilator/make.log" "$bd/verilator/configure.log" >&2; exit 1; }
}

sta() {
    say OpenSTA
    [ -f "$prefix/lib/libtcl8.6.a" ] || tcl
    [ -f "$prefix/lib/libcudd.a" ] || cudd
    # FlexLexer.h from the flex that makes the lexers, ahead of the Xcode toolchain's older one; the flow runs only sta
    mkdir -p "$host/include/flex"
    cp "$(dirname "$(command -v flex)")/../include/FlexLexer.h" "$host/include/flex/"
    xcmake -S "$deps/OpenSTA" -B "$bd/OpenSTA" -DCMAKE_INSTALL_PREFIX="$prefix" -DCUDD_DIR="$prefix" -DUSE_TCL_READLINE=OFF \
        -DBUILD_TESTS=OFF -DFLEX_INCLUDE_DIR="$host/include/flex" -DTCL_LIBRARY="$prefix/lib/libtcl8.6.a" \
        -DTCL_HEADER="$prefix/include/tcl.h" -DEigen3_DIR="$(brew --prefix eigen)/share/eigen3/cmake" \
        > "$bd/OpenSTA-configure.log"
    cmake --build "$bd/OpenSTA" --target sta --parallel "$jobs" > "$bd/OpenSTA.log" 2>&1 ||
        { grep -m10 -B3 'error' "$bd/OpenSTA.log" >&2; exit 1; }
}

toolobjs() {   # TOOLOBJS="nextpnr sta" for some of them (default: all that are built)
    local t=${TOOLOBJS:-} log
    if [ -z "$t" ]; then
        [ -f "$bd/prjxray/tools/xc7frames2bit" ] && t+=" xc7frames2bit"
        [ -f "$bd/fasm2netlist/tileverilog" ] && t+=" tileverilog"
        [ -f "$bd/fasm2netlist/lvs_equiv" ] && t+=" lvs_equiv"
        [ -f "$bd/nextpnr/nextpnr-himbaechel" ] && t+=" nextpnr"
        [ -f "$bd/verilator/src/obj_opt/V3Options.o" ] && t+=" verilator"
        [ -f "$bd/OpenSTA/sta" ] && t+=" sta"
    fi
    say tool objects $t
    log=$xb/toolobjs.log
    ln -sfn "$prefix" "$bd/prefix"
    export ABC_DIR=$bd/abc
    # shellcheck disable=SC2086
    BUILD_DEPS=$bd "$root/scripts/tool-objects.sh" $t > "$log" 2>&1 || { tail -20 "$log" >&2; exit 1; }
    grep '^== ' "$log"
}

steps=("$@")
[ ${#steps[@]} -gt 0 ] || steps=(boost tcl cudd cadical prjxray fasm2netlist nextpnr verilator sta toolobjs)
for s in "${steps[@]}"; do "$s"; done
