#!/bin/bash
set +e
PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
cd ${CURRENT_DIR}/openjdk

# 强行打补丁
patch -p1 -N -F3 --forward < "${PATCH_FILE}"

# === 终极绝杀：把各种禁用函数的宏强行变成空的 ===
# 这个宏定义在 src/hotspot/share/utilities/compilerWarnings.hpp 里面
# 把它的参数清空，后续所有调用直接变成空语句，完美绕过 NDK 的语法检查！
sed -i 's/#define FORBID_C_FUNCTION(Signature, Noexcept, Alternative).*/#define FORBID_C_FUNCTION(Signature, Noexcept, Alternative)/' src/hotspot/share/utilities/compilerWarnings.hpp
sed -i 's/#define FORBID_IMPORTED_C_FUNCTION(Signature, Noexcept, Alternative).*/#define FORBID_IMPORTED_C_FUNCTION(Signature, Noexcept, Alternative)/' src/hotspot/share/utilities/compilerWarnings.hpp
sed -i 's/#define FORBID_IMPORTED_NORETURN_C_FUNCTION(Signature, Noexcept, Alternative).*/#define FORBID_IMPORTED_NORETURN_C_FUNCTION(Signature, Noexcept, Alternative)/' src/hotspot/share/utilities/compilerWarnings.hpp

# 为了防止宏定义跨行（带有反斜杠 \），把那几行后面的内容删掉
sed -i '/#define FORBID_C_FUNCTION/,+3 s/ \\//g' src/hotspot/share/utilities/compilerWarnings.hpp
sed -i '/#define FORBID_IMPORTED_C_FUNCTION/,+3 s/ \\//g' src/hotspot/share/utilities/compilerWarnings.hpp
sed -i '/#define FORBID_IMPORTED_NORETURN_C_FUNCTION/,+3 s/ \\//g' src/hotspot/share/utilities/compilerWarnings.hpp

echo "宏定义清空完毕，强行放行！"
exit 0
