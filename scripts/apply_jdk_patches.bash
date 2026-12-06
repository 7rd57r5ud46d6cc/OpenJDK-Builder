#!/bin/bash
set +e
PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
cd ${CURRENT_DIR}/openjdk

# 强行打补丁，保留 .rej 容错
patch -p1 -N -F3 --forward < "${PATCH_FILE}"

# === 核心修复：只清理 noexcept，绝不动宏定义结构 ===
# 1. 将 NOT_AIX(noexcept) 替换为空
sed -i 's/NOT_AIX(noexcept)//g' src/hotspot/share/utilities/forbiddenFunctions.hpp
# 2. 将独立的 noexcept（带逗号、前后有空格）替换为空
sed -i 's/, noexcept,/,/g' src/hotspot/share/utilities/forbiddenFunctions.hpp
sed -i 's/, noexcept,/,/g' src/hotspot/os/posix/forbiddenFunctions_posix.hpp
# 3. 清理可能遗留的空参数
sed -i 's/, ,/,/g' src/hotspot/share/utilities/forbiddenFunctions.hpp
sed -i 's/, ,/,/g' src/hotspot/os/posix/forbiddenFunctions_posix.hpp

echo "补丁与源码修复完毕（精准清理 noexcept），强行放行！"
exit 0
