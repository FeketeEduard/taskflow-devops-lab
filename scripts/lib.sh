#!/usr/bin/env bash
# Shared helpers for the bash scripts in this repo. Source it, don't run it:
#   source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
#
# Why a library? Every script needs the same things (coloured logs, "is this
# tool installed?", "fail loudly"). Writing them once keeps scripts short and
# consistent.

# Colours only when writing to a terminal (not in CI logs or when piped).
if [[ -t 1 ]]; then
  _c_blue=$'\033[34m' _c_yellow=$'\033[33m' _c_red=$'\033[31m' _c_green=$'\033[32m' _c_reset=$'\033[0m'
else
  _c_blue="" _c_yellow="" _c_red="" _c_green="" _c_reset=""
fi

info() { printf '%s==>%s %s\n' "$_c_blue" "$_c_reset" "$*"; }
ok()   { printf '%s ok%s %s\n' "$_c_green" "$_c_reset" "$*"; }
warn() { printf '%swarn%s %s\n' "$_c_yellow" "$_c_reset" "$*" >&2; }
die()  { printf '%serror%s %s\n' "$_c_red" "$_c_reset" "$*" >&2; exit 1; }

# require_cmd kubectl kind docker  -> exits with a helpful message if one is missing
require_cmd() {
  local missing=()
  for cmd in "$@"; do
    command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
  done
  if ((${#missing[@]})); then
    die "missing required tool(s): ${missing[*]} - run scripts/bootstrap-wsl.sh"
  fi
}

# repo_root -> absolute path of the git repository, so scripts work from any directory
repo_root() {
  git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel
}

# confirm "Delete everything?"  -> returns 0 on y/yes. Skipped (yes) when ASSUME_YES=1.
confirm() {
  [[ "${ASSUME_YES:-0}" == "1" ]] && return 0
  local reply
  read -r -p "$1 [y/N] " reply
  [[ "$reply" =~ ^[Yy]([Ee][Ss])?$ ]]
}
