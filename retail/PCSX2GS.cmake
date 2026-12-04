# PS2_GS=pcsx2: PCSX2's hardware GS renderer (GSState, GSRendererHW, GSTextureCache, GSDeviceMTL and its Metal shaders) draws
# instead of the painter. GPL-3.0-or-later, see Notices/pcsx2.txt. Code: ../pcsx2gs (glue, stubs, the Metal patches).
# Built only when NFS_PCSX2 names a PCSX2 v2.8.2 source tree. The painter stays the default; the switch is the PS2_GS variable at run time.
if(NOT NFS_PCSX2)
    return()
endif()
if(NOT NFS_WGPU)
    message(FATAL_ERROR "NFS_PCSX2 needs the Metal build (NFS_WGPU): the display jobs are forwarded from metal_gpu.cpp")
endif()
enable_language(C OBJCXX)
set(pg "${CMAKE_CURRENT_LIST_DIR}/../pcsx2gs")
set(px "${NFS_PCSX2}")
set(pgen "${CMAKE_CURRENT_BINARY_DIR}/pcsx2gs-gen")
set(mtl "${px}/pcsx2/GS/Renderers/Metal")
file(MAKE_DIRECTORY "${pgen}/GS/Renderers/Metal")
foreach(f IN ITEMS GSDeviceMTL.h GSDeviceMTL.mm GSMTLDeviceInfo.mm)
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${mtl}/${f}" "${pg}/patches/${f}.patch")
    execute_process(COMMAND patch -s -f -o "${pgen}/GS/Renderers/Metal/${f}" "${mtl}/${f}" -i "${pg}/patches/${f}.patch" COMMAND_ERROR_IS_FATAL ANY)
endforeach()
set(pcsx2gs_sources)
foreach(f IN ITEMS GSBlock GSClut GSDrawingContext GSDrawingEnvironment GSLocalMemory GSLocalMemoryMultiISA GSPerfMon GSRingHeap GSState
        GSTables GSUtil GSVector GSXXH MultiISA Renderers/Common/GSDevice Renderers/Common/GSDirtyRect Renderers/Common/GSRenderer
        Renderers/Common/GSTexture Renderers/Common/GSVertexTrace Renderers/Common/GSVertexTraceFMM Renderers/HW/GSHwHack
        Renderers/HW/GSRendererHW Renderers/HW/GSTextureCache)
    list(APPEND pcsx2gs_sources "${px}/pcsx2/GS/${f}.cpp")
endforeach()
foreach(f IN ITEMS AlignedMalloc Assertions Console Error FileSystem HostSys ReadbackSpinManager SmallString StringUtil TextureDecompress
        Timer WindowInfo Semaphore Darwin/DarwinThreads)
    list(APPEND pcsx2gs_sources "${px}/common/${f}.cpp")
endforeach()
list(APPEND pcsx2gs_sources "${px}/3rdparty/fmt/src/format.cc" "${px}/3rdparty/fmt/src/os.cc"
     "${px}/3rdparty/imgui/src/imgui.cpp" "${px}/3rdparty/imgui/src/imgui_draw.cpp" "${px}/3rdparty/imgui/src/imgui_tables.cpp"
     "${px}/3rdparty/imgui/src/imgui_widgets.cpp"
     "${pgen}/GS/Renderers/Metal/GSDeviceMTL.mm" "${pgen}/GS/Renderers/Metal/GSMTLDeviceInfo.mm" "${mtl}/GSTextureMTL.mm"
     "${pg}/src/Glue.mm" "${pg}/src/Stubs.cpp" "${pg}/src/Platform.cpp" "${pg}/src/GSOptions.cpp")
# Its own flags (as PCSX2 builds it): none of the runtime's renaming defines, no exceptions, no ARC.
add_library(pcsx2gs OBJECT ${pcsx2gs_sources})
target_include_directories(pcsx2gs PRIVATE "${pg}/stubs" "${pg}/include" "${pgen}" "${px}/pcsx2" "${px}" "${px}/3rdparty/include"
    "${px}/3rdparty/fmt/include" "${px}/3rdparty/imgui/include" "${px}/3rdparty/fast_float/include" "${px}/3rdparty/rapidyaml/include")
target_compile_definitions(pcsx2gs PRIVATE __POSIX__ FMT_USE_EXCEPTIONS=0)
if(CMAKE_SYSTEM_NAME MATCHES "^(iOS|tvOS)$")
    set(pcsx2gs_cpu -mcpu=apple-a14)
else()
    set(pcsx2gs_cpu -mcpu=apple-m1)
endif()
target_compile_options(pcsx2gs PRIVATE -O2 -g0 -w -fvisibility=hidden -pthread -ffp-contract=fast -fno-strict-aliasing ${pcsx2gs_cpu}
    $<$<COMPILE_LANGUAGE:CXX,OBJCXX>:-std=c++20 -fno-exceptions> $<$<COMPILE_LANGUAGE:OBJCXX>:-fno-objc-arc>)
target_sources(hp2native PRIVATE $<TARGET_OBJECTS:pcsx2gs>)
target_include_directories(hp2native PRIVATE "${pg}/include")
target_compile_definitions(hp2native PRIVATE NFS_PCSX2GS=1)
if(CMAKE_SYSTEM_NAME MATCHES "^(iOS|tvOS)$")
    target_link_libraries(hp2native PUBLIC "-framework UIKit")
else()
    target_link_libraries(hp2native PUBLIC "-framework AppKit" "-framework IOKit")
endif()

# The painter's display jobs (hp2_*, used by the app) hand PCSX2's pictures on when PS2_GS=pcsx2.
file(READ "${patched}" gpu_text)
set(gpu_new "#include \"pcsx2gs.h\"\n${gpu_text}")
foreach(pair IN ITEMS
        "extern \"C\" void hp2_defer_display(int enable) { defer_display = enable != 0; }|extern \"C\" void hp2_defer_display(int enable) { defer_display = enable != 0; pcsx2gs_defer_display(enable); }"
        "extern \"C\" void *hp2_take_display() {|extern \"C\" void *hp2_take_display() {\n    if (pcsx2gs_on()) return pcsx2gs_take_display();"
        "extern \"C\" const void *hp2_map_display(void *handle) {|extern \"C\" const void *hp2_map_display(void *handle) {\n    if (pcsx2gs_on()) return pcsx2gs_map_display(handle);"
        "extern \"C\" void hp2_release_display(void *handle) {|extern \"C\" void hp2_release_display(void *handle) {\n    if (pcsx2gs_on()) return pcsx2gs_release_display(handle);"
        "extern \"C\" size_t hp2_display_depth(void *handle,float *x,float *y) {|extern \"C\" size_t hp2_display_depth(void *handle,float *x,float *y) {\n    if (pcsx2gs_on()) return pcsx2gs_display_depth(handle, x, y);")
    string(FIND "${pair}" "|" bar)
    string(SUBSTRING "${pair}" 0 ${bar} from)
    math(EXPR after "${bar} + 1")
    string(SUBSTRING "${pair}" ${after} -1 to)
    string(FIND "${gpu_new}" "${from}" at)
    if(at EQUAL -1)
        message(FATAL_ERROR "pcsx2gs: line not found in metal_gpu.cpp: ${from}")
    endif()
    string(REPLACE "${from}" "${to}" gpu_new "${gpu_new}")
endforeach()
file(WRITE "${patched}" "${gpu_new}")

# Metal23.metallib, the shaders GSDeviceMTL loads (the app bundles it; hp2check finds it next to itself).
set(pcsx2gs_shaders cas convert present merge misc interlace tfx fxaa)
if(CMAKE_SYSTEM_NAME STREQUAL "iOS")
    set(metal_sdk iphoneos)
    set(metal_std ios-metal2.3)
    set(metal_target air64-apple-ios16.0)
elseif(CMAKE_SYSTEM_NAME STREQUAL "tvOS")  # Apple TV: same shaders, tvOS 27.1 target
    set(metal_sdk appletvos)
    set(metal_std ios-metal2.3)
    set(metal_target air64-apple-tvos27.1)
else()
    set(metal_sdk macosx)
    set(metal_std macos-metal2.3)
    set(metal_target air64-apple-macos11.0)
endif()
set(airs)
foreach(shader IN LISTS pcsx2gs_shaders)
    set(air "${CMAKE_CURRENT_BINARY_DIR}/pcsx2gs-air/${shader}.air")
    add_custom_command(OUTPUT "${air}"
        COMMAND ${CMAKE_COMMAND} -E make_directory "${CMAKE_CURRENT_BINARY_DIR}/pcsx2gs-air"
        COMMAND xcrun -sdk ${metal_sdk} metal -ffast-math -std=${metal_std} -target ${metal_target} -o "${air}" -c "${mtl}/${shader}.metal"
        DEPENDS "${mtl}/${shader}.metal" "${mtl}/GSMTLSharedHeader.h" "${mtl}/GSMTLShaderCommon.h")
    list(APPEND airs "${air}")
endforeach()
add_custom_command(OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/Metal23.metallib"
    COMMAND xcrun -sdk ${metal_sdk} metallib -o "${CMAKE_CURRENT_BINARY_DIR}/Metal23.metallib" ${airs}
    DEPENDS ${airs})
add_custom_target(pcsx2gs_metallib ALL DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/Metal23.metallib")
