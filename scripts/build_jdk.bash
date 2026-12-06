#!/bin/bash
set -e
​echo "=== 1. 检查并拉取 OpenJDK 28 源码 ==="
if [ ! -d "openjdk" ]; then
echo "未检测到 openjdk 源码目录，正在从官方仓库克隆 OpenJDK 28 (jdk-28+...)..."
git clone --depth 1 https://github.com/openjdk/jdk.git openjdk
else
echo "检测到已有 openjdk 目录，跳过克隆。"
fi
​cd openjdk
echo "成功进入 OpenJDK 源码目录: $(pwd)"
​echo "=== 2. 检查并应用 Android 移动端补丁 ==="
PATCH_PATH="../patches/28/android.diff"
​if [ -f "$PATCH_PATH" ] && [ -s "PATCH_PATH" ]; then
sed -i -e 's/\r//' "$PATCH_PATH"
git apply --recount --whitespace=fix "$PATCH_PATH" || git apply --reject --whitespace=nowarn "$PATCH_PATH" || echo "警告：部分补丁应用失败，尝试继续..."
echo "补丁应用尝试完成。"
else
echo "提示：未找到有效的 android.diff 文件或文件为空，跳过补丁应用。"
fi
​echo "=== 3. 开始配置构建参数 (Configure) ==="
bash configure 
--with-boot-jdk="${JAVA_HOME}" 
--target=aarch64-linux-android 
--with-toolchain-type=clang 
--disable-zeroconf 
--disable-cups 
--disable-warnings-as-errors
​echo "=== 4. 开始执行编译与打包 (Make Images) ==="
make images
​echo "=== 编译流程全部完成 ==="
