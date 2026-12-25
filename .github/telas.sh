#!/bin/bash
# Abre cada tela com dados de exemplo num simulador e tira uma foto.
set -euo pipefail
APP=build/Build/Products/Debug-iphonesimulator/MeuFit3.app
ID=com.meufit3.app
# `ligar` escolhe o aparelho e o liga; roda antes, junto com a compilação.
if [ "${1:-}" = ligar ]; then
  DEVICE=$(xcrun simctl list devices available -j | python3 -c "
import json, sys
found = [(r, d) for r, ds in json.load(sys.stdin)['devices'].items() if 'iOS' in r for d in ds if d['name'].startswith('iPhone')]
runtime = max(r for r, _ in found)
phones = [d for r, d in found if r == runtime]
print(next((d for d in phones if d['name'].endswith('Pro')), phones[0])['udid'])")
  echo "$DEVICE" > aparelho.txt
  xcrun simctl boot "$DEVICE"
  exit
fi
DEVICE=$(cat aparelho.txt)
date +%T; xcrun simctl bootstatus "$DEVICE" -b; date +%T
xcrun simctl status_bar "$DEVICE" override --time 9:41 --batteryState charged --batteryLevel 100
xcrun simctl install "$DEVICE" "$APP"
mkdir -p telas
shot() { # nome, aparência, argumentos do app
  xcrun simctl ui "$DEVICE" appearance "$2"
  xcrun simctl launch --terminate-running-process "$DEVICE" "$ID" -AppleLanguages '(pt-BR)' -AppleLocale pt_BR "${@:3}"
  sleep 4
  xcrun simctl io "$DEVICE" screenshot "telas/$1.png"
}
shot inicio-novo dark -demo inicio
shot pronto dark -demo pronto
shot pronto-claro light -demo pronto
shot spotify dark -demo login
shot conta dark -demo conta
shot avisos dark -demo avisos
shot guia dark -demo avisos -guia YES
shot ajustes dark -demo ajustes
xcrun simctl ui "$DEVICE" content_size accessibility-large
shot letra-grande dark -demo pronto
