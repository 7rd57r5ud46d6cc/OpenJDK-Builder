#!/bin/bash
set -e

echo "=== 开始配置构建环境 ==="
echo "TARGET_OS: ${TARGET_OS}"
echo "TARGET_ARCH: ${TARGET_ARCH}"

# 1. 检查并转换补丁文件的换行符
echo "正在检查并转换补丁文件的换行符..."
if [ -f "patches/28/android.diff" ]; then
    sed -i -e 's/\r$//' patches/28/android.diff
fi
if [ -f "patches/28/ios.diff" ]; then
    sed -i -e 's/\r$//' patches/28/ios.diff
fi

# 2. 根据目标操作系统应用专属补丁
echo "=== 开始应用 Android/iOS 移动端 OpenJDK 补丁 ==="
if [ "$TARGET_OS" = "android" ]; then
    if [ -f "patches/28/android.diff" ]; then
        echo "正在应用 android.diff..."
        git apply --recount --whitespace=fix patches/28/android.diff || git apply --reject --whitespace=nowarn patches/28/android.diff || true
    else
        echo "警告：未找到 patches/28/android.diff 文件！"
    fi
elif [ "$TARGET_OS" = "ios" ]; then
    if [ -f "patches/28/ios.diff" ]; then
        echo "正在应用 ios.diff..."
        git apply --recount --whitespace=fix patches/28/ios.diff || git apply --reject --whitespace=nowarn patches/28/ios.diff || true
    else
        echo "警告：未找到 patches/28/ios.diff 文件！"
    fi
else
    echo "未知或未指定的 TARGET_OS: $TARGET_OS，跳过补丁应用。"
fi

echo "=== 补丁应用流程执行完毕 ==="

# 3. 执行 OpenJDK 的配置检查与编译
echo "=== 开始配置构建参数 (Configure) ==="
bash configure \
    --with-boot-jdk="${JAVA_HOME}" \
    --openjdk-target-arch="${TARGET_ARCH}" \
    --with-toolchain-type=clang \
    --disable-warnings-as-errors

echo "=== 开始执行编译与打包 (Make Images) ==="
make images

echo "=== 编译流程全部完成 ==="
