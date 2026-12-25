#!/usr/bin/env bash
# Runs the image under /lubelogger and checks that pages, assets and redirects keep the prefix.
# Usage: smoke.sh <image>
set -euo pipefail
image="$1"
base="http://localhost:18080"
name="lubelogger-smoke"

docker run -d --name "$name" -p 18080:8080 -e LUBELOGGER_BASE_PATH=/lubelogger "$image" >/dev/null
trap 'docker logs "$name" | tail -20; docker rm -f "$name" >/dev/null' EXIT

for _ in $(seq 30); do
    curl -fs -o /dev/null "$base/lubelogger/" && break
    sleep 1
done

fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$3', got '$2'"; fail=1; fi; }

html=$(curl -fs "$base/lubelogger/")
unprefixed=$(grep -oE '(src|href)="/[^"]*"' <<<"$html" | grep -v '="/lubelogger/' || true)
check "no unprefixed src/href on the garage page" "$unprefixed" ""
check "shared.js served under the prefix" "$(curl -s -o /dev/null -w '%{http_code}' "$base/lubelogger/js/shared.js")" "200"
check "default images served under the prefix" "$(curl -s -o /dev/null -w '%{http_code}' "$base/lubelogger/defaults/noimage.png")" "200"
check "redirects keep the prefix" "$(curl -s -o /dev/null -w '%{redirect_url}' "$base/lubelogger/Admin")" "$base/lubelogger/Error/403"
check "root path still works" "$(curl -s -o /dev/null -w '%{http_code}' "$base/Home/Index")" "200"

# API keys are checked against the path, so the prefix must already be stripped when authentication runs.
auth_name="$name-auth"
auth_base="http://localhost:18081"
user_hash=$(printf '%s' smoke | sha256sum | cut -d' ' -f1)
pass_hash=$(printf '%s' smoke-pass | sha256sum | cut -d' ' -f1)
docker run -d --name "$auth_name" -p 18081:8080 -e LUBELOGGER_BASE_PATH=/lubelogger -e EnableAuth=true \
    -e UserNameHash="$user_hash" -e UserPasswordHash="$pass_hash" "$image" >/dev/null
trap 'docker logs "$name" | tail -20; docker rm -f "$name" "$auth_name" >/dev/null' EXIT
for _ in $(seq 30); do
    curl -fs -o /dev/null "$auth_base/lubelogger/Login" && break
    sleep 1
done
jar=$(mktemp)
curl -s -c "$jar" -o /dev/null -X POST "$auth_base/lubelogger/Login/Login" -d "UserName=smoke&Password=smoke-pass"
apikey=$(curl -s -b "$jar" -X POST "$auth_base/lubelogger/Home/CreateAPIKeyForUser" -d "keyName=smoke" | grep -oE '"apiKey":"[^"]+"' | cut -d'"' -f4)
rm -f "$jar"
check "API key accepted without the prefix" "$(curl -s -o /dev/null -w '%{http_code}' -H "x-api-key: $apikey" "$auth_base/api/vehicles")" "200"
check "API key accepted under the prefix" "$(curl -s -o /dev/null -w '%{http_code}' -H "x-api-key: $apikey" "$auth_base/lubelogger/api/vehicles")" "200"

exit $fail
