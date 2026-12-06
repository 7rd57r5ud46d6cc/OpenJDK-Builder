#!/bin/bash
set -e

echo "=== 检查当前工作目录与结构 ==="
pwd
ls -la

# 1. 严格排除辅助目录，寻找真正的 OpenJDK 源码目录
SRC_DIR=""
for dir in openjdk jdk jdk28u openjdk-28 source src; do
    if [ -d "$dir" ] && [ -f "$dir/configure" ]; then
        # 确保不是第三方辅助库目录
        if [[ "$dir" != "cups" && "$dir" != "freetype" && "$dir" != "libiconv" && "$dir" != "wrapper" ]]; then
            SRC_DIR="$dir"
            break
        fi
    fi
done

# 如果常见子目录未命中，检查根目录是否为 OpenJDK 源码（必须包含 make/autoconf 目录）
if [ -z "$SRC_DIR" ] && [ -f "./configure" ] && [ -d "./make/autoconf" ]; then
    SRC_DIR="."
fi

# 最后的安全兜底：全局查找 configure，但绝对排除辅助目录
if [ -z "$SRC_DIR" ]; then
    SRC_DIR=$(find . -maxdepth 2 -name "configure" -type f \
        ! -path "*/cups/*" \
        ! -path "*/freetype/*" \
        ! -path "*/libiconv/*" \
        ! -path "*/wrapper/*" \
        -exec dirname {} \; | head -n 1)
fi

if [ -z "$SRC_DIR" ] || [ "$SRC_DIR" = "null" ]; then
    echo "错误：未能正确找到 OpenJDK 源码目录！"
    exit 1
fi

echo "成功锁定真正的 OpenJDK 源码目录: $SRC_DIR"
cd "$SRC_DIR"

# 2. 自动适配补丁文件的相对路径
if [ -f "patches/28/android.diff" ]; then
    PATCH_PATH="patches/28/android.diff"
elif [ -f "../patches/28/android.diff" ]; then
    PATCH_PATH="../patches/28/android.diff"
elif [ -f "../../patches/28/android.diff" ]; then
    PATCH_PATH="../../patches/28/android.diff"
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

# 3. 执行配置与编译
echo "=== 开始配置构建参数 (Configure) ==="
bash configure \
    --with-boot-jdk="${JAVA_HOME}" \
    --target=aarch64-linux-android \
    --with-toolchain-type=clang \
    --disable-zeroconf \
    --disable-cups \
    --disable-warnings-as-errors

echo "=== 开始执行编译与打包 (Make Images) ==="
make images

echo "=== 编译流程全部完成 ==="
