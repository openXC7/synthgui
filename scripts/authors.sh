#!/bin/sh
# scripts/authors.sh - write assets/authors.txt: the authors of synthgui and of each component under deps/, from their git
# history, by surname then first name. Names only: no addresses. An author's commits are counted together by address, under the
# name of their latest commit (so a renamed author appears once, by the name they use now); a repository's .mailmap and
# assets/authors.mailmap (renames after an author's last commit) apply first, assets/authors.names (the form an author
# wants their name in) last; other names in capitals (TAKATSUKASA) are shown in the conventional form (Takatsukasa). Bots (CI accounts and the like) are left
# out. A component whose history is an import credits its authors as its sources name them too (the fourth field). The splash screen and the About dialog read the file (main.cpp, credits()); run
# this again when a dependency moves, and commit the result.
set -e
root=$(cd "$(dirname "$0")/.." && pwd)
out=$root/assets/authors.txt
tmp=$out.tmp

# NAME|PATH|WHAT|AUTHORS FROM ITS SOURCES (comma-separated, before the history's)|TOOL OBJECT, in the order of the flow.
# The tool object (tool-objects.sh's name, embedded::Tool::object) is the one the component is linked in as: a build
# without it does not credit the component (an iOS app has no openFPGALoader). None: always credited.
components='synthgui|.|the flow and this app||
Verilator|deps/verilator|synthesis||verilator
nextpnr|deps/nextpnr|placement and routing||nextpnr
Project X-Ray|deps/prjxray|bitstream generation||xc7frames2bit
prjxray-db|deps/prjxray-db|the 7-series device database||
OpenSTA|deps/OpenSTA|static timing analysis||sta
fasm2netlist|deps/fasm2netlist|layout versus schematic||lvs_equiv
openFPGALoader|deps/openFPGALoader|JTAG programming||openfpgaloader
CUDD|deps/cudd|decision diagrams, in OpenSTA|Fabio Somenzi|sta'

# surname (the name's last word; a one-word handle is its own), then first name; case and accents aside, the Latin
# alphabet before other scripts
sort_by_surname() {
    # names in the Latin alphabet (ASCII, or UTF-8 lead bytes C3-C9: accented Latin) first, other scripts after them
    LC_ALL=C awk '{ n = split($0, w, " "); c = substr(w[n], 1, 1)
                    printf "%d%s %s\t%s\n", !(c ~ /[A-Za-z0-9]/ || c ~ /[\303-\311]/), w[n], $0, $0 }' |
        LC_ALL=en_US.UTF-8 sort -f -t"$(printf '\t')" -k1,1 | cut -f2
}

{
    echo "# written by scripts/authors.sh from each component's git history: by surname, bots left out"
    echo "$components" | while IFS='|' read -r name path what credited object; do
        [ -e "$root/$path/.git" ] || { echo "authors.sh: $path is not a git checkout, skipped" >&2; continue; }
        echo "== $name|$what|$object"
        {   [ -z "$credited" ] || echo "$credited" | tr ',' '\n'
        # newest first: the first name seen for an address is its author's latest
        git -C "$root/$path" -c mailmap.file="$root/assets/authors.mailmap" log --format='%aE%x09%aN' |
            awk -F'\t' -v names="$root/assets/authors.names" '
                BEGIN { while ((getline l < names) > 0) if (l !~ /^#/ && split(l, f, "|") == 2) as[f[1]] = f[2] }
                # a word in capitals in the conventional form (TAKATSUKASA: Takatsukasa); not initials or a handle with
                # digits (TG, ND-00), and not a name authors.names gives as it is to be shown
                function conventional(name,   out, w) {
                    if (length(name) <= 2 || name ~ /[0-9]/) return name
                    out = ""
                    while (match(name, /[A-Z][A-Z]+/)) {
                        w = substr(name, RSTART, RLENGTH)
                        if (substr(name, RSTART + RLENGTH, 1) ~ /[a-z]/) { out = out substr(name, 1, RSTART + RLENGTH - 1) }
                        else out = out substr(name, 1, RSTART - 1) substr(w, 1, 1) tolower(substr(w, 2))
                        name = substr(name, RSTART + RLENGTH)
                    }
                    return out name
                }
                { e = tolower($1); if (!(e in who)) who[e] = ($2 in as) ? as[$2] : conventional($2); n[who[e]]++ }
                END { for (a in n) printf "%d\t%s\n", n[a], a }' |
            sort -t"$(printf '\t')" -k1,1nr -k2 | cut -f2 |
            grep -viE '(\[bot\]|[-_ ]bot$|^bot$|[-_ ]robot$|github[- ]action|dependabot|renovate|pre-commit|^verilator ci$|^travis|^jenkins|^root$|^unknown$)' |
            { if [ -n "$credited" ]; then grep -vxF -f /dev/fd/3 3<<EOC
$(echo "$credited" | tr ',' '\n')
EOC
              else cat; fi; }
        } | sort_by_surname
    done
} > "$tmp"
mv "$tmp" "$out"
echo "$out: $(grep -c '^== ' "$out") components, $(grep -vc '^[#=]' "$out") names"
