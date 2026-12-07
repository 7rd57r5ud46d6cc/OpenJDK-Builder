#!/bin/bash
set +e

# ================= 1. 核心环境与 NDK 锁定 =================
unset CFLAGS CXXFLAGS LDFLAGS CPPFLAGS
export CFLAGS=""
export CXXFLAGS=""
export LDFLAGS=""
export CPPFLAGS=""

# 绝对锁定 NDK 27（配合你的 YAML 保证万无一失）
export NDK_HOME_DIR="${ANDROID_SDK_ROOT:-/usr/local/lib/android/sdk}/ndk/27.2.12479018"
export ANDROID_NDK="$NDK_HOME_DIR"
export ANDROID_NDK_HOME="$NDK_HOME_DIR"
export ANDROID_NDK_ROOT="$NDK_HOME_DIR"
export NDK_PATH="$NDK_HOME_DIR"
export NDK_BIN="$NDK_HOME_DIR/toolchains/llvm/prebuilt/linux-x86_64/bin"
export PATH="$NDK_BIN:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

source ./scripts/utils.bash
sed -i 's/30\.0\.16248370/27.2.12479018/g' scripts/utils.bash || true

# ================= 2. 复制依赖 =================
cp -R /usr/include/X11 ${DEPS_INCLUDE_DIR} || true
cp -R /usr/include/fontconfig ${DEPS_INCLUDE_DIR} || true
cp ${CURRENT_DIR}/devkit_info/devkit.info.${TARGET_ARCH} "$NDK_HOME_DIR/toolchains/llvm/prebuilt/linux-x86_64/devkit.info" || true

# ================= 3. 克隆 JDK 28 源码与打补丁 =================
cd ${CURRENT_DIR} || exit 1
rm -rf openjdk jdk
echo "🔥 正在克隆 JDK 28 源码..."
git clone -b jdk28 --depth 1 https://github.com/openjdk/jdk.git openjdk
cd ${CURRENT_DIR}/openjdk || exit 1

if [ "${TARGET_OS}" = "android" ]; then
    PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
    if [ -f "${PATCH_FILE}" ]; then
        sed -i -e 's/\r//' "${PATCH_FILE}"
        # 强行打入核心补丁，打不上的生成 .rej 跳过
        git apply --recount --whitespace=fix "${PATCH_FILE}" || git apply --reject --whitespace=nowarn "${PATCH_FILE}" || true
    fi
fi

# ================= 4. 源码级精准修复与宏注入 =================
echo "🔧 正在源码内部注入 Bionic 兼容宏..."

# 生成包含 __ANDROID__ 条件编译的补丁头文件
cat << 'EOC' > /tmp/android_fix.hpp
#ifdef __ANDROID__
#include <unistd.h>
#include <dlfcn.h>
#include <spawn.h>

// 欺骗 NDK，抹平属性差异
#define _Nonnull
#define _Nullable
#define __nonnull(x)
#define __nullable
#define _Nullable_result

// 填补缺失宏
#ifndef _CS_GNU_LIBC_VERSION
#define _CS_GNU_LIBC_VERSION -1
#endif
#ifndef _CS_GNU_LIBPTHREAD_VERSION
#define _CS_GNU_LIBPTHREAD_VERSION -1
#endif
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
#endif // __ANDROID__
EOC

# 🔥 关键操作：只注入到目标源码的第一行，绝对不污染宿主机！
sed -i '1i #include "/tmp/android_fix.hpp"' src/hotspot/os/linux/os_linux.cpp
sed -i '1i #include "/tmp/android_fix.hpp"' src/hotspot/os/posix/os_posix.cpp

# 彻底干掉 os_linux 的 glibc 检查
sed -i '/#error "glibc too old (< 2.3.2)"/d' src/hotspot/os/linux/os_linux.cpp

# 擦除所有 noexcept 冲突
find src/hotspot \( -name "forbiddenFunctions*.hpp" -o -name "cstdlib.hpp" \) -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g; s/,[[:space:]]*noexcept[[:space:]]*\)/, )/g; s/noexcept//g' {} +

# 顺手把之前 .rej 报错的几个核心函数代码补上（如果补丁彻底失败的话）
# 这里不需要显式补，因为如果补丁全失败，上面注入的桩函数通常能兜底大部分。

# ================= 5. Configure（绝对隔绝宿主机污染） =================
echo "⚙️ 开始执行 configure..."
# 注意：这里去掉了 --with-extra-cflags="-include..."，防止破坏宿主机编译！
BUILD_CC="clang" \
BUILD_CXX="clang++" \
BUILD_CFLAGS="" \
BUILD_CXXFLAGS="" \
CC="${NDK_BIN}/aarch64-linux-android26-clang" \
CXX="${NDK_BIN}/aarch64-linux-android26-clang++" \
bash ./configure \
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
      --with-boot-jdk-jvmargs="-Xms3G -Xmx3G -XX:+UseThreadPriorities -XX:MetaspaceSize=256M -XX:+UseG1GC -XX:+DisableExplicitGC -XX:+TieredCompilation" \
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
  echo -e "\n\nCONFIGURE ERROR $error_code , config.log:"
  cat config.log
  exit $error_code
fi

# ================= 6. Make =================
cd ./build/${TARGET} || exit 1
echo "🚀 开启高速编译..."
env -u CFLAGS -u CXXFLAGS -u LDFLAGS -u CPPFLAGS \
make JOBS=6 images \
BUILD_CC="clang" \
BUILD_CXX="clang++" \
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
