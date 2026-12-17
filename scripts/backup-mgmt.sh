#!/usr/bin/env bash
# UrbanSense MVP — backup local do MGMT (Debian, Docker rootful).
set -Eeuo pipefail
umask 077
BASE=/opt/urbansense
DEST=${BACKUP_DIR:-$BASE/backups}
WITH_IMAGES=0
case ${1:-} in '') ;; --images) WITH_IMAGES=1;; *) echo 'Uso: bash backup-mgmt.sh [--images]' >&2; exit 2;; esac
[[ $EUID == 0 ]] || { echo 'Execute como root.' >&2; exit 1; }
Z=(docker compose --project-directory "$BASE/zabbix" --env-file "$BASE/zabbix/.env" -f "$BASE/zabbix/compose.yaml" -p urbansense-zabbix)
G=(docker compose --project-directory "$BASE/grafana" -f "$BASE/grafana/compose.yaml" -p urbansense-grafana)
fail(){ echo "ERRO: $*" >&2; exit 1; }
command -v docker >/dev/null; docker info >/dev/null
[[ -d $BASE/zabbix && -f $BASE/grafana/compose.yaml ]] || fail 'Diretorios Compose nao encontrados.'
install -d -m 0700 "$DEST"
DEST=$(realpath "$DEST")
case "$DEST/" in "$BASE/zabbix/"*|"$BASE/grafana/"*) fail 'Destino dentro dos dados de origem.';; esac
BKP=$(mktemp -d "$DEST/urbansense-mgmt-$(date +%F_%H%M%S)-XXXXXX")
mkdir "$BKP/volumes"
echo "Backup: $BKP"
echo 'Espaco disponivel e tamanho dos diretorios (verifique antes de executar):'
df -h "$BKP"; du -sh "$BASE/zabbix" "$BASE/grafana"
: > "$BKP/mounts.tsv"; : > "$BKP/images.tsv"
# Inventario sem exportar variaveis de ambiente ou senhas ao terminal.
for spec in 'zabbix mysql-server' 'zabbix zabbix-server' 'zabbix zabbix-web-apache-mysql' 'grafana grafana'; do
  read -r project service <<< "$spec"
  if [[ $project == zabbix ]]; then C=("${Z[@]}"); else C=("${G[@]}"); fi
  id=$("${C[@]}" ps -q "$service")
  [[ -n $id && $(docker inspect -f '{{.State.Running}}' "$id") == true ]] || fail "$service nao esta em execucao."
  ref=$(docker inspect -f '{{.Config.Image}}' "$id")
  imageid=$(docker inspect -f '{{.Image}}' "$id")
  digests=$(docker image inspect -f '{{join .RepoDigests ","}}' "$imageid")
  printf '%s\t%s\t%s\t%s\t%s\n' "$project" "$service" "$ref" "$imageid" "$digests" >> "$BKP/images.tsv"
  while IFS=$'\t' read -r typ src dst name; do
    [[ -n $typ ]] || continue
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$project" "$service" "$typ" "$src" "$dst" "$name" >> "$BKP/mounts.tsv"
    if [[ $typ == bind ]]; then
      case "$src" in "$BASE/zabbix/"*|"$BASE/grafana/"*|/etc/localtime|/etc/timezone) ;; *) fail "Bind mount fora do escopo: $src";; esac
    elif [[ $typ == volume ]]; then
      [[ $(docker volume inspect -f '{{.Driver}}' "$name") == local ]] || fail "Volume nao local: $name"
      [[ $(docker volume inspect -f '{{json .Options}}' "$name") == null || $(docker volume inspect -f '{{json .Options}}' "$name") == '{}' ]] || fail "Volume com opcoes especiais: $name"
    elif [[ $typ != tmpfs ]]; then fail "Tipo de mount nao previsto: $typ"; fi
  done < <(docker inspect -f '{{range .Mounts}}{{printf "%s\t%s\t%s\t%s\n" .Type .Source .Destination .Name}}{{end}}' "$id")
  if [[ $WITH_IMAGES == 1 ]]; then
    [[ $(docker image inspect -f '{{.Id}}' "$ref") == "$imageid" ]] || fail "A tag $ref mudou desde a criacao do container. Preserve o ID manualmente."
  fi
done
# Confirma que a persistencia do MySQL e Grafana esta coberta.
awk -F '\t' '$2=="mysql-server" && $5=="/var/lib/mysql" && ($3=="bind" || $3=="volume"){ok=1} END{exit !ok}' "$BKP/mounts.tsv" || fail 'Persistencia MySQL nao identificada.'
awk -F '\t' '$2=="grafana" && $5=="/var/lib/grafana" && ($3=="bind" || $3=="volume"){ok=1} END{exit !ok}' "$BKP/mounts.tsv" || fail 'Persistencia Grafana nao identificada.'
{
  date -Is; hostname; cat /etc/os-release; uname -m; ip -br addr; ip route
  docker version; docker compose version; docker ps -a
  git -C "$BASE/zabbix" rev-parse HEAD || true
} > "$BKP/inventory.txt"
# SQL logico em execucao; nao altere schema/configuracao durante o dump.
echo 'Exportando banco zabbix...'
"${Z[@]}" exec -T mysql-server sh -ec '
  export MYSQL_PWD="$(cat /run/secrets/MYSQL_ROOT_PASSWORD)"
  exec mysqldump -uroot --single-transaction --quick --no-tablespaces \
    --set-gtid-purged=OFF --routines --events --triggers --databases zabbix
' | gzip -c > "$BKP/zabbix.sql.gz"
gzip -t "$BKP/zabbix.sql.gz"
# Backup frio: pausa somente os quatro servicos, nao os nodes do PNETLab.
paused=0
resume(){
  local mysql_id state i
  echo 'Reiniciando servicos originais...'
  "${Z[@]}" start mysql-server || return 1
  mysql_id=$("${Z[@]}" ps -q mysql-server) || return 1
  for ((i=0;i<120;i++)); do
    state=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$mysql_id") || return 1
    [[ $state == healthy ]] && break
    sleep 2
  done
  [[ $state == healthy ]] || { echo 'MySQL nao ficou healthy; verifique logs.' >&2; return 1; }
  "${Z[@]}" start zabbix-server zabbix-web-apache-mysql || return 1
  "${G[@]}" start grafana || return 1
  paused=0
}
cleanup(){ local rc=$?; trap - EXIT; if [[ $paused == 1 ]]; then resume || { echo 'Falha ao religar; siga o procedimento manual do guia.' >&2; rc=1; }; fi; if ((rc)); then echo "Backup incompleto/nao confirmado: $BKP" >&2; fi; exit "$rc"; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
paused=1
"${G[@]}" stop -t 120 grafana
"${Z[@]}" stop -t 120 zabbix-web-apache-mysql zabbix-server
"${Z[@]}" stop -t 120 mysql-server
mysql_id=$("${Z[@]}" ps -aq mysql-server)
[[ $(docker inspect -f '{{.State.ExitCode}}' "$mysql_id") == 0 ]] || fail 'MySQL nao encerrou normalmente; nao arquivar dados fisicos.'
for spec in 'zabbix mysql-server' 'zabbix zabbix-server' 'zabbix zabbix-web-apache-mysql' 'grafana grafana'; do
  read -r project service <<< "$spec"
  if [[ $project == zabbix ]]; then C=("${Z[@]}"); else C=("${G[@]}"); fi
  [[ $(docker inspect -f '{{.State.Running}}' "$("${C[@]}" ps -aq "$service")") == false ]] || fail "Ainda executando: $service"
done
echo 'Arquivando configuracoes e dados frios...'
tar --acls --xattrs --numeric-owner -C "$BASE" -czf "$BKP/compose-e-dados.tar.gz" zabbix grafana
while IFS= read -r volume; do
  [[ -n $volume ]] || continue
  [[ -z $(docker ps -q --filter "volume=$volume") ]] || fail "Volume em uso: $volume"
  mountpoint=$(docker volume inspect -f '{{.Mountpoint}}' "$volume")
  [[ -d $mountpoint ]] || fail "Mountpoint indisponivel: $volume"
  tar --acls --xattrs --numeric-owner -C "$mountpoint" -czf "$BKP/volumes/$volume.tar.gz" .
done < <(awk -F '\t' '$3=="volume"{print $6}' "$BKP/mounts.tsv" | sort -u)
resume || fail 'Falha ao reiniciar servicos.'
if [[ $WITH_IMAGES == 1 ]]; then
  echo 'Salvando imagens (servicos ja religados)...'
  mapfile -t refs < <(cut -f3 "$BKP/images.tsv" | sort -u)
  docker image save "${refs[@]}" | gzip -c > "$BKP/images.tar.gz"
fi
# Valida integridade dos arquivos e gera checksums; nao equivale a testar restore.
while IFS= read -r -d '' f; do gzip -t "$f"; done < <(find "$BKP" -type f -name '*.gz' -print0)
tar -tzf "$BKP/compose-e-dados.tar.gz" >/dev/null
"${Z[@]}" ps -a > "$BKP/status-zabbix.txt"
"${G[@]}" ps -a > "$BKP/status-grafana.txt"
(cd "$BKP"; find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS; sha256sum -c SHA256SUMS)
echo "Backup local concluido: $BKP"
echo 'Copie para armazenamento externo protegido e teste restauracao em outra VM.'
