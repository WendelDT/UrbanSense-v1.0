# UrbanSense | Monitoramento de serviços urbanos

**Prova de conceito concluída · UFSC / PPGTIC · Sombrio, SC · v1.0**

Um semáforo pode responder ao ping e ainda assim estar com defeito. O UrbanSense combina **disponibilidade de rede e telemetria operacional** para que uma equipe municipal consiga localizar o equipamento no mapa e decidir o que investigar primeiro.

O laboratório reproduz seis serviços urbanos em uma rede virtual. Sombrio fornece a referência geográfica. Os equipamentos, as posições atribuídas a eles e as medições são simulados.

![Grafana com seis ativos conectados, mapa de Sombrio e indicadores dos serviços](assets/images/grafana-connected.png)

## O que o painel revela

Na captura acima, **6 de 6 ativos respondem ao ping**. Mesmo com 100% de conectividade, o bombeamento registra **45 L/min**, abaixo dos 80 L/min definidos como faixa normal na demonstração. O indicador laranja orienta a equipe a investigar a vazão.

Na segunda captura, o **URB-06** deixa de responder. A conectividade cai para **83,3%**, o marcador fica vermelho e a vazão aparece como **“Sem dados”**. Sem uma leitura recente, a equipe precisa verificar a comunicação antes de concluir que a bomba parou.

![Incidente simulado com cinco ativos conectados e o ponto de bombeamento em vermelho](assets/images/grafana-incident.png)

## Arquitetura do laboratório

![Topologia no PNETLab com roteador MikroTik, switch SW-IOT, estação Windows, servidor MGMT e seis nós urbanos](assets/images/pnetlab.png)

1. **Rede virtual.** O PNETLab 6 conecta seis nós Docker, uma estação Windows e o servidor de gerenciamento pelo switch SW-IOT. O MikroTik CHR faz o roteamento e o NAT da rede `10.10.10.0/24`.
2. **Coleta.** O Zabbix 7.0 verifica resposta, latência e perda de pacotes via ICMP. Em paralelo, cada nó executa o mesmo simulador Python com um identificador e um valor próprios.
3. **Ingestão e persistência.** O simulador implementa o protocolo Zabbix Sender com a biblioteca padrão do Python. Ele envia JSON por TCP na porta 10051 e confere quantas métricas o servidor aceitou. Os itens do tipo *trapper* restringem a origem ao IP de cada nó. O Zabbix armazena o histórico no MySQL.
4. **Visualização.** O Grafana consulta a API do Zabbix e combina os dados com coordenadas estáticas da fonte TestData. O dashboard v1.2 reúne 19 painéis e atualiza a visualização a cada 10 segundos.

A VM **MGMT** roda Debian 13 e usa Docker Compose para executar Zabbix Server, interface web do Zabbix, MySQL e Grafana.

## Serviços simulados

| Nó | Serviço | Métrica | Exemplo de operação normal |
| --- | --- | --- | ---: |
| URB-01 | Gateway | Estado operacional | 1 (ativo) |
| URB-02 | Iluminação pública | Potência | 450 W |
| URB-03 | Wi-Fi público | Usuários conectados | 25 |
| URB-04 | Semáforo | Estado operacional | 1 (ativo) |
| URB-05 | Reservatório | Nível | 75% |
| URB-06 | Bombeamento | Vazão | 120 L/min |

## Como simular uma falha no semáforo

O exemplo pressupõe um laboratório configurado. Consulte o [guia de instalação](docs/installation.md), confira os [hosts e itens do Zabbix](monitoring/zabbix/hosts.yaml) e associe as fontes Zabbix e TestData ao importar o [dashboard do Grafana](monitoring/grafana/urbansense-v1.2.json).

No URB-04 (`10.10.10.14`), com o [simulador](simulators/urbansense_sensor.py) no diretório atual e sem outro processo enviando a mesma métrica, execute um comando de cada vez. Observe o painel entre os envios.

```bash
# Operação normal
python3 urbansense_sensor.py URB-04 1

# Falha operacional com a rede ainda ativa
python3 urbansense_sensor.py URB-04 0

# Recuperação e envio contínuo a cada 10 segundos
python3 urbansense_sensor.py URB-04 1 --interval 10
```

O destino configurado no script é `10.10.10.254:10051`. Confira a confirmação `processed: 1; failed: 0` e o valor de `urbansense.semaforo.status` no Zabbix. Com o valor zero e o ping ativo, o resultado esperado é um semáforo em estado crítico com marcador verde no mapa. Use Ctrl+C para encerrar o envio contínuo.

## Escopo e documentação

O grupo validou a comunicação ICMP, a alternância entre 0 e 1 no Zabbix e a visualização de perda de conectividade no Grafana. A versão acadêmica usa valores controlados manualmente, uma única VM de gerenciamento e telemetria sem TLS em rede de laboratório. O repositório reúne código, configurações e guias para reconstrução manual. Imagens de máquinas virtuais e dados privados ficam fora da distribuição.

O [guia de backup e restauração](docs/backup-restore.md) descreve o [script de backup do MGMT](scripts/backup-mgmt.sh). O script interrompe temporariamente os serviços durante a cópia. A restauração completa ainda precisa ser validada.

Possíveis próximos passos incluem automatizar os cenários de falha, testar alertas e integrar sensores físicos.

---

Projeto em grupo desenvolvido e apresentado na disciplina **Tópicos em Gestão e Inovação** do Programa de Pós-Graduação em Tecnologias da Informação e Comunicação da UFSC. Contato técnico do repositório · [Wendel Diego Taveri](https://github.com/WendelDT), ou tiworks@outlook.com.

