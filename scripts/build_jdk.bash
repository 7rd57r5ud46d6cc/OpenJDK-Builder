#!/bin/bash
set +e

# ================= 1. 绝对纯净的宿主环境 =================
unset CFLAGS CXXFLAGS LDFLAGS CPPFLAGS BUILD_CC BUILD_CXX BUILD_CFLAGS BUILD_CXXFLAGS BUILD_LDFLAGS

export NDK_HOME_DIR="${ANDROID_SDK_ROOT:-/usr/local/lib/android/sdk}/ndk/27.2.12479018"
export ANDROID_NDK="$NDK_HOME_DIR"
export ANDROID_NDK_HOME="$NDK_HOME_DIR"
export ANDROID_NDK_ROOT="$NDK_HOME_DIR"
export NDK_PATH="$NDK_HOME_DIR"
export NDK_BIN="$NDK_HOME_DIR/toolchains/llvm/prebuilt/linux-x86_64/bin"
export PATH="$NDK_BIN:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

source ./scripts/utils.bash
sed -i 's/30\.0\.16248370/27.2.12479018/g' scripts/utils.bash || true

# ================= 2. 克隆 JDK 28 =================
cd ${CURRENT_DIR} || exit 1
rm -rf openjdk jdk
echo "🔥 克隆 JDK 28..."
git clone -b jdk28 --depth 1 https://github.com/openjdk/jdk.git openjdk
cd ${CURRENT_DIR}/openjdk || exit 1

# 尝试打补丁，失败就生成 .rej 继续
if [ "${TARGET_OS}" = "android" ]; then
    PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
    if [ -f "${PATCH_FILE}" ]; then
        sed -i -e 's/\r//' "${PATCH_FILE}"
        git apply --recount --whitespace=fix "${PATCH_FILE}" || git apply --reject --whitespace=nowarn "${PATCH_FILE}" || true
    fi
fi

# ================= 3. 物理重写源码（直接干掉报错点） =================
echo "🔧 物理修改源码，干掉 glibc 和 posix_spawn 依赖..."

# 1. 强行注释掉 os_linux.cpp 里的 confstr 检测块（因为 Android 没有 glibc）
sed -i 's/size_t n = confstr(_CS_GNU_LIBC_VERSION, nullptr, 0);/size_t n = 0; \/\/ Android Bypass/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/confstr(_CS_GNU_LIBC_VERSION, str, n);/\/\/ Android Bypass/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/n = confstr(_CS_GNU_LIBPTHREAD_VERSION, nullptr, 0);/n = 0; \/\/ Android Bypass/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/confstr(_CS_GNU_LIBPTHREAD_VERSION, str, n);/\/\/ Android Bypass/g' src/hotspot/os/linux/os_linux.cpp

# 2. 强行注释掉 dlinfo 和 RTLD_DI_LINKMAP
sed -i 's/int res_dli = ::dlinfo(lib, RTLD_DI_LINKMAP, &lmap);/int res_dli = -1; \/\/ Android Bypass/g' src/hotspot/os/linux/os_linux.cpp

# 3. 强行注释掉 getloadavg
sed -i 's/::getloadavg(loadavg, 3)/-1/g' src/hotspot/os/posix/os_posix.cpp

# 4. 擦除所有会导致 C++ 异常规范冲突的 noexcept
find src/hotspot \( -name "forbiddenFunctions*.hpp" -o -name "cstdlib.hpp" \) -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g; s/,[[:space:]]*noexcept[[:space:]]*\)/, )/g; s/noexcept//g' {} +

# ================= 4. Configure =================
echo "⚙️ 开始 Configure (完全隔离宿主参数)..."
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

# ================= 5. 暴力清洗 spec.gmk 并 Make =================
cd ./build/${TARGET} || exit 1

# 🔥 终极杀招：直接去 spec.gmk 里，把所有会产生报错的参数物理删掉
if [ -f "spec.gmk" ]; then
    echo "🧹 正在清洗 spec.gmk 中的 Clang 参数..."
    sed -i 's/-flimit-debug-info//g' spec.gmk
    sed -i 's/-mllvm [^ ]*//g' spec.gmk
    sed -i 's/-mstack-alignment=16//g' spec.gmk
    sed -i 's/-inlinehint-threshold=100000//g' spec.gmk
fi

echo "🚀 开启编译 (所有参数已洗白)..."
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
