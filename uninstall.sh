#!/bin/sh
set -eu

config_file="${REX_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/rex/init.lua}"
config="$(dirname "$config_file")"
appdir="${APPDIR:-$HOME/Applications}"
bindir="${PREFIX:-$HOME/.local}/bin"
cli="$bindir/rexstage"
[ -x "$cli" ] || cli="$bindir/rexweb"

if [ -x "$cli" ]; then
  # Restore any macOS default handlers currently routed to RexStage (web, html, images, video, audio, pdf, md).
  if command -v jq >/dev/null 2>&1; then
    routes_json="$("$cli" route status --json 2>/dev/null || true)"
    if [ -n "$routes_json" ]; then
      for grp in $(printf '%s\n' "$routes_json" | jq -r '.routes[]? | select(.on == true) | .group' 2>/dev/null || true); do
        echo "restoring default handler for \"$grp\"..."
        "$cli" route "$grp" off >/dev/null 2>&1 || echo "warning: couldn't restore default handler for \"$grp\"." >&2
      done
    fi
  else
    if "$cli" links status 2>/dev/null | grep -q '^On'; then
      echo "putting your previous default browser back (macOS asks you to confirm)"
      "$cli" links off || echo "warning: couldn't restore your default browser. Choose one in System Settings > Desktop & Dock." >&2
    fi
    if "$cli" html-links status 2>/dev/null | grep -q '^On'; then
      echo "putting your previous default HTML handler back"
      "$cli" html-links off || echo "warning: couldn't restore your default HTML handler." >&2
    fi
  fi

  if command -v rex >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
    "$cli" ls --json 2>/dev/null | jq -r '.panels[]? | .session, .id' 2>/dev/null | while IFS= read -r sid && IFS= read -r id; do
      if [ -n "$sid" ]; then
        rex block close -s "$sid" "$id" >/dev/null 2>&1 || true
      else
        rex block close "$id" >/dev/null 2>&1 || true
      fi
    done
  fi
fi

# Stop RexStage and remove installed bundles & symlinks without requiring make or source repo.
pkill -x RexStage 2>/dev/null || true
pkill -x RexWeb 2>/dev/null || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$appdir/RexStage.app" 2>/dev/null || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$appdir/RexWeb.app" 2>/dev/null || true
rm -rf "$appdir/RexStage.app" "$appdir/RexWeb.app" "$bindir/rexstage"
if [ -L "$bindir/rexweb" ]; then
  link_target="$(readlink "$bindir/rexweb" 2>/dev/null || true)"
  case "$link_target" in
    *rexstage*|*RexStage*|*RexWeb*) rm -f "$bindir/rexweb" ;;
  esac
fi

rm -rf "$config/rexstage" "$config/rexweb"
if [ -f "$config_file" ] && grep -Eqs "require[[:space:]]*\(?[\"'](rexstage|rexweb)[\"']" "$config_file"; then
  backup="$(mktemp)"
  cp "$config_file" "$backup"
  # Remove both single-line and multi-line require("rexstage").setup{ ... } blocks cleanly.
  awk '
    BEGIN { skip = 0; depth = 0 }
    {
      if (!skip && $0 ~ /require[[:space:]]*\(?["'\''](rexstage|rexweb)["'\'']/) {
        line = $0
        opens = gsub(/\{/, "{", line)
        closes = gsub(/\}/, "}", line)
        if (opens > closes) {
          skip = 1
          depth = opens - closes
        }
        next
      }
      if (skip) {
        line = $0
        opens = gsub(/\{/, "{", line)
        closes = gsub(/\}/, "}", line)
        depth += opens - closes
        if (depth <= 0) skip = 0
        next
      }
      print
    }
  ' "$backup" > "$config_file"
  if command -v rex >/dev/null 2>&1 && rex config check --help >/dev/null 2>&1 && ! rex config check "$config_file" >/dev/null 2>&1; then
    cp "$backup" "$config_file"
    echo "warning: couldn't safely edit $config_file automatically; remove the rexstage require() block manually." >&2
  fi
  rm -f "$backup"
fi
rex config reload >/dev/null 2>&1 || true

if [ "${1:-}" = "--purge" ]; then
  rm -rf "$HOME/.rexstage" "$HOME/.rexweb" \
    "$HOME/Library/WebKit/dev.wuyuxiang.rexstage" "$HOME/Library/Caches/dev.wuyuxiang.rexstage" \
    "$HOME/Library/HTTPStorages/dev.wuyuxiang.rexstage" "$HOME/Library/Saved Application State/dev.wuyuxiang.rexstage.savedState" \
    "$HOME/Library/Preferences/dev.wuyuxiang.rexstage.plist" \
    "$HOME/Library/WebKit/dev.coey.rexweb" "$HOME/Library/Caches/dev.coey.rexweb" \
    "$HOME/Library/HTTPStorages/dev.coey.rexweb" "$HOME/Library/Saved Application State/dev.coey.rexweb.savedState" \
    "$HOME/Library/Preferences/dev.coey.rexweb.plist"
  rm -f "$config_file.before-rexstage" "$config_file.before-rexweb"
  echo "removed rexstage, its settings, and its cookies and site data"
else
  echo "removed rexstage. Its settings, cookies, and site data are still in ~/.rexstage and ~/Library."
  echo "Run ./uninstall.sh --purge to delete them too."
fi
