#!/bin/bash
# Render offline fixtures and fail if a variant crashes, goes blank, or is missing.
set -euo pipefail
cd "$(dirname "$0")/.."
destination="${1:-$PWD/snapshots}"
mkdir -p "$destination"
destination="$(cd "$destination" && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swift build --product TunePresence
app="$(swift build --show-bin-path)/TunePresence"
"$app" --snapshot "$scratch" player-checks
for variant in playing blue spotify youtube paused empty private airplay settings welcome locale-ko locale-de locale-ar; do
    "$app" --snapshot "$scratch" "$variant"
done

require_image() {
    local file="$scratch/$1.png"
    if [[ ! -s "$file" || "$(stat -f%z "$file")" -lt 12000 ]]; then
        echo "Missing or unexpectedly small snapshot: $file" >&2
        exit 1
    fi
}

for variant in playing blue spotify youtube paused empty private airplay ko de ar; do
    require_image "popover-$variant-dark"
    require_image "popover-$variant-light"
done
require_image window-playing-dark
for suffix in '' -ko -de -ar; do
    for variant in spotify youtube private; do
        require_image "popover-$variant$suffix-dark"
        require_image "popover-$variant$suffix-light"
    done
    require_image "welcome$suffix"
    require_image "sharing$suffix"
    for tab in general sources presence artwork advanced about; do
        require_image "settings-$tab$suffix-dark"
    done
    require_image "settings-general$suffix-light"
    require_image "settings-presence$suffix-light"
done
cp "$scratch"/*.png "$destination/"
echo "Validated $(find "$scratch" -name '*.png' | wc -l | tr -d ' ') snapshots."
