#!/bin/bash
# 默认只更新工具和资源。目录管理须显式开启，注册到哪个 MCP 客户端由调用者决定。
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ $# -gt 1 || ( $# -eq 1 && "$1" != --manage-folders ) ]]; then
    echo "Usage: bash scripts/mcp/install.sh [--manage-folders]" >&2
    exit 1
fi
pkg=Packages/Toolkit
dst="$HOME/.local/share/popdo-mcp"
bin="$HOME/.local/bin/popdo-mcp"
if [[ -e "$bin" || -L "$bin" ]]; then
    [[ -L "$bin" && "$(readlink "$bin")" == "$dst/popdo-mcp" ]] || { echo "Refusing to overwrite $bin" >&2; exit 1; }
fi
export SWIFTPM_MAX_CONCURRENT_OPERATIONS=2
nice -n 12 swift build --package-path "$pkg" --product popdo-mcp -c release -j 2
out=$(swift build --package-path "$pkg" -c release --show-bin-path)
mkdir -p "$dst" "$(dirname "$bin")"
# SwiftPM 的命令行程序从可执行文件旁加载各模块的本地化表。
for module in Contracts Look OCRVision PluginRuntime SearchCommon SearchFiles SearchIndex Selection StillCapture; do
    resource="Toolkit_$module.bundle"
    if [[ -d "$out/$resource" ]]; then ditto "$out/$resource" "$dst/$resource"; fi
done
stage=$(mktemp "$dst/.build.XXXXXXXX")
trap 'rm -f "$stage"' EXIT
install -m 755 "$out/popdo-mcp" "$stage"
codesign --verify --strict "$stage"
"$stage" list >/dev/null
mv -f "$stage" "$dst/popdo-mcp"
if [[ ! -L "$bin" ]]; then ln -s "$dst/popdo-mcp" "$bin"; fi
if [[ $# -eq 1 ]]; then
    umask 077
    control="$HOME/Library/Application Support/local.popdo.app/Agent"
    mkdir -p "$control"
    if [[ ! -e "$control/folders" ]]; then (set -C; uuidgen > "$control/folders"); fi
    echo "Folder management enabled. Restart Popdo after first enabling it."
fi
printf 'Installed %s\n' "$dst/popdo-mcp"
