#!/usr/bin/env bash
# Publica instaladores do NN Cloud no NN Conecta, a partir deste Mac:
#   scripts/publicar.sh build/instaladores/*1.3.1*
#
# Para cada arquivo: descobre o sistema e a versão pelo nome, copia para o /tmp do
# servidor e roda nele o scripts/publicar-no-servidor.php (o mesmo caminho da tela
# Sistema → NN Cloud → Aplicativo). Versão já publicada é pulada; --forcar troca.
#
# Nomes reconhecidos (os que os scripts de empacotar geram):
#   NN-Cloud-1.3.1.dmg                 → macOS
#   NN-Cloud-1.3.1-Windows.exe         → Windows
#   nncloud_1.3.1_amd64.deb            → Linux (.deb)
#   NN-Cloud-1.3.1-linux-x64.tar.gz    → Linux (.tar.gz)
#
# Ambiente (opcional): NN_SERVIDOR (ubuntu@52.67.111.122), NN_SSH_KEY (~/.ssh/nnconecta),
# NN_PASTA (/var/www/noc.nortonnunes.com.br), NN_USUARIO (e-mail de quem publica;
# sem ele, o gerente do drive dos instaladores).
set -euo pipefail
cd "$(dirname "$0")/.."

servidor="${NN_SERVIDOR:-ubuntu@52.67.111.122}"
chave="${NN_SSH_KEY:-$HOME/.ssh/nnconecta}"
pasta="${NN_PASTA:-/var/www/noc.nortonnunes.com.br}"
extra=()
[[ -n "${NN_USUARIO:-}" ]] && extra+=("--usuario=${NN_USUARIO}")

arquivos=()
for a in "$@"; do
  if [[ "$a" == "--forcar" ]]; then extra+=("--forcar"); else arquivos+=("$a"); fi
done
[[ ${#arquivos[@]} -gt 0 ]] || { echo "Uso: scripts/publicar.sh [--forcar] <arquivo>..." >&2; exit 1; }

falhou=0
for arq in "${arquivos[@]}"; do
  nome="$(basename "$arq")"
  [[ -f "$arq" ]] || { echo "Não encontrado: $arq" >&2; falhou=1; continue; }
  case "$nome" in
    *.dmg|*.pkg)           so=macos ;;
    *.exe|*.msi)           so=windows ;;
    *.deb|*.tar.gz|*.tgz)  so=linux ;;
    *) echo "Pulando $nome (não é instalador)"; continue ;;
  esac
  versao="$(echo "$nome" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)"
  [[ -n "$versao" ]] || { echo "Sem versão no nome: $nome" >&2; falhou=1; continue; }

  # Pasta temporária própria e o arquivo com o NOME ORIGINAL: é dele que sai o nome
  # do instalador publicado (o que a pessoa vê ao baixar).
  dir="/tmp/nncloud-pub-$RANDOM$RANDOM"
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
