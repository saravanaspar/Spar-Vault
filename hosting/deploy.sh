#!/usr/bin/env bash
# Publishes the prepared web build to your own server and the cloud copy
# service to your Cloudflare account. The first setup is in hosting/README.md.
# Usage: SITE=vault.example.com SERVER=pi@pi.local hosting/deploy.sh
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SITE:?Set SITE to the address of your vault, such as vault.example.com}"
: "${SERVER:?Set SERVER to the SSH address of your server, such as pi@pi.local}"
if [ ! -f build/web/404.html ] || grep -q "'spar-static-dev'" build/web/spar_offline.js; then
  echo "Build first: flutter build web --release --no-web-resources-cdn && python3 scripts/prepare_web.py build/web" >&2
  exit 1
fi

(cd hosting && npx --yes wrangler@4.177.0 deploy --route "$SITE/backup/*")

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -r build/web "$work/web"
echo '{"cloudBackup": true}' > "$work/web/host.json"
cp hosting/compose.yaml hosting/nginx.conf "$work/"
python3 scripts/web_headers.py > "$work/headers.conf"
# The tunnel folder, with its credentials, exists only on the server.
rsync -a --delete --delay-updates --chmod=D755,F644 --exclude /tunnel "$work/" "$SERVER:spar-vault/"
ssh "$SERVER" 'cd spar-vault && docker compose up -d --wait --force-recreate web && docker compose up -d'

curl -fsS --retry 10 --retry-all-errors --retry-delay 3 "https://$SITE/version.json"
echo " - live at https://$SITE"
