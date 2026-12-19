// embedded -- see embedded.hpp.  SYNTHGUI_TOOL_<name> is defined (CMakeLists.txt) for each object the build links.
#include "embedded.hpp"

#include <algorithm>
#include <cctype>
#include <cstdint>
#include <cstring>

extern "C" [[noreturn]] void synthgui_tool_exit(int code);  // toolthread.cpp
#if defined(SYNTHGUI_TOOL_sta) && !defined(_WIN32)
// Tcl's, which OpenSTA links (on Windows renamed into the tool's object with the rest of Tcl, exit() included)
extern "C" void (*Tcl_SetExitProc(void (*proc)(void*)))(void*);
#endif

// the renamed mains (scripts/tool-objects.sh: main becomes <name>_main, a C symbol)
extern "C" {
#ifdef SYNTHGUI_TOOL_verilator
int verilator_main(int, char**);
#endif
#ifdef SYNTHGUI_TOOL_nextpnr
int nextpnr_main(int, char**);
#endif
#ifdef SYNTHGUI_TOOL_sta
int sta_main(int, char**);
#endif
#ifdef SYNTHGUI_TOOL_openfpgaloader
int openfpgaloader_main(int, char**);
#endif
#ifdef SYNTHGUI_TOOL_xc7frames2bit
int xc7frames2bit_main(int, char**);
#endif
#ifdef SYNTHGUI_TOOL_tileverilog
int tileverilog_main(int, char**);
#endif
#ifdef SYNTHGUI_TOOL_lvs_equiv
int lvs_equiv_main(int, char**);
#endif
}

namespace embedded {

const std::vector<Tool>& tools() {
    static const std::vector<Tool> t = {
#ifdef SYNTHGUI_TOOL_verilator
        {"verilator_bin", "verilator", verilator_main},
#endif
#ifdef SYNTHGUI_TOOL_nextpnr
        {"nextpnr-himbaechel", "nextpnr", nextpnr_main},
#endif
#ifdef SYNTHGUI_TOOL_sta
        {"sta", "sta", sta_main},
#endif
#ifdef SYNTHGUI_TOOL_openfpgaloader
        {"openFPGALoader", "openfpgaloader", openfpgaloader_main},
#endif
#ifdef SYNTHGUI_TOOL_xc7frames2bit
        {"xc7frames2bit", "xc7frames2bit", xc7frames2bit_main},
#endif
#ifdef SYNTHGUI_TOOL_tileverilog
        {"tileverilog", "tileverilog", tileverilog_main},
#endif
#ifdef SYNTHGUI_TOOL_lvs_equiv
        {"lvs_equiv", "lvs_equiv", lvs_equiv_main},
#endif
    };
    return t;
}

static std::string programName(const std::string& path) {
    std::string name = path.substr(path.find_last_of("/\\") + 1);
    // the projects name the programs without .exe; Windows may hand them back with it, in any case
    if (name.size() > 4) {
        std::string ext = name.substr(name.size() - 4);
        std::transform(ext.begin(), ext.end(), ext.begin(), [](unsigned char c) { return (char)std::tolower(c); });
        if (ext == ".exe") name.resize(name.size() - 4);
    }
    return name;
}

std::string linkable(const std::string& path) {
    const std::string name = programName(path);
    for (const char* p : {"verilator_bin", "nextpnr-himbaechel", "sta", "openFPGALoader", "xc7frames2bit", "tileverilog", "lvs_equiv"})
        if (name == p) return name;
    return "";
}

const Tool* forProgram(const std::string& path) {
    const std::string name = programName(path);
    for (const Tool& t : tools())
        if (name == t.program) return &t;
    return nullptr;
}

void prepare(const Tool& t) {
#if defined(SYNTHGUI_TOOL_sta) && !defined(_WIN32)
    if (!strcmp(t.program, "sta")) Tcl_SetExitProc([](void* status) { synthgui_tool_exit((int)(intptr_t)status); });
#else
    (void)t;
#endif
}

}  // namespace embedded
