#!/bin/bash
set +e

# ================= 1. 初始化环境（包含 ccache 极速缓存） =================
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"
export USE_CCACHE=1
export CCACHE_DIR="${PWD}/.ccache"

unset CFLAGS CXXFLAGS LDFLAGS CPPFLAGS

# 强制锁定 NDK 27
export ANDROID_NDK="/usr/local/lib/android/sdk/ndk/27.2.12479018"
export ANDROID_NDK_HOME="/usr/local/lib/android/sdk/ndk/27.2.12479018"
export ANDROID_NDK_ROOT="/usr/local/lib/android/sdk/ndk/27.2.12479018"
export NDK_PATH="/usr/local/lib/android/sdk/ndk/27.2.12479018"

export NDK_BIN="${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt/linux-x86_64/bin"
export PATH="${NDK_BIN}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

# 引入仓库自带的工具库
source ./scripts/utils.bash

# ================= 2. 复制系统依赖并准备目录 =================
cp -R /usr/include/X11 ${DEPS_INCLUDE_DIR} || true
cp -R /usr/include/fontconfig ${DEPS_INCLUDE_DIR} || true
cp ${CURRENT_DIR}/devkit_info/devkit.info.${TARGET_ARCH} ${NDK_TOOLCHAIN}/devkit.info || true

# ================= 3. 获取源码与极致修复 =================
cd ${CURRENT_DIR} || exit 1
rm -rf openjdk jdk
echo "🔥 正在克隆 OpenJDK 源码..."
# 默认拉取最新主干（29-ea）
git clone --depth 1 https://github.com/openjdk/jdk.git openjdk
cd ${CURRENT_DIR}/openjdk || exit 1

# 尝试应用补丁
if [ "${TARGET_OS}" = "android" ]; then
    PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
    if [ -f "${PATCH_FILE}" ] && [ -s "${PATCH_FILE}" ]; then
        sed -i -e 's/\r//' "${PATCH_FILE}"
        git apply --recount --whitespace=fix "${PATCH_FILE}" || git apply --reject --whitespace=nowarn "${PATCH_FILE}" || true
    fi
fi

# 物理擦除 C++ 异常宏冲突
find src/hotspot \( -name "forbiddenFunctions*.hpp" -o -name "cstdlib.hpp" \) -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g; s/,[[:space:]]*noexcept[[:space:]]*\)/, )/g' {} +

# ================= 4. Bionic 终极欺骗头文件 =================
echo "🔧 生成 Bionic 兼容欺骗头文件..."
cat << 'EOC' > /tmp/android_fix.hpp
#ifdef __ANDROID__
#include <unistd.h>
#include <dlfcn.h>
#include <spawn.h>

/* 强制擦除 NDK 无法识别的关键字 */
#define _Nonnull
#define _Nullable
#define __nonnull(x)
#define __nullable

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

# 干掉源码里写死的 glibc 检查
sed -i '/#error "glibc too old (< 2.3.2)"/d' src/hotspot/os/linux/os_linux.cpp

# ================= 5. Configure 配置 =================
echo "⚙️ 开始执行 configure..."
bash ./configure \
      BUILD_CC="gcc" \
      BUILD_CXX="g++" \
      BUILD_CFLAGS="" \
      BUILD_CXXFLAGS="" \
      CC="${NDK_BIN}/aarch64-linux-android26-clang" \
      CXX="${NDK_BIN}/aarch64-linux-android26-clang++" \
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
      --with-devkit="${NDK_TOOLCHAIN}" \
      --with-sysroot="${NDK_TOOLCHAIN}/sysroot" \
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

# ================= 6. 高速并行编译 =================
cd ./build/${TARGET} || exit 1
echo "🚀 启动高性能并行编译..."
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

# ================= 7. 产物打包与分发 =================
cd ${CURRENT_DIR}
cd_to_script_dir
bash ./remove_debuginfo.bash || true
bash ./pack_java.bash || true

# 自建 dist 目录
DIST_DIR="${CURRENT_DIR}/dist"
mkdir -p "$DIST_DIR"
IMAGE_DIR="${CURRENT_DIR}/openjdk/build/${TARGET}/images/jdk"
if [ -d "$IMAGE_DIR" ]; then
    echo "📦 编译成功，正在打包产物..."
    tar -czf "$DIST_DIR/openjdk-android-${TARGET_ARCH}-release.tar.gz" -C "$(dirname "$IMAGE_DIR")" jdk
    echo "✅ 产物已保存至: $DIST_DIR/openjdk-android-${TARGET_ARCH}-release.tar.gz"
else
    echo "⚠️ 编译完成但未找到目标产物目录，请检查日志。"
fi
