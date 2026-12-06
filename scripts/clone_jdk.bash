#!/bin/bash
set +e
# 先清理可能产生冲突的旧目录
rm -rf openjdk jdk

# 强行指定下载到 openjdk 目录
echo "正在克隆 JDK 源码到 openjdk 目录..."
git clone --depth 1 https://github.com/openjdk/jdk.git openjdk

# 如果克隆成功，验证一下目录
if [ -d "openjdk" ]; then
    echo "✅ JDK 源码克隆成功，目录名: openjdk"
else
    echo "❌ 错误: 克隆失败，未找到 openjdk 目录"
fi
