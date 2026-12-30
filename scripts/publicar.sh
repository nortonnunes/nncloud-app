#!/usr/bin/env bash
# Publica instaladores do NN Unifi no NN Conecta, a partir deste Mac:
#   scripts/publicar.sh build/instaladores/*1.0.7*
#
# Para cada arquivo: descobre o sistema e a versão pelo nome, copia para o /tmp do
# servidor e roda nele o scripts/publicar-no-servidor.php (o mesmo caminho da tela
# Sistema → NN Unifi → Aplicativo). Versão já publicada é pulada; --forcar troca.
#
# Nomes reconhecidos (os que os scripts de empacotar geram):
#   NN-Unifi-1.0.7.dmg                    → macOS
#   NN-Unifi-1.0.7-Windows.exe            → Windows
#   conecta-callcenter_1.0.7_amd64.deb    → Linux
#
# Ambiente (opcional): NN_SERVIDOR (ubuntu@52.67.111.122), NN_SSH_KEY (~/.ssh/nnconecta),
# NN_PASTA (/var/www/noc.nortonnunes.com.br).
set -euo pipefail
cd "$(dirname "$0")/.."

servidor="${NN_SERVIDOR:-ubuntu@52.67.111.122}"
chave="${NN_SSH_KEY:-$HOME/.ssh/nnconecta}"
pasta="${NN_PASTA:-/var/www/noc.nortonnunes.com.br}"
extra=()

arquivos=()
for a in "$@"; do
  if [[ "$a" == "--forcar" ]]; then extra+=("--forcar"); else arquivos+=("$a"); fi
done
[[ ${#arquivos[@]} -gt 0 ]] || { echo "Uso: scripts/publicar.sh [--forcar] <arquivo>..." >&2; exit 1; }

# O e-mail (1.0.7) depende de arquivos novos no servidor. Sem eles o app funciona, só sem a aba.
if [[ "$(curl -s -m 10 -o /dev/null -w '%{http_code}' "${NN_API:-https://api.nortonnunes.com.br}/v1/callapp/email" || true)" == "404" ]]; then
  echo "⚠️  O servidor ainda não tem as rotas do e-mail do app: a aba E-mail só vai aparecer depois que os arquivos PHP forem enviados."
fi

falhou=0
for arq in "${arquivos[@]}"; do
  nome="$(basename "$arq")"
  [[ -f "$arq" ]] || { echo "Não encontrado: $arq" >&2; falhou=1; continue; }
  case "$nome" in
    *.dmg)  so=macos ;;
    *.exe)  so=windows ;;
    *.deb)  so=linux ;;
    *) echo "Pulando $nome (não é instalador)"; continue ;;
  esac
  versao="$(echo "$nome" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)"
  [[ -n "$versao" ]] || { echo "Sem versão no nome: $nome" >&2; falhou=1; continue; }

  # Pasta temporária própria e o arquivo com o NOME ORIGINAL: é dele que sai o nome
  # do instalador publicado (o que a pessoa vê ao baixar).
  dir="/tmp/unifi-pub-$RANDOM$RANDOM"
  remoto="$dir/$nome"
  echo "→ $nome ($so $versao)"
  ssh -i "$chave" "$servidor" "mkdir -m 755 '$dir'"
  scp -q -i "$chave" "$arq" "$servidor:$remoto"
  if ssh -i "$chave" "$servidor" \
      "cd '$pasta' && sudo -u www-data php -- $so $versao '$remoto' ${extra[*]:-}" < scripts/publicar-no-servidor.php; then
    :
  else
    falhou=1
  fi
  ssh -i "$chave" "$servidor" "rm -rf '$dir'" || true
done
exit $falhou
