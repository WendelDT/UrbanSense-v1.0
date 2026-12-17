#!/usr/bin/env python3
"""Simulador de telemetria UrbanSense (somente laboratorio)."""
import argparse
import json
import re
import socket
import struct
import time

SERVER = "10.10.10.254"
PORT = 10051
SENSORS = {
    "URB-01": ("urbansense.gateway.status", 0, 1),
    "URB-02": ("urbansense.iluminacao.potencia", 0, 1000),
    "URB-03": ("urbansense.wifi.usuarios", 0, 100),
    "URB-04": ("urbansense.semaforo.status", 0, 1),
    "URB-05": ("urbansense.reservatorio.nivel", 0, 100),
    "URB-06": ("urbansense.bombeamento.vazao", 0, 300),
}


def recv_exact(sock, size):
    data = bytearray()
    while len(data) < size:
        chunk = sock.recv(size - len(data))
        if not chunk:
            raise ConnectionError("Conexao encerrada antes da resposta completa")
        data.extend(chunk)
    return bytes(data)


def send(host, key, value):
    payload = {"request": "sender data", "data": [
        {"host": host, "key": key, "value": str(value)}]}
    body = json.dumps(payload).encode("utf-8")
    with socket.create_connection((SERVER, PORT), timeout=5) as sock:
        sock.sendall(b"ZBXD\x01" + struct.pack("<II", len(body), 0) + body)
        header = recv_exact(sock, 13)
        if header[:5] != b"ZBXD\x01":
            raise ValueError("Cabecalho Zabbix inesperado")
        size, _ = struct.unpack("<II", header[5:])
        if size > 1024 * 1024:
            raise ValueError("Resposta excessivamente grande")
        result = json.loads(recv_exact(sock, size))
    info = result.get("info", "")
    if not (result.get("response") == "success"
            and re.search(r"processed:\s*1\b", info)
            and re.search(r"failed:\s*0\b", info)):
        raise ValueError(f"Metrica rejeitada: {result}")
    print(f"{time.strftime('%H:%M:%S')} | {host} | {key} = {value} | {info}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("host", choices=SENSORS)
    parser.add_argument("value", type=int)
    parser.add_argument("--interval", type=int, default=0,
                        help="segundos entre envios; 0 envia uma vez")
    args = parser.parse_args()
    key, low, high = SENSORS[args.host]
    if not low <= args.value <= high:
        parser.error(f"Valor permitido para {args.host}: {low} a {high}")
    if args.interval != 0 and args.interval < 5:
        parser.error("Use 0 ou um intervalo de pelo menos 5 segundos")
    try:
        while True:
            try:
                send(args.host, key, args.value)
            except (OSError, ValueError) as exc:
                print(f"Erro: {exc}", flush=True)
                if not args.interval:
                    return 1
            if not args.interval:
                return 0
            time.sleep(args.interval)
    except KeyboardInterrupt:
        print("\nSimulacao encerrada.")
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
