# Metabase – Google Cloud Deploy

Metabase v0.59.6.1 julkaistu Google Cloud Run -palveluun.

## Arkkitehtuuri

```
Lokaali kehitys:
  Metabase (localhost:3001) → PostgreSQL Docker (localhost:5433)

Google Cloud:
  Cloud Run (Metabase) → Cloud SQL PostgreSQL (europe-west1)
```

## Ensimmäinen käyttöönotto

### 1. Vaatimukset

```bash
brew install google-cloud-sdk gh
gcloud auth login
gcloud auth configure-docker europe-west1-docker.pkg.dev
gh auth login
```

### 2. Kopioi .env

```bash
cp .env.example .env
# Muokkaa GCP_PROJECT_ID tarvittaessa
```

### 3. Luo GCP-infrastruktuuri

```bash
bash scripts/setup-gcp.sh
bash scripts/setup-service-account.sh
```

### 4. Migroi lokaali H2-data pilveen

```bash
# Varmista että metabase.db.mv.db on juurikansiossa
bash scripts/migrate-h2-to-cloud.sh
```

### 5. Deploya

```bash
bash scripts/deploy.sh
```

## Lokaali kehitys (Docker Compose)

```bash
docker compose up -d
# Metabase: http://localhost:3001
```

## Julkaisu pilveen (jatkossa)

### Pelkkä koodi/image

```bash
bash scripts/deploy.sh
```

### Koodi + synkronoi lokaali data pilveen

```bash
bash scripts/deploy.sh --sync-db
```

> **Huom:** `--sync-db` korvaa pilven datan lokaalisella. Käytä harkiten.

## Cloud Run URL

```bash
gcloud run services describe metabase \
  --platform=managed \
  --region=europe-west1 \
  --project=vertia-metabase \
  --format='value(status.url)'
```
