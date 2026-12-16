#!/usr/bin/env bash
# Turn each tool the flow runs into one relocatable object that synthgui links in, so the Windows package is one
# program (one Authenticode signature) instead of eight (SYNTHGUI_STATIC_TOOLS in CMakeLists.txt, tools/embedded/).
#
#   scripts/tool-objects.sh [tool ...]   tools: verilator nextpnr sta openfpgaloader xc7frames2bit tileverilog lvs_equiv
#                                        (default: all of them; run after scripts/build-deps.sh built them)
#
# For each tool, from the link command its own build used (CMake's link.txt, Ninja's command for the target, or
# Verilator's makefile):
#
#   1. the same objects and static libraries are linked with -r into one object, build-deps/toolobjs/NAME.o
#      (with -flinker-output=nolto-rel where the build used LTO, so the result is plain code);
#   2. main is renamed NAME_main, which synthgui calls on the tool's thread (tools/embedded/embedded.cpp, toolthread.h),
#      and the tool gets an exit() of its own (exit, _exit, _Exit, quick_exit: exit_shim below) that ends the run there
#      instead of the program;
#   3. every other strong definition is made local, so two tools may each define the same name (ABC inside Verilator
#      and OpenSTA both carry a CUDD, tileverilog and lvs_equiv share regmap.cpp) without a clash.  Weak definitions --
#      C++ inline and template code, COMDAT, in a '.text$name' section on Windows -- stay global: the final link
#      merges them across tools as it would within one program, and localising them leaves references into
#      sections the merge discards;
#   4. the shared and system libraries the command named go to NAME.libs, for synthgui's link.
#
# Afterwards the weak symbols that two tools both define outside the C++ standard library are listed: the final link
# keeps one copy, so they must be the same code (shared headers: Eigen, FlexLexer). Something else there is a real clash.
#
# Verilator is linked without jemalloc: its malloc would replace the whole program's, or, localised, would be handed
# memory the C library allocated (strdup).  Its operator new is synthgui's, which allocates from the tool's own mimalloc
# heap while it runs on its thread (toolthread.cpp).
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
bd=${BUILD_DEPS:-$root/build-deps}
out=$bd/toolobjs
mkdir -p "$out"
say() { printf '== %s\n' "$*"; }

# The command that runs the linker, from a build command as Ninja on Windows writes it: the whole command inside
# C:\Windows\system32\cmd.exe /C "cd . && COMMAND && cd ." (any path, any case), and of the pieces joined by &&
# the one with -o.  Elsewhere the command is returned as it is.
unwrap_cmd() {
    local c=$1 p best=
    shopt -s nocasematch
    if [[ $c =~ cmd(\.exe)?\ +/c\ +\"(.*)\"[[:space:]]*$ ]]; then c=${BASH_REMATCH[2]}; fi
    shopt -u nocasematch
    while :; do
        p=${c%% && *}
        case " $p " in *" -o "*) best=$p; break ;; esac
        [ "$p" = "$c" ] && break
        c=${c#* && }
    done
    printf '%s' "${best:-$c}"
}

# The tool's own exit(): its calls to exit, _exit, _Exit and quick_exit go to synthgui_tool_exit (toolthread.cpp), which
# returns to the start of the run on the tool's thread with that status.  COMPILER builds it into OUT, which goes into the
# relocatable link, where these definitions, like the tool's others, become local.  (Windows renames the calls instead:
# make_archive.)
exit_shim() {
    local cc=$1 o=$2; shift 2   # then the link's target options (-arch, -isysroot, -target, -m...-version-min)
    cat > "$o.c" <<'SHIM'
__attribute__((noreturn)) void synthgui_tool_exit(int code);
__attribute__((noreturn)) void exit(int code) { synthgui_tool_exit(code); }
__attribute__((noreturn)) void _exit(int code) { synthgui_tool_exit(code); }
__attribute__((noreturn)) void _Exit(int code) { synthgui_tool_exit(code); }
__attribute__((noreturn)) void quick_exit(int code) { synthgui_tool_exit(code); }
#ifdef __APPLE__
/* Mach-O: each run starts from the tool's image as loaded (toolthread.cpp), and its heap goes when it ends, so what the
   tool would do at the program's exit -- its globals' and thread-local variables' destructors -- has nothing left to do:
   registered nowhere */
int atexit(void (*f)(void)) { (void)f; return 0; }
int __cxa_atexit(void (*f)(void*), void* a, void* d) { (void)f; (void)a; (void)d; return 0; }
void _tlv_atexit(void (*f)(void*), void* a) { (void)f; (void)a; }
/* the tool's C allocations from the run's heap too (toolthread.cpp), so that they go with it; on its other threads, and
   what the C library allocates itself (strdup, FILE), the C library's malloc, which free here knows from the heap's */
typedef __SIZE_TYPE__ size_t;
void* synthgui_tool_malloc(size_t n);
void* synthgui_tool_calloc(size_t n, size_t size);
void* synthgui_tool_realloc(void* p, size_t n);
void synthgui_tool_free(void* p);
int synthgui_tool_posix_memalign(void** p, size_t align, size_t n);
void* malloc(size_t n) { return synthgui_tool_malloc(n); }
void* calloc(size_t n, size_t size) { return synthgui_tool_calloc(n, size); }
void* realloc(void* p, size_t n) { return synthgui_tool_realloc(p, n); }
void free(void* p) { synthgui_tool_free(p); }
int posix_memalign(void** p, size_t align, size_t n) { return synthgui_tool_posix_memalign(p, align, n); }
#endif
SHIM
    "$cc" "$@" -x c -c -O2 -fPIC -fno-lto -fno-builtin -w "$o.c" -o "$o"
    rm -f "$o.c"
}

# Mach-O: OBJECT SECTION...: these sections of OBJECT become plain data (S_REGULAR), kept by a link that drops what
# nothing refers to (-dead_strip, Xcode's).  The linker runs a section of static constructors (S_MOD_INIT_FUNC_POINTERS)
# at load whatever its name; renamed and plain, they are synthgui's to run, before each run of the tool
# (toolthread.cpp), and only its name refers to them.  Compiled for this machine, once.
sect_regular() {
    local h=$out/.sectregular
    if [ ! -x "$h" ]; then
        cat > "$h.c" <<'SECT'
#include <mach-o/loader.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(int argc, char** argv) {
    FILE* f = fopen(argv[1], "r+b");
    if (!f) { perror(argv[1]); return 1; }
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    rewind(f);
    unsigned char* b = malloc(n);
    if (!b || fread(b, 1, n, f) != (size_t)n) { perror(argv[1]); return 1; }
    struct mach_header_64* h = (struct mach_header_64*)b;
    if (h->magic != MH_MAGIC_64) { fprintf(stderr, "%s: not a 64-bit Mach-O object\n", argv[1]); return 1; }
    unsigned char* p = b + sizeof *h;
    for (uint32_t i = 0; i < h->ncmds; ++i, p += ((struct load_command*)p)->cmdsize) {
        if (((struct load_command*)p)->cmd != LC_SEGMENT_64) continue;
        struct segment_command_64* sg = (struct segment_command_64*)p;
        struct section_64* s = (struct section_64*)(sg + 1);
        for (uint32_t k = 0; k < sg->nsects; ++k)
            for (int a = 2; a < argc; ++a)
                if (!strncmp(s[k].sectname, argv[a], 16))
                    s[k].flags = (s[k].flags & ~SECTION_TYPE) | S_REGULAR | S_ATTR_NO_DEAD_STRIP;
    }
    rewind(f);
    if (fwrite(b, 1, n, f) != (size_t)n || fclose(f)) { perror(argv[1]); return 1; }
    return 0;
}
SECT
        xcrun cc -O2 -w "$h.c" -o "$h" && rm -f "$h.c"
    fi
    "$h" "$@"
}

# a path as MSYS spells it (D:/a/x or D:\a\x is /d/a/x), so it compares with this script's own; others unchanged
msys_path() {
    case $1 in ?:[/\\]*) if command -v cygpath > /dev/null; then cygpath -u "$1"; return; fi ;; esac
    printf '%s' "$1"
}

# DIR PATH: PATH made absolute against DIR, its . and .. resolved by name, as realpath -m does (macOS's has no -m)
abspath() {
    local p=$2 part n
    local -a parts=()
    case $p in /*) ;; *) p=$1/$p ;; esac
    set -f
    local IFS=/
    for part in $p; do
        case $part in
            ''|.) ;;
            ..) n=${#parts[@]}; [ "$n" -gt 0 ] && unset "parts[$((n - 1))]" ;;
            *) parts+=("$part") ;;
        esac
    done
    set +f
    if [ ${#parts[@]} -gt 0 ]; then printf '/%s' "${parts[@]}"; else printf /; fi
}

# the link command of TARGET in the CMake build DIR, as "WORKDIR<TAB>COMMAND"
cmake_link() {
    local dir=$1 target=$2 f
    if [ -f "$dir/build.ninja" ]; then
        local c
        c=$(ninja -C "$dir" -t commands "$target" | tail -1)
        c=$(unwrap_cmd "$c")
        printf '%s\t%s\n' "$dir" "$c"
        return
    fi
    f=$(find "$dir/" -path "*/CMakeFiles/$target.dir/link.txt" | head -1)
    [ -n "$f" ] || { echo "no link command for $target under $dir (build it first)" >&2; exit 1; }
    # link.txt runs from the directory that holds CMakeFiles/
    printf '%s\t%s\n' "$(dirname "$(dirname "$(dirname "$f")")")" "$(head -1 "$f")"
}

# Verilator's link, from its makefile's dry run, without jemalloc and --gc-sections (which -r refuses)
verilator_link() {
    local src=$bd/verilator/src c
    c=$(make -B -n -C "$src/obj_opt" TGT=../../bin/verilator_bin.toolobj -f ../Makefile_obj 2>/dev/null |
        grep -E -- '-o \.\./\.\./bin/verilator_bin\.toolobj' | tail -1)
    [ -n "$c" ] || { echo "no link command for verilator_bin (scripts/build-deps.sh verilator first)" >&2; exit 1; }
    c=${c//-Xlinker --whole-archive -l:libjemalloc.a -Xlinker --no-whole-archive/}
    c=${c//-Xlinker -gc-sections/}
    printf '%s\t%s\n' "$src/obj_opt" "$c"
}

# Windows: a definition marked dllexport (OpenSTA's Tcl entry points, Sta_Init) leaves "-export:NAME" in the object's
# .drectve section, an instruction to synthgui.exe's link to export it; made local above, the link then fails with
# "cannot export Sta_Init: symbol not found".  synthgui.exe exports nothing, so the -export: directives go and the
# section's other directives stay.
drop_exports() {
    local o=$1 d=$1.drectve
    [ "$win" = 1 ] || return 0
    $OBJDUMP -h "$o" | grep -q '[[:space:]]\.drectve[[:space:]]' || return 0
    $OBJCOPY --dump-section .drectve="$d" "$o"
    local n
    n=$(grep -a -o -- '-export:' "$d" | wc -l)
    if [ "$n" -gt 0 ]; then
        # -export:NAME, -export:"NAME" and either with ,data
        sed -E 's/ ?-export:("[^"]*"|[^ ,"]+)(,data)?//g' "$d" > "$d.new"
        if [ -n "$(tr -d ' \0' < "$d.new")" ]; then
            $OBJCOPY --update-section .drectve="$d.new" "$o"
        else
            $OBJCOPY --remove-section .drectve "$o"
        fi
        say "$(basename "$o" .o): $n export directives removed"
    fi
    rm -f "$d" "$d.new"
}

# Windows: NAME WORKDIR LIBS... -- ARGS...  A relocatable link (ld -r) of PE objects merges sections of the same name
# from different inputs, so a C++ inline function's COMDAT section loses the unwind data and jump tables that go with
# it; the final link then keeps one copy and the data of another (nextpnr linked into synthgui.exe and died, or did
# not link: "relocation truncated to fit ... against .text$...").  So on Windows the objects stay as they are: every
# strong definition outside a COMDAT section, in the tool's objects and in the static libraries it links, is renamed
# NAME__SYMBOL (main: NAME_main) in all of them, the objects go into NAME.a (linked whole), the libraries into
# NAME.libdir/ (linked as libraries, so only the members it needs), and the linker sees what it would in the tool's
# own build.
make_archive() {
    local name=$1 wd=$2; shift 2
    local -a libs=() objs=() archives=()
    while [ $# -gt 0 ] && [ "$1" != -- ]; do libs+=("$1"); shift; done
    shift
    local x n=0 d=$out/$name.objs l=$out/$name.libdir
    rm -rf "$d" "$l"; mkdir -p "$d" "$l"
    for x in "$@"; do
        case "$x" in
            *.dll.a) ;;
            *.o|*.obj) n=$((n + 1)); cp "$(cd "$wd" && realpath "$(msys_path "$x")")" "$d/$(printf %04d $n)-$(basename "$x")" ;;
            *.a) n=$((n + 1)); archives+=("$(printf %04d $n)-$(basename "$x")"); cp "$(cd "$wd" && realpath "$(msys_path "$x")")" "$l/${archives[-1]}" ;;
        esac
    done
    # each library's members, one directory per library (kept in the archive's order)
    local a m
    for a in ${archives[@]+"${archives[@]}"}; do
        mkdir -p "$l/$a.x"
        if [ -n "$($AR t "$l/$a" | sort | uniq -d)" ]; then
            echo "$name: $a has two members of one name; renamed whole, export directives kept" >&2
            rmdir "$l/$a.x"
            continue
        fi
        (cd "$l/$a.x" && $AR x "../$a")
    done
    # the strong definitions outside COMDAT, over everything the tool links
    find "$d" "$l" -type f \( -name '*.o' -o -name '*.obj' -o -name '*.a' \) -print0 | sort -z |
        xargs -0 $NM -f sysv --defined-only -g 2>/dev/null |
        awk -F'|' '{
            gsub(/ /, "", $1); gsub(/ /, "", $3); gsub(/ /, "", $7)
            if ($1 == "") next
            if ($3 ~ /^[WVvw]$/ || $7 ~ /\$/) { print $1 > "/dev/stderr"; next }   # weak or COMDAT: stays as it is
            print $1
        }' 2> "$out/$name.weak.u" | LC_ALL=C sort -u > "$out/$name.strong"
    LC_ALL=C sort -u "$out/$name.weak.u" > "$out/$name.weak"
    rm -f "$out/$name.weak.u"
    awk -v t="$name" '{ print $1, ($1 == "main" ? t "_main" : t "__" $1) }' "$out/$name.strong" > "$out/$name.map"
    # the tool's exit(), called directly or through the C runtime's import table, goes to synthgui_tool_exit (exit_shim)
    local e
    for e in exit _exit _Exit quick_exit; do
        grep -q "^$e " "$out/$name.map" || printf '%s synthgui_tool_exit\n__imp_%s __imp_synthgui_tool_exit\n' "$e" "$e" >> "$out/$name.map"
    done
    grep -q '^main ' "$out/$name.map" || { echo "$name: no main among its objects" >&2; exit 1; }
    local f
    for f in "$d"/* "$l"/*.x/*; do
        [ -f "$f" ] || continue
        $OBJCOPY --redefine-syms="$out/$name.map" "$f" 2> >(grep -v 'COMDAT symbol' >&2)
        drop_exports "$f"
    done
    # the libraries again, from their renamed members in the original order (or renamed whole, above)
    for a in ${archives[@]+"${archives[@]}"}; do
        if [ -d "$l/$a.x" ]; then
            # member order does not matter to the linker, which looks members up in the archive's index
            rm -f "$l/$a"
            (cd "$l/$a.x" && $AR rcs "../$a" ./*)
            rm -rf "$l/$a.x"
        else
            $OBJCOPY --redefine-syms="$out/$name.map" "$l/$a" 2> >(grep -v 'COMDAT symbol' >&2)
        fi
    done
    rm -f "$out/$name.a"
    (cd "$d" && $AR rcs "$out/$name.a" ./*)
    rm -rf "$d"
    # the libraries relative to this directory (CMakeLists.txt resolves them), as the package job unpacks it elsewhere
    { for a in ${archives[@]+"${archives[@]}"}; do echo "$name.libdir/$a"; done; printf '%s\n' ${libs[@]+"${libs[@]}"}; } > "$out/$name.libs"
    rm -f "$out/$name.o"
    say "$name: $(du -h "$out/$name.a" | cut -f1) in $n inputs, $(wc -l < "$out/$name.strong") definitions renamed, libraries: ${libs[*]:-none}"
}

# macOS: NAME WORKDIR COMPILER LTO LIBS... -- ARGS...  Apple's toolchain has no objcopy, and its linker does steps 2
# and 3 itself in a second relocatable link: -alias gives main its new name, and -exported_symbols_list keeps only the
# listed symbols global -- NAME_main and the weak definitions (C++ inline and template code, "weak external" in nm -m),
# for the final link to merge -- while every other global becomes private extern, which a relocatable link turns into
# a local symbol (as it does unless -keep_private_externs).  Clang allocates registers without looking into what it
# calls (no IPA-RA, unlike GCC on Windows), so a merged copy of a weak function built by another tool is safe to call.
# what synthgui itself calls in a tool, when the tool has it inside (tools/embedded/embedded.cpp): stays global.
# Tcl_SetExitProc, for sta: a Tcl built into sta (iOS) rather than the shared library macOS has
app_calls() {
    case $1 in sta) echo _Tcl_SetExitProc ;; esac
}

make_macho() {
    local name=$1 wd=$2 cc=$3 lto=$4; shift 4
    local -a libs=() args=()
    while [ $# -gt 0 ] && [ "$1" != -- ]; do libs+=("$1"); shift; done
    shift
    args=("$@")
    # LTO bitcode is compiled to machine code by the relocatable link itself
    # the shim for the same target as the tool (a cross build: iOS, its simulator)
    local -a tgt=()
    local i
    for ((i = 0; i < ${#args[@]}; i++)); do
        case ${args[i]} in
            -arch|-isysroot|-target) tgt+=("${args[i]}" "${args[i + 1]}"); i=$((i + 1)) ;;
            --target=*|-m*-version-min=*|-mtargetos=*) tgt+=("${args[i]}") ;;
        esac
    done
    exit_shim "$cc" "$out/$name.exit.o" ${tgt[@]+"${tgt[@]}"}
    (cd "$wd" && "$cc" -r -nostdlib "${args[@]}" "$out/$name.exit.o" -o "$out/$name.raw.o")
    rm -f "$out/$name.exit.o"
    printf '%s\n' ${libs[@]+"${libs[@]}"} > "$out/$name.libs"
    # the global definitions: "weak external" stay global, the rest become local
    local calls
    calls=$(app_calls "$name" | tr '\n' ' ')
    # weak data (inline functions' statics and their guards, templates' static members) local too: the tool's own copy,
    # in its sections, which each run starts afresh -- merged, the copy kept might be another tool's or synthgui's
    nm -m -g -U "$out/$name.raw.o" | awk -v w="$out/$name.weak.u" -v l="$out/$name.localize" -v k="$out/$name.calls" \
        -v calls=" $calls" '
        { sym = $NF }
        sym == "_main" { next }
        index(calls, " " sym " ") { print sym > k; next }
        / weak external / && /\(__DATA,__(data|bss|common)\)/ { print sym > l; next }
        / weak external / { print sym > w; next }
        { print sym > l }'
    touch "$out/$name.weak.u" "$out/$name.localize" "$out/$name.calls"
    LC_ALL=C sort -u "$out/$name.weak.u" > "$out/$name.weak"
    { cat "$out/$name.weak" "$out/$name.calls"; echo "_${name}_main"; } > "$out/$name.exported"
    # the tool's data, zero-filled data and constructors in sections of its own (toolthread.cpp), at most 16 characters
    local sn=${name:0:10} sec
    local -a ren=()
    for sec in data:d bss:b common:c mod_init_func:i mod_term_func:t; do
        ren+=(-Wl,-rename_section,__DATA,__${sec%%:*},__DATA,__sg${sec##*:}_$sn)
    done
    "$cc" -r -nostdlib ${tgt[@]+"${tgt[@]}"} "$out/$name.raw.o" -Wl,-alias,_main,"_${name}_main" \
        -Wl,-exported_symbols_list,"$out/$name.exported" "${ren[@]}" -o "$out/$name.o"
    sect_regular "$out/$name.o" "__sgi_$sn" "__sgt_$sn"
    # the check that it worked: main under its new name, nothing of the tool's own left global but weak definitions
    nm -m -g -U "$out/$name.o" | grep -q " _${name}_main\$" || { echo "$name: no _${name}_main in $name.o" >&2; exit 1; }
    local strong
    strong=$(nm -m -g -U "$out/$name.o" | grep -v ' weak external ' | grep -v " _${name}_main\$" |
        grep -vcFf <(sed 's/^/ /' "$out/$name.calls"; echo ' _no_such_symbol_') || true)
    [ "$strong" = 0 ] || { echo "$name: $strong strong definitions still global in $name.o" >&2; exit 1; }
    rm -f "$out/$name.raw.o" "$out/$name.weak.u" "$out/$name.calls"
    say "$name: $(du -h "$out/$name.o" | cut -f1), $(wc -l < "$out/$name.localize") definitions local, libraries: ${libs[*]:-none}"
}

# NAME WORKDIR COMMAND: steps 1-4 above
make_object() {
    local name=$1 wd=$2 cmd=$3
    local -a a args=() libs=()
    local lto=0 skip=0 fw=0 x
    read -ra a <<< "$cmd"
    # the compiler as a Windows path (C:\msys64\mingw64\bin\c++.exe): bash runs it by its MSYS path
    a[0]=${a[0]//\"/}
    case ${a[0]} in *\\*|?:*) a[0]=$(msys_path "${a[0]}") ;; esac
    # the target, from the compiler: Windows objects (MINGW64, or a MinGW-w64 cross compiler) need the steps marked
    # "Windows" below, and a cross build the binutils for its target (x86_64-w64-mingw32-objcopy ...)
    local machine
    machine=$("${a[0]}" -dumpmachine 2>/dev/null || true)
    win=0
    case $machine in *mingw*|*windows*) win=1 ;; esac
    local pfx=
    if [ "$win" = 1 ] && [ "$(uname -s | cut -c1-5)" != MINGW ] && command -v "$machine-objcopy" > /dev/null; then pfx=$machine-; fi
    OBJCOPY=${OBJCOPY_OVERRIDE:-${pfx}objcopy} NM=${NM_OVERRIDE:-${pfx}nm} OBJDUMP=${OBJDUMP_OVERRIDE:-${pfx}objdump} AR=${AR_OVERRIDE:-${pfx}ar}
    for x in "${a[@]:1}"; do
        x=${x//\"/}
        if [ $skip = 1 ]; then skip=0; continue; fi
        # macOS: -framework NAME is one library in two words
        if [ $fw = 1 ]; then fw=0; libs+=("-framework $x"); continue; fi
        case "$x" in
            -o) skip=1 ;;
            -framework) fw=1 ;;
            -Wl,--dependency-file=*|-Wl,--out-implib,*|-Wl,--major-image-version,*|-Wl,--subsystem,*|-static-libgcc|-static-libstdc++) ;;
            # macOS: final-link options that a relocatable link (-r) refuses or has no use for
            -Wl,-search_paths_first|-Wl,-headerpad_max_install_names|-Wl,-dead_strip|-Wl,-dead_strip_dylibs|-Wl,-rpath,*) ;;
            -flto*) lto=1 ;;
            -fno-fat-lto-objects) ;;
            *.so|*.so.*|*.dylib|*.tbd|*.dll.a|*.lib|-l*|-pthread) libs+=("$x") ;;
            *) args+=("$x") ;;
        esac
    done
    # a -lNAME that is a static library this checkout built (build-deps/prefix: libusb, hidapi, libftdi for
    # openFPGALoader on Windows) goes into the object: synthgui's link, on another machine, has no build-deps/prefix
    local -a ldirs=() keep_libs=()
    for x in ${args[@]+"${args[@]}"}; do
        case "$x" in -L*) ldirs+=("$(abspath "$wd" "$(msys_path "${x#-L}")")") ;; esac
    done
    local bdreal d lib found
    bdreal=$(abspath "$PWD" "$bd")
    # and where this checkout installs them, in case the command names them without -L
    ldirs+=("$bdreal/prefix/lib")
    for x in ${libs[@]+"${libs[@]}"}; do
        found=
        case "$x" in
            -l:*) ;;
            -l*)
                for d in ${ldirs[@]+"${ldirs[@]}"}; do
                    case "$d" in "$bdreal"/*) ;; *) continue ;; esac
                    lib=$d/lib${x#-l}.a
                    if [ -f "$lib" ]; then found=$lib; break; fi
                done ;;
        esac
        if [ -n "$found" ]; then args+=("$found"); else keep_libs+=("$x"); fi
    done
    libs=(${keep_libs[@]+"${keep_libs[@]}"})
    # the -L directories outside this checkout go with the libraries, for synthgui's link to find them there too
    # (Homebrew's /opt/homebrew/lib, which is not on macOS's default search path); not on Windows, whose libraries are
    # in the prefix the package job unpacks
    if [ "$win" = 0 ] && [ ${#libs[@]} -gt 0 ]; then
        local -a dirs=()
        for d in ${ldirs[@]+"${ldirs[@]}"}; do
            case "$d" in "$bdreal"/*) ;; *) dirs+=("-L$d") ;; esac
        done
        libs=(${dirs[@]+"${dirs[@]}"} "${libs[@]}")
    fi
    if [ "$win" = 1 ]; then make_archive "$name" "$wd" ${libs[@]+"${libs[@]}"} -- "${args[@]}"; return; fi
    case $machine in *-apple-*) make_macho "$name" "$wd" "${a[0]}" "$lto" ${libs[@]+"${libs[@]}"} -- "${args[@]}"; return ;; esac
    local extra=()
    # one partition: GCC 15's partitioner fails on a relocatable LTO link (lto-partition.cc:236)
    [ $lto = 1 ] && extra=(-flto=auto -flto-partition=one -flinker-output=nolto-rel)
    # Windows: a COFF object holds at most 65279 sections, and a tool built with -ffunction-sections -fdata-sections
    # (Verilator, with ABC) has more: ld crashed writing it (exit 116, heap corruption).  The big-object format has no
    # such limit, and ld and objcopy read it like any other
    [ "$win" = 1 ] && extra+=(-Wl,--oformat=pe-bigobj-x86-64)
    exit_shim "${a[0]}" "$out/$name.exit.o" $(printf '%s\n' "${args[@]}" | grep -E '^(--target=|-m(arch|tune|abi)=)' || true)
    (cd "$wd" && "${a[0]}" -r -nostdlib ${extra[@]+"${extra[@]}"} "${args[@]}" "$out/$name.exit.o" -o "$out/$name.raw.o")
    rm -f "$out/$name.exit.o"
    printf '%s\n' ${libs[@]+"${libs[@]}"} > "$out/$name.libs"
    $OBJCOPY --redefine-sym main="${name}_main" "$out/$name.raw.o" "$out/$name.ren.o"
    # strong (T D B R C G S) definitions outside COMDAT sections become local
    $NM -f sysv --defined-only -g "$out/$name.ren.o" |
        awk -F'|' -v keep="${name}_main" '{
            gsub(/ /, "", $1); gsub(/ /, "", $3); gsub(/ /, "", $7)
            if ($1 == "" || $1 == keep) next
            if ($3 ~ /^[WVvw]$/) { print $1 > "/dev/stderr"; next }               # weak: stays global
            if ($7 ~ /\$/ || $7 ~ /^\.gnu\.linkonce/) { print $1 > "/dev/stderr"; next }  # COFF COMDAT
            print $1
        }' > "$out/$name.localize" 2> "$out/$name.weak.u"
    LC_ALL=C sort -u "$out/$name.weak.u" > "$out/$name.weak"
    rm -f "$out/$name.weak.u"
    $OBJCOPY --localize-symbols="$out/$name.localize" "$out/$name.ren.o" "$out/$name.o"
    # no debug information (KEEP_DEBUG=1 keeps it): Verilator's object is 448 MB with it and 85 MB without, nextpnr's
    # 294 MB and 7 MB, which matters for a CI cache and a package; the code is the same
    [ -n "${KEEP_DEBUG:-}" ] || $OBJCOPY --strip-debug "$out/$name.o"
    drop_exports "$out/$name.o"
    rm -f "$out/$name.raw.o" "$out/$name.ren.o"
    say "$name: $(du -h "$out/$name.o" | cut -f1), $(wc -l < "$out/$name.localize") definitions local, libraries: ${libs[*]:-none}"
}

build_one() {
    local t=$1 wl
    case $t in
        verilator) wl=$(verilator_link) ;;
        nextpnr) wl=$(cmake_link "$bd/nextpnr" nextpnr-himbaechel) ;;
        sta) wl=$(cmake_link "$bd/OpenSTA" sta) ;;
        openfpgaloader) wl=$(cmake_link "$bd/openFPGALoader" openFPGALoader) ;;
        xc7frames2bit) wl=$(cmake_link "$bd/prjxray" xc7frames2bit) ;;
        tileverilog|lvs_equiv) wl=$(cmake_link "$bd/fasm2netlist" "$t") ;;
        *) echo "unknown tool $t" >&2; exit 1 ;;
    esac
    make_object "$t" "${wl%%$'\t'*}" "${wl#*$'\t'}"
}

all=(verilator nextpnr sta openfpgaloader xc7frames2bit tileverilog lvs_equiv)
tools=("$@")
[ ${#tools[@]} -gt 0 ] || tools=("${all[@]}")
for t in "${tools[@]}"; do build_one "$t"; done

# the weak symbols two tools share outside the standard library: one copy is kept, so they must be the same code
say "weak symbols shared between tools, outside the C++ standard library"
shared=0
names=()
for t in "${all[@]}"; do [ -f "$out/$t.weak" ] && names+=("$t"); done
for ((i = 0; i < ${#names[@]}; i++)); do
    for ((j = i + 1; j < ${#names[@]}; j++)); do
        s=$(LC_ALL=C comm -12 "$out/${names[i]}.weak" "$out/${names[j]}.weak" | c++filt |
            grep -vE 'std::|__gnu_cxx|__cxxabiv|^DW\.ref\.|^__x86|^\.refptr\.' || true)
        [ -n "$s" ] || continue
        shared=1
        echo "${names[i]} / ${names[j]}:"
        echo "$s" | sed 's/^/    /' | cut -c1-160 | head -8
    done
done
[ $shared = 1 ] || echo "none"
