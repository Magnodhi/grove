#!/usr/bin/env bash
# PostToolUse (Edit|Write): gofmt the Go file Claude just wrote. Silent unless
# gofmt fails, in which case its error goes back to Claude.
f="$(jq -r '.tool_input.file_path // empty')"
case "$f" in
*.go) [ -f "$f" ] || exit 0 ;;
*) exit 0 ;;
esac
command -v gofmt >/dev/null || exit 0
if ! out="$(gofmt -w "$f" 2>&1)"; then
  echo "gofmt failed on $f:" >&2
  echo "$out" >&2
  exit 2
fi
