#!/bin/bash
# setup-service-account.sh – Luo Cloud Run -palvelutili ja oikeudet
# Aja setup-gcp.sh:n jälkeen

set -euo pipefail

if [ -f .env ]; then
  export $(grep -v '^#' .env | xargs)
fi

GCP_PROJECT_ID="${GCP_PROJECT_ID:-vertia-metabase}"
SA_NAME="metabase-cloudrun"
SA_EMAIL="${SA_NAME}@${GCP_PROJECT_ID}.iam.gserviceaccount.com"

echo "=== Service Account Setup ==="

gcloud iam service-accounts create "$SA_NAME" \
  --display-name="Metabase Cloud Run" \
  --project="$GCP_PROJECT_ID" 2>/dev/null || echo "  Service account on jo olemassa."

# Oikeudet
for role in \
  "roles/cloudsql.client" \
  "roles/secretmanager.secretAccessor"; do
  gcloud projects add-iam-policy-binding "$GCP_PROJECT_ID" \
    --member="serviceAccount:${SA_EMAIL}" \
    --role="$role" \
    --quiet
done

echo "  Service account $SA_EMAIL luotu ja oikeudet myönnetty."
