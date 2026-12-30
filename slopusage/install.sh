#!/bin/sh
# Installs the SlopUsage tool on Linux and starts it, so this machine's stats show on the user's Mac:
#   curl -fsSL https://thejoaosv.github.io/slopusage/install.sh | sh
# It updates itself. To remove it, end the command with `| sh -s -- --uninstall`.
# `--allow <login>` answers that Tailscale login, for a machine with a Tailscale tag.
set -eu

fail() { echo "SlopUsage: $1" >&2; exit 1; }

# The whole script is read before anything runs, so a broken download does nothing.
main() {
  allow=""
  uninstall=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --uninstall) uninstall=1 ;;
      --allow) [ $# -gt 1 ] || fail "--allow needs a Tailscale login."; allow="$2"; shift ;;
      *) fail "“$1” isn’t an option. Use --allow <login> or --uninstall." ;;
    esac
    shift
  done
  case "$allow" in *[!A-Za-z0-9@._+-]*) fail "“$allow” isn’t a Tailscale login." ;; esac

  [ "$(uname -s)" = Linux ] || fail "this installer is for Linux."
  case "$(uname -m)" in
    x86_64|amd64) arch=x86_64 ;;
    aarch64|arm64) arch=aarch64 ;;
    *) fail "there is no version for this processor ($(uname -m))." ;;
  esac

  tool="$HOME/.local/bin/slopusage"
  if [ "$(id -u)" = 0 ]; then
    units=/etc/systemd/system
    target=multi-user.target
    ctl() { systemctl "$@"; }
  else
    units="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
    target=default.target
    export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    ctl() { systemctl --user "$@"; }
  fi
  unit="$units/slopusage.service"

  if [ -n "$uninstall" ]; then
    ctl disable --now slopusage.service 2>/dev/null || true
    rm -f "$unit" "$tool"
    ctl daemon-reload 2>/dev/null || true
    rm -rf "${XDG_DATA_HOME:-$HOME/.local/share}/SlopUsage"
    echo "SlopUsage is removed from this machine."
    return
  fi

  command -v curl >/dev/null || fail "install curl first."
  command -v tailscale >/dev/null \
    || fail "this machine needs Tailscale. Run “curl -fsSL https://tailscale.com/install.sh | sh”, then “sudo tailscale up”, and try again."

  # SLOPUSAGE_DOWNLOAD_URL tries a build that isn't released.
  from="${SLOPUSAGE_DOWNLOAD_URL:-https://github.com/thejoaosv/slopusage/releases/latest/download}"
  file="slopusage-linux-$arch.tar.gz"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  echo "Downloading SlopUsage…"
  curl -fsSL "$from/$file" -o "$tmp/$file" || fail "the download failed ($from/$file)."
  curl -fsSL "$from/$file.sha256" -o "$tmp/$file.sha256" || fail "the download failed ($from/$file.sha256)."
  (cd "$tmp" && sha256sum -c "$file.sha256" >/dev/null 2>&1) || fail "the download is damaged. Try again."
  tar -xzf "$tmp/$file" -C "$tmp" slopusage
  mkdir -p "$(dirname "$tool")"
  # A rename, because a program that is running can't be written to.
  install -m 755 "$tmp/slopusage" "$tool.new"
  mv -f "$tool.new" "$tool"
  # Now, because an update that the tool started ends at the restart below.
  rm -rf "$tmp"

  if ! ctl show-environment >/dev/null 2>&1; then
    echo "SlopUsage is installed in $tool, but this machine has no systemd to keep it running."
    echo "Run “$tool serve” yourself, and have it start with the machine."
    return
  fi

  # The service doesn't see the shell's settings, so the ones that move the tools' logs are copied.
  mkdir -p "$units"
  {
    echo "[Unit]"
    echo "Description=Shares AI usage stats with your other machines over Tailscale"
    echo
    echo "[Service]"
    echo "ExecStart=\"$tool\" serve${allow:+ --allow $allow}"
    echo "Restart=always"
    echo "RestartSec=10"
    [ "$(id -u)" = 0 ] && echo "Environment=\"HOME=$HOME\""
    for name in CLAUDE_CONFIG_DIR CODEX_HOME ANTIGRAVITY_HOME COPILOT_HOME GROK_HOME MUSE_HOME \
      PI_CODING_AGENT_DIR PI_CODING_AGENT_SESSION_DIR XDG_DATA_HOME; do
      eval "value=\${$name:-}"
      [ -z "$value" ] || echo "Environment=\"$name=$value\""
    done
    echo
    echo "[Install]"
    echo "WantedBy=$target"
  } > "$unit"
  ctl daemon-reload
  ctl enable slopusage.service 2>/dev/null
  ctl restart slopusage.service

  # Keeps it running after logging out.
  if [ "$(id -u)" != 0 ] && ! loginctl enable-linger 2>/dev/null; then
    echo "To keep it running while you are logged out, run “sudo loginctl enable-linger $(id -un)”."
  fi

  # It answers within a few seconds of starting.
  tries=0
  while [ $tries -lt 10 ]; do
    if "$tool" status 2>/dev/null; then return; fi
    tries=$((tries + 1))
    sleep 1
  done
  "$tool" status
}

main "$@"
