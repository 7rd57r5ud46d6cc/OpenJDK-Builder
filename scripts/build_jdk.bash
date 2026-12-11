#!/bin/bash
set +e

cd $(dirname "$0")/..
CURRENT_DIR=$(pwd)

# ================= 1. 加载原作者环境 =================
source ${CURRENT_DIR}/scripts/utils.bash
export PATH="${NDK_TOOLCHAIN}/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

export CC="${thecc}"
export CXX="${thecxx}"
export LD="${NDK_TOOLCHAIN}/bin/ld.lld"
export AR="${NDK_TOOLCHAIN}/bin/llvm-ar"
export STRIP="${NDK_TOOLCHAIN}/bin/llvm-strip"
export NM="${NDK_TOOLCHAIN}/bin/llvm-nm"
export OBJCOPY="${NDK_TOOLCHAIN}/bin/llvm-objcopy"
export OBJDUMP="${NDK_TOOLCHAIN}/bin/llvm-objdump"
export RANLIB="${NDK_TOOLCHAIN}/bin/llvm-ranlib"

# ================= 2. 克隆纯净源码 =================
cd ${CURRENT_DIR}
rm -rf openjdk jdk
echo "🔥 克隆 JDK 28 (jdk-28+6)..."
git clone -b jdk-28+6 --depth 1 https://github.com/openjdk/jdk.git openjdk

if [ ! -d "${CURRENT_DIR}/openjdk" ]; then
    echo "❌ 致命错误：克隆源码失败，请检查网络或分支名。"
    exit 1
fi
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

# ================= 4. 强制合入 .rej 缺失的所有核心逻辑 =================
echo "🔧 正在手动合入 .rej 缺失逻辑..."
sed -i 's/if test "x$OPENJDK_TARGET_OS" = xmacosx; then/if test "x$OPENJDK_TARGET_OS" = xmacosx \&\& test "x$OPENJDK_TARGET_OS" != xandroid; then/' make/autoconf/flags-ldflags.m4
sed -i 's/elif test "x$OPENJDK_TARGET_OS" = xlinux; then/elif test "x$OPENJDK_TARGET_OS" = xlinux || test "x$OPENJDK_TARGET_OS" = xandroid; then/' make/autoconf/flags.m4
sed -i 's/elif test "x$OPENJDK_TARGET_OS" = xlinux; then/elif test "x$OPENJDK_TARGET_OS" = xlinux || test "x$OPENJDK_TARGET_OS" = xandroid; then/' make/autoconf/jdk-options.m4
sed -i 's/test "x$OPENJDK_TARGET_OS" = xlinux/test "x$OPENJDK_TARGET_OS" = xlinux \&\& test "x$OPENJDK_TARGET_OS" != xandroid/' make/autoconf/jvm-features.m4
sed -i 's/NEEDS_LIB_ALSA=true/NEEDS_LIB_ALSA=false/g' make/autoconf/libraries.m4
sed -i 's/NEEDS_LIB_CUPS=true/NEEDS_LIB_CUPS=false/g' make/autoconf/libraries.m4
sed -i 's/NEEDS_LIB_FONTCONFIG=true/NEEDS_LIB_FONTCONFIG=false/g' make/autoconf/libraries.m4

# ================= 5. 兜底修复 NDK 严格语法 =================
echo "🔧 兜底修复 NDK 严格语法..."
find src/hotspot \( -name "forbiddenFunctions*.hpp" -o -name "cstdlib.hpp" \) -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g; s/,[[:space:]]*noexcept[[:space:]]*\)/, )/g' {} +

python3 - << 'PYEOF'
from pathlib import Path
p = Path("src/hotspot/share/utilities/elfFile.hpp")
if p.exists():
    text = p.read_text(encoding="utf-8")
    old = "#define ELF_ST_TYPE ELF64_ST_TYPE"
    new = """#if defined(__ANDROID__)
#define ELF_ST_TYPE(x) ((x) & 0xf)
#elif !defined(ELF_ST_TYPE)
#define ELF_ST_TYPE ELF64_ST_TYPE
#endif"""
    if old in text:
        p.write_text(text.replace(old, new, 1), encoding="utf-8")
PYEOF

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

# ================= 6. Configure (绝对路径锁定 Freetype) =================
echo "⚙️ 开始 Configure..."

# 🔥 终极修复：直接指向 install_deps.bash 编译产物所在的老巢
FREETYPE_DIR="${CURRENT_DIR}/freetype/build"
if [ ! -d "$FREETYPE_DIR" ]; then
    echo "❌ 错误：在 $FREETYPE_DIR 找不到 Freetype 编译产物！"
    echo "请确保 install_deps.bash 成功执行。"
    exit 1
fi

echo "✅ 找到 Freetype 路径: $FREETYPE_DIR"
echo "   - Include: $FREETYPE_DIR/include/freetype2"
echo "   - Lib: $FREETYPE_DIR/lib"

bash ./configure \
      CC="${thecc}" \
      CXX="${thecxx}" \
      AR="${AR}" \
      STRIP="${STRIP}" \
      NM="${NM}" \
      OBJCOPY="${OBJCOPY}" \
      OBJDUMP="${OBJDUMP}" \
      RANLIB="${RANLIB}" \
      BUILD_CC="clang" \
      BUILD_CXX="clang++" \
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

# ================= 7. 编译 =================
cd ./build/${TARGET}
if [ -f "spec.gmk" ]; then
  sed -i 's/-flimit-debug-info//g; s/-mllvm [^ ]*//g; s/-mstack-alignment=16//g; s/-inlinehint-threshold=100000//g' spec.gmk
fi

echo "🚀 开启编译..."
env -u CFLAGS -u CXXFLAGS -u LDFLAGS -u CPPFLAGS \
make JOBS=6 images \
CC="${thecc}" \
CXX="${thecxx}" \
AR="${AR}" \
STRIP="${STRIP}" \
NM="${NM}" \
OBJCOPY="${OBJCOPY}" \
OBJDUMP="${OBJDUMP}" \
RANLIB="${RANLIB}" \
BUILD_CC="clang" \
BUILD_CXX="clang++" || error_code=$?

if [ -n "$error_code" ] && [ "$error_code" -ne 0 ]; then
  echo "Build failure, exited with code ${error_code}."
  exit ${error_code}
fi

cd ${CURRENT_DIR}
cd_to_script_dir
bash ./remove_debuginfo.bash || true
bash ./pack_java.bash || true
