#!/bin/bash
set -euo pipefail

AGENT_VERSION="2.0.0"
DEB_NAME="serverhub-agent_${AGENT_VERSION}.deb"
DEB_URL="https://raw.githubusercontent.com/7Stockapp/serverhub_dev/main/pool/${DEB_NAME}"
DEB_SHA256="abda1e5b1d39a79bb97804ac0b2882a0d16d26f4970cdf5812dfd9c1fcf06d6f"

echo "ServerHub Agent Installer (v${AGENT_VERSION})"
echo "=============================================="

if [ "${EUID}" -ne 0 ]; then
  echo "Error: Please run as root (e.g. sudo ./install.sh)"
  exit 1
fi

USER_KEY="${USER_KEY:-${SERVERHUB_USER_KEY:-}}"

if [ -s /etc/serverhub/agent.json ]; then
  echo "Existing ServerHub agent enrollment detected (/etc/serverhub/agent.json); preserving token on upgrade."
elif [ -z "${USER_KEY}" ] && ! grep -qs '^USER_KEY=.' /etc/serverhub/config 2>/dev/null; then
  echo ""
  echo "Please enter your ServerHub Connect Key (USER_KEY):"
  if [ -t 0 ]; then
    read -r -s -p "> " USER_KEY
    echo ""
  else
    read -r USER_KEY || true
  fi

  if [ -z "${USER_KEY}" ]; then
    echo "Error: USER_KEY is required."
    echo "Example: USER_KEY=your-key sudo -E bash -c \"\$(curl -sSL https://raw.githubusercontent.com/7Stockapp/serverhub_dev/main/install.sh)\""
    exit 1
  fi
fi

TEMP_DIR=$(mktemp -d)
trap 'rm -rf "${TEMP_DIR}"' EXIT

echo "Installing required system dependencies..."
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq python3 python3-venv ca-certificates systemd

echo "Downloading ${DEB_NAME}..."
if command -v curl >/dev/null 2>&1; then
  curl -fsSL "${DEB_URL}" -o "${TEMP_DIR}/${DEB_NAME}"
elif command -v wget >/dev/null 2>&1; then
  wget -q "${DEB_URL}" -O "${TEMP_DIR}/${DEB_NAME}"
else
  echo "Error: curl or wget is required."
  exit 1
fi

echo "Verifying package checksum..."
ACTUAL_SHA256=$(sha256sum "${TEMP_DIR}/${DEB_NAME}" | awk '{print $1}')
if [ "${ACTUAL_SHA256}" != "${DEB_SHA256}" ]; then
  echo "Error: SHA-256 verification failed!"
  echo "Expected: ${DEB_SHA256}"
  echo "Actual:   ${ACTUAL_SHA256}"
  exit 1
fi

# Write USER_KEY with strict permissions before package postinst starts the service.
install -d -m 0700 -o root -g root /etc/serverhub
if [ -n "${USER_KEY}" ] && [ ! -s /etc/serverhub/agent.json ]; then
  umask 077
  printf 'USER_KEY=%s\n' "${USER_KEY}" > /etc/serverhub/config
  chmod 0600 /etc/serverhub/config
fi

echo "Installing serverhub-agent v${AGENT_VERSION}..."
dpkg -i "${TEMP_DIR}/${DEB_NAME}" || apt-get install -f -y

sleep 2
if systemctl is-active --quiet serverhub.service; then
  echo ""
  echo "ServerHub agent v${AGENT_VERSION} installed and running!"
  systemctl status serverhub.service --no-pager -n 10 || true
else
  echo ""
  echo "Warning: serverhub.service is not active yet. Check logs with:"
  echo "  journalctl -u serverhub.service -n 50 --no-pager"
  exit 1
fi
