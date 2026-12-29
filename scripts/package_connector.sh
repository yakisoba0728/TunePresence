#!/bin/bash
# A separate tarball keeps pre-1.6 clients that select the first ZIP on the app update path.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
COPYFILE_DISABLE=1 tar -czf dist/TunePresence-Connector.tar.gz \
    extension/manifest.json extension/content.js extension/background.js extension/README.md extension/PRIVACY.md \
    extension/icons/icon-{16,32,48,128}.png
tar -tzf dist/TunePresence-Connector.tar.gz
