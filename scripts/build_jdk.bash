#!/bin/bash
set +e

# ================= 1. 彻底清理交叉污染 =================
unset CFLAGS CXXFLAGS LDFLAGS CPPFLAGS
export CFLAGS=""
export CXXFLAGS=""
export LDFLAGS=""
export CPPFLAGS=""

# 锁定 NDK 27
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

# ================= 2. 拉取源码并打补丁 =================
cd ${CURRENT_DIR} || exit 1
rm -rf openjdk jdk
echo "🔥 正在克隆最新源码..."
git clone --depth 1 https://github.com/openjdk/jdk.git openjdk
cd ${CURRENT_DIR}/openjdk || exit 1

git checkout -- src/hotspot/share/utilities/compilerWarnings.hpp 2>/dev/null || true
git checkout -- src/hotspot/share/utilities/forbiddenFunctions.hpp src/hotspot/os/posix/forbiddenFunctions_posix.hpp src/hotspot/share/cppstdlib/cstdlib.hpp 2>/dev/null || true

if [ "${TARGET_OS}" = "android" ]; then
    PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
    if [ -f "${PATCH_FILE}" ] && [ -s "${PATCH_FILE}" ]; then
        sed -i -e 's/\r//' "${PATCH_FILE}"
        git apply --recount --whitespace=fix "${PATCH_FILE}" || git apply --reject --whitespace=nowarn "${PATCH_FILE}" || true
    fi
fi

find src/hotspot \( -name "forbiddenFunctions*.hpp" -o -name "cstdlib.hpp" \) -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g; s/,[[:space:]]*noexcept[[:space:]]*\)/, )/g' {} +

# ================= 3. 终极物理阉割 (不伪造 GLIBC，直接删报错代码) =================
echo "🔧 正在物理阉割 os_linux.cpp 中的 glibc 报错代码..."

# 删掉 glibc 版本检测的硬报错
sed -i '/#error "glibc too old (< 2.3.2)"/d' src/hotspot/os/linux/os_linux.cpp

# 强制替换掉 confstr 相关的报错调用 (直接给编译器喂死数据)
sed -i 's/size_t n = confstr(_CS_GNU_LIBC_VERSION, nullptr, 0);/size_t n = 0;/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/confstr(_CS_GNU_LIBC_VERSION, str, n);/\/\/ removed/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/n = confstr(_CS_GNU_LIBPTHREAD_VERSION, nullptr, 0);/n = 0;/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/confstr(_CS_GNU_LIBPTHREAD_VERSION, str, n);/\/\/ removed/g' src/hotspot/os/linux/os_linux.cpp

# 把 dlinfo 物理阉割
sed -i 's/int res_dli = ::dlinfo(lib, RTLD_DI_LINKMAP, &lmap);/int res_dli = -1; \/\/ Android bypass/g' src/hotspot/os/linux/os_linux.cpp

# 把 getloadavg 物理阉割
sed -i 's/::getloadavg(loadavg, 3)/-1/g' src/hotspot/os/posix/os_posix.cpp

echo "✅ 源码物理阉割完毕！"
echo ""
PrintConfigurationInfo
echo ""

# ================= 4. 运行 Configure =================
if [[ "${TARGET_JAVA_VERSION}" = "latest" ]] || [[ "${TARGET_JAVA_VERSION}" = "main" ]] || [[ "${TARGET_JAVA_VERSION}" = "dev" ]]; then
   export VERSION_PRE="ea"
   DEBUG_SYMBOLS_LEVEL="1"
else
   export VERSION_PRE="beta"
   DEBUG_SYMBOLS_LEVEL="1"
fi

# 🔥 彻底净化 Clang 专属参数，且强制赋值给真正的 CFLAGS 变量再传进去
SAFE_CFLAGS=$(echo "${CFLAGS}" | sed -E 's/-mllvm [^ ]*//g; s/-flimit-debug-info//g; s/-fuse-ld=lld//g; s/-Wno-unknown-warning-option//g; s/-mstack-alignment=16//g; s/-inlinehint-threshold=100000//g' 2>/dev/null)
SAFE_CXXFLAGS=$(echo "${CXXFLAGS}" | sed -E 's/-mllvm [^ ]*//g; s/-flimit-debug-info//g; s/-fuse-ld=lld//g; s/-Wno-unknown-warning-option//g; s/-mstack-alignment=16//g; s/-inlinehint-threshold=100000//g' 2>/dev/null)

export CFLAGS="${SAFE_CFLAGS}"
export CXXFLAGS="${SAFE_CXXFLAGS}"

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

# ================= 5. 编译 =================
cd ./build/${TARGET} || exit 1

echo "🚀 开始编译，已彻底封印宿主机 GCC 参数..."
# 双重保险，不仅环境变量干净，显式传入 make 的也是空值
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
