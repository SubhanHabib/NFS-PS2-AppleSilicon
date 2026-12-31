# On-device translation (docs/on-device.md): the app translates the game's code from the player's own disc while it runs, with
# the runtime's live translation (ee_live.cpp) and clang + lld built into the app. Included by retail/CMakeLists.txt when
# PS2_ONDEVICE_COMPILE is on. Needs clang, lld and LLVM built as static libraries for iOS (ONDEVICE_LLVM_DIR, the install folder).
set(ONDEVICE_LLVM_DIR "" CACHE PATH "clang, lld and LLVM static libraries built for iOS (install folder)")
set(od "${CMAKE_CURRENT_LIST_DIR}")
# The in-process compiler and linker are shared with the PS3 app: PSTouch-iOS, next to this repository (as tools/build.py finds it).
set(PSTOUCH_COMPILE_DIR "${od}/../../PSTouch-iOS/Sources/PSTouchCompile" CACHE PATH "PSTouch-iOS Sources/PSTouchCompile")
set(od_upstream "${REFERENCE}")

function(od_patch var from to)
    string(FIND "${${var}}" "${from}" at)
    if(at EQUAL -1)
        message(FATAL_ERROR "live_build.cpp changed: an on-device hook does not fit any more:\n${from}")
    endif()
    string(REPLACE "${from}" "${to}" out "${${var}}")
    set(${var} "${out}" PARENT_SCOPE)
endfunction()

set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${rt}/src/live_build.cpp" "${od}/live_build_ondevice.inc")
file(READ "${rt}/src/live_build.cpp" od_live_build)
od_patch(od_live_build "bool compile_and_link(const Job &job, Timing &timing) {\n"
    "bool compile_and_link(const Job &job, Timing &timing) {\n    if (job.compiler == fs::path(kInProcess)) return ondevice_compile_and_link(job, timing);\n")
od_patch(od_live_build "fs::path find_compiler() {\n"
    "fs::path find_compiler() {\n    if (ondevice::available()) return fs::path(kInProcess);\n")
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/live_build_ondevice.cpp.new" "#include \"${od}/live_build_ondevice.inc\"\n${od_live_build}")
file(COPY_FILE "${CMAKE_CURRENT_BINARY_DIR}/live_build_ondevice.cpp.new" "${CMAKE_CURRENT_BINARY_DIR}/live_build_ondevice.cpp" ONLY_IF_DIFFERENT)

# ee-live.patch: the libraries of the program's own code (one per stop when the app has no translated code) are merged into one in the
# background and replace the others at the next start; PS2_LIVE_SIGN_LATER=1 keeps a library that does not load yet, for a test whose
# libraries are signed on a computer between runs.
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${rt}/src/ee_live.cpp" "${od}/ee-live.patch")
execute_process(COMMAND patch -s -f -o "${CMAKE_CURRENT_BINARY_DIR}/ee_live_ondevice.cpp.new" "${rt}/src/ee_live.cpp" -i "${od}/ee-live.patch" COMMAND_ERROR_IS_FATAL ANY)
file(COPY_FILE "${CMAKE_CURRENT_BINARY_DIR}/ee_live_ondevice.cpp.new" "${CMAKE_CURRENT_BINARY_DIR}/ee_live_ondevice.cpp" ONLY_IF_DIFFERENT)

# The headers that translated code includes, embedded in the app as the upstream runner does it.
set(od_headers)
foreach(entry "cpu:Cpu" "fpu:Fpu" "vu:Vu" "vu_ops:VuOps" "memory:Memory" "mmi:Mmi" "generated:Generated" "ee_live_abi:EeLiveAbi")
    string(REPLACE ":" ";" pair "${entry}")
    list(GET pair 0 hdr)
    list(GET pair 1 sym)
    set(out "${CMAKE_CURRENT_BINARY_DIR}/live_hdr_${hdr}.cpp")
    add_custom_command(OUTPUT "${out}"
        COMMAND ${CMAKE_COMMAND} -DSRC=${rt}/include/ps2/${hdr}.hpp -DOUT=${out} -DNAME=kLiveHdr${sym} -P ${od_upstream}/cmake/embed.cmake
        DEPENDS "${rt}/include/ps2/${hdr}.hpp" "${od_upstream}/cmake/embed.cmake" VERBATIM)
    list(APPEND od_headers "${out}")
endforeach()

set(ondevice_sources
    "${CMAKE_CURRENT_BINARY_DIR}/live_build_ondevice.cpp"
    "${CMAKE_CURRENT_BINARY_DIR}/ee_live_ondevice.cpp"
    "${od_upstream}/recomp/eerecomp_gen.cpp" "${od_upstream}/recomp/codegen.cpp" "${od_upstream}/recomp/analysis.cpp"
    "${od_upstream}/recomp/elf.cpp" "${od_upstream}/recomp/snr2.cpp"
    "${PSTOUCH_COMPILE_DIR}/InProcessCompiler.cpp" "${od}/compiler/LiveLibrary.cpp" "${PSTOUCH_COMPILE_DIR}/Linker.cpp" "${od}/OnDeviceSetup.cpp"
    ${od_headers})
set(ondevice_include_dirs "${rt}/src" "${od_upstream}/recomp" "${od}" "${PSTOUCH_COMPILE_DIR}/include")  # LLVM headers: compiler sources only (retail/CMakeLists.txt)
set(ondevice_definitions PS2_ONDEVICE_COMPILE=1)
if(NOT ONDEVICE_LLVM_DIR)
    message(FATAL_ERROR "PS2_ONDEVICE_COMPILE needs ONDEVICE_LLVM_DIR: clang, lld and LLVM built for iOS (docs/on-device.md)")
endif()
if(EXISTS "${ONDEVICE_LLVM_DIR}/include/lld/Common/Driver.h")
    list(APPEND ondevice_definitions ONDEVICE_HAVE_LLD=1)
endif()
file(GLOB od_llvm_libs "${ONDEVICE_LLVM_DIR}/lib/libclang*.a" "${ONDEVICE_LLVM_DIR}/lib/liblld*.a" "${ONDEVICE_LLVM_DIR}/lib/libLLVM*.a")
set(ondevice_libraries ${od_llvm_libs} z)
# The translator formats floating-point numbers with std::format, which iOS has from 16.3. The on-device app needs iOS 17
# anyway (signed libraries loaded after install, tested on iPadOS 27.4), so only these files are compiled for 17.
if(CMAKE_SYSTEM_NAME STREQUAL "iOS" AND CMAKE_OSX_DEPLOYMENT_TARGET VERSION_LESS "17.0")
    set_property(SOURCE "${od_upstream}/recomp/codegen.cpp" "${od_upstream}/recomp/eerecomp_gen.cpp" "${od_upstream}/recomp/analysis.cpp"
        APPEND PROPERTY COMPILE_OPTIONS "-mios-version-min=17.0")
endif()
