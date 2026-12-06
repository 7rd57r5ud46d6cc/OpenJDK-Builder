#!/bin/bash
set -e

echo "=== 开始配置构建环境 ==="
echo "TARGET_OS: ${TARGET_OS}"
echo "TARGET_ARCH: ${TARGET_ARCH}"

# 1. 自动寻找 OpenJDK 源码所在的子目录（兼容各种仓库结构）
if [ -d "openjdk" ]; then
    cd openjdk
elif [ -d "jdk" ]; then
    cd jdk
fi

echo "当前工作目录: $(pwd)"

# 2. 检查并应用补丁
echo "=== 开始应用 Android 移动端 OpenJDK 补丁 ==="
PATCH_PATH="../patches/28/android.diff"

if [ -f "$PATCH_PATH" ] && [ -s "$PATCH_PATH" ]; then
    # 转换换行符并尝试应用补丁
    sed -i -e 's/\r$//' "$PATCH_PATH"
    git apply --recount --whitespace=fix "$PATCH_PATH" || git apply --reject --whitespace=nowarn "$PATCH_PATH" || echo "警告：部分补丁应用失败，尝试继续..."
else
    echo "提示：android.diff 文件不存在或为空，跳过补丁应用。"
fi

echo "=== 补丁应用流程执行完毕 ==="

# 3. 执行 OpenJDK 的配置检查
echo "=== 开始配置构建参数 (Configure) ==="
bash configure \
    --with-boot-jdk="${JAVA_HOME}" \
    --openjdk-target-arch="${TARGET_ARCH}" \
    --with-toolchain-type=clang \
    --disable-warnings-as-errors

# 4. 执行编译与打包
echo "=== 开始执行编译与打包 (Make Images) ==="
make images

echo "=== 编译流程全部完成 ==="
