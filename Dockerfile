# Metabase v0.59.6.1 – Google Cloud Run
FROM metabase/metabase:v0.59.6.1

# Cloud Run käyttää PORT-ympäristömuuttujaa
ENV MB_JETTY_PORT=${PORT:-3000}

# Healthcheck Cloud Runille
HEALTHCHECK --interval=30s --timeout=10s --start-period=120s --retries=3 \
  CMD curl -f http://localhost:${PORT:-3000}/api/health || exit 1
