#!/bin/bash
set +e

cd $(dirname "$0")/..
CURRENT_DIR=$(pwd)

echo "📦 安装系统依赖..."
sudo apt-get update -qq
sudo apt-get install -y -qq libfontconfig1-dev libfreetype-dev libx11-dev libxext-dev libxrender-dev libxrandr-dev libxtst-dev libxt-dev unzip zip clang

# ================= 1. 加载原作者的环境配置 =================
source ${CURRENT_DIR}/scripts/utils.bash
export PATH="${NDK_TOOLCHAIN}/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

# 强制交叉编译工具（这是安全的，不破坏源码）
export CC="${thecc}"
export CXX="${thecxx}"
export LD="${NDK_TOOLCHAIN}/bin/ld.lld"
export AR="${NDK_TOOLCHAIN}/bin/llvm-ar"
export STRIP="${NDK_TOOLCHAIN}/bin/llvm-strip"
export NM="${NDK_TOOLCHAIN}/bin/llvm-nm"
export OBJCOPY="${NDK_TOOLCHAIN}/bin/llvm-objcopy"
export OBJDUMP="${NDK_TOOLCHAIN}/bin/llvm-objdump"
export RANLIB="${NDK_TOOLCHAIN}/bin/llvm-ranlib"

# ================= 2. 克隆源码 (强制拉取原作者测试过的分支，比如 jdk-28+1) =================
cd ${CURRENT_DIR} || exit 1
rm -rf openjdk jdk
echo "🔥 克隆 JDK 28..."
git clone -b jdk-28+1 --depth 1 https://github.com/openjdk/jdk.git openjdk
cd ${CURRENT_DIR}/openjdk || exit 1

# ================= 3. 干干净净地打补丁 =================
echo "🔧 应用主补丁 (android.diff)..."
PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
if [ -f "${PATCH_FILE}" ]; then
    # 强行修复因手机复制导致的换行符问题
    sed -i 's/\r//' "${PATCH_FILE}"
    
    # 如果主补丁打不上，立刻报错退出，绝不带着错误的源码去编译
    if ! git apply --recount --whitespace=fix "${PATCH_FILE}"; then
        echo "❌ 致命错误：主补丁打不上，请检查源码版本是否匹配。"
        exit 1
    fi
    echo "✅ 主补丁应用成功。"
fi

# 应用附加的环境修复补丁
echo "🔧 应用环境修复补丁 (fix-configure.diff)..."
FIX_FILE="${CURRENT_DIR}/patches/28/fix-configure.diff"
if [ -f "${FIX_FILE}" ]; then
    sed -i 's/\r//' "${FIX_FILE}"
    if ! git apply --recount --whitespace=fix "${FIX_FILE}"; then
        echo "⚠️ 警告：环境修复补丁部分冲突，尝试强制打补丁。"
        git apply --reject --whitespace=nowarn "${FIX_FILE}" || true
    fi
fi

# 安全地清理 noexcept (原作者可能没处理 NDK 27 的严格检查)
find src/hotspot \( -name "forbiddenFunctions*.hpp" -o -name "cstdlib.hpp" \) -exec sed -i -E 's/NOT_AIX\(noexcept\)//g; s/,[[:space:]]*noexcept[[:space:]]*,/, ,/g; s/,[[:space:]]*noexcept[[:space:]]*\)/, )/g' {} +

# ================= 4. Configure (严格使用原版参数) =================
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

# ================= 5. 编译 =================
cd ./build/${TARGET} || exit 1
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
