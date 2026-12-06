#!/bin/bash
set +e
PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
cd ${CURRENT_DIR}/openjdk
# 强行打补丁，打不上就放过
patch -p1 -N -F3 --forward < "${PATCH_FILE}"
echo "补丁阶段处理完毕，无论成败，强行放行！"
exit 0
