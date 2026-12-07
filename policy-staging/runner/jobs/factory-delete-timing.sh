#!/bin/bash
# READ-ONLY: how long Trivia Factory's account-deletion server calls took in the last 24 h (fx_revokeApple, fx_deleteAccount).
# 2nd-gen functions = Cloud Run services in us-east1. Reads Cloud Logging only. Changes nothing anywhere.
gcloud logging read --project hunzee-4fde2 --freshness=1d --limit 40 \
  --format='table(timestamp,resource.labels.service_name,httpRequest.status,httpRequest.latency)' \
  'resource.type="cloud_run_revision" AND resource.labels.location="us-east1" AND (resource.labels.service_name="fx-revokeapple" OR resource.labels.service_name="fx-deleteaccount") AND httpRequest.latency:*' 2>&1 | head -45
echo DONE
