#!/bin/bash
set +e

# ================= 1. 强制修复路径与依赖 =================
cd $(dirname "$0")/..
CURRENT_DIR=$(pwd)
if [ ! -f "${CURRENT_DIR}/scripts/utils.bash" ]; then
    echo "❌ 错误：未找到 utils.bash，请确保在正确的目录执行！"
    exit 1
fi

echo "📦 正在安装系统依赖..."
sudo apt-get update -qq
sudo apt-get install -y -qq libfontconfig1-dev libx11-dev libxext-dev libxrender-dev libxrandr-dev libxtst-dev libxt-dev libcups2-dev unzip zip clang

# ================= 2. 强行锁死 NDK 27 与 Clang =================
unset CFLAGS CXXFLAGS LDFLAGS CPPFLAGS BUILD_CC BUILD_CXX
export NDK_HOME_DIR="${ANDROID_SDK_ROOT:-/usr/local/lib/android/sdk}/ndk/27.2.12479018"
export NDK_BIN="$NDK_HOME_DIR/toolchains/llvm/prebuilt/linux-x86_64/bin"
export PATH="$NDK_BIN:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

source ${CURRENT_DIR}/scripts/utils.bash
sed -i 's/30\.0\.16248370/27.2.12479018/g' ${CURRENT_DIR}/scripts/utils.bash || true

# 强制把 CC/CXX 拉回 NDK 27，防止被 utils.bash 内部覆盖
export CC="${NDK_BIN}/aarch64-linux-android26-clang"
export CXX="${NDK_BIN}/aarch64-linux-android26-clang++"
export LD="${NDK_BIN}/ld.lld"

mkdir -p ${DEPS_INCLUDE_DIR}
cp -R /usr/include/fontconfig ${DEPS_INCLUDE_DIR} || true
cp -R /usr/include/X11 ${DEPS_INCLUDE_DIR} || true
cp ${CURRENT_DIR}/devkit_info/devkit.info.${TARGET_ARCH} "$NDK_HOME_DIR/toolchains/llvm/prebuilt/linux-x86_64/devkit.info" || true

# ================= 3. 克隆 JDK 28 =================
cd ${CURRENT_DIR} || exit 1
rm -rf openjdk jdk
echo "🔥 克隆 JDK 28..."
git clone -b jdk28 --depth 1 https://github.com/openjdk/jdk.git openjdk
cd ${CURRENT_DIR}/openjdk || exit 1

# ================= 4. 暴力修改源码，替代损坏的补丁 =================
echo "🔧 暴力重写源码，绕过损坏的补丁..."

# 4.1 修复 make 文件
find make/ -type f -exec sed -i 's/ifeq (\$(call isTargetOs, linux), true)/ifeq (\$(call isTargetOs, linux android), true)/g' {} +
find make/ -type f -exec sed -i 's/ifneq (\$(OPENJDK_BUILD_OS), linux)/ifeq (\$(filter \$(OPENJDK_BUILD_OS), linux android), )/g' {} +
find make/ -type f -exec sed -i 's/ifeq (\$(call isTargetOs, linux), false)/ifeq (\$(call isTargetOs, linux android), false)/g' {} +

# 4.2 修复 C++ 源码的 glibc 依赖
sed -i 's/size_t n = confstr(_CS_GNU_LIBC_VERSION, nullptr, 0);/size_t n = 0;/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/confstr(_CS_GNU_LIBC_VERSION, str, n);/\/\/ removed/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/n = confstr(_CS_GNU_LIBPTHREAD_VERSION, nullptr, 0);/n = 0;/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/confstr(_CS_GNU_LIBPTHREAD_VERSION, str, n);/\/\/ removed/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/int res_dli = ::dlinfo(lib, RTLD_DI_LINKMAP, &lmap);/int res_dli = -1;/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/::getloadavg(loadavg, 3)/-1/g' src/hotspot/os/posix/os_posix.cpp
sed -i '/#error "glibc too old (< 2.3.2)"/d' src/hotspot/os/linux/os_linux.cpp

# 4.3 清理 noexcept
find src/hotspot \( -name "forbiddenFunctions*.hpp" -o -name "cstdlib.hpp" \) -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g; s/,[[:space:]]*noexcept[[:space:]]*\)/, )/g; s/noexcept//g' {} +

# 4.4 强行注入 Android 桩代码
cat << 'EOC' > /tmp/android_fix.hpp
#ifdef __ANDROID__
#include <unistd.h>
#include <dlfcn.h>
#include <spawn.h>
#define _Nonnull
#define _Nullable
#define __nonnull(x)
#define __nullable
#define _Nullable_result
#ifndef RTLD_DI_LINKMAP
#define RTLD_DI_LINKMAP 2
#endif
#ifdef __cplusplus
extern "C" {
#endif
    static inline int dlinfo(void* handle, int request, void* info) { return -1; }
    static inline int getloadavg(double loadavg[], int nelem) { return -1; }
#ifdef __cplusplus
}
#endif
#endif
EOC
sed -i '1i #include "/tmp/android_fix.hpp"' src/hotspot/os/linux/os_linux.cpp
sed -i '1i #include "/tmp/android_fix.hpp"' src/hotspot/os/posix/os_posix.cpp

# ================= 5. 配置与编译 =================
echo "⚙️ 开始 Configure (强制宿主机使用 Clang)..."
# 注意：BUILD_CC 和 BUILD_CXX 必须作为 configure 脚本的变量传入，不能加 --with
bash ./configure \
      BUILD_CC="clang" \
      BUILD_CXX="clang++" \
      BUILD_CFLAGS="" \
      BUILD_CXXFLAGS="" \
      --with-version-pre="ea" \
      --with-vendor-name="OpenJDK" \
      --with-vendor-bug-url="https://github.com/aaaapai/OpenJDK-Builder/issues/" \
      --with-vendor-vm-bug-url="https://github.com/aaaapai/OpenJDK-Builder/issues/" \
      --with-vendor-version-string="OpenJDK-built-with-aaaapai-OpenJDK-Builder" \
      --with-vendor-url="https://github.com/openjdk/" \
      --with-conf-name="${TARGET}" \
      --build="x86_64-pc-linux-gnu" \
      --host="${TARGET}" \
      --target="${TARGET}" \
      --with-boot-jdk-jvmargs="-Xms3G -Xmx3G -XX:+UseThreadPriorities -XX:MetaspaceSize=256M -XX:+UseG1GC" \
      --with-jvm-variants="server" \
      --with-jvm-features="" \
      --with-external-symbols-in-bundles=none \
      --disable-precompiled-headers \
      --enable-option-checking=fatal \
      --enable-linktime-gc \
      --disable-warnings-as-errors \
      --enable-headless-only=yes \
      --with-debug-level=release \
      --with-native-debug-symbols-level=1 \
      --with-fontconfig-include="${DEPS_INCLUDE_DIR}" \
      --with-devkit="${NDK_HOME_DIR}/toolchains/llvm/prebuilt/linux-x86_64" \
      --with-sysroot="${NDK_HOME_DIR}/toolchains/llvm/prebuilt/linux-x86_64/sysroot" \
      --with-cups-include="${CUPS_DIR}" \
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
  cat config.log
  exit $error_code
fi

# 暴力清理 spec.gmk
cd ./build/${TARGET} || exit 1
if [ -f "spec.gmk" ]; then
    sed -i 's/-flimit-debug-info//g; s/-mllvm [^ ]*//g; s/-mstack-alignment=16//g; s/-inlinehint-threshold=100000//g' spec.gmk
fi

echo "🚀 开启编译..."
env -u CFLAGS -u CXXFLAGS -u LDFLAGS -u CPPFLAGS \
make JOBS=6 images \
BUILD_CC="clang" \
BUILD_CXX="clang++" \
BUILD_CFLAGS="" \
BUILD_CXXFLAGS="" || error_code=$?

if [[ "${error_code}" -ne 0 ]]; then
  echo "Build failure, exited with code ${error_code}."
  exit ${error_code}
fi

cd ${CURRENT_DIR}
cd_to_script_dir
bash ./remove_debuginfo.bash || true
bash ./pack_java.bash || true
