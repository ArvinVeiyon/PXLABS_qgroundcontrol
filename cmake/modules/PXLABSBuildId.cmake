# PXLABS: runs at every build (not only at configure) and writes the build identity shown in the app:
# build date and time (local) and the source commit; "+" = built with changes that were not committed.
# cmake -DGIT=<git> -DSRC=<source dir> -DOUT=<header> -P PXLABSBuildId.cmake
execute_process(COMMAND "${GIT}" rev-parse --short=9 HEAD WORKING_DIRECTORY "${SRC}"
    OUTPUT_VARIABLE _hash OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET RESULT_VARIABLE _rc)
if(NOT _rc EQUAL 0 OR NOT _hash)
    set(_hash "commit unknown")
else()
    execute_process(COMMAND "${GIT}" status --porcelain --untracked-files=no WORKING_DIRECTORY "${SRC}"
        OUTPUT_VARIABLE _changes OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
    if(_changes)
        string(APPEND _hash "+")
    endif()
endif()
string(TIMESTAMP _when "%Y-%m-%d %H:%M")
file(WRITE "${OUT}" "#pragma once\n#define PXLABS_BUILD_ID \"${_when} (${_hash})\"\n")
message(STATUS "G-Control build ${_when} (${_hash})")
