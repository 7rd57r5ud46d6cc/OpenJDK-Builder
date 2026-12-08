#!/bin/bash
set +e

cd $(dirname "$0")/..
CURRENT_DIR=$(pwd)

echo "📦 安装系统依赖..."
sudo apt-get update -qq
sudo apt-get install -y -qq libfontconfig1-dev libx11-dev libxext-dev libxrender-dev libxrandr-dev libxtst-dev libxt-dev libcups2-dev unzip zip clang

# ================= 2. 重写 utils.bash，断绝一切 NDK 30 的念想 =================
export NDK_HOME_DIR="${ANDROID_SDK_ROOT:-/usr/local/lib/android/sdk}/ndk/27.2.12479018"
export NDK_BIN="$NDK_HOME_DIR/toolchains/llvm/prebuilt/linux-x86_64/bin"
export PATH="$NDK_BIN:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

# 🔥 直接原地重写 utils.bash，强制它使用 NDK 27
cat << 'EOC' > ${CURRENT_DIR}/scripts/utils.bash
#!/bin/bash
export NDK_PATH="${ANDROID_SDK_ROOT:-/usr/local/lib/android/sdk}/ndk/27.2.12479018"
export TOOLCHAIN_PATH="${NDK_PATH}/toolchains/llvm/prebuilt/linux-x86_64"
export SYSROOT="${TOOLCHAIN_PATH}/sysroot"
export CC="${TOOLCHAIN_PATH}/bin/aarch64-linux-android26-clang"
export CXX="${TOOLCHAIN_PATH}/bin/aarch64-linux-android26-clang++"
export LD="${TOOLCHAIN_PATH}/bin/ld.lld"
export AR="${TOOLCHAIN_PATH}/bin/llvm-ar"
export NM="${TOOLCHAIN_PATH}/bin/llvm-nm"
export STRIP="${TOOLCHAIN_PATH}/bin/llvm-strip"
export OBJCOPY="${TOOLCHAIN_PATH}/bin/llvm-objcopy"
export OBJDUMP="${TOOLCHAIN_PATH}/bin/llvm-objdump"
export RANLIB="${TOOLCHAIN_PATH}/bin/llvm-ranlib"
export CFLAGS_OS_DEF_JVM="-DLINUX -D_ALLBSD_SOURCE -DANDROID -D_FILE_OFFSET_BITS=64"
EOC

source ${CURRENT_DIR}/scripts/utils.bash

# 强制覆盖交叉编译器
export CC="${NDK_BIN}/aarch64-linux-android26-clang"
export CXX="${NDK_BIN}/aarch64-linux-android26-clang++"
export LD="${NDK_BIN}/ld.lld"

# ================= 3. 克隆源码 =================
cd ${CURRENT_DIR} || exit 1
rm -rf openjdk jdk
echo "🔥 克隆 JDK 28..."
git clone -b jdk28 --depth 1 https://github.com/openjdk/jdk.git openjdk
cd ${CURRENT_DIR}/openjdk || exit 1

# ================= 4. 精准源码修复 =================
echo "🔧 开始源码级修复..."
# 修复 elfFile.hpp
python3 - << 'PYEOF'
from pathlib import Path
p = Path("src/hotspot/share/utilities/elfFile.hpp")
if p.exists():
    text = p.read_text(encoding="utf-8")
    old = "#define ELF_ST_TYPE ELF64_ST_TYPE"
    new = """#if defined(__ANDROID__)
#define ELF_ST_TYPE(x) ((x) & 0xf)
#elif !defined(ELF_ST_TYPE)
#define ELF_ST_TYPE ELF64_ST_TYPE
#endif"""
    if old in text:
        p.write_text(text.replace(old, new, 1), encoding="utf-8")
PYEOF

# 物理干掉 glibc 检查
sed -i 's/size_t n = confstr(_CS_GNU_LIBC_VERSION, nullptr, 0);/size_t n = 0;/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/confstr(_CS_GNU_LIBC_VERSION, str, n);/\/\/ removed/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/n = confstr(_CS_GNU_LIBPTHREAD_VERSION, nullptr, 0);/n = 0;/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/confstr(_CS_GNU_LIBPTHREAD_VERSION, str, n);/\/\/ removed/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/int res_dli = ::dlinfo(lib, RTLD_DI_LINKMAP, &lmap);/int res_dli = -1;/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/::getloadavg(loadavg, 3)/-1/g' src/hotspot/os/posix/os_posix.cpp
sed -i '/#error "glibc too old (< 2.3.2)"/d' src/hotspot/os/linux/os_linux.cpp

# 安全清理 noexcept
find src/hotspot \( -name "forbiddenFunctions*.hpp" -o -name "cstdlib.hpp" \) -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g; s/,[[:space:]]*noexcept[[:space:]]*\)/, )/g' {} +

# 注入头文件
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
echo "⚙️ 开始 Configure..."
bash ./configure \
      BUILD_CC="clang" \
      BUILD_CXX="clang++" \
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

if [ -n "$error_code" ] && [ "$error_code" -ne 0 ]; then
  cat config.log
  exit $error_code
fi
error_code=0

# 暴力清理 spec.gmk
cd ./build/${TARGET} || exit 1
if [ -f "spec.gmk" ]; then
    sed -i 's/-flimit-debug-info//g; s/-mllvm [^ ]*//g; s/-mstack-alignment=16//g; s/-inlinehint-threshold=100000//g' spec.gmk
fi

echo "🚀 开启编译..."
env -u CFLAGS -u CXXFLAGS -u LDFLAGS -u CPPFLAGS \
make JOBS=6 images \
BUILD_CC="clang" \
BUILD_CXX="clang++" || error_code=$?

if [ -n "$error_code" ] && [ "$error_code" -ne 0 ]; then
  echo "Build failure, exited with code ${error_code}."
  exit ${error_code}
fi

cd ${CURRENT_DIR}
cd_to_script_dir
bash ./remove_debuginfo.bash || true
bash ./pack_java.bash || true
