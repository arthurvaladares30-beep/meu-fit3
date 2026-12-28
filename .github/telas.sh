#!/bin/bash
# Abre cada tela com dados de exemplo num simulador e tira uma foto.
set -euo pipefail
APP=build/Build/Products/Debug-iphonesimulator/MeuFit3.app
ID=com.meufit3.app
# `ligar` escolhe o aparelho e o liga. Só depois de compilar: os dois juntos deixam o Mac lento.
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
  local file="telas/$1.png" size=0 last
  xcrun simctl ui "$DEVICE" appearance "$2"
  xcrun simctl terminate "$DEVICE" "$ID" 2>/dev/null || true
  xcrun simctl launch "$DEVICE" "$ID" -AppleLanguages '(pt-BR)' -AppleLocale pt_BR "${@:3}"
  # Só vale quando algo além da barra de status apareceu e duas fotos seguidas saíram iguais.
  for _ in $(seq 1 20); do
    sleep 3
    last=$size
    xcrun simctl io "$DEVICE" screenshot "$file" 2>/dev/null
    size=$(stat -f %z "$file")
    if [ "$size" -gt 100000 ] && [ "$size" = "$last" ]; then echo "$1 pronta"; return; fi
  done
  echo "::warning::$1 não ficou parada em 60 s ($size bytes)"
}
case "$1" in
  1)
    shot inicio-novo dark -demo inicio
    shot pronto dark -demo pronto
    shot pronto-claro light -demo pronto
    shot spotify dark -demo login
    shot pulseira dark -demo pulseira
    ;;
  2)
    shot conta dark -demo conta
    shot claude dark -demo claude
    shot nuvem dark -demo nuvem
    shot ligar-nuvem dark -demo ligar
    shot avisos dark -demo avisos
    shot guia dark -demo avisos -guia YES
    shot ajustes dark -demo ajustes
    ;;
  3)
    shot agenda dark -demo agenda
    shot mostradores dark -demo mostradores
    shot instalando dark -demo mostradores -abrir 92
    shot clima dark -demo clima
    xcrun simctl ui "$DEVICE" content_size accessibility-large
    shot letra-grande dark -demo pronto
    ;;
esac
