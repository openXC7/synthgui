# ios-data.cmake -- put the checkout's files the flow reads into the iOS app, which is the root Project::repoRoot gives
# there (an app reads only its own bundle and container).  CMakeLists.txt runs it after each build of synthgui for iOS:
#
#   cmake -DSRC=checkout -DAPP=synthgui.app -DPROJECTS="sonata_johnson;..." -DDEVICES="xc7a50t;..." -DSHARE=nextpnr/share
#         -P scripts/ios-data.cmake
#
# APP/xc7/            the Verilog cell models (xc7/*.v; the .py references stay out)
# APP/projects/       each PROJECT.json and its PROJECT-src/, and the files or folders it names in other projects'
#                     ({root}/projects/sonata-lib/..., cdc6000-src/...)
# APP/deps/prjxray-db/FAMILY/  for each family of the DEVICES: the family's own files and the DEVICES' directories
#                     (device and parts, xc7a50t*), not the other devices'
# APP/share/himbaechel/xilinx/chipdb-DEVICE.bin  where nextpnr, inside the app's executable, looks for its databases
# APP/build-deps/prefix/share/verilator/include/  Verilator's own sources (verilated_std.sv), the VERILATOR_ROOT the
#                     flow gives it, from deps/verilator
# APP/build-deps/prefix/lib/tcl8.6/  Tcl's script library, the TCL_LIBRARY the flow gives sta: TCL=dir, from the
#                     iOS build of Tcl (scripts/ios-deps.sh), without its time zones
# Only files that changed are copied.

# Xcode: the app's path is in the build's environment; APP from CMake has the platform's part as an unexpanded
# ${EFFECTIVE_PLATFORM_NAME}
if(DEFINED ENV{TARGET_BUILD_DIR} AND DEFINED ENV{WRAPPER_NAME})
    set(APP "$ENV{TARGET_BUILD_DIR}/$ENV{WRAPPER_NAME}")
endif()

function(copy_tree from to)
    file(GLOB_RECURSE files RELATIVE "${from}" "${from}/*")
    foreach(f ${files})
        copy_file("${from}/${f}" "${to}/${f}")
    endforeach()
endfunction()

# A project's folder: only what git would commit (tracked, or new and not ignored), so a local simulation's objects
# (sim/obj-*/, whose .o files App Store validation refuses to sign), logs and pictures stay out; files the app still has
# from an earlier copy that no longer belong are removed. Without git, or outside a checkout: the whole folder.
find_package(Git QUIET)
function(copy_project_tree from to)
    set(files "")
    if(GIT_FOUND)
        # names as they are (no C quoting of unusual characters), one a line, relative to the folder
        execute_process(COMMAND "${GIT_EXECUTABLE}" -c core.quotePath=false ls-files --cached --others --exclude-standard -- .
                        WORKING_DIRECTORY "${from}" RESULT_VARIABLE rc OUTPUT_VARIABLE out ERROR_QUIET)
        if(rc EQUAL 0)
            string(REPLACE "\n" ";" files "${out}")
            list(FILTER files EXCLUDE REGEX "^$")
        endif()
    endif()
    if(files STREQUAL "")
        copy_tree("${from}" "${to}")
        return()
    endif()
    set(keep "")
    foreach(f ${files})
        if(EXISTS "${from}/${f}" AND NOT IS_DIRECTORY "${from}/${f}")   # deleted but not yet committed: not there
            copy_file("${from}/${f}" "${to}/${f}")
            list(APPEND keep "${f}")
        endif()
    endforeach()
    file(GLOB_RECURSE have RELATIVE "${to}" "${to}/*")
    foreach(f ${have})
        if(NOT f IN_LIST keep)
            file(REMOVE "${to}/${f}")
        endif()
    endforeach()
    # and the folders that leaves empty, deepest first
    file(GLOB_RECURSE dirs LIST_DIRECTORIES true "${to}/*")
    list(SORT dirs ORDER DESCENDING)
    foreach(d ${dirs})
        if(IS_DIRECTORY "${d}")
            file(GLOB left "${d}/*" "${d}/.*")
            if(left STREQUAL "")
                file(REMOVE_RECURSE "${d}")   # empty: REMOVE takes only files
            endif()
        endif()
    endforeach()
endfunction()

function(copy_file from to)
    if(EXISTS "${to}" AND NOT "${from}" IS_NEWER_THAN "${to}")
        return()
    endif()
    get_filename_component(dir "${to}" DIRECTORY)
    file(MAKE_DIRECTORY "${dir}")
    file(COPY_FILE "${from}" "${to}")
endfunction()

file(GLOB cells "${SRC}/xc7/*.v")
foreach(f ${cells})
    get_filename_component(n "${f}" NAME)
    copy_file("${f}" "${APP}/xc7/${n}")
endforeach()

set(families)
foreach(p ${PROJECTS})
    set(json "${SRC}/projects/${p}.json")
    if(NOT EXISTS "${json}")
        message(FATAL_ERROR "ios-data: no ${json}")
    endif()
    copy_file("${json}" "${APP}/projects/${p}.json")
    if(EXISTS "${SRC}/projects/${p}-src")
        copy_project_tree("${SRC}/projects/${p}-src" "${APP}/projects/${p}-src")
    endif()
    file(READ "${json}" text)
    # what it reads from other projects' folders ({root}/projects/sonata-lib/lcd_font.v, a whole folder named
    # alone): those files or folders too
    string(REGEX MATCHALL "\\{root\\}/projects/[^\" ]+" refs "${text}")
    list(REMOVE_DUPLICATES refs)
    foreach(r ${refs})
        string(REPLACE "{root}/" "" r "${r}")
        string(REGEX REPLACE "/+$" "" r "${r}")
        if(r MATCHES "^projects/${p}-src(/|$)")
            continue()
        elseif(IS_DIRECTORY "${SRC}/${r}")
            copy_project_tree("${SRC}/${r}" "${APP}/${r}")
        elseif(EXISTS "${SRC}/${r}")
            copy_file("${SRC}/${r}" "${APP}/${r}")
        elseif(NOT r MATCHES "[{}*]")
            message(WARNING "ios-data: ${p} names ${r}, which is not in the checkout")
        endif()
    endforeach()
    string(JSON family ERROR_VARIABLE err GET "${text}" family)
    if(NOT err AND NOT family IN_LIST families)
        list(APPEND families ${family})
    endif()
endforeach()

foreach(family ${families})
    set(db "${SRC}/deps/prjxray-db/${family}")
    file(GLOB entries RELATIVE "${db}" "${db}/*")
    foreach(e ${entries})
        set(keep TRUE)
        if(IS_DIRECTORY "${db}/${e}" AND e MATCHES "^xc7")
            # a device's directory, or one of its parts': only the DEVICES'
            set(keep FALSE)
            foreach(d ${DEVICES})
                string(FIND "${e}" "${d}" at)
                if(at EQUAL 0)
                    set(keep TRUE)
                endif()
            endforeach()
        endif()
        if(NOT keep)
            continue()
        endif()
        if(IS_DIRECTORY "${db}/${e}")
            copy_tree("${db}/${e}" "${APP}/deps/prjxray-db/${family}/${e}")
        else()
            copy_file("${db}/${e}" "${APP}/deps/prjxray-db/${family}/${e}")
        endif()
    endforeach()
endforeach()

copy_tree("${SRC}/deps/verilator/include" "${APP}/build-deps/prefix/share/verilator/include")

if(TCL)
    if(EXISTS "${TCL}/init.tcl")
        file(GLOB_RECURSE files RELATIVE "${TCL}" "${TCL}/*")
        foreach(f ${files})
            if(NOT f MATCHES "^tzdata/")
                copy_file("${TCL}/${f}" "${APP}/build-deps/prefix/lib/tcl8.6/${f}")
            endif()
        endforeach()
    else()
        message(WARNING "ios-data: no ${TCL}/init.tcl: sta will not start")
    endif()
endif()

foreach(d ${DEVICES})
    set(chipdb "${SHARE}/himbaechel/xilinx/chipdb-${d}.bin")
    if(EXISTS "${chipdb}")
        copy_file("${chipdb}" "${APP}/share/himbaechel/xilinx/chipdb-${d}.bin")
    else()
        message(WARNING "ios-data: no ${chipdb}: nextpnr will not find ${d}")
    endif()
endforeach()
