#!/bin/zsh
# pack.sh --run <编号>：取 GitHub 上「打包」那次运行构建的应用，在本机签名，做出三个附件放到 build/release-<版本>。
# pack.sh [名字=值…]：不用 GitHub，在本机从零构建再签名。参数原样交给 xcodebuild，正式发版不用带。
# 不发布、不推送。次序见 README.md。
set -euo pipefail
root=${0:A:h:h:h}; here=${0:A:h}; tool=$here/tool.sh; cd $root
stop() { print -u2 "停下：$1"; exit 1; }
run=
if [[ ${1:-} = --run ]]; then
  run=${2:-}; [[ $run = <-> ]] || { echo "用法：pack.sh --run <编号>，编号见 gh run list --workflow package.yml"; exit 64; }
  shift 2
fi

version=$($tool ready $root "$@")
commit=$(git rev-parse HEAD)
out=$root/build/release-${version:?}; stage=$out/stage; ready=$stage/attachments
# 走到这里，这个版本还没有标签，目录里有东西也是上次没发出去的。
rm -rf "${out:?}"/{stage,Popdo.app.dSYM,commit.txt,build.log,update.json,update.json.sig,Popdo-"${version:?}"-arm64.zip}
mkdir -p $stage

if [[ -n $run ]]; then
  # 签了名就能装到别人电脑上，所以只收 main 上手动运行、构建的正是当前提交的那一次。
  git fetch --quiet origin main
  git merge-base --is-ancestor $commit FETCH_HEAD || stop "当前提交 $commit 不在 origin/main 里"
  found=$(gh api "repos/{owner}/{repo}/actions/runs/$run" --jq '[(.path | split("@")[0]), .event, .head_branch, .conclusion, .head_sha] | join(" ")')
  want=".github/workflows/package.yml workflow_dispatch main success $commit"
  [[ $found = $want ]] || stop "运行 $run 不能用。要的是：$want。实际是：$found"
  gh run download $run --name app --dir $stage/download
  ditto -x -k $stage/download/app.zip $stage
  [[ $(<$stage/commit.txt) = $commit ]] || stop "下载的应用不是从 $commit 构建的"
else
  $here/build.sh $stage "$@"
fi

$tool sign $root $stage/Popdo.app $ready
$tool check $ready
# 核对过了才放到外面，外面有的就是能发的。
mv $ready/* $stage/{Popdo.app.dSYM,commit.txt,build.log} $out/
rm -rf "${stage:?}"
print "三个附件在 $out。Popdo.app.dSYM 要一直留着，崩溃记录靠它还原。"
