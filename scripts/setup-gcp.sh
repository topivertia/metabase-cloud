#!/bin/bash
# setup-gcp.sh – Luo Google Cloud -infrastruktuuri Metabaselle
# Aja kerran: bash scripts/setup-gcp.sh
# Vaatii: gcloud auth login on tehty

set -euo pipefail

# Lataa .env jos olemassa
if [ -f .env ]; then
  export $(grep -v '^#' .env | xargs)
fi

GCP_PROJECT_ID="${GCP_PROJECT_ID:-vertia-metabase}"
GCP_REGION="${GCP_REGION:-europe-west1}"
GCP_REPO="${GCP_REPO:-metabase}"
CLOUD_SQL_TIER="${CLOUD_SQL_TIER:-db-f1-micro}"

echo "=== Metabase GCP Setup ==="
echo "Projekti: $GCP_PROJECT_ID"
echo "Alue:     $GCP_REGION"
echo ""

# 1. Luo GCP-projekti
echo "[1/7] Luodaan GCP-projekti..."
gcloud projects create "$GCP_PROJECT_ID" \
  --name="Metabase" \
  --labels="env=production,app=metabase" 2>/dev/null || echo "  Projekti on jo olemassa, jatketaan..."

gcloud config set project "$GCP_PROJECT_ID"

# Laskutus täytyy aktivoida manuaalisesti Google Cloud Consolessa
echo "  HUOM: Aktivoi laskutus projektille $GCP_PROJECT_ID osoitteessa:"
echo "  https://console.cloud.google.com/billing/linkedaccount?project=$GCP_PROJECT_ID"
echo "  Paina Enter kun laskutus on aktivoitu..."
read -r

# 2. Aktivoi API:t
echo "[2/7] Aktivoidaan API:t..."
gcloud services enable \
  run.googleapis.com \
  sqladmin.googleapis.com \
  artifactregistry.googleapis.com \
  secretmanager.googleapis.com \
  sql-component.googleapis.com \
  --project="$GCP_PROJECT_ID"

# 3. Luo Artifact Registry -repositorio
echo "[3/7] Luodaan Artifact Registry..."
gcloud artifacts repositories create "$GCP_REPO" \
  --repository-format=docker \
  --location="$GCP_REGION" \
  --description="Metabase Docker images" \
  --project="$GCP_PROJECT_ID" 2>/dev/null || echo "  Registry on jo olemassa."

# 4. Luo Cloud SQL PostgreSQL
echo "[4/7] Luodaan Cloud SQL PostgreSQL (voi kestää 5-10 min)..."
gcloud sql instances create metabase-db \
  --database-version=POSTGRES_15 \
  --tier="$CLOUD_SQL_TIER" \
  --region="$GCP_REGION" \
  --project="$GCP_PROJECT_ID" \
  --storage-type=SSD \
  --storage-size=10GB \
  --backup \
  --backup-start-time=02:00 \
  --no-assign-ip \
  --enable-google-private-path 2>/dev/null || echo "  Cloud SQL -instanssi on jo olemassa."

# 5. Luo tietokanta
echo "[5/7] Luodaan tietokanta..."
gcloud sql databases create metabase \
  --instance=metabase-db \
  --project="$GCP_PROJECT_ID" 2>/dev/null || echo "  Tietokanta on jo olemassa."

# 6. Luo käyttäjä ja salasana Secret Manageriin
echo "[6/7] Luodaan DB-käyttäjä ja tallennetaan salasana Secret Manageriin..."
DB_PASS=$(openssl rand -base64 32 | tr -d '/+=' | head -c 32)

gcloud sql users create metabase \
  --instance=metabase-db \
  --password="$DB_PASS" \
  --project="$GCP_PROJECT_ID" 2>/dev/null || echo "  Käyttäjä on jo olemassa."

# Tallenna salasana Secret Manageriin
echo -n "$DB_PASS" | gcloud secrets create metabase-db-password \
  --data-file=- \
  --project="$GCP_PROJECT_ID" 2>/dev/null || \
  echo -n "$DB_PASS" | gcloud secrets versions add metabase-db-password \
    --data-file=- \
    --project="$GCP_PROJECT_ID"

echo "  DB-salasana tallennettu Secret Manageriin: metabase-db-password"

# 7. Luo Cloud Run -palvelu (tyhjä, päivitetään deployssa)
echo "[7/7] Valmistaudutaan Cloud Run -deploymentiin..."
# Service luodaan ensimmäisessä deployssa (scripts/deploy.sh)

echo ""
echo "=== GCP Setup valmis! ==="
echo ""
echo "Seuraava askel: aja scripts/migrate-h2-to-pg.sh siirtääksesi lokaali data pilveen"
echo "Sitten aja scripts/deploy.sh julkaistaksesi Metabse Cloud Runiin"
