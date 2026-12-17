# UrbanSense — Guia de instalação do MGMT

**Projeto:** UrbanSense — PPGTIC/UFSC · Gestão e Inovação  
**Ambiente:** PNETLab 6 · Debian 13 (Trixie)  
**Versão do guia:** 1.0 — 27/11/2026

## 1. Objetivo

Implantar a infraestrutura mínima de monitoramento do UrbanSense, utilizando tecnologias prontas, para que o grupo possa concentrar esforços na demonstração do produto: um painel de gestão de serviços urbanos sobre o mapa de Sombrio/SC.

A implantação utiliza o Docker Compose oficial do Zabbix e um pequeno Compose separado para o Grafana. Não será necessário instalar Apache, PHP ou MySQL diretamente no Debian, desenvolver Dockerfiles, configurar Kubernetes ou implantar um proxy reverso.

### Arquitetura

```text
PNETLab — rede 10.10.10.0/24
  URB-01 ... URB-06 ── ICMP / SNMP ──┐
  Win (estação de acesso do grupo)   │
                                     ▼
  MGMT — 10.10.10.254 — Debian 13 + Docker
  ┌─────────────────────────────────────────────┐
  │ Projeto Compose: urbansense-zabbix           │
  │   Zabbix Server 7.0 ──┐                     │
  │                        ├── MySQL 8.4        │
  │   Zabbix Web (Apache) ─┘                    │
  │          ▲                                  │
  │          │ API — rede Docker frontend       │
  │          │                                  │
  │ Projeto Compose: urbansense-grafana          │
  │   Grafana OSS + SQLite + plugin Zabbix      │
  └─────────────────────────────────────────────┘
```

| Serviço | Acesso |
|---|---|
| SSH do MGMT | `10.10.10.254:22` |
| Zabbix Web | `http://10.10.10.254/` |
| Grafana | `http://10.10.10.254:3000/` |
| Zabbix Server | TCP 10051 (agentes ativos/trapper, se usados) |
| MySQL | TCP 3306, somente na rede interna do Docker |
| API interna do Zabbix | `http://zabbix-web-apache-mysql:8080/api_jsonrpc.php` |

A porta 80 pressupõe que esteja livre. Se não estiver, o guia indica a alternativa 8081. O Compose oficial também publica a porta 8443 do Apache; isso não significa que HTTPS esteja configurado ou validado.

## 2. Preparar o Debian 13

### 2.1. Acessar por SSH

No computador administrativo, substitua `usuario` pelo usuário real do MGMT:

```bash
ssh usuario@10.10.10.254
```

Todos os comandos seguintes são executados **no MGMT**, como root. Utilize `sudo -i` se seu usuário tiver sudo, ou `su -` caso utilize a senha do root. Não é necessário adicionar usuários ao grupo `docker`, que concede privilégios equivalentes aos de root.

```bash
sudo -i
```

### 2.2. Conferir o ambiente

```bash
cat /etc/os-release
dpkg --print-architecture
ip -br addr
ip route
free -h
df -h /
ss -lntup
ping -c 3 10.10.10.11
getent hosts download.docker.com
```

Confirme Debian 13 (`trixie`), arquitetura `amd64` (esperada para esta VM), IP `10.10.10.254/24`, rota padrão, acesso à Internet, resolução DNS e alcance dos dispositivos. As portas 80, 3000, 8443 e 10051 precisam estar livres para a configuração proposta.

Dimensionamento inicial sugerido: 2 vCPU, 4 GB de RAM e 40 GB de disco. São estimativas para seis dispositivos, não requisitos oficiais. Se houver menos recursos, acompanhe o uso durante a inicialização do MySQL.

### 2.3. Atualizar o sistema e instalar utilitários

```bash
apt update
apt upgrade -y
apt install -y ca-certificates curl git openssl nano
```

Se houver atualização de kernel que exija reinicialização, reinicie em uma janela adequada e reconecte por SSH antes de continuar.

## 3. Instalar o Docker Engine e o Docker Compose

Usaremos o repositório oficial do Docker, que suporta Debian 13. Não instalaremos o antigo `docker-compose` separado: o comando moderno é `docker compose`.

### 3.1. Verificar instalações anteriores

```bash
dpkg -l docker.io docker-compose docker-doc docker-buildx podman-docker containerd runc 2>/dev/null
```

Se não houver pacotes conflitantes instalados, prossiga. Se houver uma instalação anterior, verifique se existem containers ou dados importantes antes de remover pacotes. A documentação oficial indica remover os pacotes conflitantes; não execute a remoção indiscriminadamente em um servidor que já hospede outras aplicações.

### 3.2. Adicionar a chave e o repositório oficial

```bash
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/debian/gpg \
  -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc

cat > /etc/apt/sources.list.d/docker.sources <<EOF_REPO
Types: deb
URIs: https://download.docker.com/linux/debian
Suites: trixie
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF_REPO

apt update
```

### 3.3. Instalar os componentes

```bash
apt install -y docker-ce docker-ce-cli containerd.io \
  docker-buildx-plugin docker-compose-plugin

systemctl enable --now docker
```

### 3.4. Validar o Docker

```bash
docker version
docker compose version
systemctl is-active docker
docker run --rm hello-world
```

O último comando deve apresentar `Hello from Docker!`. Isso confirma que o Docker consegue baixar uma imagem e iniciar um container.

## 4. Instalar o Zabbix 7.0 LTS com Apache e MySQL

### 4.1. Obter o Compose oficial

A branch `7.0` do repositório oficial contém os arquivos Compose, as variáveis de ambiente e a configuração de inicialização do banco. Não é necessário escrever um Compose completo do Zabbix.

```bash
install -d -m 0700 /opt/urbansense
cd /opt/urbansense

git clone --depth 1 --branch 7.0 \
  https://github.com/zabbix/zabbix-docker.git zabbix

cd /opt/urbansense/zabbix
ls -la
git rev-parse HEAD
```

Guarde o hash do commit para documentar a instalação. O diretório pai restrito a root protege os arquivos locais de credenciais; não publique esse clone modificado no GitHub.

> Estes passos pressupõem uma instalação nova. Se o diretório já existir, não repita o clone nem regenere as senhas de uma instalação em uso.

### 4.2. Configurar o MySQL e a porta do Apache

```bash
nano .env
```

Localize as variáveis existentes e ajuste somente estas linhas, sem duplicá-las:

```dotenv
OS=alpine
ZBX_VERSION=7.0
MYSQL_IMAGE=mysql
MYSQL_IMAGE_TAG=8.4
ZABBIX_WEB_APACHE_HTTP_PORT=80
```

Mantenha `ZBX_IMAGE_TAG` com sua expressão original e `RESTART_POLICY=unless-stopped`. As versões atualizadas do Zabbix 7.0 suportam MySQL 8.4; o repositório consultado usa MySQL 8.0 como padrão, por isso a alteração explícita para 8.4 LTS é necessária. Não altere uma instalação MySQL existente sem planejar uma migração.

Se a porta 80 estiver ocupada, use `ZABBIX_WEB_APACHE_HTTP_PORT=8081` e acesse o Zabbix externamente com `:8081`. A porta interna do Apache permanece 8080.

Confira também as sub-redes Docker declaradas no `.env` (172.16.238.0/24, 172.16.239.0/24 e 172.16.240.0/24 no repositório consultado). Se houver sobreposição com redes ou VPNs existentes, escolha outras faixas privadas livres antes de subir os serviços. Nenhuma delas deve coincidir com a rede IoT ou a rede doméstica.

### 4.3. Configurar as credenciais do MySQL

O Compose oficial armazena os dados de autenticação em arquivos dentro de `env_vars/`, montados como secrets nos containers. Para uma instalação nova, gere senhas aleatórias distintas:

```bash
cd /opt/urbansense/zabbix
printf '%s' 'zabbix' > env_vars/.MYSQL_USER
printf '%s' 'root' > env_vars/.MYSQL_ROOT_USER
openssl rand -hex 24 | tr -d '\n' > env_vars/.MYSQL_PASSWORD
openssl rand -hex 24 | tr -d '\n' > env_vars/.MYSQL_ROOT_PASSWORD
chmod 644 env_vars/.MYSQL_USER env_vars/.MYSQL_ROOT_USER \
  env_vars/.MYSQL_PASSWORD env_vars/.MYSQL_ROOT_PASSWORD
```

Os arquivos precisam ser legíveis pelos processos não root dos containers, pois o Compose monta os secrets baseados em arquivos. O diretório `/opt/urbansense` está com modo 0700 para restringir o acesso no host. Não exiba ou compartilhe essas senhas; guarde-as em backup protegido. Não execute novamente este bloco depois de inicializar o MySQL.

### 4.4. Configurar o nome e o fuso horário

```bash
cat > env_vars/.env_web_override <<'EOF_WEB'
ZBX_SERVER_NAME=UrbanSense
PHP_TZ=America/Sao_Paulo
EOF_WEB
```

### 4.5. Baixar e iniciar somente os serviços necessários

```bash
cd /opt/urbansense/zabbix

docker compose -p urbansense-zabbix config -q

docker compose -p urbansense-zabbix up -d \
  mysql-server zabbix-server zabbix-web-apache-mysql
```

A seleção explícita do frontend Apache é importante: o Compose padrão inicia o Nginx. Não use `--profile all`, pois isso pode ativar componentes dispensáveis.

O Compose também inicia `server-db-init`, um container temporário que prepara o banco. Ele deve terminar com código 0. Não é um quinto serviço permanente.

### 4.6. Conferir a inicialização

```bash
docker compose -p urbansense-zabbix ps -a

docker compose -p urbansense-zabbix logs --tail=80 mysql-server

docker compose -p urbansense-zabbix logs --tail=80 server-db-init

docker compose -p urbansense-zabbix logs --tail=80 zabbix-server

docker compose -p urbansense-zabbix logs --tail=80 zabbix-web-apache-mysql
```

Resultado esperado:

| Serviço | Estado esperado |
|---|---|
| mysql-server | Running / healthy |
| server-db-init | Exited (0) |
| zabbix-server | Running |
| zabbix-web-apache-mysql | Running / healthy |

A criação inicial das tabelas pode demorar. Se o comando retornar erro, consulte os logs antes de tentar novamente. Não apague o banco para solucionar um erro sem identificar sua causa.

### 4.7. Primeiro acesso ao Zabbix

No navegador do Windows do laboratório, abra `http://10.10.10.254/` (ou `http://10.10.10.254:8081/`, se tiver alterado a porta).

Credenciais iniciais padrão:

- Usuário: `Admin` (A maiúsculo)
- Senha: `zabbix`

Altere imediatamente a senha de Admin pelo perfil de usuário. Confira se o dashboard informa que o Zabbix Server está em execução. O host padrão `Zabbix server` pode indicar agente indisponível, pois não instalamos um agente local; isso não impede o monitoramento ICMP dos dispositivos urbanos.

## 5. Instalar o Grafana OSS

O Grafana utilizará seu SQLite integrado, persistido em um volume Docker. Ele consultará os dados pela API do Zabbix, sem acesso direto ao MySQL.

### 5.1. Criar um Compose mínimo

A rede `urbansense-zabbix_frontend` foi criada pelo Compose oficial. Vamos reutilizá-la para que o Grafana acesse o Apache pelo DNS interno do Docker.

```bash
docker network inspect urbansense-zabbix_frontend --format '{{.Name}}'
mkdir -p /opt/urbansense/grafana
cd /opt/urbansense/grafana
nano compose.yaml
```

Cole o conteúdo a seguir:

```yaml
services:
  grafana:
    image: grafana/grafana:latest
    restart: unless-stopped
    ports:
      - "10.10.10.254:3000:3000"
    environment:
      TZ: America/Sao_Paulo
    volumes:
      - grafana-data:/var/lib/grafana
    networks:
      - zabbix-frontend

volumes:
  grafana-data:

networks:
  zabbix-frontend:
    external: true
    name: urbansense-zabbix_frontend
```

A tag `latest` é usada apenas para a primeira instalação estável; registre a imagem efetivamente baixada e não execute `pull` ou atualizações antes da apresentação. A documentação atual do plugin exige Grafana 11.6 ou superior.

### 5.2. Iniciar o Grafana

```bash
cd /opt/urbansense/grafana
docker compose -p urbansense-grafana config -q
docker compose -p urbansense-grafana up -d
docker compose -p urbansense-grafana ps
docker compose -p urbansense-grafana logs --tail=60 grafana
```

### 5.3. Primeiro acesso ao Grafana

Abra `http://10.10.10.254:3000/` no Windows do laboratório.

- Usuário inicial: `admin`
- Senha inicial: `admin`

Defina uma senha forte ao entrar pela primeira vez. A base SQLite, as configurações e os plugins ficam no volume `grafana-data`.

### 5.4. Instalar o plugin Zabbix

No Grafana, acesse **Administration → Plugins and data → Plugins**, procure **Zabbix** (ID `alexanderzobnin-zabbix-app`) e clique em **Install**. Se já estiver instalado, não repita a instalação.

Alternativa por CLI, caso a instalação pela interface não funcione:

```bash
cd /opt/urbansense/grafana
docker compose -p urbansense-grafana exec grafana \
  grafana cli plugins install alexanderzobnin-zabbix-app
```

Após a instalação (por qualquer método), reinicie o Grafana:

```bash
docker compose -p urbansense-grafana restart grafana
```

Na página do plugin, clique em **Enable** se necessário. A instalação e a ativação são etapas distintas. Não é necessário permitir plugins não assinados.

## 6. Integrar o Grafana ao Zabbix

### 6.1. Criar uma credencial de leitura no Zabbix

No Zabbix, usando o administrador:

1. Em **Data collection → Host groups**, crie `UrbanSense-IoT`, que será utilizado nos dispositivos.
2. Em **Users → User groups**, crie um grupo `UrbanSense-Visualizacao`. Na aba de permissões de hosts, conceda **Read** ao grupo `UrbanSense-IoT`.
3. Em **Users → Users**, crie `grafana-reader`, associe ao grupo anterior, defina uma senha forte e atribua uma role do tipo `User` com acesso à API (por exemplo, a role padrão User, se a API estiver habilitada).
4. Em **Users → API tokens**, crie um token associado ao usuário `grafana-reader`. Defina uma validade que cubra a apresentação e copie o token para um local seguro; ele não será exibido novamente.

Não utilize a conta Admin do Zabbix para integrar o Grafana. O usuário de leitura só visualizará os hosts para os quais recebeu permissões.

### 6.2. Configurar o data source

No Grafana, acesse **Connections → Add new connection → Zabbix → Add new data source**.

| Campo | Valor |
|---|---|
| Name | `UrbanSense-Zabbix` |
| URL | `http://zabbix-web-apache-mysql:8080/api_jsonrpc.php` |
| Auth type (Zabbix Connection) | API token |
| API Token | Token criado no Zabbix |
| Direct DB Connection | Desabilitado |

Clique em **Save & test**. O Grafana deve identificar a API do Zabbix. Como os containers compartilham a rede frontend, não é necessário usar `localhost` nem publicar o MySQL. Não confunda a porta interna 8080 com a porta HTTP do MGMT.

### 6.3. Testar a API independentemente do Grafana

No MGMT (adapte a porta se necessário):

```bash
curl -fsS -H 'Content-Type: application/json-rpc' \
  -d '{"jsonrpc":"2.0","method":"apiinfo.version","params":[],"id":1}' \
  http://10.10.10.254/api_jsonrpc.php
```

A resposta esperada inclui `result` com a versão `7.0.x`. Esse teste não exige autenticação; ele confirma o endpoint, mas não as permissões do token.

## 7. Validar o monitoramento de um dispositivo

Antes de cadastrar todos os dispositivos, valide somente o URB-01.

1. No Zabbix, vá a **Data collection → Hosts → Create host**.
2. Defina o nome `URB-01`, o grupo `UrbanSense-IoT` e associe o template `ICMP Ping` (procure pelo nome na lista de templates).
3. Adicione uma interface do tipo Agent com endereço IP `10.10.10.11`, porta 10050. Neste teste, a interface fornece o endereço para o template ICMP; não exige que o agente esteja instalado ou que a porta esteja aberta.
4. Salve e aguarde a coleta, conforme o intervalo do template.
5. Em **Monitoring → Latest data**, filtre por URB-01 e confirme que `ICMP ping` recebe valor 1 quando o nó está acessível.
6. No Grafana, abra **Explore**, selecione `UrbanSense-Zabbix` e consulte a métrica ICMP do URB-01. Deve aparecer o histórico coletado.
7. Desligue apenas o URB-01 no PNETLab, aguarde a coleta e os critérios da trigger, e verifique a mudança de estado. Religue o dispositivo e observe a recuperação.

Após validar, repita para os demais:

| Host | IP |
|---|---|
| URB-01 | 10.10.10.11 |
| URB-02 | 10.10.10.12 |
| URB-03 | 10.10.10.13 |
| URB-04 | 10.10.10.14 |
| URB-05 | 10.10.10.15 |
| URB-06 | 10.10.10.16 |

O ICMP comprova disponibilidade de rede, não funcionamento dos serviços urbanos. As métricas operacionais simuladas por SNMP serão adicionadas em outra etapa.

## 8. Operação e diagnóstico

Execute os comandos no diretório correspondente, mantendo o nome do projeto com `-p`.

```bash
cd /opt/urbansense/zabbix
docker compose -p urbansense-zabbix ps -a
docker compose -p urbansense-zabbix logs -f --tail=50 zabbix-server
# Ctrl+C encerra somente o acompanhamento dos logs
```

```bash
cd /opt/urbansense/grafana
docker compose -p urbansense-grafana ps
docker compose -p urbansense-grafana restart grafana
```

Visão geral:

```bash
docker ps -a
docker stats --no-stream
docker system df
```

| Sintoma | O que verificar |
|---|---|
| Docker não baixa imagens | DNS, gateway, NAT do MikroTik e acesso HTTPS à Internet |
| Erro de porta em uso | `ss -lntup`; altere a porta publicada conflitante |
| MySQL não inicializa | Logs do MySQL, espaço em disco, memória e secrets |
| Inicialização do banco falha | Logs de `server-db-init`; confira credenciais e versão do banco |
| Zabbix Web não abre | Logs do Apache, porta publicada, banco e conectividade do Windows |
| Grafana não encontra a API | Nome da rede externa, URL interna, estado do Apache e teste `apiinfo.version` |
| API responde, mas falha autenticação | Token, validade, role e permissões; confira também o encaminhamento do header Authorization no Apache (ver referência de problemas conhecidos) |
| Grafana não mostra hosts | Permissões do usuário sobre `UrbanSense-IoT` e coleta no Zabbix |
| ICMP falha no Zabbix | Teste no Debian e no container, rotas e firewall; examine erros de permissão do fping nos logs |

Para conferir alcance a partir do servidor Zabbix, se necessário:

```bash
cd /opt/urbansense/zabbix
docker compose -p urbansense-zabbix exec zabbix-server fping -c 3 10.10.10.11
```

Não execute containers com `--privileged` para resolver problemas de ICMP. Diagnostique primeiro a conectividade e as capacidades necessárias.

## 9. Persistência, backup e estabilidade

O diretório `/opt/urbansense/zabbix/zbx_env/` contém dados persistentes, inclusive os arquivos MySQL. O Grafana usa o volume `urbansense-grafana_grafana-data`. Reiniciar ou recriar um container preserva esses dados, desde que os respectivos caminhos e volumes permaneçam intactos.

### Backup simples antes da apresentação

Exporte os dashboards do Grafana em JSON pela interface e mantenha uma cópia segura da configuração. Para um backup frio de todo o ambiente, faça em uma janela em que o monitoramento possa parar:

```bash
install -d -m 0700 /opt/urbansense/backups
BKP=/opt/urbansense/backups/$(date +%F_%H%M%S)
mkdir -m 0700 "$BKP"

cd /opt/urbansense/grafana
docker compose -p urbansense-grafana stop grafana
GRAFANA_ID=$(docker compose -p urbansense-grafana ps -aq grafana)
docker cp "$GRAFANA_ID:/var/lib/grafana" "$BKP/grafana-data"
cp compose.yaml "$BKP/grafana-compose.yaml"

cd /opt/urbansense/zabbix
docker compose -p urbansense-zabbix stop zabbix-web-apache-mysql zabbix-server mysql-server
# Com o banco parado, copiar os arquivos é consistente.
tar -C /opt/urbansense -czf "$BKP/zabbix.tar.gz" zabbix

docker compose -p urbansense-zabbix up -d \
  mysql-server zabbix-server zabbix-web-apache-mysql
cd /opt/urbansense/grafana
docker compose -p urbansense-grafana start grafana
```

Se algum comando falhar, investigue e religue os serviços antes de encerrar a manutenção. Confirme que o backup existe e copie-o para armazenamento seguro fora do MGMT. O backup contém dados e credenciais; não publique no GitHub. A restauração requer as versões compatíveis dos serviços, os volumes e permissões corretas; deve ser testada em ambiente separado antes de ser considerada confiável. O backup acima não substitui uma estratégia de produção.

Registre as imagens e seus digests após a validação:

```bash
docker image ls --digests
git -C /opt/urbansense/zabbix rev-parse HEAD
```

Não faça atualizações de imagens ou plugins imediatamente antes da apresentação. Para uma reprodução futura, substitua as tags flutuantes por versões ou digests efetivamente validados, juntamente com o commit oficial utilizado.

**Atenção:** não execute `docker compose down -v`, `docker volume prune` ou apague `zbx_env` sem verificar os dados e os backups. Não remova a rede frontend do Zabbix enquanto o Grafana estiver conectado. Para interromper temporariamente os serviços, prefira `stop`.

## 10. Segurança mínima do laboratório

- Mantenha a rede IoT isolada da rede doméstica no MikroTik. NAT não substitui regras de firewall.
- Não encaminhe portas de Zabbix, Grafana, MySQL, SSH ou RDP diretamente para a Internet. Utilize a estação Windows já prevista ou acesso remoto protegido.
- O Compose oficial publica algumas portas em todas as interfaces do MGMT. Verifique as regras de firewall e as redes que conseguem alcançar o servidor. O Docker pode contornar regras de filtragem convencionais em portas publicadas; consulte a documentação de firewall do Docker.
- HTTP sem TLS é aceitável apenas para esta PoC em uma rede controlada; não oferece criptografia para senhas ou tokens. Se o ambiente deixar de ser restrito, utilize HTTPS e controles adicionais.
- Altere as senhas iniciais, utilize contas individuais quando possível e mantenha as credenciais fora do repositório público.

## 11. Checklist de conclusão

- [ ] Debian 13 com acesso à Internet e aos nós IoT.
- [ ] Docker Engine e Compose instalados e funcionando.
- [ ] MySQL 8.4 inicializado; `server-db-init` concluído com código 0.
- [ ] Zabbix 7.0 LTS com Apache acessível pelo Windows.
- [ ] Grafana OSS acessível, com dados persistentes em SQLite.
- [ ] Senhas padrão alteradas e credencial de leitura criada.
- [ ] Plugin Zabbix instalado, ativado e data source testado.
- [ ] Métrica ICMP validada no Zabbix e no Grafana.
- [ ] Falha e recuperação controladas de um nó demonstradas.
- [ ] Backup realizado e versões registradas.

Ao concluir, a infraestrutura mínima estará pronta para a próxima fase: cadastrar os seis dispositivos, configurar métricas operacionais e construir o dashboard Geomap de Sombrio. O foco permanece na proposta de valor do UrbanSense, não em aumentar a complexidade da infraestrutura.

## 12. Referências oficiais e notas de validação

- Docker — [Instalação no Debian](https://docs.docker.com/engine/install/debian/) e [filtragem de pacotes e firewalls](https://docs.docker.com/engine/network/packet-filtering-firewalls/).
- Zabbix — [Instalação com containers (7.0)](https://www.zabbix.com/documentation/7.0/en/manual/installation/containers), [requisitos](https://www.zabbix.com/documentation/7.0/en/manual/installation/requirements), [repositório oficial branch 7.0](https://github.com/zabbix/zabbix-docker/tree/7.0), [Compose](https://github.com/zabbix/zabbix-docker/blob/7.0/compose.yaml), [variáveis](https://github.com/zabbix/zabbix-docker/blob/7.0/.env) e [problemas conhecidos](https://www.zabbix.com/documentation/7.0/en/manual/installation/known_issues).
- Zabbix — [API](https://www.zabbix.com/documentation/7.0/en/manual/api) e [tokens](https://www.zabbix.com/documentation/7.0/en/manual/web_interface/frontend_sections/users/api_tokens).
- Grafana — [Instalação Docker](https://grafana.com/docs/grafana/latest/setup-grafana/installation/docker/), [plugin Zabbix](https://grafana.com/docs/plugins/alexanderzobnin-zabbix-app/latest/) e [configuração do data source](https://grafana.com/docs/plugins/alexanderzobnin-zabbix-app/latest/configure/).

**Decisões e limitações:** foram adotados MySQL 8.4 LTS, porta HTTP 80 se livre, Grafana OSS com SQLite, rede frontend compartilhada e dois projetos Compose para reduzir o trabalho de configuração. Os nomes e parâmetros do Compose Zabbix foram conferidos na branch oficial 7.0 em 27/11/2026. Como a branch e as tags podem mudar, confira o commit e as imagens no momento da implantação. O guia não foi executado no MGMT; não foi possível verificar diretamente os recursos, as portas livres, a conectividade, as credenciais ou o comportamento dos containers no seu PNETLab.
