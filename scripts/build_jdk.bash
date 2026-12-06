#!/bin/bash
set +e

# ================= 1. 强制锁定 NDK 27 环境 =================
export ANDROID_NDK="/usr/local/lib/android/sdk/ndk/27.2.12479018"
export ANDROID_NDK_HOME="/usr/local/lib/android/sdk/ndk/27.2.12479018"
export ANDROID_NDK_ROOT="/usr/local/lib/android/sdk/ndk/27.2.12479018"
export NDK_HOME="/usr/local/lib/android/sdk/ndk/27.2.12479018"
export NDK_ROOT="/usr/local/lib/android/sdk/ndk/27.2.12479018"
export NDK_PATH="/usr/local/lib/android/sdk/ndk/27.2.12479018"

export NDK27_BIN="${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt/linux-x86_64/bin"
export PATH="${NDK27_BIN}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

sed -i 's/30.0.16248370/27.2.12479018/g' scripts/utils.bash || true
source ./scripts/utils.bash

# ================= 2. 绝对路径一锤定音 =================
export NDK_TOOLCHAIN="${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt/linux-x86_64"
export SYSROOT="${NDK_TOOLCHAIN}/sysroot"

export CC="${NDK27_BIN}/aarch64-linux-android26-clang"
export CXX="${NDK27_BIN}/aarch64-linux-android26-clang++"
export LD="${NDK27_BIN}/ld.lld"
export AR="${NDK27_BIN}/llvm-ar"
export NM="${NDK27_BIN}/llvm-nm"
export STRIP="${NDK27_BIN}/llvm-strip"
export OBJCOPY="${NDK27_BIN}/llvm-objcopy"
export OBJDUMP="${NDK27_BIN}/llvm-objdump"
export RANLIB="${NDK27_BIN}/llvm-ranlib"

cp -R /usr/include/X11 ${DEPS_INCLUDE_DIR} || true
cp -R /usr/include/fontconfig ${DEPS_INCLUDE_DIR} || true
cp ${CURRENT_DIR}/devkit_info/devkit.info.${TARGET_ARCH} ${NDK_TOOLCHAIN}/devkit.info || true

Set_C_CPPFLAGS -DLE_STANDALONE

chmod +x ${CURRENT_DIR}/wrapper/clang/buildcc-wrapped-clang
chmod +x ${CURRENT_DIR}/wrapper/clang/buildcxx-wrapped-clang++

# ================= 3. 暴力克隆，杜绝路径问题 =================
cd ${CURRENT_DIR} || exit 1
rm -rf openjdk jdk
echo "正在克隆 JDK 源码到 openjdk 目录..."
git clone --depth 1 https://github.com/openjdk/jdk.git openjdk

if [ ! -d "${CURRENT_DIR}/openjdk" ]; then
    echo "❌ 错误：未找到 openjdk 目录！"
    exit 1
fi
echo "✅ 成功进入 openjdk 源码目录"
cd ${CURRENT_DIR}/openjdk || exit 1

# ================= 4. 源码打补丁与终极清理 =================
git checkout -- src/hotspot/share/utilities/compilerWarnings.hpp 2>/dev/null || true
git checkout -- src/hotspot/share/utilities/forbiddenFunctions.hpp src/hotspot/os/posix/forbiddenFunctions_posix.hpp src/hotspot/share/cppstdlib/cstdlib.hpp 2>/dev/null || true

if [ "${TARGET_OS}" = "android" ]; then
    PATCH_FILE="${CURRENT_DIR}/patches/${TARGET_JAVA_VERSION}/android.diff"
    if [ ! -f "${PATCH_FILE}" ]; then
        PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
    fi
    if [ -f "${PATCH_FILE}" ] && [ -s "${PATCH_FILE}" ]; then
        sed -i -e 's/\r//' "${PATCH_FILE}"
        git apply --recount --whitespace=fix "${PATCH_FILE}" || git apply --reject --whitespace=nowarn "${PATCH_FILE}" || true
    fi
fi

# 终极清理：把 forbiddenFunctions*.hpp 和 cstdlib.hpp 里的 noexcept 全部抹除
find src/hotspot \( -name "forbiddenFunctions*.hpp" -o -name "cstdlib.hpp" \) -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g; s/,[[:space:]]*noexcept[[:space:]]*\)/, )/g' {} +

echo ""
PrintConfigurationInfo
echo ""

if [[ "${TARGET_JAVA_VERSION}" = "latest" ]] || [[ "${TARGET_JAVA_VERSION}" = "${LATEST_JAVA_VERSION}" ]] || [[ "${TARGET_JAVA_VERSION}" = "main" ]] || [[ "${TARGET_JAVA_VERSION}" = "dev" ]] || [[ "${TARGET_JAVA_VERSION}" -ge 29 ]]; then
   export VERSION_PRE="ea"
   DEBUG_SYMBOLS_LEVEL="1"
elif [[ "${TARGET_JAVA_VERSION}" -ge 27 ]]; then
   export VERSION_PRE="beta"
   DEBUG_SYMBOLS_LEVEL="1"
else
   export VERSION_PRE="Android"
   DEBUG_SYMBOLS_LEVEL=""
fi

# ================= 5. 干掉宿主 GCC 的 -mllvm 报错，并传入所有显式路径 =================
# 通过过滤 CFLAGS 里的 -mllvm 等 clang 专属参数，防止 buildjdk 编译宿主工具时 GCC 崩掉
SAFE_CFLAGS=$(echo "${CFLAGS}" | sed 's/-mllvm [^ ]*//g')
SAFE_CXXFLAGS=$(echo "${CFLAGS}" | sed 's/-mllvm [^ ]*//g')

bash ./configure \
      CC="${CC}" \
      CXX="${CXX}" \
      LD="${LD}" \
      AR="${AR}" \
      NM="${NM}" \
      STRIP="${STRIP}" \
      OBJCOPY="${OBJCOPY}" \
      OBJDUMP="${OBJDUMP}" \
      RANLIB="${RANLIB}" \
      --with-version-pre="${VERSION_PRE}" \
      --with-vendor-name="OpenJDK" \
      --with-version-opt="${GITHUB_ACTOR}-${GITHUB_SHA}" \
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
      --with-extra-ldflags="${LDFLAGS}" \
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
