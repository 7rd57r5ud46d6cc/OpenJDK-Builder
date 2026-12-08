#!/bin/bash

cd_to_script_dir() {
    cd "$(dirname "$(readlink -f "$0")")" || {
        echo "Error: failed to cd_to_script_dir"
        exit 1
    }
}
cd_to_script_dir
export CURRENT_DIR="$(dirname "$(pwd)")"

export DEPS_LIB_DIR="${CURRENT_DIR}/libs/${TARGET_OS}/${TARGET_ARCH}"
export DEPS_INCLUDE_DIR="${CURRENT_DIR}/include"

declare -A ARCH_MAP=(
    ["arm64"]="aarch64-linux-android"
    ["arm32"]="arm-linux-androideabi"
    ["x86_64"]="x86_64-linux-android"
    ["x86"]="i686-linux-android"
    ["riscv64"]="riscv64-linux-android"
)
declare -A JDK_ARCH_MAP=(
    ["arm64"]="aarch64"
    ["arm32"]="arm"
    ["x86_64"]="x86_64"
    ["x86"]="i386"
    ["riscv64"]="riscv"
)

if [[ -n "${TARGET_ARCH}" ]]; then
    case "${TARGET_OS}" in
        "android")
            if [[ -n "${ARCH_MAP[${TARGET_ARCH}]}" ]]; then
                export TARGET="${ARCH_MAP[${TARGET_ARCH}]}"
                export TARGET_JDK="${JDK_ARCH_MAP[${TARGET_ARCH}]}"
                echo "Configuring for Android: ${TARGET}"
            else
                echo "Error: Unsupported Android architecture: ${TARGET_ARCH}" >&2
                exit 1
            fi
            ;;
        *)
            export TARGET="aarch64-linux-android"
            export TARGET_JDK="aarch64"
            ;;
    esac
else
    export TARGET="aarch64-linux-android"
    export TARGET_JDK="aarch64"
fi

# 🔥 核心修改点：强行锁死 NDK 27，拒绝一切外部环境变量干扰
if [[ "${TARGET_OS}" == "android" ]]; then
    export NDK_PATH="${ANDROID_SDK_ROOT:-/usr/local/lib/android/sdk}/ndk/27.2.12479018"
    export NDK_TOOLCHAIN="${NDK_PATH}/toolchains/llvm/prebuilt/linux-x86_64"
    export NDK_INCLUDE="${NDK_TOOLCHAIN}/sysroot/usr/include"
    
    if [[ -n "${TARGET}" && -n "${ANDROID_API}" ]]; then
        if [[ "${TARGET_ARCH}" == "arm32" ]]; then
            export thecc="${NDK_TOOLCHAIN}/bin/armv7a-linux-androideabi${ANDROID_API}-clang"
            export thecxx="${NDK_TOOLCHAIN}/bin/armv7a-linux-androideabi${ANDROID_API}-clang++"
        else
            export thecc="${NDK_TOOLCHAIN}/bin/${TARGET}${ANDROID_API}-clang"
            export thecxx="${NDK_TOOLCHAIN}/bin/${TARGET}${ANDROID_API}-clang++"
        fi
        
        if [[ ! -f "${thecc}" ]] || [[ ! -f "${thecxx}" ]]; then
            echo "Error: Compiler not found for ${TARGET}${ANDROID_API}" >&2
            exit 1
        fi
    else
        echo "Error: TARGET and ANDROID_API must be set for Android compilation" >&2
        exit 1
    fi
fi

Set_CFLAGS() {
    if [[ -z "${CFLAGS}" ]]; then
      export CFLAGS="$*"
    else
      export CFLAGS="${CFLAGS} $*"
    fi
}

Set_CPPFLAGS() {
    if [[ -z "${CPPFLAGS}" ]]; then
      export CPPFLAGS="$*"
    else
      export CPPFLAGS="${CPPFLAGS} $*"
    fi
}

Set_C_CPPFLAGS() {
    Set_CFLAGS "$@"
    Set_CPPFLAGS "$@"
}

Set_LDFLAGS() {
    if [[ -z "${LDFLAGS}" ]]; then
      export LDFLAGS="$*"
    else
      export LDFLAGS="${LDFLAGS} $*"
    fi
}

PrintConfigurationInfo() {
  echo "Current configuration:"
  echo "  TARGET_ARCH: ${TARGET_ARCH}"
  echo "  TARGET_OS: ${TARGET_OS}"
  echo "  NDK_PATH: ${NDK_PATH}"
  echo "  ANDROID_API: ${ANDROID_API}"
  echo "  C Compiler: ${thecc}"
  echo "  C++ Compiler: ${thecxx}"
  echo "  Linker: ${LD}"
  echo "  Archiver: ${AR}"
}
