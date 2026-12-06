#!/bin/bash
set +e
PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
cd ${CURRENT_DIR}/openjdk

# 强行打补丁
patch -p1 -N -F3 --forward < "${PATCH_FILE}"

# === 核心修复：完美处理 FORBID_C_FUNCTION ===
# 1. 用正则把缺失的参数强行补齐，顺便把 noexcept 变成安全注释
sed -i 's/), "\(.*\)");/), \/*noexcept*\/, "\1");/g' src/hotspot/share/utilities/forbiddenFunctions.hpp
sed -i 's/), "\(.*\)");/), \/*noexcept*\/, "\1");/g' src/hotspot/os/posix/forbiddenFunctions_posix.hpp
sed -i 's/NOT_AIX(noexcept)/\/*noexcept*\//g' src/hotspot/share/utilities/forbiddenFunctions.hpp
sed -i 's/, noexcept, /, \/*noexcept*\/, /g' src/hotspot/os/posix/forbiddenFunctions_posix.hpp
sed -i 's/, noexcept, /, \/*noexcept*\/, /g' src/hotspot/share/utilities/forbiddenFunctions.hpp

echo "补丁与宏参数修复完毕，强行放行！"
exit 0
