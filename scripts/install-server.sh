#!/usr/bin/env bash
set -euo pipefail

# Initial setup for a fresh Ubuntu/Debian VPS. Run as root.
if [[ "${EUID}" -ne 0 ]]; then
  echo "Run this script as root (sudo)." >&2
  exit 1
fi

if ! command -v apt-get >/dev/null 2>&1; then
  echo "This installer supports Ubuntu/Debian only." >&2
  exit 1
fi

if [[ -f /etc/wireguard/wg0.conf ]]; then
  echo "WireGuard config already exists at /etc/wireguard/wg0.conf; refusing to overwrite." >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y wireguard iptables iproute2 curl

install -d -m 700 /etc/wireguard
umask 077

SERVER_PRIVATE="$(wg genkey)"
SERVER_PUBLIC="$(printf '%s' "$SERVER_PRIVATE" | wg pubkey)"
CLIENT_PRIVATE="$(wg genkey)"
CLIENT_PUBLIC="$(printf '%s' "$CLIENT_PRIVATE" | wg pubkey)"
CLIENT_PSK="$(wg genpsk)"

PUBLIC_IP="$(curl -4fsS --max-time 10 https://api.ipify.org || true)"
if [[ -z "$PUBLIC_IP" ]]; then
  echo "Could not detect public IPv4. Set endpoint manually in /root/wg-client.conf." >&2
  PUBLIC_IP="YOUR_VPS_PUBLIC_IP"
fi

DEFAULT_IF="$(ip -4 route list default | awk '{print $5; exit}')"
if [[ -z "$DEFAULT_IF" ]]; then
  echo "Could not detect the default network interface." >&2
  exit 1
fi

cat >/etc/sysctl.d/99-wireguard.conf <<'SYSCTL'
net.ipv4.ip_forward=1
SYSCTL
sysctl --system >/dev/null

cat >/etc/wireguard/wg0.conf <<EOF
[Interface]
Address = 10.66.66.1/24
ListenPort = 51820
PrivateKey = $SERVER_PRIVATE
PostUp = iptables -A FORWARD -i wg0 -j ACCEPT; iptables -A FORWARD -o wg0 -j ACCEPT; iptables -t nat -A POSTROUTING -o $DEFAULT_IF -j MASQUERADE
PostDown = iptables -D FORWARD -i wg0 -j ACCEPT; iptables -D FORWARD -o wg0 -j ACCEPT; iptables -t nat -D POSTROUTING -o $DEFAULT_IF -j MASQUERADE

[Peer]
PublicKey = $CLIENT_PUBLIC
PresharedKey = $CLIENT_PSK
AllowedIPs = 10.66.66.2/32
EOF
chmod 600 /etc/wireguard/wg0.conf

cat >/root/wg-client.conf <<EOF
[Interface]
PrivateKey = $CLIENT_PRIVATE
Address = 10.66.66.2/32
DNS = 1.1.1.1, 1.0.0.1

[Peer]
PublicKey = $SERVER_PUBLIC
PresharedKey = $CLIENT_PSK
Endpoint = $PUBLIC_IP:51820
AllowedIPs = 0.0.0.0/0
PersistentKeepalive = 25
EOF
chmod 600 /root/wg-client.conf

systemctl enable --now wg-quick@wg0
echo "WireGuard installed. Client config: /root/wg-client.conf"
echo "Open UDP port 51820 in your VPS provider firewall if not already open."
echo "Do not print or commit the client config; it contains a private key."
