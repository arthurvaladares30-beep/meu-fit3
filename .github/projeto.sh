#!/bin/bash
# Baixa o XcodeGen pronto (versão fixa, conferida) e gera o projeto do Xcode.
set -euo pipefail
DIR=$(mktemp -d)
curl -fsSL --retry 3 -o "$DIR/xcodegen.zip" https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip
echo "85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b  $DIR/xcodegen.zip" | shasum -a 256 -c -
unzip -q "$DIR/xcodegen.zip" -d "$DIR"
"$DIR/xcodegen/bin/xcodegen" generate
