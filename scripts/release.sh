#!/bin/zsh
set -euo pipefail
PROJECT_ROOT="${0:A:h:h}"
cd "$PROJECT_ROOT"
APP_PATH=""
OUTPUT_ROOT="$PROJECT_ROOT/build/releases"
while (( $# )); do
  case "$1" in
    --app) (( $# >= 2 )) || { print -u2 '--app requires a path'; exit 2; }; APP_PATH="$2"; shift 2 ;;
    --output-root) (( $# >= 2 )) || { print -u2 '--output-root requires a path'; exit 2; }; OUTPUT_ROOT="$2"; shift 2 ;;
    *) print -u2 "Unknown option: $1"; exit 2 ;;
  esac
done
if [[ -z "$APP_PATH" ]]; then
  zsh scripts/build.sh --universal
  APP_PATH="$PROJECT_ROOT/build/MacExplorer.app"
fi
python3 scripts/release/prepare_development.py --app "$APP_PATH" --output-root "$OUTPUT_ROOT"
