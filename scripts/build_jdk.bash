#!/bin/bash
set +e

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

# 强制优先使用稳定的 NDK r27，避免 utils.bash 自动抓取不兼容的 NDK 30
if [ -d "/usr/local/lib/android/sdk/ndk/27.2.12479018" ]; then
    export ANDROID_NDK_HOME="/usr/local/lib/android/sdk/ndk/27.2.12479018"
    export ANDROID_NDK_ROOT="/usr/local/lib/android/sdk/ndk/27.2.12479018"
    export NDK_HOME="/usr/local/lib/android/sdk/ndk/27.2.12479018"
    export NDK_ROOT="/usr/local/lib/android/sdk/ndk/27.2.12479018"
    export NDK_PATH="/usr/local/lib/android/sdk/ndk/27.2.12479018"
fi

# 清理旧目录，防冲突
rm -rf ${PWD}/openjdk ${PWD}/jdk

# 偷梁换柱防内鬼
sed -i 's/30.0.16248370/27.2.12479018/g' scripts/utils.bash || true
source ./scripts/utils.bash

# 再次强制覆盖，确保 configure 绝对拿到 r27
export NDK_TOOLCHAIN="/usr/local/lib/android/sdk/ndk/27.2.12479018/toolchains/llvm/prebuilt/linux-x86_64"

cp -R /usr/include/X11 ${DEPS_INCLUDE_DIR} || true
cp -R /usr/include/fontconfig ${DEPS_INCLUDE_DIR} || true
cp ${CURRENT_DIR}/devkit_info/devkit.info.${TARGET_ARCH} ${NDK_TOOLCHAIN}/devkit.info || true

Set_C_CPPFLAGS -DLE_STANDALONE

chmod +x ${CURRENT_DIR}/wrapper/clang/buildcc-wrapped-clang
chmod +x ${CURRENT_DIR}/wrapper/clang/buildcxx-wrapped-clang++

cd_to_script_dir

# ================= 鲁棒的 JDK 克隆与目录检查逻辑 =================
echo "正在克隆 JDK 源码..."
bash ./clone_jdk.bash || true

# 检查可能存在的各种克隆目录形态并统一重命名/移动到 openjdk
if [ ! -d "${CURRENT_DIR}/openjdk" ]; then
    for candidate in "openjdk" "jdk" "jdk-jdk" "jdk29" "jdk28"; do
        if [ -d "${CURRENT_DIR}/${candidate}" ] && [ "${candidate}" != "openjdk" ]; then
            mv "${CURRENT_DIR}/${candidate}" "${CURRENT_DIR}/openjdk"
            break
        fi
    done
fi

# 最终绝对路径确认
if [ ! -d "${CURRENT_DIR}/openjdk" ]; then
    echo "❌ 错误：无论如何未找到 openjdk 目录！当前目录结构："
    ls -la ${CURRENT_DIR}
    exit 1
fi
echo "✅ 成功进入 openjdk 源码目录"
cd ${CURRENT_DIR}/openjdk
# =================================================================

# 恢复被外部脚本误改坏的原始文件（保命机制）
git checkout -- src/hotspot/share/utilities/compilerWarnings.hpp 2>/dev/null || true
git checkout -- src/hotspot/share/utilities/forbiddenFunctions.hpp src/hotspot/os/posix/forbiddenFunctions_posix.hpp 2>/dev/null || true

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

# 极其精准的 noexcept 清空（转义了括号，确保在 GNU sed 下完美运行）
find src/hotspot -name "forbiddenFunctions*.hpp" -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g' {} +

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

# 修复了所有断行与丢失的 $ 符号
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
