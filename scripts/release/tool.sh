#!/bin/zsh
# 编译并运行 releasetool，源码在 Packages/Toolkit/Tests/ReleaseTool。只给这个目录里的脚本用。
set -e
package=${0:A:h:h:h}/Packages/Toolkit
swift build --quiet --package-path $package --product releasetool >&2
exec "$(swift build --package-path $package --show-bin-path)/releasetool" "$@"
