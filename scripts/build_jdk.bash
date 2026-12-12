#!/usr/bin/env bash
set +e

cd "$(dirname "$0")/.." || exit 1
CURRENT_DIR="$(pwd)"

# ================= 1. 加载环境 =================
unset CFLAGS CXXFLAGS LDFLAGS CPPFLAGS
source "${CURRENT_DIR}/scripts/utils.bash"

export PATH="${NDK_TOOLCHAIN}/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"
export BUILD_CC="/usr/bin/clang"
export BUILD_CXX="/usr/bin/clang++"

: "${CC:=${NDK_TOOLCHAIN}/bin/aarch64-linux-android${ANDROID_API}-clang}"
: "${CXX:=${NDK_TOOLCHAIN}/bin/aarch64-linux-android${ANDROID_API}-clang++}"
: "${OBJCOPY:=${NDK_TOOLCHAIN}/bin/llvm-objcopy}"
: "${NM:=${NDK_TOOLCHAIN}/bin/llvm-nm}"
: "${OBJDUMP:=${NDK_TOOLCHAIN}/bin/llvm-objdump}"
: "${RANLIB:=${NDK_TOOLCHAIN}/bin/llvm-ranlib}"
: "${STRIP:=${NDK_TOOLCHAIN}/bin/llvm-strip}"
: "${AR:=${NDK_TOOLCHAIN}/bin/llvm-ar}"

# ================= 2. 克隆源码 =================
cd "${CURRENT_DIR}" || exit 1
rm -rf openjdk jdk
echo "🔥 克隆 JDK 28 (jdk-28+6)..."
git clone -b jdk-28+6 --depth 1 https://github.com/openjdk/jdk.git openjdk
cd "${CURRENT_DIR}/openjdk" || exit 1

# ================= 3. 打补丁 =================
echo "🔧 应用原版补丁..."
PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
if [ -f "$PATCH_FILE" ]; then
    sed -i 's/\r$//' "$PATCH_FILE"
    patch -p1 -F3 --forward --no-backup-if-mismatch < "$PATCH_FILE" || true
fi

# ================= 4. 精准修复 .m4 与 NDK 兼容 =================
echo "🔧 修复 .m4 配置与 NDK 头文件冲突..."
python3 - << 'PYEOF'
from pathlib import Path

def replace_once(path_str, old, new):
    p = Path(path_str)
    if not p.exists():
        return
    content = p.read_text(encoding="utf-8")
    if old in content and new not in content:
        p.write_text(content.replace(old, new, 1), encoding="utf-8")

replace_once(
    "make/autoconf/flags-ldflags.m4",
    'if test "x$OPENJDK_TARGET_OS" != xmacosx; then',
    'if test "x$OPENJDK_TARGET_OS" != xmacosx && test "x$OPENJDK_TARGET_OS" != xandroid; then'
)
replace_once(
    "make/autoconf/flags-ldflags.m4",
    'if test "x$OPENJDK_TARGET_OS" = xmacosx; then',
    'if test "x$OPENJDK_TARGET_OS" = xmacosx && test "x$OPENJDK_TARGET_OS" != xandroid; then'
)
replace_once(
    "make/autoconf/flags.m4",
    'elif test "x$OPENJDK_TARGET_OS" = xlinux; then',
    'elif test "x$OPENJDK_TARGET_OS" = xlinux || test "x$OPENJDK_TARGET_OS" = xandroid; then'
)
replace_once(
    "make/autoconf/jdk-options.m4",
    'elif test "x$OPENJDK_TARGET_OS" = xlinux; then',
    'elif test "x$OPENJDK_TARGET_OS" = xlinux || test "x$OPENJDK_TARGET_OS" = xandroid; then'
)
replace_once(
    "make/autoconf/jvm-features.m4",
    'elif test "x$OPENJDK_TARGET_OS" = xlinux; then',
    'elif test "x$OPENJDK_TARGET_OS" = xlinux && test "x$OPENJDK_TARGET_OS_ENV" != xandroid; then'
)

p_lib = Path("make/autoconf/libraries.m4")
if p_lib.exists():
    lib_text = p_lib.read_text(encoding="utf-8")
    for k in ("NEEDS_LIB_ALSA=true", "NEEDS_LIB_CUPS=true", "NEEDS_LIB_FONTCONFIG=true"):
        lib_text = lib_text.replace(k, k.replace("=true", "=false"))
    p_lib.write_text(lib_text, encoding="utf-8")

# 🔥 核心修复：彻底斩断 ELF_ST_TYPE 的双向宏展开循环
p_elf = Path("src/hotspot/share/utilities/elfFile.hpp")
if p_elf.exists():
    elf_text = p_elf.read_text(encoding="utf-8")
    old_macro = "#define ELF_ST_TYPE ELF64_ST_TYPE"
    new_macro = """#ifdef __ANDROID__
#undef ELF_ST_TYPE
#undef ELF64_ST_TYPE
#define ELF_ST_TYPE(x) ((x) & 0xf)
#define ELF64_ST_TYPE(x) ((x) & 0xf)
#else
#define ELF_ST_TYPE ELF64_ST_TYPE
#endif"""
    if old_macro in elf_text and "#undef ELF64_ST_TYPE" not in elf_text:
        p_elf.write_text(elf_text.replace(old_macro, new_macro, 1), encoding="utf-8")
PYEOF

# ================= 5. 物理清剿 glibc =================
echo "🔧 清剿所有 glibc 残留..."
sed -i '/#error "glibc too old (< 2.3.2)"/d' src/hotspot/os/linux/os_linux.cpp

python3 - << 'PYEOF'
from pathlib import Path

p = Path("src/hotspot/os/linux/os_linux.cpp")
if p.exists():
    text = p.read_text(encoding="utf-8")
    replacements = [
        (
            "size_t n = confstr(_CS_GNU_LIBC_VERSION, nullptr, 0);",
            "#ifndef __ANDROID__\n    size_t n = confstr(_CS_GNU_LIBC_VERSION, nullptr, 0);\n#else\n    size_t n = 0;\n#endif"
        ),
        (
            "confstr(_CS_GNU_LIBC_VERSION, str, n);",
            "#ifndef __ANDROID__\n    confstr(_CS_GNU_LIBC_VERSION, str, n);\n#endif"
        ),
        (
            "n = confstr(_CS_GNU_LIBPTHREAD_VERSION, nullptr, 0);",
            "#ifndef __ANDROID__\n    n = confstr(_CS_GNU_LIBPTHREAD_VERSION, nullptr, 0);\n#else\n    n = 0;\n#endif"
        ),
        (
            "confstr(_CS_GNU_LIBPTHREAD_VERSION, str, n);",
            "#ifndef __ANDROID__\n    confstr(_CS_GNU_LIBPTHREAD_VERSION, str, n);\n#endif"
        ),
        (
            "int res_dli = ::dlinfo(lib, RTLD_DI_LINKMAP, &lmap);",
            "#ifndef __ANDROID__\n    int res_dli = ::dlinfo(lib, RTLD_DI_LINKMAP, &lmap);\n#else\n    int res_dli = -1;\n#endif"
        ),
    ]
    for old, new in replacements:
        if old in text and new not in text:
            text = text.replace(old, new)
    p.write_text(text, encoding="utf-8")

p2 = Path("src/hotspot/os/posix/os_posix.cpp")
if p2.exists():
    text2 = p2.read_text(encoding="utf-8")
    old2 = "return ::getloadavg(loadavg, nelem);"
    new2 = "#ifndef __ANDROID__\n    return ::getloadavg(loadavg, nelem);\n#else\n    return -1;\n#endif"
    if old2 in text2 and new2 not in text2:
        p2.write_text(text2.replace(old2, new2), encoding="utf-8")
PYEOF

find src/hotspot \( -name "forbiddenFunctions*.hpp" -o -name "cstdlib.hpp" \) \
  -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g; s/,[[:space:]]*noexcept[[:space:]]*\)/, )/g' {} +

cat << 'EOC' > /tmp/android_fix.hpp
#ifdef __ANDROID__
#define _Nonnull
#define _Nullable
#define __nonnull(x)
#define __nullable
#define _Nullable_result
#endif
EOC

grep -qxF '#include "/tmp/android_fix.hpp"' src/hotspot/os/linux/os_linux.cpp || \
  sed -i '1i #include "/tmp/android_fix.hpp"' src/hotspot/os/linux/os_linux.cpp
grep -qxF '#include "/tmp/android_fix.hpp"' src/hotspot/os/posix/os_posix.cpp || \
  sed -i '1i #include "/tmp/android_fix.hpp"' src/hotspot/os/posix/os_posix.cpp

# ================= 6. Configure =================
echo "⚙️ 开始 Configure..."
FREETYPE_DIR="${CURRENT_DIR}/freetype/build"
error_code=0

# 🔥 核心修复：去掉了 CC, CXX, RANLIB，保留关键交叉编译变量与 BUILD 工具
bash ./configure \
  BUILD_CC="${BUILD_CC}" \
  BUILD_CXX="${BUILD_CXX}" \
  AR="${AR}" \
  STRIP="${STRIP}" \
  NM="${NM}" \
  OBJCOPY="${OBJCOPY}" \
  OBJDUMP="${OBJDUMP}" \
  --build="x86_64-pc-linux-gnu" \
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

if [ "$error_code" -ne 0 ]; then
  [ -f config.log ] && cat config.log
  exit "$error_code"
fi

# ================= 7. Make =================
cd "./build/${TARGET}" || exit 1
if [ -f "spec.gmk" ]; then
  sed -i 's/-flimit-debug-info//g; s/-mllvm [^ ]*//g; s/-mstack-alignment=16//g; s/-inlinehint-threshold=100000//g' spec.gmk
fi

echo "🚀 开启编译..."
make_code=0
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
  RANLIB="${RANLIB}" || make_code=$?

if [ "$make_code" -ne 0 ]; then
  echo "Build failure, exited with code ${make_code}."
  exit "$make_code"
fi

cd "${CURRENT_DIR}" || exit 1
cd_to_script_dir
bash ./remove_debuginfo.bash || true
bash ./pack_java.bash || true
