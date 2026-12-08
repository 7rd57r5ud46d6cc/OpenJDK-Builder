#!/bin/bash
set +e

# 1. 补依赖
echo "📦 正在安装缺失的宿主依赖包..."
sudo apt-get update -qq
sudo apt-get install -y -qq libfontconfig1-dev libx11-dev libxext-dev libxrender-dev libxrandr-dev libxtst-dev libxt-dev libcups2-dev unzip zip

# 2. 彻底清除污染，锁死 NDK
unset CFLAGS CXXFLAGS LDFLAGS CPPFLAGS BUILD_CC BUILD_CXX BUILD_CFLAGS BUILD_CXXFLAGS BUILD_LDFLAGS
export NDK_HOME_DIR="${ANDROID_SDK_ROOT:-/usr/local/lib/android/sdk}/ndk/27.2.12479018"
export NDK_BIN="$NDK_HOME_DIR/toolchains/llvm/prebuilt/linux-x86_64/bin"
export PATH="$NDK_BIN:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

source ./scripts/utils.bash
sed -i 's/30\.0\.16248370/27.2.12479018/g' scripts/utils.bash || true

mkdir -p ${DEPS_INCLUDE_DIR}
cp -R /usr/include/fontconfig ${DEPS_INCLUDE_DIR} || true
cp -R /usr/include/X11 ${DEPS_INCLUDE_DIR} || true
cp ${CURRENT_DIR}/devkit_info/devkit.info.${TARGET_ARCH} "$NDK_HOME_DIR/toolchains/llvm/prebuilt/linux-x86_64/devkit.info" || true

# 3. 拉源码打新补丁
cd ${CURRENT_DIR} || exit 1
rm -rf openjdk jdk
echo "🔥 克隆 JDK 28 并应用哈基米重写的干净补丁..."
git clone -b jdk28 --depth 1 https://github.com/openjdk/jdk.git openjdk
cd ${CURRENT_DIR}/openjdk || exit 1

PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
sed -i -e 's/\r//' "${PATCH_FILE}"
git apply --recount --whitespace=fix "${PATCH_FILE}" || git apply --reject --whitespace=nowarn "${PATCH_FILE}" || true

# 4. 源码兜底修复（防止补丁没覆盖到）
sed -i 's/size_t n = confstr(_CS_GNU_LIBC_VERSION, nullptr, 0);/size_t n = 0; \/\/ Android Bypass/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/confstr(_CS_GNU_LIBC_VERSION, str, n);/\/\/ Android Bypass/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/int res_dli = ::dlinfo(lib, RTLD_DI_LINKMAP, &lmap);/int res_dli = -1; \/\/ Android Bypass/g' src/hotspot/os/linux/os_linux.cpp
sed -i 's/::getloadavg(loadavg, 3)/-1/g' src/hotspot/os/posix/os_posix.cpp
sed -i '/#error "glibc too old (< 2.3.2)"/d' src/hotspot/os/linux/os_linux.cpp
find src/hotspot \( -name "forbiddenFunctions*.hpp" -o -name "cstdlib.hpp" \) -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g; s/,[[:space:]]*noexcept[[:space:]]*\)/, )/g; s/noexcept//g' {} +

# 5. 配置与编译
echo "⚙️ 开始 Configure..."
BUILD_CC="clang" BUILD_CXX="clang++" BUILD_CFLAGS="" BUILD_CXXFLAGS="" \
CC="${NDK_BIN}/aarch64-linux-android26-clang" CXX="${NDK_BIN}/aarch64-linux-android26-clang++" \
bash ./configure \
      --with-version-pre="ea" --with-vendor-name="OpenJDK" \
      --with-vendor-bug-url="https://github.com/aaaapai/OpenJDK-Builder/issues/" \
      --with-vendor-vm-bug-url="https://github.com/aaaapai/OpenJDK-Builder/issues/" \
      --with-vendor-version-string="OpenJDK-built-with-aaaapai-OpenJDK-Builder" \
      --with-vendor-url="https://github.com/openjdk/" \
      --with-conf-name="${TARGET}" --build="x86_64-pc-linux-gnu" --host="${TARGET}" --target="${TARGET}" \
      --with-boot-jdk-jvmargs="-Xms3G -Xmx3G -XX:+UseThreadPriorities -XX:MetaspaceSize=256M -XX:+UseG1GC" \
      --with-jvm-variants="server" --with-jvm-features="" --with-external-symbols-in-bundles=none \
      --disable-precompiled-headers --enable-option-checking=fatal --enable-linktime-gc \
      --disable-warnings-as-errors --enable-headless-only=yes --with-debug-level=release \
      --with-native-debug-symbols-level=1 --with-fontconfig-include="${DEPS_INCLUDE_DIR}" \
      --with-devkit="${NDK_HOME_DIR}/toolchains/llvm/prebuilt/linux-x86_64" \
      --with-sysroot="${NDK_HOME_DIR}/toolchains/llvm/prebuilt/linux-x86_64/sysroot" \
      --with-cups-include="${CUPS_DIR}" --with-freetype-include="${FREETYPE_DIR}/include/freetype2" \
      --with-freetype-lib="${FREETYPE_DIR}/lib" --x-libraries="${DEPS_LIB_DIR}" \
      --with-toolchain-type=clang --x-includes="${DEPS_INCLUDE_DIR}/X11" \
      --disable-full-docs --enable-javac-server --with-memory-size=3072 --with-jobs=6 || error_code=$?

if [[ "$error_code" -ne 0 ]]; then
  cat config.log
  exit $error_code
fi

cd ./build/${TARGET} || exit 1
if [ -f "spec.gmk" ]; then
    sed -i 's/-flimit-debug-info//g; s/-mllvm [^ ]*//g; s/-mstack-alignment=16//g; s/-inlinehint-threshold=100000//g' spec.gmk
fi

echo "🚀 开启编译..."
env -u CFLAGS -u CXXFLAGS -u LDFLAGS -u CPPFLAGS \
make JOBS=6 images BUILD_CC="clang" BUILD_CXX="clang++" BUILD_CFLAGS="" BUILD_CXXFLAGS="" || error_code=$?

if [[ "${error_code}" -ne 0 ]]; then
  echo "Build failure, exited with code ${error_code}."
  exit ${error_code}
fi

cd ${CURRENT_DIR}
cd_to_script_dir
bash ./remove_debuginfo.bash || true
bash ./pack_java.bash || true
