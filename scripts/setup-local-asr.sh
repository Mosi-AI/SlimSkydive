#!/bin/bash
set -euo pipefail
root="$HOME/Library/Application Support/SlimSkydive/asr"
mkdir -p "$root"
if [[ ! -x "$root/venv/bin/python" ]]; then
    "${PYTHON:-python3}" -m venv "$root/venv"
fi
"$root/venv/bin/python" -m ensurepip >/dev/null
"$root/venv/bin/python" -m pip install 'sherpa-onnx==2.0.4' 'numpy>=1.24,<3'

stage=$(mktemp -d "$root/.download.XXXXXX")
trap 'rm -rf "$stage"' EXIT
install_model() {
    local chunk=$1 base=$2 encoder=$3 tokens=$4
    local dest="$root/model-$chunk"
    mkdir -p "$dest"
    while read -r digest name; do
        if [[ -f "$dest/$name" ]] && (cd "$dest" && echo "$digest  $name" | shasum -a 256 -c --status); then
            continue
        fi
        curl --fail --location --retry 3 "$base/$name" -o "$stage/$name"
        (cd "$stage" && echo "$digest  $name" | shasum -a 256 -c)
        mv "$stage/$name" "$dest/$name"
    done <<FILES
$encoder encoder.int8.onnx
19f9c98fc6d0a2c33a65a43b36fdb2e914c26c0aa9764be3aebc502a1e982fb0 decoder.int8.onnx
4101c7c679a0bc30483794b27a059e34e79232aa2068d78d51231a22c8b0d7ce joiner.int8.onnx
$tokens tokens.txt
FILES
}
install_model 320 \
    https://huggingface.co/Masterx/sherpa-onnx-nemotron-3.5-asr-streaming-0.6b-320ms-2026-06-11/resolve/02c7f30d2363e50344ea91d323e02f4c6c97f4c7 \
    ac8ba1099ed93b8e918ba908a2368f2ea9fb4cc6cef2fb2f650ff9ec978c3860 \
    32be3ebfabfff475d64d7829b435f1c7856a1c497907def5c41d54ca9f1eccfd
install_model 160 \
    https://huggingface.co/csukuangfj2/sherpa-onnx-nemotron-3.5-asr-streaming-0.6b-160ms-int8-2026-06-11/resolve/b3a4dbde84fba1a13cb4270e6730b525ac6a2db6 \
    e1b39e5e16bef578a54ed2fba5f031438e000cc36c3ea2ca49d55699d5baebd4 \
    729cc103155bafa785f9cd45746cd41cabe97eab7182fc04d594129587958f8a
