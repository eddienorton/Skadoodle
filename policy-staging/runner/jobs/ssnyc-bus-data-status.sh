#!/bin/bash
# READ-ONLY: is Simple Subway's weekly bus-timetable refresh (Cloud Run job ssnyc-bus-data) running, and what has it published?
export PATH="/opt/homebrew/bin:/opt/homebrew/share/google-cloud-sdk/bin:/usr/local/bin:$PATH"
echo "== last runs of the weekly job"
gcloud run jobs executions list --job ssnyc-bus-data --project hunzee-4fde2 --region us-east1 --limit 8 2>&1 | head -20
echo "== published files"
gcloud storage ls -l gs://hunzee-4fde2-ssnyc-bus 2>&1 | tail -20
echo "DONE"
