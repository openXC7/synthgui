// embedded -- the third-party tools linked into synthgui, so a package is one program to sign.
//
// With SYNTHGUI_STATIC_TOOLS (CMakeLists.txt) the build links the objects scripts/tool-objects.sh makes from each tool's
// own build: Verilator, nextpnr-himbaechel, OpenSTA, openFPGALoader, xc7frames2bit, tileverilog and lvs_equiv, each
// with its main renamed, its exit() its own (it returns to the run's start), and its other definitions local.  The flow
// (FlowRunner::runDirect in flow.h) runs a step's verilator_bin, nextpnr-himbaechel, ... on that tool's thread in this
// process, with the tool's own heap (toolthread.h): one signed executable, which never starts a copy of itself.
// `synthgui --tool verilator_bin ARGS` still runs one from a prompt.
//
// Without SYNTHGUI_STATIC_TOOLS nothing is linked, tools() is empty and the flow runs the separate executables.
#pragma once
#include <string>
#include <vector>

namespace embedded {

struct Tool {
    const char* program;              // the executable's name in the projects' commands (and argv[0] for the tool)
    const char* object;               // its object's name (tool-objects.sh: verilator, nextpnr ...), in its sections' names
    int (*main)(int argc, char** argv);
};

// the tools this build carries
const std::vector<Tool>& tools();

// the tool a step's program is, by its file name ("/x/nextpnr-himbaechel", "verilator_bin.exe"), or nullptr
const Tool* forProgram(const std::string& path);

// the program's name if it is one of the tools tool-objects.sh can link in, whether or not this build has it, else ""
std::string linkable(const std::string& path);

// before a run in this process: OpenSTA's Tcl, when it is a shared library, ends with Tcl_Exit, whose exit() is the C
// library's and not the tool's own; an exit handler of Tcl's brings it back to the run's start as the tool's exit() does
void prepare(const Tool& t);

}  // namespace embedded
