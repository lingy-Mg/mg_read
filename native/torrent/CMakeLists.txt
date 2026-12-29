# Same libtorrent and storage implementation for Flutter Windows and Android.
cmake_minimum_required(VERSION 3.20)
project(mg_torrent LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_VISIBILITY_INLINES_HIDDEN ON)

# Share immutable sources across ABIs. Extract only Boost headers. Do not use
# a host Boost or TLS library in an Android cross build.
get_filename_component(deps "${CMAKE_CURRENT_SOURCE_DIR}/../../build/torrent-deps" ABSOLUTE)
file(MAKE_DIRECTORY "${deps}")
function(torrent_sources name url hash sentinel)
  file(LOCK "${deps}/sources.lock" GUARD FUNCTION TIMEOUT 900)
  if(NOT EXISTS "${deps}/${name}/.ready")
    get_filename_component(archive "${url}" NAME)
    file(DOWNLOAD "${url}" "${deps}/${archive}" EXPECTED_HASH "SHA256=${hash}" TLS_VERIFY ON TIMEOUT 600)
    file(ARCHIVE_EXTRACT INPUT "${deps}/${archive}" DESTINATION "${deps}" ${ARGN})
    if(NOT EXISTS "${deps}/${name}/${sentinel}")
      message(FATAL_ERROR "Incomplete torrent dependency ${name}")
    endif()
    file(TOUCH "${deps}/${name}/.ready")
  endif()
endfunction()
torrent_sources(boost_1_88_0
  https://archives.boost.io/release/1.88.0/source/boost_1_88_0.tar.bz2
  46d9d2c06637b219270877c9e16155cbd015b6dc84349af064c088e9b5b12f7b
  boost/version.hpp PATTERNS boost_1_88_0/boost boost_1_88_0/LICENSE_1_0.txt)
torrent_sources(libtorrent-rasterbar-2.1.3
  https://github.com/arvidn/libtorrent/releases/download/v2.1.3/libtorrent-rasterbar-2.1.3.tar.gz
  de05681acc564651211b4351af7d633a7a225587f0604611d657729dec299ae6
  include/libtorrent/version.hpp)

set(Boost_INCLUDE_DIR "${deps}/boost_1_88_0")
set(Boost_NO_BOOST_CMAKE ON)
set(Boost_NO_SYSTEM_PATHS ON)
set(CMAKE_DISABLE_FIND_PACKAGE_OpenSSL ON)
set(CMAKE_DISABLE_FIND_PACKAGE_GnuTLS ON)
set(CMAKE_DISABLE_FIND_PACKAGE_LibGcrypt ON)
set(webtorrent OFF CACHE BOOL "Use traditional BitTorrent transports only" FORCE)
set(logging OFF CACHE BOOL "Do not log peer or tracker traffic" FORCE)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "Static libtorrent" FORCE)
add_subdirectory("${deps}/libtorrent-rasterbar-2.1.3" rasterbar EXCLUDE_FROM_ALL)
if(WIN32)
  # Windows installs a limited broadcast route even on host-only adapters.
  # In 2.1.3 this makes them eligible for random outbound uTP socket selection.
  # Patch only route classification in this build, leaving shared sources intact.
  get_target_property(lt_sources torrent-rasterbar SOURCES)
  list(FILTER lt_sources INCLUDE REGEX "(^|/)enum_net[.]cpp$")
  list(LENGTH lt_sources route_count)
  file(READ "${deps}/libtorrent-rasterbar-2.1.3/src/enum_net.cpp" routes)
  string(REPLACE "aux::is_global(r.destination)"
    "(r.destination != address_v4::broadcast() && aux::is_global(r.destination))"
    fixed_routes "${routes}")
  if(NOT route_count EQUAL 1 OR fixed_routes STREQUAL routes)
    message(FATAL_ERROR "Review libtorrent Windows route detection for this version")
  endif()
  set(route_file "${CMAKE_CURRENT_BINARY_DIR}/mg_enum_net.cpp")
  file(CONFIGURE OUTPUT "${route_file}" CONTENT "${fixed_routes}" @ONLY)
  get_target_property(sources torrent-rasterbar SOURCES)
  list(REMOVE_ITEM sources "${lt_sources}")
  set_property(TARGET torrent-rasterbar PROPERTY SOURCES "${sources};${route_file}")
endif()
if(MSVC)
  target_compile_options(torrent-rasterbar PRIVATE /MP10 /bigobj)
  target_compile_definitions(torrent-rasterbar INTERFACE _WIN32_WINNT=0x0A00)
endif()
add_library(mg_torrent SHARED bridge.cpp storage.cpp)
target_link_libraries(mg_torrent PRIVATE torrent-rasterbar)
if(ANDROID)
  target_link_options(mg_torrent PRIVATE "-Wl,-z,max-page-size=16384")
endif()
if(WIN32 AND EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/test/seed.cpp")
  # Keep the comparison DLL separate from the app and production packaging.
  add_library(mg_torrent_qb_test SHARED EXCLUDE_FROM_ALL bridge.cpp storage.cpp)
  target_compile_definitions(mg_torrent_qb_test PRIVATE MG_BT_QB_IDENTITY_TEST=1)
  target_link_libraries(mg_torrent_qb_test PRIVATE torrent-rasterbar)
  add_executable(mg_torrent_seed EXCLUDE_FROM_ALL test/seed.cpp)
  target_link_libraries(mg_torrent_seed PRIVATE torrent-rasterbar)
  add_executable(mg_torrent_replay_test EXCLUDE_FROM_ALL test/replay.cpp storage.cpp)
  target_link_libraries(mg_torrent_replay_test PRIVATE torrent-rasterbar)
endif()
