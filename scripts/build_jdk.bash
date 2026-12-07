#!/bin/bash
set +e

# ================= 1. 锁定 NDK 27 环境 =================
export ANDROID_NDK="/usr/local/lib/android/sdk/ndk/27.2.12479018"
export ANDROID_NDK_HOME="/usr/local/lib/android/sdk/ndk/27.2.12479018"
export ANDROID_NDK_ROOT="/usr/local/lib/android/sdk/ndk/27.2.12479018"
export NDK_PATH="/usr/local/lib/android/sdk/ndk/27.2.12479018"

export NDK_BIN="${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt/linux-x86_64/bin"
export PATH="${NDK_BIN}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

unset CFLAGS CXXFLAGS LDFLAGS CPPFLAGS
source ./scripts/utils.bash

export NDK_TOOLCHAIN="${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt/linux-x86_64"
export SYSROOT="${NDK_TOOLCHAIN}/sysroot"
export CC="${NDK_BIN}/aarch64-linux-android26-clang"
export CXX="${NDK_BIN}/aarch64-linux-android26-clang++"

cp -R /usr/include/X11 ${DEPS_INCLUDE_DIR} || true
cp -R /usr/include/fontconfig ${DEPS_INCLUDE_DIR} || true
cp ${CURRENT_DIR}/devkit_info/devkit.info.${TARGET_ARCH} ${NDK_TOOLCHAIN}/devkit.info || true
Set_C_CPPFLAGS -DLE_STANDALONE
chmod +x ${CURRENT_DIR}/wrapper/clang/buildcc-wrapped-clang
chmod +x ${CURRENT_DIR}/wrapper/clang/buildcxx-wrapped-clang++

# ================= 2. 拉取源码并重置 =================
cd ${CURRENT_DIR} || exit 1
rm -rf openjdk jdk
echo "🔥 正在克隆最新源码..."
git clone --depth 1 https://github.com/openjdk/jdk.git openjdk
cd ${CURRENT_DIR}/openjdk || exit 1

git checkout -- src/hotspot/share/utilities/compilerWarnings.hpp 2>/dev/null || true
git checkout -- src/hotspot/share/utilities/forbiddenFunctions.hpp src/hotspot/os/posix/forbiddenFunctions_posix.hpp src/hotspot/share/cppstdlib/cstdlib.hpp 2>/dev/null || true
git checkout -- src/hotspot/os/linux/os_linux.cpp src/hotspot/os/posix/os_posix.cpp 2>/dev/null || true

# ================= 3. 应用补丁与清理 =================
if [ "${TARGET_OS}" = "android" ]; then
    PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
    if [ -f "${PATCH_FILE}" ] && [ -s "${PATCH_FILE}" ]; then
        sed -i -e 's/\r//' "${PATCH_FILE}"
        git apply --recount --whitespace=fix "${PATCH_FILE}" || git apply --reject --whitespace=nowarn "${PATCH_FILE}" || true
    fi
fi

find src/hotspot \( -name "forbiddenFunctions*.hpp" -o -name "cstdlib.hpp" \) -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g; s/,[[:space:]]*noexcept[[:space:]]*\)/, )/g' {} +

# ================= 4. 终极宏欺骗注入 =================
echo "🔧 正在注入 Bionic 兼容欺骗代码..."
cat << 'EOC' > /tmp/android_fix.hpp
#ifdef __ANDROID__
#include <unistd.h>
#include <dlfcn.h>
#include <spawn.h>
#ifndef _CS_GNU_LIBC_VERSION
#define _CS_GNU_LIBC_VERSION -1
#endif
#ifndef _CS_GNU_LIBPTHREAD_VERSION
#define _CS_GNU_LIBPTHREAD_VERSION -1
#endif
#ifndef RTLD_DI_LINKMAP
#define RTLD_DI_LINKMAP 2
#endif
#ifndef CLK_TCK
#define CLK_TCK sysconf(_SC_CLK_TCK)
#endif
extern "C" {
    static inline int dlinfo(void* handle, int request, void* info) { return -1; }
    static inline int getloadavg(double loadavg[], int nelem) { return -1; }
}
#endif
EOC

sed -i '1r /tmp/android_fix.hpp' src/hotspot/os/linux/os_linux.cpp
sed -i '1r /tmp/android_fix.hpp' src/hotspot/os/posix/os_posix.cpp

echo "✅ 源码注入完毕！"
echo ""
PrintConfigurationInfo
echo ""

# ================= 5. 配置编译 =================
if [[ "${TARGET_JAVA_VERSION}" = "latest" ]] || [[ "${TARGET_JAVA_VERSION}" = "main" ]] || [[ "${TARGET_JAVA_VERSION}" = "dev" ]]; then
   export VERSION_PRE="ea"
   DEBUG_SYMBOLS_LEVEL="1"
else
   export VERSION_PRE="beta"
   DEBUG_SYMBOLS_LEVEL="1"
fi

# 🔥 采纳 Gemini 的建议，修正 CXXFLAGS 变量，并彻底洗净专属参数
SAFE_CFLAGS=$(echo "${CFLAGS}" | sed -E 's/-mllvm [^ ]*//g; s/-flimit-debug-info//g; s/-fuse-ld=lld//g; s/-Wno-unknown-warning-option//g; s/-mstack-alignment=16//g; s/-inlinehint-threshold=100000//g' 2>/dev/null)
SAFE_CXXFLAGS=$(echo "${CXXFLAGS}" | sed -E 's/-mllvm [^ ]*//g; s/-flimit-debug-info//g; s/-fuse-ld=lld//g; s/-Wno-unknown-warning-option//g; s/-mstack-alignment=16//g; s/-inlinehint-threshold=100000//g' 2>/dev/null)

bash ./configure \
      --with-version-pre="${VERSION_PRE}" \
      --with-vendor-name="OpenJDK" \
      --with-vendor-bug-url="https://github.com/aaaapai/OpenJDK-Builder/issues/" \
      --with-vendor-vm-bug-url="https://github.com/aaaapai/OpenJDK-Builder/issues/" \
      --with-vendor-version-string="OpenJDK-built-with-aaaapai-OpenJDK-Builder" \
      --with-vendor-url="https://github.com/openjdk/" \
      --with-conf-name="${TARGET}" \
      --build="x86_64-pc-linux-gnu" \
      --host="${TARGET}" \
      --target="${TARGET}" \
      --with-boot-jdk-jvmargs="-Xms3G -Xmx3G -XX:+UseThreadPriorities -XX:MetaspaceSize=256M -XX:+UseG1GC -XX:+DisableExplicitGC -XX:+TieredCompilation" \
      --with-jvm-variants="server" \
      --with-jvm-features="" \
      --with-external-symbols-in-bundles=none \
      --disable-precompiled-headers \
      --enable-option-checking=fatal \
      --enable-linktime-gc \
      --disable-warnings-as-errors \
      --enable-headless-only=yes \
      --with-debug-level=${JDK_DEBUG_LEVEL} \
      ${DEBUG_SYMBOLS_LEVEL:+--with-native-debug-symbols-level=${DEBUG_SYMBOLS_LEVEL}} \
      --with-fontconfig-include="${DEPS_INCLUDE_DIR}" \
      --with-devkit="${NDK_TOOLCHAIN}" \
      --with-sysroot="${SYSROOT}" \
      --with-cups-include="${CUPS_DIR}" \
      --with-extra-cflags="${SAFE_CFLAGS}" \
      --with-extra-cxxflags="${SAFE_CXXFLAGS}" \
      --with-freetype-include="${FREETYPE_DIR}/include/freetype2" \
      --with-freetype-lib="${FREETYPE_DIR}/lib" \
      --x-libraries="${DEPS_LIB_DIR}" \
      --with-toolchain-type=clang \
      --x-includes="${DEPS_INCLUDE_DIR}/X11" \
      --disable-full-docs \
      --enable-javac-server \
      --with-memory-size=3072 \
      --with-jobs=6 || error_code=$?

if [[ "$error_code" -ne 0 ]]; then
  echo -e "\n\nCONFIGURE ERROR $error_code , config.log:"
  cat config.log
  exit $error_code
fi

cd ./build/${TARGET} || exit 1

# 🔥 终极物理隔绝：强行清空环境变量，且给 make 传入干净的宿主机参数
echo "🚀 开始编译，已完全隔离宿主机 GCC 参数..."
env -u CFLAGS -u CXXFLAGS -u LDFLAGS -u CPPFLAGS \
make JOBS=6 images \
BUILD_CC="gcc" \
BUILD_CXX="g++" \
BUILD_CFLAGS="" \
BUILD_CXXFLAGS="" \
BUILD_LDFLAGS="" || error_code=$?

if [[ "${error_code}" -ne 0 ]]; then
  echo "Build failure, exited with code ${error_code}."
  exit ${error_code}
fi

cd ${CURRENT_DIR}
cd_to_script_dir
bash ./remove_debuginfo.bash || true
bash ./pack_java.bash || true
