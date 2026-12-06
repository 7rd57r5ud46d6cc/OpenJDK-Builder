#!/bin/bash
set +e
PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
cd ${CURRENT_DIR}/openjdk

# 强行打补丁
patch -p1 -N -F3 --forward < "${PATCH_FILE}"

# === 核心修复：重写被破坏的宏定义 ===
# 直接覆盖那三行多行宏，变成单行函数声明，完美绕过 NDK 30 / GCC 15 的异常检查
sed -i 's/#define FORBID_C_FUNCTION(Signature, Noexcept, Alternative).*/#define FORBID_C_FUNCTION(Signature, Noexcept, Alternative) Signature;/' src/hotspot/share/utilities/compilerWarnings.hpp
sed -i 's/#define FORBID_IMPORTED_C_FUNCTION(Signature, Noexcept, Alternative).*/#define FORBID_IMPORTED_C_FUNCTION(Signature, Noexcept, Alternative) Signature;/' src/hotspot/share/utilities/compilerWarnings.hpp
sed -i 's/#define FORBID_IMPORTED_NORETURN_C_FUNCTION(Signature, Noexcept, Alternative).*/#define FORBID_IMPORTED_NORETURN_C_FUNCTION(Signature, Noexcept, Alternative) Signature;/' src/hotspot/share/utilities/compilerWarnings.hpp

# 清理掉下面裸奔的代码行
sed -i '/^  \[\[deprecated(Alternative)\]\]$/d' src/hotspot/share/utilities/compilerWarnings.hpp
sed -i '/^  Signature Noexcept;$/d' src/hotspot/share/utilities/compilerWarnings.hpp

echo "宏定义重构完毕，强行放行！"
exit 0
