# Database backups

The Supabase Free plan keeps no backups, so `.github/workflows/backup.yml` makes one every night
(03:00 India time): roles, schema and all data, including sign-in accounts, in one encrypted file.
Each file is kept for 14 days under Actions → Backup → the run → Artifacts.

**Not included:** photo and profile-photo files in Storage (only their records). Moving to the
Supabase Pro plan adds daily backups of the database; Storage files still need their own copy.

## Turn it on (once)

1. Supabase → your project → **Connect** → *Session pooler* → copy the connection string and put
   the database password in it (Project Settings → Database → reset it if you don't know it).
2. Make a long random passphrase and save it in your password manager. Without it the backups
   can't be opened.
3. GitHub → repo → Settings → Secrets and variables → Actions → New repository secret:
   - `SUPABASE_DB_URL`: the connection string from step 1
   - `BACKUP_PASSPHRASE`: the passphrase from step 2
4. Actions → **Backup** → Run workflow, and check that the run has an artifact.

Never put either value in the repository, an issue or a chat.

## Open a backup

```bash
gpg -d keeploom-db-2026-12-01.tar.gz.gpg > backup.tar.gz   # asks for the passphrase
tar -xzf backup.tar.gz                                     # roles.sql schema.sql data.sql
```

## Restore (into a new, empty Supabase project)

```bash
psql --single-transaction --variable ON_ERROR_STOP=1 \
  --file roles.sql --file schema.sql \
  --command 'SET session_replication_role = replica' \
  --file data.sql \
  --dbname "<new project's connection string>"
```

Then point the app at the new project (`SUPABASE_URL`, `SUPABASE_ANON_KEY`), redeploy the Edge
Functions and their secrets (docs/environment-setup.md), and set up Auth again: Site URL and
redirect `com.keeploom.app://auth-callback`, minimum password 8 with letters and digits, secure
password change, and Brevo SMTP (`smtp-relay.brevo.com`, port 587).
Supabase's guide: https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore
