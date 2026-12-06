#!/bin/bash
set +e
PATCH_FILE="${CURRENT_DIR}/patches/28/android.diff"
cd ${CURRENT_DIR}/openjdk
patch -p1 -N -F3 --forward < "${PATCH_FILE}"
echo "强行应用补丁结束"
exit 0
