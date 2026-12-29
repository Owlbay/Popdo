#!/bin/zsh
# pack.sh [名字=值…]：从零构建，做出三个附件放到 build/release-<版本>。参数原样交给 xcodebuild，正式发版不用带。
# 不发布、不推送。次序见 README.md。
set -euo pipefail
root=${0:A:h:h:h}; tool=${0:A:h}/tool.sh; cd $root
stop() { print -u2 "停下：$1"; exit 1; }

version=$($tool ready $root "$@")
commit=$(git rev-parse HEAD)
out=$root/build/release-${version:?}; derived=$out/derived; ready=$derived/attachments
# 走到这里，这个版本还没有标签，目录里有东西也是上次没发出去的。
rm -rf "${out:?}"/{derived,Popdo.app.dSYM,commit.txt,update.json,update.json.sig,Popdo-"${version:?}"-arm64.zip}
mkdir -p $out

print "构建 Popdo $version，要几分钟，日志在 $out/build.log"
# 签名写明 ad hoc：不让本机的 Signing.local.xcconfig 影响发出去的包。
# ARCHS 要写在这里：Config 里那句管不到包目标，不写会连 x86_64 一起编，公式识别用的 Float16 在那边编不过。
xcodebuild -project Popdo.xcodeproj -scheme Popdo -configuration Release -destination platform=macOS,arch=arm64 -derivedDataPath $derived \
  ARCHS=arm64 CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= "$@" build > $out/build.log 2>&1 || { grep -a 'error:' $out/build.log >&2 || true; stop "构建失败，见 $out/build.log"; }
[[ $(git rev-parse HEAD) = $commit && -z $(git status --porcelain) ]] || stop "构建期间仓库变了，对不上提交。重新运行一次"

products=$derived/Build/Products/Release
$tool sign $root $products/Popdo.app $ready
$tool check $ready
# 核对过了才放到外面，外面有的就是能发的。
mv $ready/* $products/Popdo.app.dSYM $out/
print $commit > $out/commit.txt
rm -rf "${out:?}/derived"
print "三个附件在 $out。Popdo.app.dSYM 要一直留着，崩溃记录靠它还原。"
