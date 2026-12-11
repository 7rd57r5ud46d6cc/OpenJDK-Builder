#!/bin/bash
set +e

cd $(dirname "$0")/..
CURRENT_DIR=$(pwd)

# ================= 1. 彻底清洗环境 & 加载原作者配置 =================
unset CFLAGS CXXFLAGS LDFLAGS CPPFLAGS
source ${CURRENT_DIR}/scripts/utils.bash
export PATH="${NDK_TOOLCHAIN}/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

# 🔥 核心修复 1：强制指定宿主机绝对路径的 clang，防止被 PATH 里的 NDK clang 覆盖！
export BUILD_CC="/usr/bin/clang"
export BUILD_CXX="/usr/bin/clang++"

# 变量兜底
: "${CC:=${NDK_TOOLCHAIN}/bin/aarch64-linux-android${ANDROID_API}-clang}"
: "${CXX:=${NDK_TOOLCHAIN}/bin/aarch64-linux-android${ANDROID_API}-clang++}"
: "${OBJCOPY:=${NDK_TOOLCHAIN}/bin/llvm-objcopy}"
: "${NM:=${NDK_TOOLCHAIN}/bin/llvm-nm}"
: "${OBJDUMP:=${NDK_TOOLCHAIN}/bin/llvm-objdump}"
: "${RANLIB:=${NDK_TOOLCHAIN}/bin/llvm-ranlib}"
: "${STRIP:=${NDK_TOOLCHAIN}/bin/llvm-strip}"
: "${AR:=${NDK_TOOLCHAIN}/bin/llvm-ar}"

# ================= 2. 克隆纯净源码 =================
cd ${CURRENT_DIR}
rm -rf openjdk jdk
echo "🔥 克隆 JDK 28 (jdk-28+6)..."
git clone -b jdk-28+6 --depth 1 https://github.com/openjdk/jdk.git openjdk
cd ${CURRENT_DIR}/openjdk

# ================= 3. 应用原版补丁 =================
echo "🔧 应用原版补丁..."
PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
if [ -f "$PATCH_FILE" ]; then
    sed -i 's/\r//' "$PATCH_FILE"
    patch -p1 -F3 --forward --no-backup-if-mismatch < "$PATCH_FILE" || true
else
    echo "❌ 严重错误：找不到补丁文件"
    exit 1
fi

# ================= 4. 终极物理轰炸 glibc 与 dlinfo =================
echo "🔧 执行终极物理轰炸：清剿所有 glibc 残留..."

# 4.1 直接物理删除 #error 报错行
sed -i '/#error "glibc too old (< 2.3.2)"/d' src/hotspot/os/linux/os_linux.cpp

# 4.2 将 confstr 相关的替换用 #ifdef 包裹，或者直接删掉
python3 - << 'PYEOF'
from pathlib import Path

p = Path("src/hotspot/os/linux/os_linux.cpp")
if p.exists():
    text = p.read_text(encoding="utf-8")
    # 极端替换：直接把所有 confstr 相关的行全注释掉
    text = text.replace('size_t n = confstr(_CS_GNU_LIBC_VERSION, nullptr, 0);', '#ifndef __ANDROID__\n    size_t n = confstr(_CS_GNU_LIBC_VERSION, nullptr, 0);\n#else\n    size_t n = 0;\n#endif')
    text = text.replace('confstr(_CS_GNU_LIBC_VERSION, str, n);', '#ifndef __ANDROID__\n    confstr(_CS_GNU_LIBC_VERSION, str, n);\n#endif')
    text = text.replace('n = confstr(_CS_GNU_LIBPTHREAD_VERSION, nullptr, 0);', '#ifndef __ANDROID__\n    n = confstr(_CS_GNU_LIBPTHREAD_VERSION, nullptr, 0);\n#else\n    n = 0;\n#endif')
    text = text.replace('confstr(_CS_GNU_LIBPTHREAD_VERSION, str, n);', '#ifndef __ANDROID__\n    confstr(_CS_GNU_LIBPTHREAD_VERSION, str, n);\n#endif')
    # dlinfo 也彻底防住
    text = text.replace('int res_dli = ::dlinfo(lib, RTLD_DI_LINKMAP, &lmap);', '#ifndef __ANDROID__\n    int res_dli = ::dlinfo(lib, RTLD_DI_LINKMAP, &lmap);\n#else\n    int res_dli = -1;\n#endif')
    p.write_text(text, encoding="utf-8")

p2 = Path("src/hotspot/os/posix/os_posix.cpp")
if p2.exists():
    text2 = p2.read_text(encoding="utf-8")
    text2 = text2.replace('return ::getloadavg(loadavg, nelem);', '#ifndef __ANDROID__\n    return ::getloadavg(loadavg, nelem);\n#else\n    return -1;\n#endif')
    p2.write_text(text2, encoding="utf-8")
PYEOF

# ================= 5. 兜底修复 NDK 严格语法 =================
echo "🔧 兜底修复 NDK 严格语法..."
find src/hotspot \( -name "forbiddenFunctions*.hpp" -o -name "cstdlib.hpp" \) -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g; s/,[[:space:]]*noexcept[[:space:]]*\)/, )/g' {} +

cat << 'EOC' > /tmp/android_fix.hpp
#ifdef __ANDROID__
#define _Nonnull
#define _Nullable
#define __nonnull(x)
#define __nullable
#define _Nullable_result
#endif
EOC
sed -i '1i #include "/tmp/android_fix.hpp"' src/hotspot/os/linux/os_linux.cpp
sed -i '1i #include "/tmp/android_fix.hpp"' src/hotspot/os/posix/os_posix.cpp

# ================= 6. Configure =================
echo "⚙️ 开始 Configure..."
FREETYPE_DIR="${CURRENT_DIR}/freetype/build"

bash ./configure \
      BUILD_CC="${BUILD_CC}" \
      BUILD_CXX="${BUILD_CXX}" \
      CC="${CC}" \
      CXX="${CXX}" \
      AR="${AR}" \
      STRIP="${STRIP}" \
      NM="${NM}" \
      OBJCOPY="${OBJCOPY}" \
      OBJDUMP="${OBJDUMP}" \
      RANLIB="${RANLIB}" \
      --openjdk-target="${TARGET}" \
      --with-version-pre="ea" \
      --with-vendor-name="OpenJDK" \
      --with-vendor-bug-url="https://github.com/aaaapai/OpenJDK-Builder/issues/" \
      --with-vendor-vm-bug-url="https://github.com/aaaapai/OpenJDK-Builder/issues/" \
      --with-vendor-version-string="OpenJDK-built-with-aaaapai-OpenJDK-Builder" \
      --with-vendor-url="https://github.com/openjdk/" \
      --with-conf-name="${TARGET}" \
      --with-boot-jdk-jvmargs="-Xms3G -Xmx3G -XX:+UseThreadPriorities -XX:MetaspaceSize=256M -XX:+UseG1GC" \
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
      --with-devkit="${NDK_TOOLCHAIN}" \
      --with-sysroot="${NDK_TOOLCHAIN}/sysroot" \
      --with-extra-cflags="-DLE_STANDALONE" \
      --with-extra-cxxflags="-DLE_STANDALONE" \
      --with-freetype-include="${FREETYPE_DIR}/include/freetype2" \
      --with-freetype-lib="${FREETYPE_DIR}/lib" \
      --x-libraries="${DEPS_LIB_DIR}" \
      --x-includes="${DEPS_INCLUDE_DIR}" \
      --with-toolchain-type=clang \
      --disable-full-docs \
      --enable-javac-server \
      --with-memory-size=3072 \
      --with-jobs=6 || error_code=$?

if [ -n "$error_code" ] && [ "$error_code" -ne 0 ]; then
  cat config.log
  exit $error_code
fi
error_code=0

# ================= 7. Make 编译 =================
cd ./build/${TARGET}
if [ -f "spec.gmk" ]; then
  sed -i 's/-flimit-debug-info//g; s/-mllvm [^ ]*//g; s/-mstack-alignment=16//g; s/-inlinehint-threshold=100000//g' spec.gmk
fi

echo "🚀 开启编译..."
env -u CFLAGS -u CXXFLAGS -u LDFLAGS -u CPPFLAGS \
make JOBS=6 images \
BUILD_CC="${BUILD_CC}" \
BUILD_CXX="${BUILD_CXX}" \
CC="${CC}" \
CXX="${CXX}" \
AR="${AR}" \
STRIP="${STRIP}" \
NM="${NM}" \
OBJCOPY="${OBJCOPY}" \
OBJDUMP="${OBJDUMP}" \
RANLIB="${RANLIB}" || error_code=$?

if [ -n "$error_code" ] && [ "$error_code" -ne 0 ]; then
  echo "Build failure, exited with code ${error_code}."
  exit ${error_code}
fi

cd ${CURRENT_DIR}
cd_to_script_dir
bash ./remove_debuginfo.bash || true
bash ./pack_java.bash || true
