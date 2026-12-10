#!/bin/bash
set -e
chmod +x ./scripts/utils.bash
source ./scripts/utils.bash
cd "${CURRENT_DIR}"

echo "Installing host build tools..."
sudo apt-get update
sudo apt-get install --fix-missing libffi-dev libfontconfig-dev gettext autopoint libtool gperf

echo "Building Freetype..."
rm -rf "${CURRENT_DIR}/freetype"
git clone --depth 1 -b "$([ -n "${FREETYPE_VERSION}" ] && echo "VER-$(echo ${FREETYPE_VERSION} | tr '.' '-')" || echo "master")" https://github.com/lwjgl-ci/freetype "${CURRENT_DIR}/freetype"
cd "${CURRENT_DIR}/freetype"

bash ./autogen.sh
bash ./configure \
    --host="${TARGET}" \
    --prefix="${CURRENT_DIR}/freetype/build" \
    --without-zlib \
    --with-brotli=no \
    --with-bzip2=no \
    --with-png=no \
    --with-harfbuzz=no \
    CC="${CC}" \
    CXX="${CXX}" \
    LD="${LD}" \
    AR="${AR}" \
    RANLIB="${RANLIB}" \
    STRIP="${STRIP}"

PrintConfigurationInfo
CFLAGS="-O3 -fno-rtti" CXXFLAGS="-O3 -fno-rtti" make -j6
make install
find "${CURRENT_DIR}/freetype/build/lib" -name "libfreetype.so*" -exec cp -v {} "${DEPS_LIB_DIR}/" \;

echo "Building libiconv..."
cd "${CURRENT_DIR}"
rm -rf "${CURRENT_DIR}/libiconv"
git clone --depth 1 https://github.com/aaaapai/libiconv "${CURRENT_DIR}/libiconv"
cd "${CURRENT_DIR}/libiconv"

export GNULIB_SRCDIR="${CURRENT_DIR}/gnulib"
if [[ ! -d "${GNULIB_SRCDIR}" ]]; then
    if [[ -x "./gitsub.sh" ]] && ./gitsub.sh pull; then
        echo "Fetched gnulib via ./gitsub.sh pull"
    else
        echo "Cloning gnulib into ${GNULIB_SRCDIR}..."
        rm -rf "${GNULIB_SRCDIR}"
        git clone --depth 1 https://git.savannah.gnu.org/git/gnulib.git "${GNULIB_SRCDIR}"
    fi
fi

bash ./autogen.sh
mkdir -p ./build_tools
cd ./build_tools
gcc -o genaliases ../lib/genaliases.c
gcc -DUSE_AIX_ALIASES -o genaliases_sysaix ../lib/genaliases.c
gcc -DUSE_HPUX_ALIASES -o genaliases_syshpux ../lib/genaliases.c
gcc -DUSE_OSF1_ALIASES -o genaliases_sysosf1 ../lib/genaliases.c
gcc -DUSE_SOLARIS_ALIASES -o genaliases_syssolaris ../lib/genaliases.c
gcc -DUSE_AIX -o genaliases_aix ../lib/genaliases2.c
gcc -DUSE_AIX -DUSE_AIX_ALIASES -o genaliases_aix_sysaix ../lib/genaliases2.c
gcc -DUSE_OSF1 -o genaliases_osf1 ../lib/genaliases2.c
gcc -DUSE_OSF1 -DUSE_OSF1_ALIASES -o genaliases_osf1_sysosf1 ../lib/genaliases2.c
gcc -DUSE_DOS -o genaliases_dos ../lib/genaliases2.c
gcc -DUSE_ZOS -o genaliases_zos ../lib/genaliases2.c
gcc -DUSE_EXTRA -o genaliases_extra ../lib/genaliases2.c
gcc -o genflags ../lib/genflags.c
gcc -o gentranslit ../lib/gentranslit.c
cd "${CURRENT_DIR}/libiconv"

iconv_cmake_build () {
  mkdir -p "${CURRENT_DIR}/libiconv/${TARGET}/build"
  cd "${CURRENT_DIR}/libiconv/${TARGET}/build"

  export CMAKE_C_COMPILER_LAUNCHER=ccache
  export CMAKE_CXX_COMPILER_LAUNCHER=ccache

  PrintConfigurationInfo

  cmake "${CURRENT_DIR}/libiconv" \
    -DANDROID_PLATFORM="${EFFECTIVE_ANDROID_API:-${ANDROID_API}}" \
    -DANDROID_ABI="arm64-v8a" \
    -DANDROID_TOOLCHAIN_NAME="${TARGET}" \
    -DANDROID_TOOLCHAIN=clang \
    -DCMAKE_ANDROID_STL_TYPE=c++_static \
    -DCMAKE_SYSTEM_NAME=Android \
    -DCMAKE_MAKE_PROGRAM="${NDK_PATH}/prebuilt/linux-x86_64/bin/make" \
    -DCMAKE_TOOLCHAIN_FILE="${NDK_PATH}/build/cmake/android.toolchain.cmake" \
    -DThreads_FOUND=ON \
    -DCMAKE_THREAD_LIBS_INIT="-pthread" \
    -DCMAKE_USE_PTHREADS_INIT=ON \
    -DCMAKE_INSTALL_PREFIX="${CURRENT_DIR}/libiconv/${TARGET}/install" \
    -DCMAKE_VERBOSE_MAKEFILE=ON \
    ${CFLAGS:+-DCMAKE_C_FLAGS="$CFLAGS"} \
    ${CPPFLAGS:+-DCMAKE_CXX_FLAGS="$CPPFLAGS"} \
    ${LDFLAGS:+-DCMAKE_EXE_LINKER_FLAGS="$LDFLAGS" -DCMAKE_SHARED_LINKER_FLAGS="$LDFLAGS"}

  cmake --build . --config Release --parallel 6
  cmake --install . --config Release
}

iconv_cmake_build

cp -v "${CURRENT_DIR}/libiconv/${TARGET}/install/lib/libiconv.a" "${DEPS_LIB_DIR}/"
cp -rv "${CURRENT_DIR}/libiconv/${TARGET}/install/include" "${DEPS_INCLUDE_DIR}/"
