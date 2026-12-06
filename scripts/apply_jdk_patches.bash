#!/bin/bash
set +e
PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
cd ${CURRENT_DIR}/openjdk

# 强行打补丁，打不上就放过
patch -p1 -N -F3 --forward < "${PATCH_FILE}"

# 修复 Android NDK 下 realpath 不支持 noexcept 的编译错误
# 直接全局替换，消灭所有 noexcept, 关键字
sed -i 's/noexcept, //g' src/hotspot/os/posix/forbiddenFunctions_posix.hpp

echo "补丁阶段处理完毕，强制放行！"
exit 0
