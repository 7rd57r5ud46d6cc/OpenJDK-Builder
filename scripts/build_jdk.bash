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

# ================= 2. 克隆源码 =================
cd "${CURRENT_DIR}" || exit 1
rm -rf openjdk jdk
echo "🔥 克隆 JDK 28 (jdk-28+6)..."
git clone -b jdk-28+6 --depth 1 https://github.com/openjdk/jdk.git openjdk
cd "${CURRENT_DIR}/openjdk" || exit 1

# ================= 3. 打补丁并清理 .rej =================
echo "🔧 应用原版补丁..."
PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
if [ -f "$PATCH_FILE" ]; then
    sed -i 's/\r$//' "$PATCH_FILE"
    patch -p1 -F3 --forward --no-backup-if-mismatch < "$PATCH_FILE" || true
fi

echo "🧹 清理补丁产生的 .rej 残留..."
find . -name "*.rej" -delete

# ================= 4. Python 终极源头手术 =================
echo "🔧 执行 Python 外科手术 (解决宏重定义与兼容性)..."
python3 - << 'PYEOF'
from pathlib import Path

def safe_replace(path, old, new):
    p = Path(path)
    if not p.exists(): return
    content = p.read_text(encoding="utf-8")
    if old in content and new not in content:
        p.write_text(content.replace(old, new, 1), encoding="utf-8")

# 🔥 核心修复 1：将 compilerWarnings.hpp 里的原宏定义直接干掉，而不是叠加
p_compiler = Path("src/hotspot/share/utilities/compilerWarnings.hpp")
if p_compiler.exists():
    text = p_compiler.read_text(encoding="utf-8")
    # 用正则匹配或者直接删除原来定义的 FORBID_ 宏，替换为空
    import re
    # 删掉原来的定义，防止 -Wmacro-redefined 警告
    text = re.sub(r'#define FORBID_C_FUNCTION\(.*?\)\s+.*?\n', '#define FORBID_C_FUNCTION(Signature, Noexcept, Alternative)\n', text)
    text = re.sub(r'#define FORBID_IMPORTED_C_FUNCTION\(.*?\)\s+.*?\n', '#define FORBID_IMPORTED_C_FUNCTION(Signature, Noexcept, Alternative)\n', text)
    text = re.sub(r'#define FORBID_IMPORTED_NORETURN_C_FUNCTION\(.*?\)\s+.*?\n', '#define FORBID_IMPORTED_NORETURN_C_FUNCTION(Signature, Noexcept, Alternative)\n', text)
    p_compiler.write_text(text, encoding="utf-8")

# 注释掉 globalDefinitions.hpp 里的引用
p_gd = Path("src/hotspot/share/utilities/globalDefinitions.hpp")
if p_gd.exists():
    gd_text = p_gd.read_text(encoding="utf-8")
    if '#include "utilities/forbiddenFunctions.hpp"' in gd_text:
        p_gd.write_text(gd_text.replace('#include "utilities/forbiddenFunctions.hpp"', '// #include "utilities/forbiddenFunctions.hpp"'), encoding="utf-8")

# 🔥 核心修复 2：给 immediate_aarch64.cpp 加头文件，防止类型未声明
p_immediate = Path("src/hotspot/cpu/aarch64/immediate_aarch64.cpp")
if p_immediate.exists():
    imm_text = p_immediate.read_text(encoding="utf-8")
    if "#include <cstdint>" not in imm_text:
        p_immediate.write_text('#include <cstdint>\n#include <cstdlib>\n' + imm_text, encoding="utf-8")

# 修复 ELF 宏自引用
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
#endif
"""
    if old_macro in elf_text and "#undef ELF64_ST_TYPE" not in elf_text:
        p_elf.write_text(elf_text.replace(old_macro, new_macro, 1), encoding="utf-8")

# 注入 _Nonnull 欺骗头文件
fix_hpp = Path("/tmp/android_fix.hpp")
fix_hpp.write_text("""#ifdef __ANDROID__
#define _Nonnull
#define _Nullable
#define __nonnull(x)
#define __nullable
#define _Nullable_result
#endif
""", encoding="utf-8")

for f in ["src/hotspot/os/linux/os_linux.cpp", "src/hotspot/os/posix/os_posix.cpp"]:
    p = Path(f)
    if p.exists():
        content = p.read_text(encoding="utf-8")
        if '#include "/tmp/android_fix.hpp"' not in content:
            p.write_text('#include "/tmp/android_fix.hpp"\n' + content, encoding="utf-8")

# 修复 m4 与依赖
safe_replace(
    "make/autoconf/libraries.m4",
    'if test "x$OPENJDK_TARGET_OS" != "xwindows"; then\n    LIBPTHREAD="-lpthread"',
    'if test "x$OPENJDK_TARGET_OS" != "xwindows" && test "x$OPENJDK_TARGET_OS" != "xandroid"; then\n    LIBPTHREAD="-lpthread"'
)

p_lib = Path("make/autoconf/libraries.m4")
if p_lib.exists():
    lib_text = p_lib.read_text(encoding="utf-8")
    for k in ("NEEDS_LIB_ALSA=true", "NEEDS_LIB_CUPS=true", "NEEDS_LIB_FONTCONFIG=true"):
        lib_text = lib_text.replace(k, k.replace("=true", "=false"))
    p_lib.write_text(lib_text, encoding="utf-8")

safe_replace("make/autoconf/flags.m4", 'elif test "x$OPENJDK_TARGET_OS" = xlinux; then', 'elif test "x$OPENJDK_TARGET_OS" = xlinux || test "x$OPENJDK_TARGET_OS" = xandroid; then')
safe_replace("make/autoconf/jdk-options.m4", 'elif test "x$OPENJDK_TARGET_OS" = xlinux; then', 'elif test "x$OPENJDK_TARGET_OS" = xlinux || test "x$OPENJDK_TARGET_OS" = xandroid; then')
safe_replace("make/autoconf/jvm-features.m4", 'elif test "x$OPENJDK_TARGET_OS" = xlinux; then', 'elif test "x$OPENJDK_TARGET_OS" = xlinux && test "x$OPENJDK_TARGET_OS_ENV" != xandroid; then')

# 物理清剿 glibc
p = Path("src/hotspot/os/linux/os_linux.cpp")
if p.exists():
    text = p.read_text(encoding="utf-8")
    text = text.replace('#error "glibc too old (< 2.3.2)"', '')
    text = text.replace("size_t n = confstr(_CS_GNU_LIBC_VERSION, nullptr, 0);", "#ifndef __ANDROID__\n    size_t n = confstr(_CS_GNU_LIBC_VERSION, nullptr, 0);\n#else\n    size_t n = 0;\n#endif")
    text = text.replace("confstr(_CS_GNU_LIBC_VERSION, str, n);", "#ifndef __ANDROID__\n    confstr(_CS_GNU_LIBC_VERSION, str, n);\n#endif")
    text = text.replace("n = confstr(_CS_GNU_LIBPTHREAD_VERSION, nullptr, 0);", "#ifndef __ANDROID__\n    n = confstr(_CS_GNU_LIBPTHREAD_VERSION, nullptr, 0);\n#else\n    n = 0;\n#endif")
    text = text.replace("confstr(_CS_GNU_LIBPTHREAD_VERSION, str, n);", "#ifndef __ANDROID__\n    confstr(_CS_GNU_LIBPTHREAD_VERSION, str, n);\n#endif")
    text = text.replace("int res_dli = ::dlinfo(lib, RTLD_DI_LINKMAP, &lmap);", "#ifndef __ANDROID__\n    int res_dli = ::dlinfo(lib, RTLD_DI_LINKMAP, &lmap);\n#else\n    int res_dli = -1;\n#endif")
    p.write_text(text, encoding="utf-8")

p2 = Path("src/hotspot/os/posix/os_posix.cpp")
if p2.exists():
    text2 = p2.read_text(encoding="utf-8")
    text2 = text2.replace("return ::getloadavg(loadavg, nelem);", "#ifndef __ANDROID__\n    return ::getloadavg(loadavg, nelem);\n#else\n    return -1;\n#endif")
    p2.write_text(text2, encoding="utf-8")
PYEOF

# ================= 5. Configure =================
echo "⚙️ 开始 Configure..."
FREETYPE_DIR="${CURRENT_DIR}/freetype/build"
error_code=0

bash ./configure \
  BUILD_CC="${BUILD_CC}" \
  BUILD_CXX="${BUILD_CXX}" \
  AR="${NDK_TOOLCHAIN}/bin/llvm-ar" \
  STRIP="${NDK_TOOLCHAIN}/bin/llvm-strip" \
  NM="${NDK_TOOLCHAIN}/bin/llvm-nm" \
  OBJCOPY="${NDK_TOOLCHAIN}/bin/llvm-objcopy" \
  OBJDUMP="${NDK_TOOLCHAIN}/bin/llvm-objdump" \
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
  --with-native-debug-symbols=none \
  --with-devkit="${NDK_TOOLCHAIN}" \
  --with-sysroot="${NDK_TOOLCHAIN}/sysroot" \
  --with-extra-cflags="-DLE_STANDALONE" \
  --with-extra-cxxflags="-DLE_STANDALONE" \
  --with-extra-ldflags="-Wl,--undefined-version" \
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

# ================= 6. Make =================
cd "./build/${TARGET}" || exit 1
if [ -f "spec.gmk" ]; then
  echo "🧹 清洗 spec.gmk 残留..."
  sed -i 's/-lpthread//g; s/-lrt//g' spec.gmk
  sed -i 's/-flimit-debug-info//g; s/-mllvm [^ ]*//g; s/-mstack-alignment=16//g; s/-inlinehint-threshold=100000//g' spec.gmk
fi

echo "🚀 开启编译..."
make_code=0
# 强行指定 64 位宏给宿主机 buildjdk
env -u CFLAGS -u CXXFLAGS -u LDFLAGS -u CPPFLAGS \
  make JOBS=6 images \
  BUILD_CC="${BUILD_CC} -m64 -D_LP64 -DAMD64" \
  BUILD_CXX="${BUILD_CXX} -m64 -D_LP64 -DAMD64" || make_code=$?

if [ "$make_code" -ne 0 ]; then
  echo "Build failure, exited with code ${make_code}."
  exit "$make_code"
fi

cd "${CURRENT_DIR}" || exit 1
cd_to_script_dir || true
bash ./scripts/remove_debuginfo.bash || true
bash ./scripts/pack_java.bash || true
