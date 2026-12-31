cmake_minimum_required(VERSION 3.22)
project(CommunicationWorkbench VERSION 1.0.57 LANGUAGES C CXX)
set_property(DIRECTORY PROPERTY VS_STARTUP_PROJECT CommunicationWorkbench)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
if(NOT DEFINED CMAKE_RUNTIME_OUTPUT_DIRECTORY)
    set(CMAKE_RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/out/$<CONFIG>")
endif()

# Pin the exact OPC UA stack and verify it before running its build scripts.
include(FetchContent)
set(UA_BUILD_EXAMPLES OFF CACHE BOOL "")
set(UA_BUILD_UNIT_TESTS OFF CACHE BOOL "")
set(UA_ENABLE_PUBSUB OFF CACHE BOOL "")
set(UA_ENABLE_PUBSUB_INFORMATIONMODEL OFF CACHE BOOL "")
set(UA_ENABLE_ENCRYPTION OFF CACHE STRING "")
set(UA_LOGLEVEL 400 CACHE STRING "")
set(UA_ENABLE_AMALGAMATION OFF CACHE BOOL "")
set(OPEN62541_VERSION "v1.4.23")
if(POLICY CMP0135)
    cmake_policy(SET CMP0135 NEW)
endif()
FetchContent_Declare(open62541
    URL https://codeload.github.com/open62541/open62541/tar.gz/refs/tags/v1.4.23
    URL_HASH SHA256=5e40feef351d5379379b1cad46b7b70d96c2377f641038c174cf5ba6079e6e95
)
FetchContent_MakeAvailable(open62541)
if(MSVC)
    target_compile_options(open62541-object PRIVATE /utf-8)
endif()

find_package(Qt6 6.10 REQUIRED COMPONENTS Quick QuickControls2 Network SerialPort HttpServer Widgets Concurrent Sql)
qt_standard_project_setup()

# ============================================================================
# The field and application libraries deliberately have no Qt Quick/Gui dependency.
add_library(workbench_core STATIC
    src/core/valuecodec.h src/core/valuecodec.cpp
    src/protocols/protocolplugin.h
    src/protocols/protocolcatalog.h src/protocols/protocolcatalog.cpp
    src/protocols/modbuscodec.h src/protocols/modbuscodec.cpp
    src/protocols/plcprotocol.h src/protocols/mewtocol.cpp src/protocols/s7protocol.cpp
    src/protocols/mcprotocol.h src/protocols/mcprotocol.cpp
    src/protocols/finsprotocol.h src/protocols/finsprotocol.cpp
    src/protocols/opcuaclient.h src/protocols/opcuaclient.cpp
    src/runtime/workbenchruntime.h src/runtime/workbenchruntime.cpp
)
target_include_directories(workbench_core PUBLIC src/core src/protocols src/runtime)
target_link_libraries(workbench_core PUBLIC Qt6::Core Qt6::Network Qt6::SerialPort PRIVATE open62541::open62541)

add_library(workbench_application STATIC
    src/application/fieldservice.h src/application/fieldservice.cpp
    src/application/stationcommands.h src/application/stationcommands.cpp
    src/application/readplan.h src/application/readplan.cpp
    src/application/fieldscheduler.h src/application/fieldscheduler.cpp
    src/application/pulseguard.h src/application/pulseguard.cpp
)
target_include_directories(workbench_application PUBLIC src/application)
target_link_libraries(workbench_application PUBLIC workbench_core)

add_library(workbench_storage STATIC
    src/platform/accountsession.cpp src/platform/accountsession.h
    src/core/projectstore.cpp src/core/projectstore.h
    src/core/trendstore.cpp src/core/trendstore.h src/core/csv.h
    src/platform/singleinstance.h src/platform/singleinstance.cpp
)
target_include_directories(workbench_storage PUBLIC src/core src/platform)
target_link_libraries(workbench_storage PUBLIC Qt6::Core Qt6::Network Qt6::Concurrent Qt6::Sql)

add_library(workbench_models STATIC
    src/models/variabletablemodel.h src/models/variabletablemodel.cpp
    src/models/logbuffermodel.h src/models/logbuffermodel.cpp
)
target_include_directories(workbench_models PUBLIC src/models)
target_link_libraries(workbench_models PUBLIC Qt6::Core)

add_library(workbench_desktop STATIC
    src/core/appupdater.h src/core/appupdater.cpp
    src/core/wallpapercatalog.h src/core/wallpapercatalog.cpp
)
target_include_directories(workbench_desktop PUBLIC src/core)
target_link_libraries(workbench_desktop PUBLIC Qt6::Gui Qt6::Network Qt6::Concurrent)
target_compile_definitions(workbench_desktop PRIVATE WORKBENCH_APP_VERSION="${PROJECT_VERSION}")
if(MSVC)
    foreach(target workbench_core workbench_application workbench_storage workbench_models workbench_desktop)
        target_compile_options(${target} PRIVATE /utf-8)
    endforeach()
endif()

# ============================================================================
# Application Executable
# ============================================================================
set(operation_sources
    src/studio/hookcoordinator.h src/studio/hookcoordinator.cpp src/studio/extensionframes.h
)
set(studio_sources
    ${operation_sources}
    src/studio/eventhistory.h src/studio/eventhistory.cpp
    src/platform/avatarcrop.cpp src/platform/avatarcrop.h
    src/studio/extensionprocess.h src/studio/extensionprocess.cpp
    src/studio/extensionpipe.h src/studio/extensionpipe.cpp
    src/studio/studiorouter.h src/studio/studiorouter.cpp src/studio/studioservices.cpp
    src/studio/studiotypes.h src/studio/studiotypes.cpp src/studio/extensionworkspace.cpp src/studio/extensionworkspace.h
    src/studio/solutionexporter.h src/studio/solutionexporter.cpp
)
option(WORKBENCH_CSHARP "Build the optional C# extension host on Windows" ${WIN32})
if(WORKBENCH_CSHARP)
    find_program(DOTNET_CLI dotnet REQUIRED)
    set(host_dir "${CMAKE_CURRENT_BINARY_DIR}/dotnet/$<CONFIG>")
    set(vsix_dir "${CMAKE_CURRENT_BINARY_DIR}/vsix/$<CONFIG>")
    add_custom_target(workbench_host
        COMMAND "${DOTNET_CLI}" publish "${CMAKE_CURRENT_SOURCE_DIR}/extensions/Workbench.Host"
                --nologo -c Release -o "${host_dir}" -p:NuGetAudit=false
        COMMAND "${DOTNET_CLI}" publish "${CMAKE_CURRENT_SOURCE_DIR}/extensions/Workbench.EventIndex"
                --nologo -c Release -o "${vsix_dir}/extension/analyzer" -p:NuGetAudit=false
                -p:PublishDocumentationFiles=false -p:CopyOutputSymbolsToPublishDirectory=false
        COMMAND "${CMAKE_COMMAND}" -E rm -f "${vsix_dir}/extension/analyzer/Workbench.SDK.pdb"
        COMMAND "${CMAKE_COMMAND}" -E copy "[Content_Types].xml" extension.vsixmanifest "${vsix_dir}/"
        COMMAND "${CMAKE_COMMAND}" -E copy_directory extension "${vsix_dir}/extension"
        COMMAND "${CMAKE_COMMAND}" -E chdir "${vsix_dir}" "${CMAKE_COMMAND}" -E tar cf "${host_dir}/Workbench.vsix" --format=zip
                "[Content_Types].xml" extension.vsixmanifest extension
        WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/extensions/vscode"
        VERBATIM)
endif()
function(workbench_stage_host target)
    if(WORKBENCH_CSHARP)
        qt_add_resources(${target} extension_examples PREFIX "/"
            FILES extensions/Workbench.g.targets extensions/Hooks.cs extensions/Workbench.runtime.cs
                  examples/CameraScan/CameraScan.cs examples/CameraScan/DemoDevices.cs
                  examples/BarcodeToPlc/BarcodeToPlc.cs examples/BarcodeToPlc/DemoDevices.cs
                  examples/BarcodeToPlc/Collector.cs examples/BarcodeToPlc/Traceability.cs
                  examples/WidthControl/WidthControl.cs examples/WidthControl/Axis.cs examples/WidthControl/LoopbackPlc.cs)
        add_custom_target(${target}_extensions
            COMMAND "${CMAKE_COMMAND}" -E copy_directory "${host_dir}" "$<TARGET_FILE_DIR:${target}>/extensions"
            COMMAND "${CMAKE_COMMAND}" "-Ddest=$<TARGET_FILE_DIR:${target}>/extensions"
                -P "${CMAKE_CURRENT_SOURCE_DIR}/extensions/cleanup-legacy.cmake"
            DEPENDS workbench_host VERBATIM)
        add_dependencies(${target} ${target}_extensions)
    endif()
endfunction()
qt_add_executable(CommunicationWorkbench WIN32
    src/main.cpp
    ${studio_sources}
    src/remote/remoteaccess.h
    src/remote/remoteaccess.cpp
    src/platform/workbenchtray.h
    src/platform/workbenchtray.cpp
)
workbench_stage_host(CommunicationWorkbench)
target_include_directories(CommunicationWorkbench PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/src/remote"
    "${CMAKE_CURRENT_SOURCE_DIR}/src/platform"
)
target_link_libraries(CommunicationWorkbench PRIVATE
    workbench_application workbench_storage workbench_models workbench_desktop
    Qt6::Quick Qt6::QuickControls2 Qt6::HttpServer Qt6::Widgets
)
# Shared Qt 6 builds deploy QML runtime plugins via windeployqt; skipping the
# static-plugin qmlimportscanner also avoids Qt's Windows ANSI .rsp path bug
# when the repository lives under a non-ASCII directory.
set_target_properties(CommunicationWorkbench PROPERTIES QT_QML_MODULE_NO_IMPORT_SCAN TRUE)
if(MSVC)
    target_compile_options(CommunicationWorkbench PRIVATE /utf-8)
endif()

set(remote_assets
    remote/trend-plot.js remote/trends.js remote/live.js
    remote/index.html remote/app.css remote/app.js remote/shell.js remote/engineering.js remote/settings.js
    remote/session.js remote/runtime.js remote/forms.js remote/devices.js
    remote/variables.js remote/raw.js remote/mes.js remote/logs.js
    remote/palettes.js remote/appearance.js remote/endpoints.js remote/monitors.js remote/variable-tooltip.js
    remote/workbench.svg remote/favicon.svg
    remote/wallpapers/blue-collage.png remote/wallpapers/sakura-station.png remote/wallpapers/comet-sky.jpg
    remote/wallpapers/street-graffiti.jpg remote/wallpapers/azure-gaze.jpg remote/wallpapers/asuka-shadow.jpg
    remote/wallpapers/ink-newspaper.jpg remote/wallpapers/crimson-katana.jpg remote/wallpapers/violet-slash.jpg
    remote/wallpapers/sky-mirror-train.jpg remote/wallpapers/seaside-bookstore.jpg remote/wallpapers/summer-coastal.jpg
    remote/wallpapers/starry-town.jpg
)
qt_add_resources(CommunicationWorkbench browser PREFIX "/ui/remote" BASE "${CMAKE_CURRENT_SOURCE_DIR}/remote" FILES ${remote_assets})

file(GLOB_RECURSE qml_files CONFIGURE_DEPENDS LIST_DIRECTORIES false
    "${CMAKE_CURRENT_SOURCE_DIR}/qml/*.qml"
    "${CMAKE_CURRENT_SOURCE_DIR}/qml/*.js"
    "${CMAKE_CURRENT_SOURCE_DIR}/qml/qmldir"
    "${CMAKE_CURRENT_SOURCE_DIR}/qml/*/qmldir"
    "${CMAKE_CURRENT_SOURCE_DIR}/qml/*/*/qmldir"
)
file(GLOB_RECURSE ui_assets CONFIGURE_DEPENDS LIST_DIRECTORIES false "${CMAKE_CURRENT_SOURCE_DIR}/assets/*.png" "${CMAKE_CURRENT_SOURCE_DIR}/assets/*.ico")
qt_add_resources(CommunicationWorkbench ui
    PREFIX "/ui"
    BASE "${CMAKE_CURRENT_SOURCE_DIR}"
    FILES ${qml_files} ${ui_assets}
)

# ============================================================================
# Tests (C++ core, models + 4000-pt perf gate, runtime, project, remote, QML UX)
# ============================================================================
option(WORKBENCH_BUILD_TESTS "Build C++ and QML tests for CommunicationWorkbench" OFF)
if(WORKBENCH_BUILD_TESTS)
    enable_testing()
    find_package(Qt6 REQUIRED COMPONENTS Test QuickTest)
    get_target_property(test_qmake Qt6::qmake IMPORTED_LOCATION)
    get_filename_component(test_qt_bin "${test_qmake}" DIRECTORY)
    set(test_reports "${CMAKE_CURRENT_BINARY_DIR}/Testing")
    file(MAKE_DIRECTORY "${test_reports}")
    find_program(WORKBENCH_NODE node)
    if(WORKBENCH_NODE)
        add_test(NAME workbench_release_readme COMMAND "${WORKBENCH_NODE}"
            "${CMAKE_CURRENT_SOURCE_DIR}/tests/release_readme.cjs")
    endif()
    if(WORKBENCH_CSHARP)
        if(WORKBENCH_NODE)
            add_test(NAME workbench_project_menu COMMAND "${WORKBENCH_NODE}"
                "${CMAKE_CURRENT_SOURCE_DIR}/tests/project_menu.cjs" "${vsix_dir}/extension")
            add_test(NAME workbench_event_links COMMAND "${WORKBENCH_NODE}"
                "${CMAKE_CURRENT_SOURCE_DIR}/tests/event_links.cjs" "${vsix_dir}/extension")
            add_test(NAME workbench_studio_deployment COMMAND "${WORKBENCH_NODE}"
                "${CMAKE_CURRENT_SOURCE_DIR}/tests/studio_deployment.cjs" "${host_dir}" "${DOTNET_CLI}")
            set_tests_properties(workbench_studio_deployment PROPERTIES TIMEOUT 90)
        endif()
    endif()

    qt_add_executable(workbench_studio_tests tests/studio_core_tests.cpp ${operation_sources})
    target_include_directories(workbench_studio_tests PRIVATE src/studio)
    target_link_libraries(workbench_studio_tests PRIVATE Qt6::Core Qt6::Test)
    set_target_properties(workbench_studio_tests PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/tests/$<CONFIG>")
    if(MSVC)
        target_compile_options(workbench_studio_tests PRIVATE /utf-8)
    endif()
    add_test(NAME workbench_studio_core COMMAND workbench_studio_tests -o "${test_reports}/workbench_studio_core.junit.xml,junitxml")
    set_tests_properties(workbench_studio_core PROPERTIES ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:${test_qt_bin}")

    # 1. C++ Model + 4000-pt Performance Gate Tests
    qt_add_executable(workbench_model_tests tests/model_tests.cpp)
    target_link_libraries(workbench_model_tests PRIVATE workbench_models workbench_desktop Qt6::Test)
    set_target_properties(workbench_model_tests PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/tests/$<CONFIG>")
    if(MSVC)
        target_compile_options(workbench_model_tests PRIVATE /utf-8)
    endif()
    add_test(NAME workbench_models COMMAND workbench_model_tests -o "${test_reports}/workbench_models.junit.xml,junitxml")
    set_tests_properties(workbench_models PROPERTIES ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:${test_qt_bin}")

    # 2. C++ Runtime & Protocol Tests (+ dynamic test codec plugin)
    add_library(workbench_test_codec MODULE tests/testcodec.cpp)
    target_include_directories(workbench_test_codec PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src/protocols")
    target_link_libraries(workbench_test_codec PRIVATE Qt6::Core)
    set_target_properties(workbench_test_codec PROPERTIES
        LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/tests/$<CONFIG>/plugins"
        RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/tests/$<CONFIG>/plugins")

    qt_add_executable(workbench_runtime_tests tests/runtime_tests.cpp)
    add_dependencies(workbench_runtime_tests workbench_test_codec)
    target_link_libraries(workbench_runtime_tests PRIVATE workbench_application Qt6::Test)
    set_target_properties(workbench_runtime_tests PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/tests/$<CONFIG>")
    if(MSVC)
        target_compile_options(workbench_runtime_tests PRIVATE /utf-8)
    endif()
    add_test(NAME workbench_runtime COMMAND workbench_runtime_tests -o "${test_reports}/workbench_runtime.junit.xml,junitxml")
    set_tests_properties(workbench_runtime PROPERTIES ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:${test_qt_bin}")

    qt_add_executable(workbench_protocol_tests tests/protocol_tests.cpp)
    target_link_libraries(workbench_protocol_tests PRIVATE workbench_application Qt6::Test open62541::open62541)
    set_target_properties(workbench_protocol_tests PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/tests/$<CONFIG>")
    if(MSVC)
        target_compile_options(workbench_protocol_tests PRIVATE /utf-8)
    endif()
    add_test(NAME workbench_protocols COMMAND workbench_protocol_tests -o "${test_reports}/workbench_protocols.junit.xml,junitxml")
    set_tests_properties(workbench_protocols PROPERTIES ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:${test_qt_bin}")

    # 3. C++ ProjectStore Tests
    qt_add_executable(workbench_project_tests tests/project_tests.cpp)
    target_link_libraries(workbench_project_tests PRIVATE workbench_storage Qt6::Test)
    set_target_properties(workbench_project_tests PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/tests/$<CONFIG>")
    if(MSVC)
        target_compile_options(workbench_project_tests PRIVATE /utf-8)
    endif()
    add_test(NAME workbench_project COMMAND workbench_project_tests -o "${test_reports}/workbench_project.junit.xml,junitxml")
    set_tests_properties(workbench_project PROPERTIES ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:${test_qt_bin}")

    # End-to-end HTTP tests run the packaged entry point with a temporary project and loopback only.
    qt_add_executable(workbench_remote_tests tests/remote_tests.cpp src/remote/remoteaccess.cpp src/remote/remoteaccess.h)
    target_link_libraries(workbench_remote_tests PRIVATE workbench_storage Qt6::Network Qt6::Test Qt6::Qml Qt6::HttpServer)
    if(WIN32)
        target_link_libraries(workbench_remote_tests PRIVATE iphlpapi crypt32)
    endif()
    add_dependencies(workbench_remote_tests CommunicationWorkbench)
    set(test_browser_scripts ${remote_assets})
    list(FILTER test_browser_scripts INCLUDE REGEX "[.]js$")
    list(TRANSFORM test_browser_scripts REPLACE "^remote/" "")
    list(JOIN test_browser_scripts "," test_browser_script_names)
    target_compile_definitions(workbench_remote_tests PRIVATE
        WORKBENCH_TEST_APP="$<TARGET_FILE:CommunicationWorkbench>"
        WORKBENCH_TEST_SCRIPTS="${test_browser_script_names}")
    set_target_properties(workbench_remote_tests PROPERTIES
        RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/tests/$<CONFIG>"
        QT_QML_MODULE_NO_IMPORT_SCAN TRUE)
    if(MSVC)
        target_compile_options(workbench_remote_tests PRIVATE /utf-8)
    endif()
    add_test(NAME workbench_remote COMMAND workbench_remote_tests -o "${test_reports}/workbench_remote.junit.xml,junitxml")
    set_tests_properties(workbench_remote PROPERTIES ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:${test_qt_bin}" TIMEOUT 45)

    # QML QuickTest runner uses production models and the field scheduler.
    if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/tests/qml_test_runner.cpp")
        qt_add_executable(workbench_qml_tests tests/qml_test_runner.cpp ${studio_sources})
        workbench_stage_host(workbench_qml_tests)
        if(WORKBENCH_CSHARP)
            qt_add_executable(workbench_code_stub WIN32 tests/code_stub.cpp)
            target_link_libraries(workbench_code_stub PRIVATE Qt6::Core)
            set_target_properties(workbench_code_stub PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/tests/$<CONFIG>")
            add_dependencies(workbench_qml_tests workbench_code_stub)
        endif()
        target_compile_definitions(workbench_qml_tests PRIVATE WORKBENCH_QML_DIR="${CMAKE_CURRENT_SOURCE_DIR}/qml")
        target_link_libraries(workbench_qml_tests PRIVATE workbench_application workbench_models workbench_storage Qt6::QuickTest Qt6::Quick Qt6::QuickControls2)
        set_target_properties(workbench_qml_tests PROPERTIES
            RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/tests/$<CONFIG>"
            QT_QML_MODULE_NO_IMPORT_SCAN TRUE)
        if(MSVC)
            target_compile_options(workbench_qml_tests PRIVATE /utf-8)
        endif()
        set(qml_test_env "QT_QPA_PLATFORM=offscreen;QT_QUICK_BACKEND=software;QT_QUICK_CONTROLS_STYLE=Basic")
        # Qt's offscreen plugin needs real glyph metrics for text fitting on Windows.
        if(WIN32 AND NOT DEFINED ENV{QT_QPA_FONTDIR} AND IS_DIRECTORY "$ENV{SystemRoot}/Fonts")
            file(TO_CMAKE_PATH "$ENV{SystemRoot}/Fonts" test_font_dir)
            list(APPEND qml_test_env "QT_QPA_FONTDIR=${test_font_dir}")
        endif()
        file(GLOB qml_test_files CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/tests/tst_*.qml")
        foreach(tfile IN LISTS qml_test_files)
            if(NOT WORKBENCH_CSHARP AND tfile MATCHES "/tst_(barcode_to_plc|camera_scan|raw_requests|extensions|extension_features|hooks|width_control|runtime_width|navigation|studio|studio_discovery|studio_transport|topics).qml$")
                continue()
            endif()
            get_filename_component(tname "${tfile}" NAME_WE)
            add_test(NAME "workbench_${tname}" COMMAND workbench_qml_tests -input "${tfile}" -platform offscreen
                -o "${test_reports}/workbench_${tname}.junit.xml,junitxml" -o -,txt)
            set_tests_properties("workbench_${tname}" PROPERTIES
                ENVIRONMENT "${qml_test_env}"
                ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:${test_qt_bin}")
        endforeach()
    endif()
endif()

# ============================================================================
# Windows Frame, Icon & Release Deployment
# ============================================================================
if(WIN32)
    target_sources(CommunicationWorkbench PRIVATE src/platform/windowframe.cpp src/platform/windowframe.h assets/workbench.rc)
    target_link_libraries(CommunicationWorkbench PRIVATE dwmapi comctl32 iphlpapi crypt32)
    set_property(SOURCE assets/workbench.rc APPEND PROPERTY OBJECT_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/assets/workbench.ico")

    get_target_property(qmake_path Qt6::qmake IMPORTED_LOCATION)
    get_filename_component(qt_bin "${qmake_path}" DIRECTORY)
    get_filename_component(qt_kit "${qt_bin}" DIRECTORY)
    set_target_properties(CommunicationWorkbench PROPERTIES
        VS_DEBUGGER_ENVIRONMENT "PATH=${qt_bin};%PATH%\nQT_PLUGIN_PATH=${qt_kit}/plugins\nQML_IMPORT_PATH=${qt_kit}/qml"
        VS_DEBUGGER_WORKING_DIRECTORY "$<TARGET_FILE_DIR:CommunicationWorkbench>")

    if(MSVC)
        set(CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS_SKIP TRUE)
        include(InstallRequiredSystemLibraries)
    endif()
    file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/qt.conf" "[Paths]\nPrefix=.\nPlugins=.\nQmlImports=qml\n")
    add_custom_target(deploy
        COMMAND "${qt_bin}/windeployqt.exe" "$<IF:$<CONFIG:Debug>,--debug,--release>"
            --qmldir "${CMAKE_CURRENT_SOURCE_DIR}/qml"
            --no-translations --no-compiler-runtime --include-plugins qoffscreen
            "$<TARGET_FILE:CommunicationWorkbench>"
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different
            "${CMAKE_CURRENT_BINARY_DIR}/qt.conf" "$<TARGET_FILE_DIR:CommunicationWorkbench>"
        COMMAND "${CMAKE_COMMAND}" -E make_directory "$<TARGET_FILE_DIR:CommunicationWorkbench>/sdk" "$<TARGET_FILE_DIR:CommunicationWorkbench>/plugins"
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${CMAKE_CURRENT_SOURCE_DIR}/src/protocols/protocolplugin.h" "$<TARGET_FILE_DIR:CommunicationWorkbench>/sdk"
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${CMAKE_CURRENT_SOURCE_DIR}/docs/使用说明.md" "$<TARGET_FILE_DIR:CommunicationWorkbench>"
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${open62541_SOURCE_DIR}/LICENSE" "$<TARGET_FILE_DIR:CommunicationWorkbench>/open62541-LICENSE.txt"
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${CMAKE_CURRENT_SOURCE_DIR}/docs/协议接入.md" "$<TARGET_FILE_DIR:CommunicationWorkbench>"
        DEPENDS CommunicationWorkbench
        VERBATIM
    )
    if(WORKBENCH_CSHARP)
        add_custom_command(TARGET deploy POST_BUILD
            COMMAND "${CMAKE_COMMAND}" -E copy_if_different
                "${CMAKE_CURRENT_SOURCE_DIR}/docs/CSharp-Extensions.md" "$<TARGET_FILE_DIR:CommunicationWorkbench>"
            COMMAND "${CMAKE_COMMAND}" -E make_directory "$<TARGET_FILE_DIR:CommunicationWorkbench>/examples/BarcodeToPlc"
            COMMAND "${CMAKE_COMMAND}" -E copy_if_different
                "${CMAKE_CURRENT_SOURCE_DIR}/examples/BarcodeToPlc/BarcodeToPlc.json"
                "${CMAKE_CURRENT_SOURCE_DIR}/examples/BarcodeToPlc/BarcodeToPlc.cs"
                "${CMAKE_CURRENT_SOURCE_DIR}/examples/BarcodeToPlc/Collector.cs"
                "${CMAKE_CURRENT_SOURCE_DIR}/examples/BarcodeToPlc/Traceability.cs"
                "${CMAKE_CURRENT_SOURCE_DIR}/examples/BarcodeToPlc/DemoDevices.cs"
                "${CMAKE_CURRENT_SOURCE_DIR}/examples/BarcodeToPlc/README.md"
                "${CMAKE_CURRENT_SOURCE_DIR}/examples/BarcodeToPlc/打开扫码示例.cmd"
                "$<TARGET_FILE_DIR:CommunicationWorkbench>/examples/BarcodeToPlc"
            COMMAND "${CMAKE_COMMAND}" -E copy_directory
                "${CMAKE_CURRENT_SOURCE_DIR}/examples/CameraScan"
                "$<TARGET_FILE_DIR:CommunicationWorkbench>/examples/CameraScan"
            COMMAND "${CMAKE_COMMAND}" -E copy_directory
                "${CMAKE_CURRENT_SOURCE_DIR}/examples/WidthControl"
                "$<TARGET_FILE_DIR:CommunicationWorkbench>/examples/WidthControl"
            COMMAND "${CMAKE_COMMAND}" -E copy_directory
                "${CMAKE_CURRENT_SOURCE_DIR}/examples/YxdWidthControl"
                "$<TARGET_FILE_DIR:CommunicationWorkbench>/examples/YxdWidthControl"
            VERBATIM
        )
    endif()
    if(CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS)
        add_custom_command(TARGET deploy POST_BUILD
            COMMAND "${CMAKE_COMMAND}" -E copy_if_different
                ${CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS} "$<TARGET_FILE_DIR:CommunicationWorkbench>"
            VERBATIM
        )
    endif()
endif()
