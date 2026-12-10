#!/bin/bash
set +e # 宽容模式，即使有报错也继续（但打补丁我们单独判断）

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
echo "🔥 克隆 JDK 28 (jdk-28+1)..."
git clone -b jdk-28+1 --depth 1 https://github.com/openjdk/jdk.git openjdk
cd ${CURRENT_DIR}/openjdk

# ================= 3. 宽容应用原版补丁 =================
echo "🔧 开始应用原作者留下的 android.diff..."
PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"

if [ ! -f "$PATCH_FILE" ]; then
    echo "❌ 错误：找不到补丁文件 $PATCH_FILE"
    exit 1
fi

# 修复手机端可能产生的 \r 换行符
sed -i 's/\r//' "$PATCH_FILE"

# 🔥 核心改变：使用 patch 命令 + -F3 模糊匹配，替代死板的 git apply
# -F3 允许行号偏移匹配；--no-backup-if-mismatch 防止生成烦人的 .orig 文件
echo "应用补丁中..."
patch -p1 -F3 --forward --no-backup-if-mismatch < "$PATCH_FILE"

# 检查是否生成了 .rej 文件（说明有部分没打上，但不影响大局）
REJ_COUNT=$(find . -name "*.rej" | wc -l)
if [ "$REJ_COUNT" -gt 0 ]; then
    echo "⚠️ 警告：有 $REJ_COUNT 个文件产生了 .rej 拒绝片段。"
    find . -name "*.rej"
    echo "将继续执行编译，这些片段可能影响部分非核心功能。"
else
    echo "✅ 完美！补丁 100% 应用成功，无任何拒绝。"
fi

# ================= 4. 强制清理 NDK 30 的语法报错 (补丁外的兜底) =================
echo "🔧 清理 NDK 30 严格检查导致的异常..."
# 解决 noexcept 报错
find src/hotspot \( -name "forbiddenFunctions*.hpp" -o -name "cstdlib.hpp" \) -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g; s/,[[:space:]]*noexcept[[:space:]]*\)/, )/g' {} +

# 解决 ELF_ST_TYPE 宏冲突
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

# 解决 _Nonnull 报错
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

# ================= 5. Configure =================
echo "⚙️ 开始 Configure..."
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
      --x-libraries="${DEPS_LIB_DIR}" \
      --x-includes="${DEPS_INCLUDE_DIR}/X11" \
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

# ================= 6. 编译 =================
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
