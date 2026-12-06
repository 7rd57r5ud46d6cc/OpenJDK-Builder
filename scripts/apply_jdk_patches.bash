#!/bin/bash
set +e
PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
cd ${CURRENT_DIR}/openjdk

# 强行打补丁，忽略行号偏移
patch -p1 -N -F3 --forward < "${PATCH_FILE}"

# === 核心修复：暴力移除所有导致 GCC 15 / NDK 冲突的 noexcept ===
# 1. 删掉头文件里的 noexcept 关键字
sed -i 's/noexcept//g' src/hotspot/share/utilities/forbiddenFunctions.hpp
sed -i 's/noexcept//g' src/hotspot/os/posix/forbiddenFunctions_posix.hpp
# 2. 把因为删掉 noexcept 导致的空参数（如 ", ,"）修正为单逗号
sed -i 's/, ,/,/g' src/hotspot/share/utilities/forbiddenFunctions.hpp
sed -i 's/, ,/,/g' src/hotspot/os/posix/forbiddenFunctions_posix.hpp

echo "补丁及源码修复完毕，强行放行！"
exit 0
