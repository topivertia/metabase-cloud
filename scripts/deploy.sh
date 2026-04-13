#!/bin/bash
# deploy.sh – Julkaise Metabase Google Cloud Runiin
#
# Toiminta:
#   1. Buildaa Docker-image ja pushaa Artifact Registryyn
#   2. Deployaa Cloud Runiin
#   (Valinnainen) --sync-db: kopioi lokaali PostgreSQL → Cloud SQL ennen deployta
#
# Käyttö:
#   bash scripts/deploy.sh              # pelkkä image + deploy
#   bash scripts/deploy.sh --sync-db    # + kopioi lokaali data pilveen

set -euo pipefail

if [ -f .env ]; then
  export $(grep -v '^#' .env | xargs)
fi

GCP_PROJECT_ID="${GCP_PROJECT_ID:-vertia-metabase}"
GCP_REGION="${GCP_REGION:-europe-west1}"
GCP_REPO="${GCP_REPO:-metabase}"
IMAGE_NAME="${IMAGE_NAME:-metabase-app}"
CLOUD_SQL_INSTANCE="${CLOUD_SQL_INSTANCE:-$GCP_PROJECT_ID:$GCP_REGION:metabase-db}"
SYNC_DB=false

for arg in "$@"; do
  case $arg in
    --sync-db) SYNC_DB=true ;;
  esac
done

IMAGE_URL="${GCP_REGION}-docker.pkg.dev/${GCP_PROJECT_ID}/${GCP_REPO}/${IMAGE_NAME}"
VERSION_TAG=$(date +%Y%m%d-%H%M%S)

echo "=== Metabase Deploy → Cloud Run ==="
echo "Projekti:   $GCP_PROJECT_ID"
echo "Image:      ${IMAGE_URL}:${VERSION_TAG}"
echo "Sync DB:    $SYNC_DB"
echo ""

# Varmista Docker-autentikointi
gcloud auth configure-docker "${GCP_REGION}-docker.pkg.dev" --quiet

echo "[1/4] Buildataan Docker-image..."
docker build \
  --platform linux/amd64 \
  -t "${IMAGE_URL}:${VERSION_TAG}" \
  -t "${IMAGE_URL}:latest" \
  .

echo "[2/4] Pushataan image Artifact Registryyn..."
docker push "${IMAGE_URL}:${VERSION_TAG}"
docker push "${IMAGE_URL}:latest"

# Valinnainen: siirrä lokaali data pilveen
if [ "$SYNC_DB" = true ]; then
  echo "[2.5] Synkronoidaan lokaali DB → Cloud SQL..."

  # Lataa Cloud SQL Proxy jos ei ole
  if ! command -v cloud_sql_proxy &>/dev/null; then
    echo "  Ladataan Cloud SQL Proxy..."
    OS=$(uname -s | tr '[:upper:]' '[:lower:]')
    ARCH=$(uname -m | sed 's/x86_64/amd64/;s/arm64/arm64/')
    curl -o /usr/local/bin/cloud_sql_proxy \
      "https://storage.googleapis.com/cloud-sql-connectors/cloud-sql-proxy/v2.14.1/cloud-sql-proxy.${OS}.${ARCH}"
    chmod +x /usr/local/bin/cloud_sql_proxy
  fi

  # Hae salasana
  CLOUD_DB_PASS=$(gcloud secrets versions access latest \
    --secret=metabase-db-password \
    --project="$GCP_PROJECT_ID")

  # Dump lokaali PG (Docker Compose PostgreSQL portti 5433)
  echo "  Dumpaan lokaali PostgreSQL..."
  LOCAL_DB_PASS="${MB_DB_PASS:-metabase_local}"
  DUMP_FILE="/tmp/metabase-deploy-$(date +%Y%m%d_%H%M%S).sql"

  PGPASSWORD="$LOCAL_DB_PASS" pg_dump \
    -h localhost -p 5433 \
    -U metabase -d metabase \
    > "$DUMP_FILE"

  # Käynnistä Cloud SQL Proxy
  cloud_sql_proxy "$CLOUD_SQL_INSTANCE" --port=5435 &
  PROXY_PID=$!
  sleep 5

  echo "  Restore Cloud SQL:ään..."
  # Tyhjennä cloud DB ensin
  PGPASSWORD="$CLOUD_DB_PASS" psql \
    -h localhost -p 5435 -U metabase -d postgres \
    -c "DROP DATABASE IF EXISTS metabase; CREATE DATABASE metabase OWNER metabase;"

  PGPASSWORD="$CLOUD_DB_PASS" psql \
    -h localhost -p 5435 -U metabase -d metabase \
    < "$DUMP_FILE"

  kill $PROXY_PID 2>/dev/null || true
  rm "$DUMP_FILE"
  echo "  DB synkronoitu!"
fi

echo "[3/4] Haetaan Cloud SQL -salasana..."
CLOUD_DB_PASS=$(gcloud secrets versions access latest \
  --secret=metabase-db-password \
  --project="$GCP_PROJECT_ID")

echo "[4/4] Deploytaan Cloud Runiin..."
gcloud run deploy metabase \
  --image="${IMAGE_URL}:${VERSION_TAG}" \
  --platform=managed \
  --region="$GCP_REGION" \
  --project="$GCP_PROJECT_ID" \
  --allow-unauthenticated \
  --port=3000 \
  --memory=2Gi \
  --cpu=1 \
  --min-instances=0 \
  --max-instances=1 \
  --timeout=300 \
  --set-env-vars="MB_DB_TYPE=postgres,MB_DB_HOST=/cloudsql/${CLOUD_SQL_INSTANCE},MB_DB_PORT=5432,MB_DB_DBNAME=metabase,MB_DB_USER=metabase,JAVA_TIMEZONE=Europe/Helsinki" \
  --set-secrets="MB_DB_PASS=metabase-db-password:latest" \
  --add-cloudsql-instances="$CLOUD_SQL_INSTANCE" \
  --service-account="metabase-cloudrun@${GCP_PROJECT_ID}.iam.gserviceaccount.com" 2>/dev/null || \
gcloud run deploy metabase \
  --image="${IMAGE_URL}:${VERSION_TAG}" \
  --platform=managed \
  --region="$GCP_REGION" \
  --project="$GCP_PROJECT_ID" \
  --allow-unauthenticated \
  --port=3000 \
  --memory=2Gi \
  --cpu=1 \
  --min-instances=0 \
  --max-instances=1 \
  --timeout=300 \
  --set-env-vars="MB_DB_TYPE=postgres,MB_DB_HOST=/cloudsql/${CLOUD_SQL_INSTANCE},MB_DB_PORT=5432,MB_DB_DBNAME=metabase,MB_DB_USER=metabase,JAVA_TIMEZONE=Europe/Helsinki" \
  --set-secrets="MB_DB_PASS=metabase-db-password:latest" \
  --add-cloudsql-instances="$CLOUD_SQL_INSTANCE"

echo ""
echo "=== Deploy valmis! ==="
SERVICE_URL=$(gcloud run services describe metabase \
  --platform=managed \
  --region="$GCP_REGION" \
  --project="$GCP_PROJECT_ID" \
  --format='value(status.url)' 2>/dev/null || echo "hae URL: gcloud run services list")
echo "Metabase: $SERVICE_URL"
