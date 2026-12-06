#!/bin/bash
set -e

echo "=== 检查当前工作目录与结构 ==="
pwd
ls -la

# 1. 多策略寻找 OpenJDK 源码目录，绝不允许出现 null 或空目录
SRC_DIR=""

# 策略 A：检查常见子目录
for dir in openjdk jdk jdk28u openjdk-28 source src; do
    if [ -d "$dir" ] && [ -f "$dir/configure" ]; then
        SRC_DIR="$dir"
        break
    fi
done

# 策略 B：如果子目录没找到，检查当前根目录本身是否包含 configure
if [ -z "$SRC_DIR" ] && [ -f "./configure" ]; then
    SRC_DIR="."
fi

# 策略 C：全局查找 configure 文件所在的目录（排除 freetype 等干扰项）
if [ -z "$SRC_DIR" ]; then
    SRC_DIR=$(find . -maxdepth 3 -name "configure" -type f ! -path "*/freetype/*" -exec dirname {} \; | head -n 1)
fi

# 最终兜底：如果依然为空，则强制设为当前目录 "." 决不允许出现 null
if [ -z "$SRC_DIR" ] || [ "$SRC_DIR" = "null" ]; then
    echo "警告：未自动检测到明确的子目录，强制回退至当前根目录执行。"
    SRC_DIR="."
fi

echo "成功锁定 OpenJDK 源码目录: $SRC_DIR"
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
    --disable-warnings-as-errors

echo "=== 开始执行编译与打包 (Make Images) ==="
make images

echo "=== 编译流程全部完成 ==="
