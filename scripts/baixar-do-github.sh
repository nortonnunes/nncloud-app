#!/usr/bin/env bash
# Espera o GitHub terminar os instaladores de Windows e Linux de uma versão e
# baixa os arquivos para build/instaladores/:
#   git tag nncloud-v1.3.1 && git push origin nncloud-v1.3.1   (dispara os dois)
#   scripts/baixar-do-github.sh 1.3.1
#
# Precisa do GitHub CLI com login feito uma vez: brew install gh && gh auth login
# (os arquivos das execuções só saem com login, mesmo num repositório público).
set -euo pipefail
cd "$(dirname "$0")/.."

versao="${1:-}"
[[ "$versao" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Uso: scripts/baixar-do-github.sh <versão, ex. 1.3.1>" >&2; exit 1; }
command -v gh >/dev/null || { echo "Instale o GitHub CLI: brew install gh && gh auth login" >&2; exit 1; }

repo="nortonnunes/nncloud-app"
tag="nncloud-v$versao"
mkdir -p build/instaladores

for par in "windows.yml:NN-Cloud-Windows" "linux.yml:NN-Cloud-Linux"; do
  wf="${par%%:*}"; artefato="${par##*:}"
  id=""
  # A execução aparece alguns segundos depois do push da tag.
  for _ in $(seq 1 30); do
    id="$(gh run list -R "$repo" -w "$wf" -b "$tag" -L 1 --json databaseId -q '.[0].databaseId' 2>/dev/null || true)"
    [[ -n "$id" ]] && break
    sleep 10
  done
  [[ -n "$id" ]] || { echo "Nenhuma execução de $wf para a tag $tag. A tag foi enviada (git push origin $tag)?" >&2; exit 1; }
  echo "→ $wf (execução $id) — aguardando terminar…"
  gh run watch -R "$repo" "$id" --exit-status --interval 30 >/dev/null \
    || { echo "A execução $id falhou: gh run view -R $repo $id --log-failed" >&2; exit 1; }
  gh run download -R "$repo" "$id" -n "$artefato" -D build/instaladores
done

ls -la build/instaladores | grep -E "$versao" || true
