#!/bin/bash
# migrate-h2-to-cloud.sh – Migroi lokaali H2-data → Cloud SQL PostgreSQL
#
# Toiminta:
#   1. Käynnistää väliaikaisen lokaali PostgreSQL:n (Docker)
#   2. Ajaa Metabasen H2→PG migraation
#   3. Dumpaa lokaali PG → siirtää Cloud SQL:ään
#
# Vaatii: Docker, gcloud (kirjautunut), cloud_sql_proxy
# Aja: bash scripts/migrate-h2-to-cloud.sh

set -euo pipefail

if [ -f .env ]; then
  export $(grep -v '^#' .env | xargs)
fi

GCP_PROJECT_ID="${GCP_PROJECT_ID:-vertia-metabase}"
GCP_REGION="${GCP_REGION:-europe-west1}"
CLOUD_SQL_INSTANCE="${CLOUD_SQL_INSTANCE:-$GCP_PROJECT_ID:$GCP_REGION:metabase-db}"
H2_DB_FILE="${H2_DB_FILE:-./metabase.db}"
MIGRATION_PORT=5434

echo "=== H2 → Cloud SQL Migraatio ==="
echo ""

# Tarkista H2-tiedosto
if [ ! -f "${H2_DB_FILE}.mv.db" ]; then
  echo "VIRHE: H2-tietokantaa ei löydy: ${H2_DB_FILE}.mv.db"
  echo "Aseta H2_DB_FILE .env:ssä tai anna polku:"
  echo "  H2_DB_FILE=/polku/metabase.db bash scripts/migrate-h2-to-cloud.sh"
  exit 1
fi

echo "[1/5] Käynnistetään väliaikainen lokaali PostgreSQL..."
docker run -d \
  --name metabase-migration-pg \
  -e POSTGRES_DB=metabase \
  -e POSTGRES_USER=metabase \
  -e POSTGRES_PASSWORD=migration_temp \
  -p ${MIGRATION_PORT}:5432 \
  postgres:15-alpine

# Odotetaan PG:n käynnistymistä
echo "  Odotetaan PostgreSQL:n käynnistymistä..."
for i in $(seq 1 30); do
  if docker exec metabase-migration-pg pg_isready -U metabase >/dev/null 2>&1; then
    echo "  PostgreSQL käynnissä!"
    break
  fi
  sleep 2
done

echo "[2/5] Ajetaan Metabases H2→PostgreSQL migraatio..."
echo "  Tämä voi kestää useita minuutteja riippuen datan määrästä..."

# Metabase suorittaa migraation kun se käynnistetään H2-datan kanssa
# ja PostgreSQL on konfiguroitu kohteeksi
docker run --rm \
  --network host \
  -v "$(pwd)/metabase.db.mv.db:/metabase.db.mv.db:ro" \
  -e MB_DB_TYPE=postgres \
  -e MB_DB_HOST=localhost \
  -e MB_DB_PORT=${MIGRATION_PORT} \
  -e MB_DB_DBNAME=metabase \
  -e MB_DB_USER=metabase \
  -e MB_DB_PASS=migration_temp \
  metabase/metabase:v0.59.6.1 \
  load_from_h2 /metabase.db

echo "[3/5] Dumpaan lokaali PG → SQL-tiedosto..."
docker exec metabase-migration-pg \
  pg_dump -U metabase -d metabase \
  > metabase-migration-$(date +%Y%m%d_%H%M%S).sql

DUMP_FILE=$(ls -t metabase-migration-*.sql | head -1)
echo "  Dump tallennettu: $DUMP_FILE"

echo "[4/5] Siirretään data Cloud SQL:ään (Cloud SQL Proxy)..."

# Lataa Cloud SQL Proxy jos ei ole
if ! command -v cloud_sql_proxy &>/dev/null; then
  echo "  Ladataan Cloud SQL Proxy..."
  curl -o /usr/local/bin/cloud_sql_proxy \
    "https://storage.googleapis.com/cloud-sql-connectors/cloud-sql-proxy/v2.14.1/cloud-sql-proxy.darwin.amd64"
  chmod +x /usr/local/bin/cloud_sql_proxy
fi

# Hae Cloud SQL -salasana Secret Managerista
CLOUD_DB_PASS=$(gcloud secrets versions access latest \
  --secret=metabase-db-password \
  --project="$GCP_PROJECT_ID")

# Käynnistä Cloud SQL Proxy taustalla
cloud_sql_proxy "$CLOUD_SQL_INSTANCE" \
  --port=5435 &
PROXY_PID=$!
sleep 5

echo "  Tuodaan data Cloud SQL:ään..."
PGPASSWORD="$CLOUD_DB_PASS" psql \
  -h localhost -p 5435 \
  -U metabase -d metabase \
  < "$DUMP_FILE"

kill $PROXY_PID 2>/dev/null || true

echo "[5/5] Siivotaan väliaikaiset resurssit..."
docker stop metabase-migration-pg && docker rm metabase-migration-pg
echo "  Dump-tiedosto säilytetty: $DUMP_FILE"

echo ""
echo "=== Migraatio valmis! ==="
echo "Lokaali H2-data on nyt Cloud SQL:ssä."
echo "Seuraava askel: bash scripts/deploy.sh"
