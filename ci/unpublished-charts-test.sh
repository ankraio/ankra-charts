#!/usr/bin/env bash
# scripts/unpublished-charts.sh against a fake registry: it reports exactly the
# chart whose version is missing, and fails instead of reporting one when the
# registry does not give a clear answer.
set -euo pipefail

# shellcheck source=ci/env.sh
source "$(dirname "$0")/env.sh"

work="${CI_SCRATCH}/unpublished-charts"
rm -rf "${work}"
mkdir -p "${work}/charts"/{released,bumped,broken}
printf 'apiVersion: v2\nmaintainers:\n  - email: a@example.com\n    name: Somebody\nname: released\nversion: 1.0.0\n' > "${work}/charts/released/Chart.yaml"
printf 'apiVersion: v2\nname: bumped\nversion: "1.1.0"\n' > "${work}/charts/bumped/Chart.yaml"
printf 'apiVersion: v2\nname: broken\nversion: 1.0.0\n' > "${work}/charts/broken/Chart.yaml"

# /token always answers; released 1.0.0 and bumped 1.0.0 exist; any question
# about the chart "broken" is an outage.
cat > "${work}/registry.py" << 'REGISTRY'
import http.server
import sys

PUBLISHED = {"/v2/test/released/manifests/1.0.0", "/v2/test/bumped/manifests/1.0.0"}


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith("/token"):
            status, body = 200, b'{"token": "t"}'
        elif "/broken/" in self.path:
            status, body = 403, b"{}"
        else:
            status, body = (200 if self.path in PUBLISHED else 404), b"{}"
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *arguments):
        pass


server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
with open(sys.argv[1], "w", encoding="utf-8") as port_file:
    port_file.write(str(server.server_port))
server.serve_forever()
REGISTRY
python3 "${work}/registry.py" "${work}/port" &
registry_pid=$!
trap 'kill "${registry_pid}" 2> /dev/null || true' EXIT
for _ in $(seq 50); do
  [[ -s "${work}/port" ]] && break
  sleep 0.1
done

REGISTRY_URL="http://127.0.0.1:$(cat "${work}/port")"
export REGISTRY_URL REPOSITORY_PREFIX=test

missing="$(bash scripts/unpublished-charts.sh "${work}/charts/released" "${work}/charts/bumped")"
if [[ "${missing}" != "${work}/charts/bumped" ]]; then
  echo "FAIL: expected only charts/bumped to be unpublished, got '${missing}'" >&2
  exit 1
fi
missing="$(bash scripts/unpublished-charts.sh "${work}/charts/released")"
if [[ -n "${missing}" ]]; then
  echo "FAIL: expected nothing to be unpublished, got '${missing}'" >&2
  exit 1
fi
if bash scripts/unpublished-charts.sh "${work}/charts/broken"; then
  echo "FAIL: a registry error was read as an answer" >&2
  exit 1
fi
echo "unpublished-charts: a missing version is found, a published one is not, a registry error fails"
