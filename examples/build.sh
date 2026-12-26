#!/usr/bin/env bash
# builds the two images of the template workload. copy it and change the names for your own workload.
set -euo pipefail

examples=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
workload=template

for role in gateway instance; do
  docker build --target "$role" --tag "userlandhost-$workload-$role:latest" "$examples/$workload"
done
