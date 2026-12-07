#!/bin/bash
set +e

# ================= 1. 彻底清理并锁定 NDK 27 =================
unset CFLAGS CXXFLAGS LDFLAGS CPPFLAGS
export CFLAGS=""
export CXXFLAGS=""
export LDFLAGS=""
export CPPFLAGS=""

export ANDROID_NDK="/usr/local/lib/android/sdk/ndk/27.2.12479018"
export ANDROID_NDK_HOME="/usr/local/lib/android/sdk/ndk/27.2.12479018"
export ANDROID_NDK_ROOT="/usr/local/lib/android/sdk/ndk/27.2.12479018"
export NDK_PATH="/usr/local/lib/android/sdk/ndk/27.2.12479018"

export NDK_BIN="${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt/linux-x86_64/bin"
export PATH="${NDK_BIN}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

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

# ================= 2. 克隆源码并清理 =================
cd ${CURRENT_DIR} || exit 1
rm -rf openjdk jdk
echo "🔥 正在克隆最新源码..."
git clone --depth 1 https://github.com/openjdk/jdk.git openjdk
cd ${CURRENT_DIR}/openjdk || exit 1

# ================= 3. 尝试打补丁（能打多少打多少） =================
if [ "${TARGET_OS}" = "android" ]; then
    PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
    if [ -f "${PATCH_FILE}" ] && [ -s "${PATCH_FILE}" ]; then
        sed -i -e 's/\r//' "${PATCH_FILE}"
        git apply --recount --whitespace=fix "${PATCH_FILE}" || git apply --reject --whitespace=nowarn "${PATCH_FILE}" || true
    fi
fi

# 清理不需要的异常宏（防止 C++ 语法错误）
find src/hotspot \( -name "forbiddenFunctions*.hpp" -o -name "cstdlib.hpp" \) -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g; s/,[[:space:]]*noexcept[[:space:]]*\)/, )/g' {} +

# 干掉 glibc 版本的硬检查
sed -i '/#error "glibc too old (< 2.3.2)"/d' src/hotspot/os/linux/os_linux.cpp

# ================= 4. 终极头文件注入（绝不伪造 GLIBC） =================
echo "🔧 生成 Bionic 兼容欺骗头文件..."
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

echo "✅ 准备完毕！"
echo ""
PrintConfigurationInfo
echo ""

# ================= 5. 配置与编译（绝对隔绝宿主机污染） =================
if [[ "${TARGET_JAVA_VERSION}" = "latest" ]] || [[ "${TARGET_JAVA_VERSION}" = "main" ]] || [[ "${TARGET_JAVA_VERSION}" = "dev" ]]; then
   export VERSION_PRE="ea"
   DEBUG_SYMBOLS_LEVEL="1"
else
   export VERSION_PRE="beta"
   DEBUG_SYMBOLS_LEVEL="1"
fi

# 🔥 核心大招：在 configure 阶段显式指定宿主机编译器为纯净 gcc/g++
bash ./configure \
      BUILD_CC="gcc" \
      BUILD_CXX="g++" \
      BUILD_CFLAGS="" \
      BUILD_CXXFLAGS="" \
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
      --with-extra-cflags="-include /tmp/android_fix.hpp -DLE_STANDALONE" \
      --with-extra-cxxflags="-include /tmp/android_fix.hpp -DLE_STANDALONE" \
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

# 🔥 编译阶段再次封印污染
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
