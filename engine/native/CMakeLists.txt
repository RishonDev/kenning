# SPDX-FileCopyrightText: 2026 Rishon Jonathan R
# SPDX-License-Identifier: CC0-1.0

find_package(OpenCV REQUIRED COMPONENTS core imgproc objdetect videoio dnn)
find_package(Qt6 REQUIRED COMPONENTS Core)
find_library(PAM_LIBRARY pam REQUIRED)
# logind tells the PAM module whether a request comes from a remote session
find_package(PkgConfig REQUIRED)
pkg_check_modules(LIBSYSTEMD REQUIRED IMPORTED_TARGET libsystemd)

set(KENNING_BINARY ${CMAKE_INSTALL_FULL_BINDIR}/kenning)
set(KENNING_SYSCONFDIR ${CMAKE_INSTALL_FULL_SYSCONFDIR}/kenning CACHE PATH "Config and face models")
set(KENNING_DATADIR ${CMAKE_INSTALL_FULL_DATADIR}/kenning CACHE PATH "Recognition networks")
set(KENNING_SOCKET /run/kenning.sock CACHE STRING "Socket of the face unlock service")
set(KENNING_SERVICE_USER kenning CACHE STRING "System user the service runs as and that owns the face models")
# Distributions differ: /usr/lib/security (Arch), /usr/lib/x86_64-linux-gnu/security (Debian), /usr/lib64/security (Fedora)
set(KENNING_PAM_DIR ${CMAKE_INSTALL_FULL_LIBDIR}/security CACHE PATH "Directory PAM loads modules from")

# Not a cache variable: kenning.service's RuntimeDirectory= creates exactly this directory.
set(KENNING_RUNDIR /run/kenning)

# The paths are compiled in (a runtime override could point authentication at other face
# models). Tests build a second set of targets with paths inside the build tree.
function(kenning_add_config name sysconfdir datadir rundir socket)
    add_library(${name} INTERFACE)
    target_include_directories(${name} INTERFACE ${CMAKE_CURRENT_FUNCTION_LIST_DIR}/src)
    target_compile_definitions(${name} INTERFACE
        KENNING_SYSCONFDIR="${sysconfdir}"
        KENNING_DATADIR="${datadir}"
        KENNING_RUNDIR="${rundir}"
        KENNING_SOCKET="${socket}"
        KENNING_SERVICE_USER="${KENNING_SERVICE_USER}"
        KENNING_PAM_DIR="${KENNING_PAM_DIR}"
        KENNING_BINARY="${KENNING_BINARY}"
        KENNING_LIBEXECDIR="${KENNING_LIBEXECDIR}"
    )
endfunction()

# kenning-engine<suffix>, kenning-server<suffix> and the kenning<suffix> program, built against config.
function(kenning_add_programs suffix config)
    set(src ${CMAKE_CURRENT_FUNCTION_LIST_DIR}/src)
    add_library(kenning-engine${suffix} STATIC
        ${src}/camera.h
        ${src}/config.h
        ${src}/engine.cpp ${src}/engine.h
        ${src}/facemodels.cpp ${src}/facemodels.h
        ${src}/failurelimiter.cpp ${src}/failurelimiter.h
        ${src}/grants.h
        ${src}/headpose.cpp ${src}/headpose.h
        ${src}/pipeline.cpp ${src}/pipeline.h
        ${src}/service.h
        ${src}/signedin.h
        ${src}/turnqueue.h
    )
    target_link_libraries(kenning-engine${suffix} PUBLIC ${OpenCV_LIBS} Qt6::Core ${config})
    target_include_directories(kenning-engine${suffix} PUBLIC ${OpenCV_INCLUDE_DIRS})

    add_library(kenning-server${suffix} STATIC
        ${src}/daemon.cpp ${src}/daemon.h
        ${src}/fingerprint.cpp ${src}/fingerprint.h
        ${src}/server.cpp ${src}/server.h
    )
    target_link_libraries(kenning-server${suffix} PUBLIC kenning-engine${suffix} PkgConfig::LIBSYSTEMD)

    add_executable(kenning${suffix} ${src}/main.cpp)
    target_compile_definitions(kenning${suffix} PRIVATE KENNING_VERSION="${PROJECT_VERSION}")
    target_link_libraries(kenning${suffix} PRIVATE kenning-server${suffix})
endfunction()

kenning_add_config(kenning-config "${KENNING_SYSCONFDIR}" "${KENNING_DATADIR}" "${KENNING_RUNDIR}" "${KENNING_SOCKET}")
kenning_add_programs("" kenning-config)

# For the tests: the engine, the service and kenning once more, with config, face models and
# records inside the build tree, so no test reads /etc/kenning or /run/kenning. data/ stays empty,
# so a scan never finds the recognition networks. A socket path may be at most 107 bytes, too few
# for some build trees, so the test socket goes in /tmp under a name that differs per build tree.
if(BUILD_TESTING)
    set(KENNING_TEST_ROOT ${CMAKE_BINARY_DIR}/autotests/root)
    string(MD5 build_tree_hash "${CMAKE_BINARY_DIR}")
    string(SUBSTRING "${build_tree_hash}" 0 12 build_tree_hash)
    set(KENNING_TEST_SOCKET /tmp/kenning-test-${build_tree_hash}.sock)
    file(MAKE_DIRECTORY ${KENNING_TEST_ROOT}/etc/models ${KENNING_TEST_ROOT}/data ${KENNING_TEST_ROOT}/run)
    kenning_add_config(kenning-config-testing ${KENNING_TEST_ROOT}/etc ${KENNING_TEST_ROOT}/data ${KENNING_TEST_ROOT}/run ${KENNING_TEST_SOCKET})
    kenning_add_programs(-testing kenning-config-testing)
endif()

# The PAM module only asks the service; OpenCV stays out of the programs that authenticate.
add_library(pam_kenning MODULE src/pam_kenning.cpp)
set_target_properties(pam_kenning PROPERTIES PREFIX "")
target_link_libraries(pam_kenning PRIVATE kenning-config ${PAM_LIBRARY} PkgConfig::LIBSYSTEMD)

install(TARGETS kenning RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
install(TARGETS pam_kenning LIBRARY DESTINATION ${KENNING_PAM_DIR})
configure_file(systemd/kenning.service.in kenning.service @ONLY)
configure_file(systemd/kenning-sysusers.conf.in kenning-sysusers.conf @ONLY)
install(FILES ${CMAKE_CURRENT_BINARY_DIR}/kenning-sysusers.conf DESTINATION ${CMAKE_INSTALL_PREFIX}/lib/sysusers.d RENAME kenning.conf)
configure_file(systemd/kenning.socket.in kenning.socket @ONLY)
install(FILES ${CMAKE_CURRENT_BINARY_DIR}/kenning.service ${CMAKE_CURRENT_BINARY_DIR}/kenning.socket
        DESTINATION ${CMAKE_INSTALL_PREFIX}/lib/systemd/system)
install(FILES config.ini DESTINATION ${CMAKE_INSTALL_FULL_SYSCONFDIR}/kenning)
configure_file(polkit/50-kenning.rules.in 50-kenning.rules @ONLY)
install(FILES ${CMAKE_CURRENT_BINARY_DIR}/50-kenning.rules DESTINATION ${CMAKE_INSTALL_DATADIR}/polkit-1/rules.d)
install(FILES models/LICENSE.yunet models/LICENSE.sface DESTINATION ${CMAKE_INSTALL_DATADIR}/kenning/models)
