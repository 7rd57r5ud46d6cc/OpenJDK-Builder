#!/bin/bash
set -e

echo "=== 检查当前目录与源码位置 ==="
pwd

# 严格寻找包含 OpenJDK 特征文件（make/autoconf）的目录，彻底避开 freetype
SRC_DIR=""
for dir in . openjdk jdk jdk28u openjdk-28; do
    if [ -d "$dir/make/autoconf" ] || [ -f "$dir/make/autoconf/configure.ac" ]; then
        SRC_DIR="$dir"
        break
    fi
done

if [ -z "$SRC_DIR" ]; then
    # 通过查找 make/autoconf 目录来精准定位 OpenJDK 根目录
    SRC_DIR=$(find . -maxdepth 2 -name "autoconf" -type d -path "*/make/autoconf" | sed 's|/make/autoconf||' | head -n 1)
fi

# 如果找不到或者误判成了 freetype，则回退检查根目录
if [ -z "$SRC_DIR" ] || [[ "$SRC_DIR" == *freetype* ]]; then
    if [ -f "./configure" ] && [ -d "./make/autoconf" ]; then
        SRC_DIR="."
    else
        echo "错误：未能正确找到 OpenJDK 源码目录！"
        exit 1
    fi
fi

echo "成功定位真正的 OpenJDK 源码目录: $SRC_DIR"
cd "$SRC_DIR"

# 自动适配补丁文件的相对路径
if [ -f "../patches/28/android.diff" ]; then
    PATCH_PATH="../patches/28/android.diff"
elif [ -f "../../patches/28/android.diff" ]; then
    PATCH_PATH="../../patches/28/android.diff"
elif [ -f "patches/28/android.diff" ]; then
    PATCH_PATH="patches/28/android.diff"
else
    PATCH_PATH=""
fi

echo "=== 开始应用 Android 移动端 OpenJDK 补丁 ==="
if [ -n "$PATCH_PATH" ] && [ -s "$PATCH_PATH" ]; then
    sed -i -e 's/\r$//' "$PATCH_PATH"
    git apply --recount --whitespace=fix "$PATCH_PATH" || git apply --reject --whitespace=nowarn "$PATCH_PATH" || echo "警告：部分补丁应用失败，尝试继续..."
    echo "补丁应用尝试完成。"
else
    echo "提示：未找到有效的 android.diff 文件，跳过补丁应用。"
fi

echo "=== 开始配置构建参数 (Configure) ==="
bash configure \
    --with-boot-jdk="${JAVA_HOME}" \
    --target=aarch64-linux-android \
    --with-toolchain-type=clang \
    --disable-warnings-as-errors

echo "=== 开始执行编译与打包 (Make Images) ==="
make images

echo "=== 编译流程全部完成 ==="
