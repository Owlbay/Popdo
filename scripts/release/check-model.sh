#!/bin/zsh
# check-model.sh：不登录，从应用用的固定地址下载公式模型的两个权重，与仓库里的逐字节比对。只读，不上传。
set -u
[ $# = 0 ] || { echo "用法：check-model.sh"; exit 64; }
root=${0:A:h:h:h}
weights=$root/Packages/Toolkit/Tests/OCRFormulaTests/Weights
# 与 FormulaSource.swift 里的标签一致。
base=https://github.com/Owlbay/Popdo/releases/download/model-formula-1
dir=$(mktemp -d) || exit 1
trap 'rm -rf "$dir"' EXIT

failed=0
for name in encoder decoder; do
  file=formula-$name.bin
  # -q 不读本机的 .curlrc，免得带上别处配的登录信息。
  if ! curl -q -fsSL --proto '=https' --proto-redir '=https' --max-redirs 5 --connect-timeout 20 --max-time 600 -o $dir/$file $base/$file; then
    print -u2 "停下：$file 下载不了（$base/$file）"
    failed=1
  elif ! cmp -s $dir/$file $weights/$name.bin; then
    print -u2 "停下：下载到的 $file 与仓库里的 $name.bin 不一样"
    failed=1
  else
    print "通过：$file"
  fi
done
exit $failed
