#!/usr/bin/env bash
# 在 build 阶段把当前 git commit short hash 写入 Info.plist
set -euo pipefail

INFO_PLIST="${BUILT_PRODUCTS_DIR}/${INFOPLIST_PATH}"
if [ ! -f "$INFO_PLIST" ]; then
    echo "Info.plist not found at $INFO_PLIST; skipping"
    exit 0
fi

COMMIT=$(git -C "${PROJECT_DIR}" rev-parse --short HEAD 2>/dev/null || echo "unknown")
/usr/libexec/PlistBuddy -c "Set :GIT_COMMIT_HASH ${COMMIT}" "$INFO_PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :GIT_COMMIT_HASH string ${COMMIT}" "$INFO_PLIST"
echo "Injected GIT_COMMIT_HASH=${COMMIT}"
