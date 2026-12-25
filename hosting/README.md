# Host your own web vault

This folder runs the web vault on your own server, such as a Raspberry Pi with Docker, behind a Cloudflare Tunnel. It can also sync your devices and keep small encrypted backups in your Cloudflare account. No router ports are opened.

| Part | Where | What it does |
| --- | --- | --- |
| `nginx.conf`, `compose.yaml` | Your server | Serves the public app files. It stores no vault. |
| `worker.mjs`, `wrangler.jsonc` | Cloudflare Workers and R2 | Keeps encrypted copies for whoever has the backup code. |
| `deploy.sh` | Your computer | Publishes both. Run it again for every update. |

## Set up once

You need a domain on Cloudflare, Docker on the server, and `cloudflared`, Node.js, `rsync` and SSH access on your computer. Replace `vault.example.com` and `pi@pi.local` with your own.

1. Create the storage and the backup code. The code is 20 characters from A to Z and 2 to 7. Keep it with your secure key.

   ```bash
   cd hosting
   npx wrangler@4.177.0 r2 bucket create spar-vault-backups
   npx wrangler@4.177.0 deploy --route "vault.example.com/backup/*"
   npx wrangler@4.177.0 secret put BACKUP_CODE
   ```

2. Create the tunnel and its address.

   ```bash
   cloudflared tunnel create spar-vault
   cloudflared tunnel route dns spar-vault vault.example.com
   ```

3. On the server, create `~/spar-vault/tunnel` with the tunnel's `credentials.json` and this `config.yml`. Only user 1000 should be able to read them.

   ```yaml
   tunnel: <tunnel ID>
   credentials-file: /etc/cloudflared/credentials.json
   ingress:
     - hostname: vault.example.com
       service: http://web:8080
     - service: http_status:404
   ```

4. Build and publish.

   ```bash
   flutter build web --release --no-web-resources-cdn
   python3 scripts/prepare_web.py build/web
   SITE=vault.example.com SERVER=pi@pi.local hosting/deploy.sh
   ```

## Sync and cloud backup

In the web, Android or desktop app, open **Backups** and turn on **Your own cloud**. Apps ask for the address of your site and the backup code; the web app needs only the code. On another device, choose **Restore from the cloud** and open the same vault. Devices that hold the same vault then sync while they are open.

Every change saves one encrypted copy, and an unchanged vault saves nothing. The service keeps the newest three copies, the last one from each of 7 recent days and the last one from each of 3 recent months, so there are never more than 13.

To change the backup code, run `secret put BACKUP_CODE` again, then turn the cloud off and on in each app.
