#!/usr/bin/env bash
set -euo pipefail

echo "Installing eCryptfs userspace tools through Omarchy..."
omarchy pkg add ecryptfs-utils

if ! grep -qw ecryptfs /proc/filesystems; then
  echo "Loading the eCryptfs kernel module..."
  sudo modprobe ecryptfs
fi

echo "eCryptfs tools are installed."
