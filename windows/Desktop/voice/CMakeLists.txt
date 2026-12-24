cmake_minimum_required(VERSION 3.20)
project(PingVelaVoice LANGUAGES C CXX)
set(CMAKE_CXX_STANDARD 17)
add_compile_options("-ffile-prefix-map=${WHISPER_SOURCE}=whisper.cpp"
                    "-ffile-prefix-map=${CMAKE_CURRENT_SOURCE_DIR}=voice"
                    "-ffile-prefix-map=${CMAKE_CURRENT_BINARY_DIR}=build")
add_subdirectory("${WHISPER_SOURCE}" whisper EXCLUDE_FROM_ALL)
add_executable(pv-voice main.cpp)
target_link_libraries(pv-voice PRIVATE whisper)
if(MINGW)
    target_link_options(pv-voice PRIVATE -static -s -Wl,--no-insert-timestamp -Wl,--stack,8388608)
endif()
