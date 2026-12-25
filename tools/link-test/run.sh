#!/bin/bash
# Vérifie le serveur local de l'app avec de vraies requêtes (macOS)
set -euo pipefail
cd "$(dirname "$0")/../.."; T=$(mktemp -d)
swiftc -o "$T/srv" ios-native/MetifabNative/LinkHTTP.swift tools/link-test/main.swift
python3 -m http.server 8080 >/dev/null 2>&1 & B=$!; sleep 1          # port 8080 occupé : doit passer au suivant
"$T/srv" > "$T/log" & P=$!; trap 'kill $P $B 2>/dev/null || true' EXIT; sleep 2; cat "$T/log"
PORT=$(awk '/^PORT/{print $2}' "$T/log"); U=http://127.0.0.1:$PORT; ok(){ [ "$1" = "$2" ] && echo "OK  $3" || { echo "ECHEC $3 : $1 / $2"; exit 1; }; }
ok "$(curl -s -m 5 $U/)" "<p>é</p>" "page"
ok "$(curl -s -m 5 -o /dev/null -w '%{http_code}' $U/api)" 401 "sans code"
python3 -c "import json;print(json.dumps({'a':['é'*50]*60000}),end='')" > "$T/big"
ok "$(curl -s -m 20 -H 'X-Metifab-Code: 123456' --data-binary @"$T/big" $U/api)" "{\"n\":$(wc -c < "$T/big" | tr -d ' ')}" "envoi $(wc -c < "$T/big") octets"
curl -s -m 20 -H 'X-Metifab-Code: 123456' $U/api | cmp - "$T/big" && echo "OK  relecture identique"
ok "$(curl -s -m 5 -o /dev/null -w '%{http_code}' -H 'Content-Length: 99999999' -X POST $U/api)" 413 "trop gros"
