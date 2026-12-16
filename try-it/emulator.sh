#!/usr/bin/env bash
# Starts or stops one AWS Emulator in Docker, reachable only on this machine.
#   ./emulator.sh up      rebuild the image from the latest release, start it, wait for health, write env.sh
#   ./emulator.sh down    stop it; all emulated resources are gone (state is memory-only)
#   PORT=9400 ./emulator.sh up    use another port (same number inside and outside the container)
set -euo pipefail
cd "$(dirname "$0")"
PORT=${PORT:-9297}
NAME=aws-emulator-$PORT
DIR=$HOME/.aws/emulator/$PORT

case "${1:-}" in
up)
  # Always the latest release: fixes and coverage ship only there, and an old image fails in
  # ways that look like bugs in your code. --no-cache refetches the package (about 20 seconds).
  docker build -q --pull --no-cache -t aws-emulator . >/dev/null
  mkdir -p "$DIR"   # create it first, or Docker creates it owned by root
  docker run -d --rm --name "$NAME" -e EMULATOR_TELEMETRY=off \
    --cap-drop ALL --security-opt no-new-privileges --read-only \
    -p "127.0.0.1:$PORT:$PORT" -v "$DIR:/home/emulator/.aws/emulator/$PORT" \
    aws-emulator -p "$PORT" >/dev/null
  for _ in $(seq 60); do
    [ -f "$DIR/ca.pem" ] && curl -sf --cacert "$DIR/ca.pem" "https://127.0.0.1:$PORT/__admin/health" >/dev/null && break
    sleep 1
  done
  cat > env.sh <<ENV
# source ./env.sh  -- points the AWS CLI and Terraform at the emulator on port $PORT, never at real AWS.
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_PROFILE AWS_DEFAULT_PROFILE \\
  AWS_WEB_IDENTITY_TOKEN_FILE AWS_ROLE_ARN AWS_ROLE_SESSION_NAME AWS_CONTAINER_CREDENTIALS_RELATIVE_URI \\
  AWS_CONTAINER_CREDENTIALS_FULL_URI AWS_CONTAINER_AUTHORIZATION_TOKEN
export AWS_ENDPOINT_URL=https://127.0.0.1:$PORT
export AWS_CONFIG_FILE=$DIR/config
export AWS_SHARED_CREDENTIALS_FILE=$DIR/emulator_credentials
export AWS_CA_BUNDLE=$DIR/ca.pem
export AWS_REGION=us-west-2 AWS_DEFAULT_REGION=us-west-2
export AWS_EC2_METADATA_DISABLED=true AWS_PAGER=""
ENV
  echo "$(docker exec "$NAME" aws-emulator -v | head -1) up on 127.0.0.1:$PORT (telemetry off). Next: source ./env.sh"
  ;;
down)
  docker stop "$NAME" >/dev/null && echo "emulator on $PORT stopped; its resources are gone"
  rm -f env.sh
  ;;
*) echo "usage: $0 up|down" >&2; exit 2 ;;
esac
