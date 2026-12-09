#!/usr/bin/env bash
# One-time setup on a fresh EC2 instance (Amazon Linux 2023 or Ubuntu 22.04/24.04).
# Run from the project folder after copying it to the server:
#   chmod +x deploy/ec2-setup.sh && ./deploy/ec2-setup.sh
set -euo pipefail

if command -v dnf >/dev/null 2>&1; then          # Amazon Linux 2023
  sudo dnf install -y docker nginx
  sudo mkdir -p /usr/local/lib/docker/cli-plugins
  sudo curl -fsSL "https://github.com/docker/compose/releases/latest/download/docker-compose-linux-$(uname -m)" \
       -o /usr/local/lib/docker/cli-plugins/docker-compose
  sudo chmod +x /usr/local/lib/docker/cli-plugins/docker-compose
else                                              # Ubuntu
  sudo apt-get update
  sudo apt-get install -y docker.io docker-compose-v2 nginx
fi

sudo systemctl enable --now docker nginx

# 1 GB instances (t2/t3.micro) run out of memory during the Maven build — add 2 GB swap once
if ! swapon --show | grep -q /swapfile; then
  sudo fallocate -l 2G /swapfile && sudo chmod 600 /swapfile
  sudo mkswap /swapfile && sudo swapon /swapfile
  echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
fi
sudo usermod -aG docker "$USER" || true

sudo cp deploy/nginx-smart-parking.conf /etc/nginx/conf.d/smart-parking.conf
# Ubuntu ships a default site on :80 that would clash
sudo rm -f /etc/nginx/sites-enabled/default
sudo nginx -t && sudo systemctl reload nginx

if [ ! -f .env ]; then
  cp .env.example .env
  echo ">>> Created .env — edit it with your Supabase and secret values, then run: ./deploy/deploy.sh"
fi
