#!/usr/bin/env bash
set -euo pipefail

# Builds libsentencepiece_bridge.so for Android ABIs and places them in
# android/app/src/main/jniLibs/<abi>/libsentencepiece_bridge.so.
#
# Usage:
#   ANDROID_NDK_HOME=/path/to/ndk/26.3.11579264 ./native/sentencepiece_bridge/build_android.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
JNILIBS_DIR="${REPO_ROOT}/android/app/src/main/jniLibs"

NDK_HOME="${ANDROID_NDK_HOME:-${ANDROID_NDK:-}}"
if [[ -z "${NDK_HOME}" ]]; then
  echo "ERROR: Set ANDROID_NDK_HOME (or ANDROID_NDK) to your Android NDK directory."
  exit 1
fi

TOOLCHAIN_FILE="${NDK_HOME}/build/cmake/android.toolchain.cmake"
if [[ ! -f "${TOOLCHAIN_FILE}" ]]; then
  echo "ERROR: Android NDK CMake toolchain not found at ${TOOLCHAIN_FILE}"
  exit 1
fi

ABIS=("arm64-v8a" "armeabi-v7a" "x86_64")
API_LEVEL="${ANDROID_API_LEVEL:-24}"

for ABI in "${ABIS[@]}"; do
  BUILD_DIR="${SCRIPT_DIR}/build-android-${ABI}"
  echo "==> Building sentencepiece_bridge for ${ABI} (API ${API_LEVEL})..."
  cmake -S "${SCRIPT_DIR}" -B "${BUILD_DIR}" \
    -DCMAKE_TOOLCHAIN_FILE="${TOOLCHAIN_FILE}" \
    -DANDROID_ABI="${ABI}" \
    -DANDROID_PLATFORM="android-${API_LEVEL}" \
    -DANDROID_STL=c++_shared \
    -DCMAKE_BUILD_TYPE=Release

  cmake --build "${BUILD_DIR}" --config Release --target sentencepiece_bridge -j

  mkdir -p "${JNILIBS_DIR}/${ABI}"
  cp "${BUILD_DIR}/libsentencepiece_bridge.so" "${JNILIBS_DIR}/${ABI}/libsentencepiece_bridge.so"
  echo "    Installed ${JNILIBS_DIR}/${ABI}/libsentencepiece_bridge.so"
done

echo "All Android ABIs built successfully."
