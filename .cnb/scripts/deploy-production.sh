#!/usr/bin/env bash

set -euo pipefail

require_env() {
  local name="$1"

  if [ -z "${!name:-}" ]; then
    echo "DEPLOY_CONFIGURATION_MISSING: $name is required" >&2
    exit 1
  fi
}

for required_env in \
  MINECRAFT_SKIN_DEPLOY_HOST \
  MINECRAFT_SKIN_DEPLOY_USER \
  MINECRAFT_SKIN_DEPLOY_SSH_PRIVATE_KEY; do
  require_env "$required_env"
done

SSH_PORT="${MINECRAFT_SKIN_DEPLOY_SSH_PORT:-233}"

test -f deploy-artifact/compose.prod.yaml
test -f deploy-artifact/images.env

install -d -m 700 ~/.ssh
printf '%s\n' "$MINECRAFT_SKIN_DEPLOY_SSH_PRIVATE_KEY" > ~/.ssh/deploy_key
chmod 600 ~/.ssh/deploy_key
ssh-keyscan -p "$SSH_PORT" "$MINECRAFT_SKIN_DEPLOY_HOST" >> ~/.ssh/known_hosts

cat > ~/.ssh/config <<EOF
Host deploy-host
  HostName $MINECRAFT_SKIN_DEPLOY_HOST
  User $MINECRAFT_SKIN_DEPLOY_USER
  Port $SSH_PORT
  IdentityFile ~/.ssh/deploy_key
  StrictHostKeyChecking yes
  ServerAliveInterval 10
  ServerAliveCountMax 3
  ConnectTimeout 30
EOF
chmod 600 ~/.ssh/config

app=minecraft-skin
release="${CNB_COMMIT:?}-${CNB_BUILD_ID:?}"
[[ "$release" =~ ^[0-9a-f]{7,64}-[a-zA-Z0-9_-]{1,90}$ ]] || exit 2
baseline="${BASELINE_EXISTING_DB:-false}"
extra="${RUN_PRODUCTION_INIT:-${RUN_USER_IDENTITY_MIGRATION:-false}}"
[[ "$baseline" =~ ^(true|false)$ && "$extra" =~ ^(true|false)$ ]] || exit 2

remote=/opt/deploy/bin/deploy
root=$(ssh deploy-host "$remote root $app")
[[ $root == "/srv/apps/$app" || $root == "/www/wwwroot/$app" ]] || exit 1
ssh deploy-host "$remote prepare $app $release"
# Reuse identical files locally without hard-linking writable release data.
echo 'Uploading release'
time rsync -azc --copy-dest="$root/current/" --exclude='/.env' \
  deploy-artifact/ "deploy-host:$root/incoming/$release/"
ssh deploy-host "$remote publish $app $release $baseline $extra"
