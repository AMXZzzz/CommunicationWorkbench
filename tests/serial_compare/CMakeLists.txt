cmake_minimum_required(VERSION 3.22)
project(WorkbenchSerialCompare LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
find_package(Qt6 6.10 REQUIRED COMPONENTS Quick SerialPort Network)
find_package(Git REQUIRED)
qt_standard_project_setup()

get_filename_component(repo "${CMAKE_CURRENT_SOURCE_DIR}/../.." ABSOLUTE)
set(baseline v1.0.2)
set(old "${CMAKE_CURRENT_BINARY_DIR}/baseline")
execute_process(COMMAND "${GIT_EXECUTABLE}" archive --format=tar -o "${CMAKE_CURRENT_BINARY_DIR}/baseline.tar"
        "${baseline}" src/runtime src/core src/protocols src/models qml/Workbench/Domain
        WORKING_DIRECTORY "${repo}" COMMAND_ERROR_IS_FATAL ANY)
file(ARCHIVE_EXTRACT INPUT "${CMAKE_CURRENT_BINARY_DIR}/baseline.tar" DESTINATION "${old}")

function(serial_variant target root)
    set(src "${root}/src")
    # Redirect only the default port constructor in a build copy. Fail closed if the
    # injection seam changes. Neither the checked-out sources nor the app are patched.
    set(input "${src}/runtime/workbenchruntime.cpp")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${input}")
    file(READ "${input}" original)
    string(REPLACE "return new QSerialPort(name,owner);" "return makeTestSerialPort(name,owner);" copy "${original}")
    if(copy STREQUAL original OR copy MATCHES "new QSerialPort")
        message(FATAL_ERROR "Could not isolate the serial backend for ${target}")
    endif()
    set(generated "${CMAKE_CURRENT_BINARY_DIR}/${target}_wire.cpp")
    file(CONFIGURE OUTPUT "${generated}" CONTENT
        "#include <QSerialPort>\nQSerialPort *makeTestSerialPort(const QString &, QObject *);\n@copy@" @ONLY)
    add_executable(${target} main.cpp simulator.cpp
        "${generated}" "${src}/runtime/workbenchruntime.h"
        "${src}/models/variabletablemodel.cpp" "${src}/core/valuecodec.cpp"
        "${src}/protocols/protocolcatalog.cpp" "${src}/protocols/modbuscodec.cpp"
        "${src}/protocols/mewtocol.cpp" "${src}/protocols/s7protocol.cpp")
    target_include_directories(${target} PRIVATE "${src}/models" "${src}/core"
        "${src}/runtime" "${src}/protocols" "${src}/application")
    target_compile_definitions(${target} PRIVATE QML_ROOT="${root}/qml"
        TEST_QML="${CMAKE_CURRENT_SOURCE_DIR}/Scenario.qml" VARIANT="${target}")
    if(target STREQUAL "current")
        target_sources(${target} PRIVATE "${src}/application/fieldservice.cpp" "${src}/application/fieldscheduler.cpp")
        target_compile_definitions(${target} PRIVATE USE_FIELD_SERVICE)
    endif()
    if(MSVC)
        target_compile_options(${target} PRIVATE /utf-8)
    endif()
    target_link_libraries(${target} PRIVATE Qt6::Quick Qt6::Network Qt6::SerialPort)
endfunction()

serial_variant(release102 "${old}")
serial_variant(current "${repo}")
