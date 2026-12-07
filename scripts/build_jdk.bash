#!/bin/bash
set +e

# ================= 1. 锁定 NDK 27 和干净的环境变量 =================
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

# ================= 2. 拉取 JDK 29 源码 =================
cd ${CURRENT_DIR} || exit 1
rm -rf openjdk jdk
echo "🔥 正在克隆 JDK 29 源码..."
git clone --depth 1 https://github.com/openjdk/jdk.git openjdk

if [ ! -d "${CURRENT_DIR}/openjdk" ]; then
    echo "❌ 错误：未找到 openjdk 目录！"
    exit 1
fi
cd ${CURRENT_DIR}/openjdk || exit 1

# ================= 3. 打补丁与“外科手术”级注入 =================
git checkout -- src/hotspot/share/utilities/compilerWarnings.hpp 2>/dev/null || true
git checkout -- src/hotspot/share/utilities/forbiddenFunctions.hpp src/hotspot/os/posix/forbiddenFunctions_posix.hpp src/hotspot/share/cppstdlib/cstdlib.hpp 2>/dev/null || true

if [ "${TARGET_OS}" = "android" ]; then
    PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
    if [ -f "${PATCH_FILE}" ] && [ -s "${PATCH_FILE}" ]; then
        sed -i -e 's/\r//' "${PATCH_FILE}"
        # 强行打补丁，失败的会变成 .rej
        git apply --recount --whitespace=fix "${PATCH_FILE}" || git apply --reject --whitespace=nowarn "${PATCH_FILE}" || true
    fi
fi

# 清理 noexcept
find src/hotspot \( -name "forbiddenFunctions*.hpp" -o -name "cstdlib.hpp" \) -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g; s/,[[:space:]]*noexcept[[:space:]]*\)/, )/g' {} +

# ================= 4. 强行注入丢失的 Android C 语言代码块 =================
# 4.1 注入 ProcessImpl_md.c 的 posix_spawn 兼容代码
if [ -f "src/java.base/unix/native/libjava/ProcessImpl_md.c.rej" ]; then
    echo "🔧 自动修复 ProcessImpl_md.c 中的 Android 兼容代码..."
    sed -i 's/#include <sys\/wait.h>/#include <sys\/wait.h>\n#include <android\/api-level.h>\n#include <simple_posix_spawn.h>/' src/java.base/unix/native/libjava/ProcessImpl_md.c
fi

# 4.2 注入 UnixNativeDispatcher.c 的用户组兼容代码
if [ -f "src/java.base/unix/native/libnio/fs/UnixNativeDispatcher.c.rej" ]; then
    echo "🔧 自动修复 UnixNativeDispatcher.c 中的 Bionic 兼容代码..."
    sed -i 's/#include <sys\/stat.h>/#include <sys\/stat.h>\n#ifdef __ANDROID__\n#include <android\/api-level.h>\n#include <pwd_grp_compat.h>\n#endif/' src/java.base/unix/native/libnio/fs/UnixNativeDispatcher.c
fi

# 4.3 注入 os_linux.cpp 绕过 glibc 版本检查
sed -i 's/#error "glibc too old (< 2.3.2)"/\/\/ bypass glibc check for Android Bionic/' src/hotspot/os/linux/os_linux.cpp
sed -i 's/_CS_GNU_LIBC_VERSION/0 \/\/ _CS_GNU_LIBC_VERSION/' src/hotspot/os/linux/os_linux.cpp

echo "✅ 源码注入完毕！"
echo ""
PrintConfigurationInfo
echo ""

# ================= 5. 配置与编译 =================
if [[ "${TARGET_JAVA_VERSION}" = "latest" ]] || [[ "${TARGET_JAVA_VERSION}" = "main" ]] || [[ "${TARGET_JAVA_VERSION}" = "dev" ]]; then
   export VERSION_PRE="ea"
   DEBUG_SYMBOLS_LEVEL="1"
else
   export VERSION_PRE="beta"
   DEBUG_SYMBOLS_LEVEL="1"
fi

SAFE_CFLAGS=$(echo "${CFLAGS}" | sed 's/-mllvm [^ ]*//g; s/-fuse-ld=lld//g' 2>/dev/null)
SAFE_CXXFLAGS=$(echo "${CFLAGS}" | sed 's/-mllvm [^ ]*//g; s/-fuse-ld=lld//g' 2>/dev/null)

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
make JOBS=6 images || error_code=$?

if [[ "${error_code}" -ne 0 ]]; then
  echo "Build failure, exited with code ${error_code}."
  exit ${error_code}
fi

cd ${CURRENT_DIR}
cd_to_script_dir
bash ./remove_debuginfo.bash || true
bash ./pack_java.bash || true
