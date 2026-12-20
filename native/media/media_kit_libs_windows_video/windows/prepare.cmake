# The video plugin includes <client.h> and links directly to libmpv.dll.a.
function(extract_verified url sha256 dest)
  set(archive "${CMAKE_BINARY_DIR}/${sha256}.7z")
  file(DOWNLOAD "${url}" "${archive}" EXPECTED_HASH SHA256=${sha256} TLS_VERIFY ON)
  file(MAKE_DIRECTORY "${dest}")
  execute_process(COMMAND "${CMAKE_COMMAND}" -E tar xf "${archive}"
                  WORKING_DIRECTORY "${dest}" RESULT_VARIABLE status)
  if(NOT status EQUAL 0)
    message(FATAL_ERROR "Could not extract ${url}")
  endif()
endfunction()

set(LIBMPV_SRC "${CMAKE_BINARY_DIR}/libmpv")
set(ANGLE_SRC "${CMAKE_BINARY_DIR}/ANGLE")
extract_verified(
  "https://github.com/labyrinth-apps/libmpv-builds/releases/download/windows-20261124-mpv0.42.0-ff9.1-g3fd3031/mpv-dev-x86_64-20261124-git-b0841e8c4d.7z"
  a80be6d0bb2b5b6396eec5148ffaf46f4177e62b284302efe0215d306c91b9af
  "${LIBMPV_SRC}")
file(COPY "${LIBMPV_SRC}/include/mpv/" DESTINATION "${LIBMPV_SRC}/include")

extract_verified(
  "https://github.com/alexmercerind/flutter-windows-ANGLE-OpenGL-ES/releases/download/v1.0.1/ANGLE.7z"
  cc5911bb15d596fd5a2b362613ad35b7093b427117269a7359054a65746a5f9a
  "${ANGLE_SRC}")
foreach(file IN ITEMS libmpv/include/client.h libmpv/libmpv-2.dll libmpv/libmpv.dll.a
                      ANGLE/lib/libEGL.dll.lib ANGLE/lib/libGLESv2.dll.lib)
  if(NOT EXISTS "${CMAKE_BINARY_DIR}/${file}")
    message(FATAL_ERROR "Missing media dependency ${file}")
  endif()
endforeach()
