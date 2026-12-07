#!/usr/bin/env bash
set -e
set -x

# 1. 环境变量与路径配置
# 假设您的 YAML 中将 NDK 放在了特定目录，或者使用系统自带的
export ANDROID_NDK_HOME="${ANDROID_NDK_HOME:-/usr/local/lib/android/sdk/ndk/25.2.9569326}" # 请根据实际 NDK 版本调整
export TOPDIR="$(pwd)"

echo "=== 1. 应用源码补丁 (Patches) == "
# 如果有针对 OpenJDK 源码的补丁，建议使用 git apply 并加上 --reject 或检查是否已经打过
if [ -d "patches" ]; then
    for patch in patches/*.patch; do
        echo "Applying patch: $patch"
        git apply --check "$patch" && git apply "$patch" || echo "Patch $patch failed or already applied."
    done
fi

# 或者如果您的补丁是针对特定文件的直接替换/修改，也可以在这里执行

echo "=== 2. 配置 Configure (交叉编译 Android) == "
# 注意：构建 Android OpenJDK 通常需要先构建一个宿主机的 buildjdk，或者通过 configure 指定
bash configure \
    --openjdk-target=aarch64-linux-android \
    --with-android-ndk="$ANDROID_NDK_HOME" \
    --with-boot-jdk="$BOOT_JDK" \
    --disable-warnings-as-errors \
    --enable-unlimited-crypto \
    --with-extra-cflags="-Wno-error" \
    --with-extra-cxxflags="-Wno-error"

echo "=== 3. 开始编译 OpenJDK == "
# 使用 make 编译 images
make images JOBS=$(nproc)

echo "=== 4. 打包产物 == "
# 将编译好的产物移动或打包到指定目录供 YAML 上传
mkdir -p output
tar -czf output/openjdk-android.tar.gz -C build/linux-aarch64-normal-server-release/images/jdk .

echo "=== Build completed successfully! == "
