#!/bin/bash
set +e

chmod +x ./scripts/utils.bash
source ./scripts/utils.bash
cd ${CURRENT_DIR}

echo "Installing essential host build tools..."
sudo apt-get update -qq
# 显式安装 autoconf, automake, libtool
sudo apt-get install -y -qq libffi-dev libfontconfig-dev libxrandr-dev libxtst-dev gettext autopoint libtool gperf clang unzip zip autoconf automake

# 🔥 绝杀：强行把系统的 aclocal 和 automake 软链接为 1.17，骗过 libiconv 的检测
sudo ln -sf /usr/bin/aclocal /usr/bin/aclocal-1.17 || true
sudo ln -sf /usr/bin/automake /usr/bin/automake-1.17 || true
sudo ln -sf /usr/bin/autoconf /usr/bin/autoconf-1.17 || true

echo "Building Freetype..."
git clone --depth 1 -b "$([ -n "${FREETYPE_VERSION}" ] && echo "VER-$(echo ${FREETYPE_VERSION} | tr '.' '-')" || echo "master")" https://github.com/lwjgl-ci/freetype freetype
cd ${CURRENT_DIR}/freetype

bash ./autogen.sh
# 去掉了 -mllvm -polly 参数，防止 Clang 版本兼容报错
bash ./configure \
    --host=${TARGET} \
    --prefix=${CURRENT_DIR}/freetype/build \
    --without-zlib \
    --with-brotli=system \
    --with-bzip2=no \
    --with-png=no \
    --with-harfbuzz=no \
    LD=${LD} \
    CC=${CC} \
    CXX=${CXX} || exit 1

PrintConfigurationInfo
CFLAGS="-O3 -fno-rtti" CXXFLAGS="-O3 -fno-rtti" make -j6
make install
find ${CURRENT_DIR}/freetype -name "libfreetype.so*" -exec cp -v {} ${DEPS_LIB_DIR}/ \;

echo "Building libiconv..."
git clone --depth 1 https://github.com/aaaapai/libiconv libiconv
cd ${CURRENT_DIR}/libiconv

# 🔥 既然原版用 CMake，我们就不跑 autogen.sh 了，直接搞 CMake
iconv_cmake_build () {
  mkdir -p ${CURRENT_DIR}/libiconv/${TARGET}/build
  cd ${CURRENT_DIR}/libiconv

  export CMAKE_C_COMPILER_LAUNCHER=ccache
  export CMAKE_CXX_COMPILER_LAUNCHER=ccache

  # 清理掉外部的 CFLAGS 污染
  unset CFLAGS CXXFLAGS CPPFLAGS LDFLAGS

  cmake ${CURRENT_DIR}/libiconv \
    -DANDROID_PLATFORM=${ANDROID_API} \
    -DANDROID_ABI=${NDK_ARCH_MAP[${TARGET_ARCH}]} \
    -DANDROID_TOOLCHAIN_NAME=${TARGET} \
    -DANDROID_TOOLCHAIN=clang \
    -DCMAKE_ANDROID_STL_TYPE=c++_static \
    -DCMAKE_SYSTEM_NAME=Android \
    -DCMAKE_TOOLCHAIN_FILE=${NDK_PATH}/build/cmake/android.toolchain.cmake \
    -DCMAKE_INSTALL_PREFIX=${CURRENT_DIR}/libiconv/${TARGET}/install \
    -DCMAKE_VERBOSE_MAKEFILE=ON \
    -DCMAKE_C_FLAGS="-O3" \
    -DCMAKE_CXX_FLAGS="-O3"

  cmake --build . --config Release --parallel 6
  cmake --install . --config Release
}

iconv_cmake_build

cp -v ${CURRENT_DIR}/libiconv/${TARGET}/install/lib/libiconv.a ${DEPS_LIB_DIR}
cp -rv ${CURRENT_DIR}/libiconv/${TARGET}/install/include ${DEPS_INCLUDE_DIR}

echo "✅ Dependencies installation done."
