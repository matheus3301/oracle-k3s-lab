#!/usr/bin/env bash
set -euo pipefail
umask 077

backup_dir=/etc/atlantis-state-backup
aws_image=public.ecr.aws/aws-cli/aws-cli@sha256:ef3bba47102d9c46599a77f033cc5ec1450b0b7365902b8dbd9a254083ad82a3
bucket=atlantis-state-backups
: "${ATLANTIS_POSTGRES_CONTAINER:?Expected the Coolify PostgreSQL container name}"

work_dir=$(mktemp -d /var/tmp/atlantis-state-backup.XXXXXXXX)
trap 'rm -rf -- "$work_dir"' EXIT
key="postgres/atlantis/$(date -u +%Y/%m/%d/%H%M%S)-${work_dir##*.}.dump.cms"

docker exec -u postgres "$ATLANTIS_POSTGRES_CONTAINER" \
  pg_dump --format=custom --no-owner --no-acl --dbname=atlantis |
  openssl cms -encrypt -binary -stream -outform DER -aes-256-gcm \
    -out "$work_dir/state.dump.cms" "$backup_dir/recipient.pem"

docker run --rm --network host \
  --mount "type=bind,src=$backup_dir,dst=/run/backup,readonly" \
  --mount "type=bind,src=$work_dir,dst=/work,readonly" \
  -e AWS_SHARED_CREDENTIALS_FILE=/run/backup/credentials \
  -e AWS_CONFIG_FILE=/run/backup/config \
  -e AWS_EC2_METADATA_DISABLED=true \
  -e AWS_REQUEST_CHECKSUM_CALCULATION=when_required \
  "$aws_image" --endpoint-url http://127.0.0.1:13900 \
  s3api put-object --bucket "$bucket" --key "$key" --body /work/state.dump.cms >/dev/null
printf '%s\n' "$key"
