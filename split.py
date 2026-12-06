import os
import re

def split_patch():
    patch_path = "patches/28/jdk28u_mobile.diff"
    if not os.path.exists(patch_path):
        print("错误：找不到指定的补丁文件，请确认当前工作目录是否正确！")
        return

    with open(patch_path, "r", encoding="utf-8", errors="ignore") as f:
        content = f.read()

    # 按 diff 块分割
    blocks = re.split(r'(?=diff --git )', content)

    android_blocks = []
    ios_blocks = []

    for block in blocks:
        if not block.strip():
            continue
        b_lower = block.lower()

        is_android = "android" in b_lower or "__bionic__" in b_lower or "src/hotspot/os/linux" in b_lower
        is_ios = "ios" in b_lower or "__ios__" in b_lower or "src/hotspot/os/bsd" in b_lower or "macosx" in b_lower

        if is_android and not is_ios:
            android_blocks.append(block)
        elif is_ios and not is_android:
            ios_blocks.append(block)
        else:
            android_blocks.append(block)
            ios_blocks.append(block)

    os.makedirs("patches/28", exist_ok=True)

    with open("patches/28/android.diff", "w", encoding="utf-8") as f:
        f.write("".join(android_blocks))
    print(f"【成功】已生成 android.diff，包含 {len(android_blocks)} 个修改块。")

    with open("patches/28/ios.diff", "w", encoding="utf-8") as f:
        f.write("".join(ios_blocks))
    print(f"【成功】已生成 ios.diff，包含 {len(ios_blocks)} 个修改块。")

if __name__ == "__main__":
    split_patch()
