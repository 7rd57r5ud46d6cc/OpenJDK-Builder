#!/bin/bash
set -e

echo "=== 开始应用 Android/iOS 移动端 OpenJDK 补丁 ==="

# 获取当前脚本所在目录以及仓库根目录
CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${CURRENT_DIR}/.." && pwd)"

cd "${ROOT_DIR}"

# 1. 检查补丁目录是否存在
PATCH_DIR="patches/${TARGET_JAVA_VERSION}"
if [ ! -d "${PATCH_DIR}" ]; then
  echo "错误: 找不到对应版本的补丁目录: ${PATCH_DIR}"
  exit 1
fi

# 2. 清理并统一补丁文件的换行符格式为标准的 LF，防止 Windows/网页端复制引起的格式损坏
echo "正在检查并转换补丁文件的换行符..."
for patch_file in "${PATCH_DIR}"/*.{diff,patch}; do
  if [ -f "${patch_file}" ]; then
    # 尝试使用 dos2unix，如果不存在则使用 sed 移除回车符
    if command -v dos2unix &> /dev/null; then
      dos2unix "${patch_file}" 2>/dev/null || true
    else
      sed -i 's/\r$//' "${patch_file}" 2>/dev/null || true
    fi
  fi
done

# 3. 依次应用目录下的单独小补丁 (.patch 文件)
if compgen -G "${PATCH_DIR}/*.patch" > /dev/null; then
  for p in "${PATCH_DIR}"/*.patch; do
    echo "正在应用单独补丁: $(basename "$p")"
    
    # 过滤条件判断（例如针对特定的 Android API 版本）
    if [[ "$(basename "$p")" == "hash_style_android21.patch" ]]; then
      if [[ "${TARGET_OS}" != "android" ]] || [[ "${ANDROID_API}" -gt 28 ]]; then
        echo "跳过 ${p} (条件不满足: TARGET_OS=${TARGET_OS}, ANDROID_API=${ANDROID_API})"
        continue
      fi
    fi

    git apply --whitespace=fix --ignore-space-change "$p" || \
    git apply --reject --whitespace=fix "$p" || {
      echo "警告: 补丁 $(basename "$p") 应用出现冲突或失败，尝试强制应用..."
      patch -p1 --binary < "$p" || true
    }
  done
fi

# 4. 应用主全量补丁文件 (如 jdk28u_mobile.diff)
MAIN_DIFF="${PATCH_DIR}/jdk${TARGET_JAVA_VERSION}u_mobile.diff"
if [ ! -f "${MAIN_DIFF}" ]; then
  # 尝试通用命名匹配
  MAIN_DIFF=$(compgen -G "${PATCH_DIR}/*_mobile.diff" | head -n 1)
fi

if [ -f "${MAIN_DIFF}" ]; then
  echo "正在应用主移动端适配补丁: $(basename "${MAIN_DIFF}")"
  
  # 采用高容错参数：自动修复空白符、忽略空格/换行微小差异、允许偏移重试
  git apply --whitespace=fix --ignore-space-change --ignore-whitespace "${MAIN_DIFF}" || {
    echo "提示: 标准 git apply 遇到阻碍，正在尝试使用更宽容的策略..."
    git apply --reject --whitespace=fix --ignore-space-change "${MAIN_DIFF}" || {
      echo "错误: 主补丁应用失败，请检查源码树版本与补丁是否严重冲突。"
      exit 1
    }
  }
else
  echo "提示: 未找到主移动端 diff 补丁文件，跳过主补丁应用。"
fi

echo "=== 补丁应用流程执行完毕 ==="
