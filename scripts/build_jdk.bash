#!/bin/bash
set +e

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

# 1. 强制清理上次残留，防止 clone 失败
rm -rf ${PWD}/openjdk

# 2. 强制优先使用稳定的 NDK r27
if [ -d "/usr/local/lib/android/sdk/ndk/27.2.12479018" ]; then
    export ANDROID_NDK_HOME="/usr/local/lib/android/sdk/ndk/27.2.12479018"
    export ANDROID_NDK_ROOT="/usr/local/lib/android/sdk/ndk/27.2.12479018"
    export NDK_PATH="/usr/local/lib/android/sdk/ndk/27.2.12479018"
    export ANDROID_NDK="/usr/local/lib/android/sdk/ndk/27.2.12479018"
fi

# 防内鬼：如果 utils.bash 里写死了 30，把它替换掉
sed -i 's/30.0.16248370/27.2.12479018/g' scripts/utils.bash || true
source ./scripts/utils.bash

# 再次强制覆盖 NDK_TOOLCHAIN 变量
export NDK_TOOLCHAIN="/usr/local/lib/android/sdk/ndk/27.2.12479018/toolchains/llvm/prebuilt/linux-x86_64"

cp -R /usr/include/X11 ${DEPS_INCLUDE_DIR} || true
cp -R /usr/include/fontconfig ${DEPS_INCLUDE_DIR} || true
cp ${CURRENT_DIR}/devkit_info/devkit.info.${TARGET_ARCH} ${NDK_TOOLCHAIN}/devkit.info || true

Set_C_CPPFLAGS -DLE_STANDALONE

chmod +x ${CURRENT_DIR}/wrapper/clang/buildcc-wrapped-clang
chmod +x ${CURRENT_DIR}/wrapper/clang/buildcxx-wrapped-clang++

cd_to_script_dir
bash ./clone_jdk.bash || true

# 校验目录
if [ ! -d "${CURRENT_DIR}/openjdk" ]; then
    echo "Error: openjdk directory not found after clone!"
    exit 1
fi
cd ${CURRENT_DIR}/openjdk || exit 1

# ================= 核心修复区域 =================
# 还原可能被外部脚本误改坏的原始文件
git checkout -- src/hotspot/share/utilities/compilerWarnings.hpp 2>/dev/null || true
git checkout -- src/hotspot/share/utilities/forbiddenFunctions.hpp src/hotspot/os/posix/forbiddenFunctions_posix.hpp 2>/dev/null || true

if [ "${TARGET_OS}" = "android" ]; then
    PATCH_FILE="${CURRENT_DIR}/patches/${TARGET_JAVA_VERSION}/android.diff"
    if [ ! -f "${PATCH_FILE}" ]; then
        echo "未找到 patches/${TARGET_JAVA_VERSION}，回退到 patches/28/android.diff"
        PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
    fi
    if [ -f "${PATCH_FILE}" ] && [ -s "${PATCH_FILE}" ]; then
        sed -i -e 's/\r//' "${PATCH_FILE}"
        git apply --recount --whitespace=fix "${PATCH_FILE}" || git apply --reject --whitespace=nowarn "${PATCH_FILE}" || true
    fi
fi

# 精准擦除 noexcept（保留逗号，让宏接收空参数）
find src/hotspot -name "forbiddenFunctions*.hpp" -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g' {} +
# ==============================================

echo ""
PrintConfigurationInfo
echo ""

if [[ "${TARGET_JAVA_VERSION}" -ge 29 ]] || [[ "${TARGET_JAVA_VERSION}" = "latest" ]]; then
   export VERSION_PRE="ea"
   DEBUG_SYMBOLS_LEVEL="1"
else
   export VERSION_PRE="beta"
   DEBUG_SYMBOLS_LEVEL="1"
fi

# Configure (保证所有参数在同一行连续，不会发生断行错误)
bash ./configure \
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
      --with-cups-include="${CUPS_DIR}" \
      --with-extra-cflags="${CFLAGS}" \
      --with-extra-cxxflags="${CFLAGS}" \
      --with-extra-ldflags="${LDFLAGS}" \
      --with-freetype-include="${FREETYPE_DIR}/include/freetype2" \
      --with-freetype-lib="${FREETYPE_DIR}/lib" \
      --x-libraries="${DEPS_LIB_DIR}" \
      --with-toolchain-type=clang \
      --x-includes="${DEPS_INCLUDE_DIR}/X11" \
      OBJDUMP="${OBJDUMP}" \
      STRIP="${STRIP}" \
      NM="${NM}" \
      AR="${AR}" \
      RANLIB="${RANLIB}" \
      BUILD_OBJDUMP="${OBJDUMP}" \
      BUILD_OBJCOPY="${OBJCOPY}" \
      BUILD_NM="${NM}" \
      BUILD_AR="${AR}" \
      BUILD_CC="${CURRENT_DIR}/wrapper/clang/buildcc-wrapped-clang" \
      BUILD_CXX="${CURRENT_DIR}/wrapper/clang/buildcxx-wrapped-clang++" \
      CXXFILT="llvm-cxxfilt" \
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
