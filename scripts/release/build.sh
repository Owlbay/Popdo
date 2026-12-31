#!/bin/zsh
# build.sh <目录> [名字=值…]：从零构建，把 Popdo.app、Popdo.app.dSYM、commit.txt 和日志放进目录。
# 不碰私钥，本机的 pack.sh 和 GitHub 上的「打包」都跑它。参数原样交给 xcodebuild。
set -euo pipefail
[ $# -ge 1 ] || { echo "用法：build.sh <目录> [名字=值…]"; exit 64; }
root=${0:A:h:h:h}; out=${1:A}; shift; cd $root
stop() { print -u2 "停下：$1"; exit 1; }

commit=$(git rev-parse HEAD); derived=${out:?}/derived; log=$out/build.log
rm -rf "${out:?}"/{derived,Popdo.app,Popdo.app.dSYM,commit.txt,build.log}
mkdir -p $out

print "构建 Popdo，要几分钟，日志在 $log"
# 签名写明 ad hoc：不让本机的 Signing.local.xcconfig 影响发出去的包。
# ARCHS 要写在这里：Config 里那句管不到包目标，不写会连 x86_64 一起编，公式识别用的 Float16 在那边编不过。
xcodebuild -project Popdo.xcodeproj -scheme Popdo -configuration Release -destination platform=macOS,arch=arm64 -derivedDataPath $derived \
  ARCHS=arm64 CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= "$@" build > $log 2>&1 || { grep -a 'error:' $log >&2 || tail -40 $log >&2; stop "构建失败，见 $log"; }
[[ $(git rev-parse HEAD) = $commit && -z $(git status --porcelain) ]] || stop "构建期间仓库变了，对不上提交。重新运行一次"

mv $derived/Build/Products/Release/Popdo.app{,.dSYM} $out/
print $commit > $out/commit.txt
rm -rf "${derived:?}"
