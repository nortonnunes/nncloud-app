#!/usr/bin/env bash
# Notariza o DMG do NN Unifi na Apple e publica no NN Conecta, num comando só:
#   scripts/publicar-mac.sh                    # o DMG da versão do pubspec.yaml
#   scripts/publicar-mac.sh 1.0.7              # o DMG de uma versão
#   scripts/publicar-mac.sh 1.0.7 --sem-publicar   # só notariza
#
# Passos (cada um para o script se der errado — nada é publicado pela metade):
#   1. confere a assinatura do DMG (Developer ID do time 52YUD97UMR);
#   2. se ainda não foi notarizado: garante o perfil NNCLOUD no chaveiro (na primeira
#      vez pede o Apple ID; a senha de app quem pede é o próprio notarytool, e ela vai
#      direto para o chaveiro — o script nunca a vê), envia para a Apple, espera o
#      "Accepted" e grampeia o resultado no DMG (stapler);
#   3. confere que o macOS aceita abrir ("Notarized Developer ID");
#   4. publica pelo scripts/publicar.sh (o mesmo caminho da tela Sistema → NN Unifi).
#
# Rode no Terminal (precisa digitar o Apple ID e a senha de app na primeira vez).
set -euo pipefail
cd "$(dirname "$0")/.."

TIME="52YUD97UMR"
PERFIL="${PERFIL_NOTARIZACAO:-NNCLOUD}"
publicar=1
versao=""
for a in "$@"; do
  case "$a" in
    --sem-publicar) publicar=0 ;;
    -*) echo "Opção desconhecida: $a" >&2; exit 1 ;;
    *) versao="$a" ;;
  esac
done
[[ -n "$versao" ]] || versao=$(grep '^version:' pubspec.yaml | sed 's/version: //; s/+.*//')
DMG="build/instaladores/NN-Unifi-$versao.dmg"

passo() { printf '\n== %s\n' "$*"; }
erro() { printf '\n✗ %s\n' "$*" >&2; exit 1; }

[[ -f "$DMG" ]] || erro "Não achei $DMG. Gere antes com: scripts/empacotar-macos.sh"

passo "1. Assinatura de $DMG"
codesign --verify "$DMG" || erro "A assinatura do DMG não confere. Gere de novo com scripts/empacotar-macos.sh."
time_dmg=$(codesign -dv "$DMG" 2>&1 | sed -n 's/^TeamIdentifier=//p')
[[ "$time_dmg" == "$TIME" ]] || erro "O DMG está assinado pelo time '$time_dmg', e não pelo $TIME."
echo "ok — time $TIME"

notarizado() { spctl -a -t open --context context:primary-signature -v "$DMG" 2>&1 | grep -q "source=Notarized Developer ID"; }

if notarizado; then
  passo "2. Já notarizado pela Apple — pulando o envio"
else
  passo "2. Notarização"
  if ! xcrun notarytool history --keychain-profile "$PERFIL" >/dev/null 2>&1; then
    [[ -t 0 ]] || erro "Falta o perfil '$PERFIL' no chaveiro. Rode este script no Terminal para criá-lo."
    echo "Falta o perfil '$PERFIL' no chaveiro (é só na primeira vez)."
    echo "⚠️  A senha pedida NÃO é a do seu Apple ID (a do site da Apple dá erro 401)."
    echo "    É uma SENHA DE APP, no formato xxxx-xxxx-xxxx-xxxx, criada em:"
    echo "    account.apple.com → Entrar e Segurança → Senhas de app → +"
    read -r -p "Seu Apple ID (e-mail da conta de desenvolvedor): " apple_id
    [[ -n "$apple_id" ]] || erro "Apple ID em branco."
    echo "Agora cole a senha de app, com os hífens (nada aparece ao colar), e tecle Enter:"
    xcrun notarytool store-credentials "$PERFIL" --apple-id "$apple_id" --team-id "$TIME" \
      || erro "Não consegui guardar o perfil. Use a senha de app (xxxx-xxxx-xxxx-xxxx), e não a senha do Apple ID."
  fi

  echo "Enviando para a Apple e esperando a resposta (leva de segundos a alguns minutos)…"
  saida=$(xcrun notarytool submit "$DMG" --keychain-profile "$PERFIL" --wait 2>&1) || true
  echo "$saida"
  if ! grep -q "status: Accepted" <<<"$saida"; then
    id=$(sed -n 's/^ *id: //p' <<<"$saida" | head -1)
    if [[ -n "$id" ]]; then
      echo; echo "Motivo informado pela Apple:"
      xcrun notarytool log "$id" --keychain-profile "$PERFIL" || true
    fi
    erro "A Apple não aceitou a notarização. Nada foi publicado."
  fi

  echo "Grampeando o resultado no DMG…"
  xcrun stapler staple "$DMG" || erro "O stapler falhou. Nada foi publicado."
fi

passo "3. Conferência do macOS (Gatekeeper)"
spctl -a -t open --context context:primary-signature -v "$DMG" 2>&1 | tail -2
notarizado || erro "O macOS ainda não aceita o DMG como notarizado. Nada foi publicado."
shasum -a 256 "$DMG"

if [[ "$publicar" == "0" ]]; then
  passo "Pronto: notarizado (sem publicar, como pedido)."
  exit 0
fi

passo "4. Publicação no NN Conecta"
bash scripts/publicar.sh "$DMG"
passo "Pronto: NN Unifi $versao para Mac notarizado e publicado."
