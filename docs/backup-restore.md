# UrbanSense — backup, restauração e entrega

Objetivo: preservar o MVP validado antes da apresentação, sem atualizar imagens, modificar redes ou recriar dispositivos existentes. Execute os procedimentos em uma janela de manutenção combinada com o grupo.

## 1. O que deve ser preservado

| Camada | Artefato | Método |
|---|---|---|
| Zabbix | Hosts, itens, triggers existentes, usuários, histórico | Dump SQL + backup frio do MySQL |
| Grafana | Dashboards, usuários, fontes de dados, tokens/configuração e plugins | Volume integral com SQLite parado + JSON exportado |
| MGMT | Compose, `.env`, secrets e dados persistentes | Arquivo tar.gz, permissões preservadas |
| Imagens Docker | Versões efetivas do ambiente | IDs/digests e, opcionalmente, `docker image save` |
| PNETLab | Topologia e startup configs | Exportação ZIP + snapshots/imagens privadas |
| MikroTik | Roteamento, NAT, DHCP, firewall | Export RSC + backup binário protegido |
| Nodes IoT | Scripts e configuração de rede | Cópias dos arquivos e snapshots por node |
| Windows | Estação de acesso remoto | Snapshot/imagem privada (se necessário) |

O ZIP deste material é documentação, não contém o banco real, credenciais ou imagens da VM. Faça o backup efetivo no MGMT e no PNETLab.

## 2. Exportações rápidas (antes da manutenção)

### 2.1 Grafana

1. Abra o dashboard v1.2 que está funcionando; salve qualquer alteração pendente.
2. Use a opção **Export** no menu de compartilhamento/exportação do dashboard (ou Settings → JSON Model, conforme versão instalada).
3. Exporte o JSON com o nome `UrbanSense_Dashboard_FINAL.json`. Se disponível, habilite a opção de exportação para compartilhamento externo, para poder reassociar as fontes na importação. Preserve também uma cópia local normal caso deseje manter UIDs.
4. Guarde o arquivo em uma pasta privada de backup. O JSON fornecido neste pacote é a versão de referência, não substitui a exportação da instância atual.
5. Confira que o arquivo contém os painéis operacionais e o mapa em Coordinates.

### 2.2 Zabbix

Em Data collection → Hosts, filtre `UrbanSense-IoT`, selecione os seis hosts e exporte em YAML, se disponível. Preserve como `UrbanSense_Hosts_FINAL.yaml`. Exporte também templates personalizados, caso existam. Essas exportações são úteis para reconstrução parcial, mas **não** substituem o banco: usuários, credenciais, histórico e outras configurações não estão integralmente incluídos.

### 2.3 Registrar versões

No MGMT, como root (`su -`):

```bash
cd /opt/urbansense/grafana
docker compose -p urbansense-grafana exec grafana grafana --version
docker compose -p urbansense-grafana exec grafana grafana cli plugins ls
```

Se a CLI não estiver disponível na imagem, consulte Administration → General / Plugins, ou a página de saúde do Grafana e a interface de plugins. O script também registra IDs e digests das imagens reais, sem depender dessa CLI.

## 3. Executar backup do MGMT

### 3.1 Preparar e transferir o script

O script `backup-mgmt.sh` usa os dois projetos Compose já existentes. Ele exige Docker rootful, volumes locais padrão e diretórios originais. Não usa `down`, `prune`, não remove dados nem atualiza imagens.

Do PowerShell do computador que acessa o MGMT (a partir da pasta em que extraiu os arquivos):

```powershell
scp .\backup-mgmt.sh debian@10.10.10.254:/home/debian/
ssh debian@10.10.10.254
```

No MGMT:

```bash
su -
install -d -m 0700 /opt/urbansense/scripts
install -m 0700 /home/debian/backup-mgmt.sh /opt/urbansense/scripts/backup-mgmt.sh
bash -n /opt/urbansense/scripts/backup-mgmt.sh
```

Caso use um usuário SSH diferente, substitua `debian` e seu diretório home. Leia o script antes de executar.

### 3.2 Conferir espaço e situação

```bash
df -h /
du -sh /opt/urbansense/zabbix /opt/urbansense/grafana
docker system df
docker ps
```

A VM tinha cerca de 11,9 GB livres após a instalação inicial, mas o valor atual pode ser diferente. O backup guarda cópia SQL e física do MySQL, portanto há duplicação proposital. Certifique-se de haver espaço para ambas, volumes e, se usado, o arquivo de imagens. Não deixe o disco do MGMT lotar. Se necessário, use um armazenamento externo montado em caminho privado e `BACKUP_DIR=/caminho/privado`.

### 3.3 Executar

```bash
bash /opt/urbansense/scripts/backup-mgmt.sh
```

Para uma cópia mais completa e reprodutível, incluindo as imagens atuais (ocupa mais espaço):

```bash
bash /opt/urbansense/scripts/backup-mgmt.sh --images
```

Execute **uma** das opções, não as duas. O modo `--images` não baixa imagens novas. Ele verifica se as tags ainda correspondem aos IDs efetivamente em execução e exporta as imagens após religar os serviços. Se a verificação falhar, o backup sem imagens ainda pode ser feito; preserve os IDs/digests separadamente e não atualize o ambiente.

O script:

1. verifica serviços, mounts, volumes e imagens;
2. gera `zabbix.sql.gz` usando `mysqldump --single-transaction` (não altere schema/configuração durante o dump);
3. para Grafana, Zabbix Web, Zabbix Server e MySQL; confirma encerramento limpo do MySQL;
4. arquiva diretórios Compose, dados físicos do MySQL e volumes locais dos quatro serviços;
5. religa MySQL, espera healthy e religa os demais;
6. opcionalmente exporta imagens; valida gzip, registra estado e gera SHA256SUMS.

A pausa provoca uma lacuna de coleta, não perda dos dados já persistidos. Não desligue o MGMT durante a execução. A cópia do SQLite com Grafana parado segue a recomendação oficial de integridade. O script trata erros e tenta retomar os serviços, mas uma queda de energia, kill -9 ou falha do Docker exige intervenção manual.

### 3.4 Verificar o resultado

Use o caminho exato que o script imprimir (`BKP` abaixo é exemplo, substitua-o):

```bash
BKP=/opt/urbansense/backups/urbansense-mgmt-AAAA-MM-DD_HHMMSS-XXXXXX
cd "$BKP"
sha256sum -c SHA256SUMS
ls -lh
ls -lh volumes/
gzip -t zabbix.sql.gz
tar -tzf compose-e-dados.tar.gz | head -n 20
```

Espere todos os checksums como OK. Verifique `inventory.txt`, `images.tsv`, `mounts.tsv`, `status-zabbix.txt` e `status-grafana.txt`. Um resultado parcial sem SHA256SUMS ou com falhas não deve ser considerado backup concluído.

Confira serviços e API:

```bash
cd /opt/urbansense/zabbix
docker compose -p urbansense-zabbix ps -a
cd /opt/urbansense/grafana
docker compose -p urbansense-grafana ps
curl -fsS -H 'Content-Type: application/json-rpc' \
  -d '{"jsonrpc":"2.0","method":"apiinfo.version","params":[],"id":1}' \
  http://10.10.10.254/api_jsonrpc.php
curl -fsS http://10.10.10.254:3000/api/health
```

Verifique também visualmente o Latest data e o dashboard. `server-db-init` com Exited (0) é normal.

### 3.5 Caso os serviços não voltem automaticamente

```bash
cd /opt/urbansense/zabbix
docker compose -p urbansense-zabbix start mysql-server
docker compose -p urbansense-zabbix ps
# Aguarde mysql-server healthy; consulte os logs caso necessário.
docker compose -p urbansense-zabbix logs --tail=60 mysql-server
docker compose -p urbansense-zabbix start zabbix-server zabbix-web-apache-mysql
cd /opt/urbansense/grafana
docker compose -p urbansense-grafana start grafana
docker compose -p urbansense-grafana ps
```

Não execute `down -v`, `docker volume prune` ou exclua `zbx_env` para resolver falhas. Se um container tiver sido removido fora deste procedimento, a recuperação pode exigir `up -d --pull never` com as imagens e configurações originais. Investigue logs primeiro.

## 4. Tirar o backup do MGMT

O backup na própria VM não protege contra perda da VM ou do disco físico. Copie para outro equipamento e mantenha uma segunda cópia privada, preferencialmente criptografada. Não envie os arquivos de banco ou secrets ao GitHub.

Exemplo usando SCP (a partir do usuário root no MGMT). Isso cria uma cópia temporária adicional; confira espaço. O backup original permanece intacto. O arquivo deve ficar com modo 0600 e ser removido da área de transferência após validar a cópia. Use `BKP` já definido com o caminho correto:

```bash
umask 077
ARQ="$(basename "$BKP").tar.gz"
tar -C "$(dirname "$BKP")" -czf "/home/debian/$ARQ" "$(basename "$BKP")"
chown debian:debian "/home/debian/$ARQ"
chmod 600 "/home/debian/$ARQ"
sha256sum "/home/debian/$ARQ"
```

No PowerShell, substitua NOME pelo nome real exibido:

```powershell
scp debian@10.10.10.254:/home/debian/NOME.tar.gz .\
Get-FileHash .\NOME.tar.gz -Algorithm SHA256
```

Compare o hash com a saída do MGMT. Guarde em diretório protegido ou volume criptografado (por exemplo BitLocker/LUKS). Depois da confirmação, exclua somente a cópia temporária `/home/debian/NOME.tar.gz`. Não exclua o backup original neste passo. Se optar por transferir direto a um disco externo ou storage privado, não precisa dessa etapa intermediária.

## 5. Backup do PNETLab e dos nodes

A exportação da topologia não equivale a um backup integral de discos QEMU ou da camada gravável dos containers Docker. O PNETLab documenta exportação de startup-config e Commit/Snapshot; nomes de botões podem variar na versão 6.

1. Salve as configurações dos equipamentos que oferecem exportação de startup-config. Exporte o lab em ZIP pela interface do PNETLab. Confirme que foi baixado e contém o arquivo do laboratório e configurações exportadas.
2. No MikroTik CHR, use `/export file=UrbanSense_R1` e faça também backup binário com senha forte via interface WinBox (Files/Backup). Baixe os arquivos antes de fechar. O export sem `show-sensitive` evita expor diversas credenciais, mas mesmo assim trate-o como privado. O backup binário é para recuperação compatível, não para publicação. Registre a versão RouterOS e estado de licenciamento, sem distribuir chaves.
3. Em cada URB-01 a URB-06, salve `/opt/urbansense/urbansense_sensor.py` e eventuais scripts/configurações adicionais. Registre IP, imagem base e parâmetros do node. Se for usar Snapshot, prefira criar uma imagem separada específica do projeto/node. **Não faça Commit sobre uma imagem base compartilhada** sem planejar o impacto nos outros laboratórios.
4. Após o backup do MGMT, desligue a VM de forma ordenada se for criar snapshot/cópia de disco QEMU. Preserve os discos dependentes/base e os metadados necessários, conforme a implementação do PNETLab. Não copie arquivos QCOW2 em gravação nem presuma que um snapshot é independente da imagem base. A VM completa é uma segunda estratégia, não substitui os backups anteriores.
5. Preserve a estação Win se for necessária para a demonstração; registre como reconstruir o acesso remoto. Não compartilhe imagens privadas/licenciadas nem senhas.
6. Não use Destroy ou Wipe para testar se a configuração foi salva. Faça a validação em uma cópia isolada do lab.

Referências: [salvar configuração do lab](https://pnetlab.com/pages/documentation?slug=how-to-save-configuration-of-lab), [exportar/importar startup configuration](https://www.pnetlab.com/pages/documentation?slug=export-and-import-startup-configuration), [Commit de imagens](https://pnetlab.com/pages/documentation?slug=commit-image-docker-and-qemu).

## 6. Restauração em VM separada (teste obrigatório para validar recuperabilidade)

Nunca teste a restauração sobre o MGMT em funcionamento. Crie uma VM Debian 13 amd64 isolada, sem conexão simultânea à rede do MGMT original se for repetir o IP 10.10.10.254. Use o mesmo caminho `/opt/urbansense`, Docker/Compose compatíveis e as imagens **exatas** de origem, em especial a versão do MySQL. Configure IP, gateway e timezone de acordo com o laboratório isolado.

### 6.1 Validar e preparar

Transfira o backup para a VM de teste e extraia o arquivo externo se tiver sido criado. Defina `BKP` para a pasta com SHA256SUMS. Como root:

```bash
cd "$BKP"
sha256sum -c SHA256SUMS
# Não prossiga se houver falha.
install -d -m 0700 /opt/urbansense
```

Caso o backup inclua imagens:

```bash
gzip -dc "$BKP/images.tar.gz" | docker image load
```

Senão, recupere as imagens usando os digests de `images.tsv` e atribua a elas as tags originais registradas no mesmo arquivo. Não faça pull de `latest` esperando obter a mesma versão. Se algum digest não estiver mais disponível, obtenha uma cópia da imagem no servidor original. Compare cada ID de imagem antes de iniciar.

```bash
while IFS=$'\t' read -r project service ref imageid digests; do
  printf '%s: ' "$service"
  docker image inspect -f '{{.Id}}' "$ref"
  printf 'Esperado: %s\n' "$imageid"
done < "$BKP/images.tsv"
```

### 6.2 Restaurar diretórios e criar containers sem iniciar

Confira que `/opt/urbansense/zabbix` e `/opt/urbansense/grafana` **não existem** na VM de teste. Se existirem, pare e prepare uma VM limpa. Extraia os arquivos preservando UID/GID numéricos, permissões, ACLs e xattrs:

```bash
tar --acls --xattrs --numeric-owner -xzpf "$BKP/compose-e-dados.tar.gz" -C /opt/urbansense
cd /opt/urbansense/zabbix
docker compose -p urbansense-zabbix config -q
docker compose -p urbansense-zabbix create --pull never \
  mysql-server zabbix-server zabbix-web-apache-mysql
cd /opt/urbansense/grafana
docker compose -p urbansense-grafana config -q
docker compose -p urbansense-grafana create --pull never grafana
```

O primeiro Compose cria a rede externa compartilhada para o Grafana. Ainda não inicie nenhum container. Confira os binds em `mounts.tsv` e o caminho do MySQL; o backup físico já está restaurado se o mount era dentro dos diretórios arquivados.

### 6.3 Restaurar os volumes locais

Os nomes dos volumes anônimos podem mudar entre instalações. Use a associação **serviço + destino do mount** em `mounts.tsv` para localizar o volume correspondente na VM nova. Exemplo para Grafana (confirme os valores com docker inspect):

```bash
cd /opt/urbansense/grafana
GID=$(docker compose -p urbansense-grafana ps -aq grafana)
docker inspect -f '{{range .Mounts}}{{println .Type .Name .Destination}}{{end}}' "$GID"
docker volume inspect urbansense-grafana_grafana-data
```

Em ambiente de teste novo, para cada volume registrado no backup, determine o novo nome correspondente e o arquivo `<nome-antigo>.tar.gz` em `volumes/`. Se um volume é compartilhado entre serviços, restaure uma única vez no volume novo compartilhado. Verifique que nenhum container está executando ou usando o volume e que o volume é local padrão, recém-criado e sem dados relevantes. Arquivos padrão copiados automaticamente pela imagem podem existir; se houver qualquer dado que não seja padrão de inicialização, interrompa o teste.

```bash
# Exemplo apenas para o volume Grafana da arquitetura original:
OLD=urbansense-grafana_grafana-data
NEW=urbansense-grafana_grafana-data
MP=$(docker volume inspect -f '{{.Mountpoint}}' "$NEW")
test -d "$MP"
docker ps --filter "volume=$NEW"
ls -la "$MP"
tar --acls --xattrs --numeric-owner -xzpf "$BKP/volumes/$OLD.tar.gz" -C "$MP"
```

Repita o procedimento para os demais volumes listados. Se houver mounts diferentes, pare e ajuste a restauração antes de iniciar. Não extraia arquivos em volume de produção. O procedimento presume Docker rootful e volumes com driver local padrão, como o ambiente de origem.

### 6.4 Subir e validar

```bash
cd /opt/urbansense/zabbix
docker compose -p urbansense-zabbix up -d --pull never \
  mysql-server zabbix-server zabbix-web-apache-mysql
docker compose -p urbansense-zabbix ps -a
cd /opt/urbansense/grafana
docker compose -p urbansense-grafana up -d --pull never grafana
docker compose -p urbansense-grafana ps
```

O `server-db-init` deve reconhecer o schema existente, não deve recriar o banco. Se houver erro de versão/schema ou dados vazios, pare e investigue. Não regenere senhas, apague tabelas nem importe o dump por cima do banco físico restaurado.

Valide login, seis hosts, itens, histórico, fontes de dados, plugins, dashboard v1.2, mapa e recebimento de um valor de teste. Os simuladores devem apontar para a VM de teste apenas na rede isolada. Ao terminar, mantenha a VM de teste desligada para não conflitar com o laboratório original.

### 6.5 Alternativa: reconstrução lógica MySQL

O `zabbix.sql.gz` é uma cópia lógica adicional para recuperar o schema e os dados se o backup físico estiver inutilizável. Use apenas em uma nova instância MySQL compatível, com usuários/senhas originais provisionados e banco de destino vazio, antes de iniciar Zabbix Server/Web. O dump não contém todos os usuários globais do MySQL; estes precisam ser recriados via secrets/Compose. O MySQL físico inclui essas contas. Não combine os métodos sem planejamento.

Na nova instalação isolada, inicie somente `mysql-server`, aguarde healthy e confirme o banco vazio. Então:

```bash
cd /opt/urbansense/zabbix
set -o pipefail
gzip -dc "$BKP/zabbix.sql.gz" | docker compose -p urbansense-zabbix exec -T mysql-server sh -ec '
  export MYSQL_PWD="$(cat /run/secrets/MYSQL_ROOT_PASSWORD)"
  exec mysql -uroot
'
```

Valide sucesso antes de iniciar Zabbix. Esta alternativa pressupõe credenciais originais, schema compatível e inicialização correta do MySQL. O backup do Grafana permanece necessário.

## 7. Checklist de entrega

- [ ] JSON FINAL do Grafana exportado e guardado.
- [ ] YAML dos hosts e templates personalizados exportado.
- [ ] Backup MGMT concluído, SHA256SUMS OK.
- [ ] Zabbix, Grafana e simuladores operacionais após a manutenção.
- [ ] Cópia externa verificada pelo hash.
- [ ] Lab ZIP e configurações do MikroTik preservados.
- [ ] Scripts de todos os nodes e snapshots/imagens necessários preservados.
- [ ] Restauração em VM isolada testada.
- [ ] Cenários de falha e recuperação registrados para a apresentação.
- [ ] Documentação revisada pelo grupo.

### Registro de backup

| Campo | Preencher |
|---|---|
| Data/hora e responsável | |
| Caminho local do backup | |
| Local externo protegido | |
| Tamanho total | |
| Checksums verificados | |
| Restauração testada (data/resultado) | |
| Observações | |

## 8. Referências

- [Grafana — Back up Grafana](https://grafana.com/docs/grafana/latest/administration/back-up-grafana/)
- [Docker — volumes e backup](https://docs.docker.com/engine/storage/volumes/)
- [MySQL — mysqldump](https://dev.mysql.com/doc/refman/8.4/en/mysqldump.html)
- [Zabbix Docker — configuração oficial de banco](https://github.com/zabbix/zabbix-docker/blob/7.0/compose_databases.yaml)

**Validação:** o script foi elaborado para a configuração observada, com verificação sintática Bash. Não foi executado no MGMT real; a disponibilidade de espaço, mounts, versões, tempo de pausa e restauração precisam ser confirmados localmente. O sucesso de um checksum garante integridade do arquivo, não a capacidade de restauração.
