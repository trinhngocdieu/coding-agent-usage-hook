#!/usr/bin/env bash
set -euo pipefail
umask 077
root=$(cd "$(dirname "$0")" && pwd)
client=
remove=false
offline=false
die() { echo "$*" >&2; exit 1; }
usage='Usage: bash install.sh [both|claude|codex] [--offline] [--remove]'
for option in "$@"; do
  case "$option" in
    claude|codex|both) [[ -z "$client" ]] || die "$usage"; client=$option ;;
    --offline) offline=true ;;
    --remove) remove=true ;;
    --help|-h) echo "$usage"; exit 0 ;;
    *) die "$usage" ;;
  esac
done

ensure_jq() {
  command -v jq >/dev/null && return
  if $offline || $remove; then die "This operation requires jq on PATH."; fi
  local manager
  for manager in apt-get dnf yum pacman apk zypper brew; do
    command -v "$manager" >/dev/null || continue
    case "$manager" in
      brew) set -- brew install jq ;;
      apk) set -- apk add jq ;;
      pacman) set -- pacman -S --needed --noconfirm jq ;;
      zypper) set -- zypper --non-interactive install jq ;;
      *) set -- "$manager" install -y jq ;;
    esac
    if [[ $manager != brew && $EUID != 0 ]]; then
      command -v sudo >/dev/null || die "Install jq with administrator privileges first."
      set -- sudo "$@"
    fi
    echo "Installing jq: $*"
    "$@" || die "Could not install jq. Install it manually and retry."
    command -v jq >/dev/null || die "Make sure jq is on PATH and retry."
    return
  done
  die "Install jq or a supported package manager (Homebrew on macOS) and retry."
}

# Use two private pipes for the initialize/initialized handshake on Bash 3.2.
read_limit() (
  cd "$HOME" || exit 1
  local pipes pid line remaining id
  pipes=$(mktemp -d) || exit 1
  mkfifo "$pipes/in" "$pipes/out" || exit 1
  codex app-server <"$pipes/in" >"$pipes/out" 2>/dev/null &
  pid=$!
  trap 'kill -KILL "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; rm -f "$pipes/in" "$pipes/out"; rmdir "$pipes"' EXIT
  exec 3>"$pipes/in" 4<"$pipes/out"
  SECONDS=0
  printf '%s\n' '{"id":0,"method":"initialize","params":{"clientInfo":{"name":"turn-usage","version":"1"}}}' >&3
  for id in 0 1; do
    while :; do
      remaining=$((8 - SECONDS))
      (( remaining > 0 )) && IFS= read -r -t "$remaining" line <&4 || exit 1
      jq -e --argjson id "$id" '.id == $id' <<<"$line" >/dev/null || continue
      jq -e 'has("error") | not' <<<"$line" >/dev/null || exit 1
      break
    done
    if [[ $id == 0 ]]; then
      printf '%s\n' '{"method":"initialized"}' '{"id":1,"method":"account/rateLimits/read","params":{"excludeResetCreditDetails":true}}' >&3
    fi
  done
  jq -ce '.result.rateLimits.individualLimit
    | select((.resetsAt | tonumber) > now and .limit != "unlimited")
    | {limit, used, resetsAt, unit: (.unit // "credit")}' <<<"$line"
)

write_file() {
  local tmp
  tmp=$(mktemp "$1.tmp.XXXXXX")
  cat >"$tmp"
  mv -f "$tmp" "$1"
}

# Only edit our own TOML block. Never replace another provider selection.
configure_footer() {
  local config="$home/config.toml" block current='' next backup
  [[ ! -L $config ]] || die "Refusing symlinked settings: $config"
  [[ ! -f $config ]] || current=$(cat "$config")
  block=$(cat <<'TOML'
# BEGIN coding-agent-usage-hook
[mcp_servers.turn-usage]
command = "bash"
args = ["-c", 'exec bash "$HOME/.codex/turn-usage/codex-footer.sh"']

[tui.status_line_provider]
server = "turn-usage"
tool = "statusline"
# END coding-agent-usage-hook
TOML
)
  if $remove; then
    [[ $current == *"$block"* ]] || return 0
    next=${current/"$block"/}
  else
    [[ $current != *"$block"* ]] || return 0
    if grep -Eq 'status_line_provider|mcp_servers.*turn-usage|BEGIN coding-agent-usage-hook' <<<"$current"; then
      echo "Existing Codex footer configuration preserved. Check /statusline." >&2
      return 0
    fi
    next="${current:+$current$'\n\n'}$block"
  fi
  if [[ -f $config ]]; then
    backup=$(mktemp "$config.backup-XXXXXX")
    cat "$config" >"$backup"
    echo "Backup $backup"
  fi
  write_file "$config" <<<"$next"
}

configure() {
  local name=$1 home="$HOME/.$1" config folder original updated backup file limit first=true
  folder="$home/turn-usage"
  if [[ $name == claude ]]; then config="$home/settings.json"; else config="$home/hooks.json"; fi
  [[ ! -L "$config" && ! -L "$folder" ]] || die "Refusing symlinked settings or hook directory: $home"
  original='{}'
  if [[ -e $config ]]; then original=$(cat "$config"); fi
  updated=$(jq -es --arg client "$name" --argjson remove "$remove" -f "$root/settings.jq" <<<"$original")
  if ! $remove; then
    mkdir -p "$folder"
    if [[ $name == claude ]]; then
      set -- claude_transcript.jq claude.sh
    else
      if [[ -e $folder/codex.py || -e $folder/codex.sh ]]; then first=false; fi
      set -- codex.jq footer.jq codex-footer.sh codex.sh
    fi
    for file in "$@"; do write_file "$folder/$file" <"$root/$file"; done
    if [[ $name == codex && $first == true && $offline == false && ! -e $folder/budget.json ]] && command -v codex >/dev/null; then
      if limit=$(read_limit); then
        write_file "$folder/detected.json" <<<"$limit"
        echo "Saved Codex spend limit snapshot."
      else
        echo "Codex limit unavailable. The hook will check each turn."
      fi
    fi
  fi
  if [[ $(jq -S . <<<"$original") != "$(jq -S . <<<"$updated")" ]]; then
    if [[ -e $config ]]; then
      backup=$(mktemp "$config.backup-XXXXXX")
      cat "$config" >"$backup"
      echo "Backup $backup"
    fi
    write_file "$config" <<<"$updated"
  fi
  if [[ $name == codex ]]; then configure_footer; fi
  if $remove; then echo "$name unregistered"; else echo "$name installed"; fi
}

ensure_jq
case "$client" in
  claude|codex) configure "$client" ;;
  *) configure claude; configure codex ;;
esac
