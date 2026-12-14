cmake_minimum_required(VERSION 3.14)

set(EPHEMERAL_DIR "${CMAKE_CURRENT_SOURCE_DIR}/ephemeral")
include(${EPHEMERAL_DIR}/generated_config.cmake)

set(FLUTTER_WRAPPER_SOURCES_CORE
  "cpp_client_wrapper/core_implementations.cc"
  "cpp_client_wrapper/standard_codec.cc"
)
set(FLUTTER_WRAPPER_SOURCES_PLUGIN
  "cpp_client_wrapper/plugin_registrar.cc"
)
set(FLUTTER_WRAPPER_SOURCES_APP
  "cpp_client_wrapper/flutter_engine.cc"
  "cpp_client_wrapper/flutter_view_controller.cc"
)

list(TRANSFORM FLUTTER_WRAPPER_SOURCES_CORE PREPEND "${EPHEMERAL_DIR}/")
list(TRANSFORM FLUTTER_WRAPPER_SOURCES_PLUGIN PREPEND "${EPHEMERAL_DIR}/")
list(TRANSFORM FLUTTER_WRAPPER_SOURCES_APP PREPEND "${EPHEMERAL_DIR}/")

set(FLUTTER_LIBRARY "${EPHEMERAL_DIR}/flutter_windows.dll")

# Published to parent scope for install step.
set(FLUTTER_LIBRARY ${FLUTTER_LIBRARY} PARENT_SCOPE)
set(FLUTTER_ICU_DATA_FILE "${EPHEMERAL_DIR}/icudtl.dat" PARENT_SCOPE)
if(DEFINED PROJECT_BUILD_DIR)
  set(PROJECT_BUILD_DIR "${PROJECT_BUILD_DIR}" PARENT_SCOPE)
else()
  set(PROJECT_BUILD_DIR "${PROJECT_DIR}/build/" PARENT_SCOPE)
endif()
if(DEFINED AOT_LIBRARY)
  set(AOT_LIBRARY "${AOT_LIBRARY}" PARENT_SCOPE)
else()
  set(AOT_LIBRARY "${PROJECT_DIR}/build/windows/app.so" PARENT_SCOPE)
endif()
set(FLUTTER_LIBRARY_HEADERS
  "${EPHEMERAL_DIR}/flutter_export.h"
  "${EPHEMERAL_DIR}/flutter_windows.h"
  "${EPHEMERAL_DIR}/flutter_messenger.h"
  "${EPHEMERAL_DIR}/flutter_plugin_registrar.h"
  "${EPHEMERAL_DIR}/flutter_texture_registrar.h"
)
list(TRANSFORM FLUTTER_LIBRARY_HEADERS PREPEND "${EPHEMERAL_DIR}/")

add_library(flutter INTERFACE)
target_include_directories(flutter INTERFACE "${EPHEMERAL_DIR}")
target_link_libraries(flutter INTERFACE "${FLUTTER_LIBRARY}.lib")
add_dependencies(flutter flutter_assemble)

add_library(flutter_wrapper_plugin STATIC
  ${FLUTTER_WRAPPER_SOURCES_CORE}
  ${FLUTTER_WRAPPER_SOURCES_PLUGIN}
)
APPLY_STANDARD_SETTINGS(flutter_wrapper_plugin)
set_target_properties(flutter_wrapper_plugin PROPERTIES
  POSITION_INDEPENDENT_CODE ON)
set_target_properties(flutter_wrapper_plugin PROPERTIES
  CXX_VISIBILITY_PRESET hidden)
target_link_libraries(flutter_wrapper_plugin PUBLIC flutter)
target_include_directories(flutter_wrapper_plugin PUBLIC
  "${EPHEMERAL_DIR}/cpp_client_wrapper/include"
)
add_dependencies(flutter_wrapper_plugin flutter_assemble)

add_library(flutter_wrapper_app STATIC
  ${FLUTTER_WRAPPER_SOURCES_CORE}
  ${FLUTTER_WRAPPER_SOURCES_APP}
)
APPLY_STANDARD_SETTINGS(flutter_wrapper_app)
target_link_libraries(flutter_wrapper_app PUBLIC flutter)
target_include_directories(flutter_wrapper_app PUBLIC
  "${EPHEMERAL_DIR}/cpp_client_wrapper/include"
)
add_dependencies(flutter_wrapper_app flutter_assemble)

set(PHONY_OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/_phony_")
set_source_files_properties("${PHONY_OUTPUT}" PROPERTIES SYMBOLIC TRUE)
add_custom_command(
  OUTPUT ${FLUTTER_LIBRARY} ${FLUTTER_LIBRARY_HEADERS}
    "${CMAKE_CURRENT_BINARY_DIR}/_phony_"
  COMMAND ${CMAKE_COMMAND} -E env
    ${FLUTTER_TOOL_ENVIRONMENT}
    "${FLUTTER_ROOT}/packages/flutter_tools/bin/tool_backend.bat"
      ${FLUTTER_TARGET_PLATFORM} $<CONFIG>
  VERBATIM
)
add_custom_target(flutter_assemble DEPENDS
  "${FLUTTER_LIBRARY}"
  ${FLUTTER_LIBRARY_HEADERS}
)
