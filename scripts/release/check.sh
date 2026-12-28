#!/bin/zsh
# check.sh <目录>：用应用包里的公钥核对三个附件，再打开应用包看标识、版本、签名与架构。目录里的其他文件不管。
[ $# = 1 ] || { echo "用法：check.sh <目录>，例如 build/release-0.3.0"; exit 64; }
exec ${0:A:h}/tool.sh check ${1:A}
