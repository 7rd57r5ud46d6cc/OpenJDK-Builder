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
mkdir -p "${DEPS_LIB_DIR}" "${DEPS_INCLUDE_DIR}"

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

if [[ "${TARGET_OS}" == "android" ]]; then
    export NDK_PATH="${ANDROID_SDK_ROOT:-/usr/local/lib/android/sdk}/ndk/27.2.12479018"
    export NDK_TOOLCHAIN="${NDK_PATH}/toolchains/llvm/prebuilt/linux-x86_64"
    export NDK_INCLUDE="${NDK_TOOLCHAIN}/sysroot/usr/include"

    if [[ -n "${TARGET}" && -n "${ANDROID_API}" ]]; then
        local_prefix="${TARGET}"
        if [[ "${TARGET_ARCH}" == "arm32" ]]; then
            local_prefix="armv7a-linux-androideabi"
        fi

        api_try="${ANDROID_API}"
        found_cc=""
        found_cxx=""
        while [[ "${api_try}" -ge 21 ]]; do
            cand_cc="${NDK_TOOLCHAIN}/bin/${local_prefix}${api_try}-clang"
            cand_cxx="${NDK_TOOLCHAIN}/bin/${local_prefix}${api_try}-clang++"
            if [[ -f "${cand_cc}" && -f "${cand_cxx}" ]]; then
                found_cc="${cand_cc}"
                found_cxx="${cand_cxx}"
                if [[ "${api_try}" != "${ANDROID_API}" ]]; then
                    echo "Warning: API ${ANDROID_API} not in NDK 27, falling back to API ${api_try}" >&2
                    export EFFECTIVE_ANDROID_API="${api_try}"
                else
                    export EFFECTIVE_ANDROID_API="${ANDROID_API}"
                fi
                break
            fi
            api_try=$((api_try - 1))
        done

        if [[ -z "${found_cc}" || -z "${found_cxx}" ]]; then
            echo "Error: Compiler not found for ${local_prefix} (requested API ${ANDROID_API})" >&2
            exit 1
        fi

        export thecc="${found_cc}"
        export thecxx="${found_cxx}"
        export CC="${found_cc}"
        export CXX="${found_cxx}"
        export AR="${NDK_TOOLCHAIN}/bin/llvm-ar"
        export RANLIB="${NDK_TOOLCHAIN}/bin/llvm-ranlib"
        export STRIP="${NDK_TOOLCHAIN}/bin/llvm-strip"
        export LD="${NDK_TOOLCHAIN}/bin/ld.lld"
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
  echo "  ANDROID_API: ${ANDROID_API} (effective: ${EFFECTIVE_ANDROID_API:-${ANDROID_API}})"
  echo "  C Compiler: ${CC}"
  echo "  C++ Compiler: ${CXX}"
  echo "  Linker: ${LD}"
  echo "  Archiver: ${AR}"
}
