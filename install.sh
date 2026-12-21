#!/bin/sh
set -eu

repo="${REXSTAGE_REPO:-wuyuxiangX/rexstage}"
src_dir="${REXSTAGE_SRC:-$HOME/.local/share/rexstage}"
config_file="${REX_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/rex/init.lua}"
config="$(dirname "$config_file")"
appdir="${APPDIR:-$HOME/Applications}"
bindir="${PREFIX:-$HOME/.local}/bin"

fail() { echo "rexstage: $*" >&2; exit 1; }

render_lua_init() {
  awk -v appdir="$appdir" '{
    idx = index($0, "@APPDIR@")
    if (idx > 0) {
      print substr($0, 1, idx - 1) appdir substr($0, idx + 8)
    } else {
      print
    }
  }' "$1" > "$2"
}

[ "$(uname -s)" = Darwin ] || fail "rexstage runs on macOS only."
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$major" -ge 14 ] || fail "rexstage needs macOS 14 or later. This Mac has $(sw_vers -productVersion)."
command -v jq >/dev/null 2>&1 || fail "rexstage needs jq. Run: brew install jq"
command -v rex >/dev/null 2>&1 || fail "rexstage needs Rex and its rex command: https://www.superlogical.com/rex/docs/installation"
rex_bin="$(command -v rex)"
rex version >/dev/null 2>&1 || fail "$rex_bin doesn't run. Check your Rex install."

# Seamless migration from legacy ~/.rexweb -> ~/.rexstage (preserves token so open panes reconnect cleanly).
mkdir -p "$HOME/.rexstage"
if [ -d "$HOME/.rexweb" ]; then
  for f in token config.json fallback-html fallback-browser; do
    if [ -f "$HOME/.rexweb/$f" ] && [ ! -f "$HOME/.rexstage/$f" ]; then
      if [ "$f" = "token" ]; then
        (umask 077 && cp "$HOME/.rexweb/$f" "$HOME/.rexstage/$f")
      else
        cp "$HOME/.rexweb/$f" "$HOME/.rexstage/$f"
      fi
    fi
  done
  [ -f "$HOME/.rexstage/token" ] && chmod 600 "$HOME/.rexstage/token"
fi

# Detect local source checkout vs. one-line remote pipe (`curl -fsSL ... | sh`).
here=""
if [ -n "${0:-}" ] && [ -f "$0" ]; then
  cand="$(cd "$(dirname "$0")" && pwd -P)"
  [ -f "$cand/Makefile" ] && here="$cand"
fi

install_prebuilt() {
  arch="$(uname -m)"
  url="https://github.com/$repo/releases/latest/download/RexStage-macos-${arch}.tar.gz"
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "$tmp_dir"' EXIT
  trap 'rm -rf "$tmp_dir"; exit 130' INT
  trap 'rm -rf "$tmp_dir"; exit 143' TERM

  if ! curl -fsSL "$url" -o "$tmp_dir/rexstage.tar.gz" 2>/dev/null; then
    rm -rf "$tmp_dir"
    trap - EXIT INT TERM
    return 1
  fi
  tar -xzf "$tmp_dir/rexstage.tar.gz" -C "$tmp_dir" || { rm -rf "$tmp_dir"; trap - EXIT INT TERM; return 1; }
  [ -d "$tmp_dir/RexStage.app" ] || { rm -rf "$tmp_dir"; trap - EXIT INT TERM; return 1; }

  echo "installing prebuilt RexStage.app ($arch)"
  mkdir -p "$appdir" "$bindir"
  rm -rf "$appdir/.RexStage.app.staging" "$appdir/.RexStage.app.old"
  cp -R "$tmp_dir/RexStage.app" "$appdir/.RexStage.app.staging"
  xattr -dr com.apple.quarantine "$appdir/.RexStage.app.staging" 2>/dev/null || true

  pkill -x RexStage 2>/dev/null || true
  pkill -x RexWeb 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x RexStage >/dev/null 2>&1 || break; sleep 0.05; done

  if [ -d "$appdir/RexWeb.app" ]; then
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$appdir/RexWeb.app" 2>/dev/null || true
    rm -rf "$appdir/RexWeb.app"
  fi
  if [ -d "$appdir/RexStage.app" ]; then mv "$appdir/RexStage.app" "$appdir/.RexStage.app.old"; fi
  mv "$appdir/.RexStage.app.staging" "$appdir/RexStage.app"
  rm -rf "$appdir/.RexStage.app.old"

  ln -sf "$appdir/RexStage.app/Contents/Resources/rexstage" "$bindir/rexstage"
  ln -sf "$bindir/rexstage" "$bindir/rexweb"
  mkdir -p "$config/rexstage"
  render_lua_init "$appdir/RexStage.app/Contents/Resources/init.lua" "$config/rexstage/init.lua"
  if [ -f "$appdir/RexStage.app/Contents/Resources/uninstall.sh" ]; then
    mkdir -p "$src_dir"
    cp "$appdir/RexStage.app/Contents/Resources/uninstall.sh" "$src_dir/uninstall.sh"
    chmod +x "$src_dir/uninstall.sh"
  fi

  rm -rf "$tmp_dir"
  trap - EXIT INT TERM
  return 0
}

installed_via_prebuilt=0
if [ -z "$here" ] && [ "${REXSTAGE_FROM_SOURCE:-0}" != "1" ]; then
  if install_prebuilt; then
    installed_via_prebuilt=1
  fi
fi

if [ "$installed_via_prebuilt" -eq 0 ]; then
  if [ -z "$here" ]; then
    command -v git >/dev/null 2>&1 || fail "git is required to build from source."
    if [ -d "$src_dir/.git" ]; then
      echo "updating source in $src_dir"
      (git -C "$src_dir" fetch --depth 1 origin HEAD >/dev/null 2>&1 &&
        git -C "$src_dir" reset --hard FETCH_HEAD >/dev/null 2>&1) ||
        fail "failed to update $src_dir. Check your network connection or remove $src_dir and retry."
    else
      echo "cloning $repo into $src_dir"
      tmp_clone="$(mktemp -d "${TMPDIR:-/tmp}/rexstage-clone.XXXXXX")"
      if ! git clone --depth 1 "https://github.com/$repo.git" "$tmp_clone/repo" >/dev/null; then
        rm -rf "$tmp_clone"
        fail "failed to clone https://github.com/$repo. Check your network connection."
      fi
      rm -rf "$src_dir"
      mkdir -p "$(dirname "$src_dir")"
      mv "$tmp_clone/repo" "$src_dir"
      rm -rf "$tmp_clone"
    fi
    here="$src_dir"
  fi
  xcode-select -p >/dev/null 2>&1 && xcrun --find swiftc >/dev/null 2>&1 ||
    fail "rexstage needs the Xcode command line tools to build from source. Run: xcode-select --install, then run install again."
  echo "building RexStage.app"
  make -C "$here" install APPDIR="$appdir" PREFIX="$(dirname "$bindir")" >/dev/null
  mkdir -p "$config/rexstage"
  render_lua_init "$here/lua/init.lua" "$config/rexstage/init.lua"
fi

cfg="$HOME/.rexstage/config.json"
if [ -f "$cfg" ] && jq -e 'type == "object"' "$cfg" >/dev/null 2>&1; then
  tmp="$(mktemp "$HOME/.rexstage/.config.XXXXXX")"
  jq --arg b "$rex_bin" '.rex_bin = $b' "$cfg" > "$tmp" && mv "$tmp" "$cfg"
elif [ -f "$cfg" ]; then
  echo "warning: $cfg isn't valid JSON, so rexstage ignores it. Fix it, then run install again." >&2
else
  jq -n --arg b "$rex_bin" '{rex_bin: $b}' > "$cfg"
fi

line='require("rexstage").setup{}'
mkdir -p "$config"
if [ -f "$config_file" ] && grep -Eqs "require[[:space:]]*\(?[\"']rexweb[\"']" "$config_file" && ! grep -Eqs "require[[:space:]]*\(?[\"']rexstage[\"']" "$config_file"; then
  cp "$config_file" "$config_file.before-rexstage"
  sed -i '' -E "s/require([[:space:]]*\(?[[:space:]]*[\"'])rexweb([\"'])/require\1rexstage\2/g" "$config_file"
  if rex config check "$config_file" >/dev/null 2>&1 || ! rex config check --help >/dev/null 2>&1; then
    echo "migrated require(\"rexweb\") -> require(\"rexstage\") in $config_file"
    rm -rf "$config/rexweb"
  else
    cp "$config_file.before-rexstage" "$config_file"
    fail "migrating $config_file failed validation, so rexstage put it back. Update require(\"rexstage\").setup{} manually, then run: rex config reload"
  fi
elif ! grep -Eqs "require[[:space:]]*\(?[\"']rexstage[\"']" "$config_file" 2>/dev/null; then
  had_cfg=0
  if [ -f "$config_file" ]; then
    had_cfg=1
    cp "$config_file" "$config_file.before-rexstage"
  fi
  printf '\n%s\n' "$line" >> "$config_file"
  if rex config check "$config_file" >/dev/null 2>&1 || ! rex config check --help >/dev/null 2>&1; then
    echo "added $line to $config_file"
  else
    if [ "$had_cfg" -eq 1 ]; then
      cp "$config_file.before-rexstage" "$config_file"
    else
      rm -f "$config_file"
    fi
    fail "adding $line made $config_file invalid, so rexstage put it back. Add the line yourself, then run: rex config reload"
  fi
fi
rex config reload >/dev/null 2>&1 || echo "warning: rex config reload failed. Check $config_file with: rex config check" >&2

# Start RexStage immediately so any existing panes reconnect cleanly (retry once if LaunchServices is still tearing down the previous instance).
sleep 0.3
open -g "$appdir/RexStage.app" 2>/dev/null || { sleep 0.6; open -g "$appdir/RexStage.app"; }

echo
case ":$PATH:" in
  *":$bindir:"*) "$bindir/rexstage" doctor || true ;;
  *)
    "$bindir/rexstage" doctor || true
    echo
    echo "$bindir isn't on your PATH. Add it with:"
    echo "  echo 'export PATH=\"$bindir:\$PATH\"' >> ~/.zprofile && export PATH=\"$bindir:\$PATH\""
    echo "Until then, run $bindir/rexstage"
    ;;
esac

if "$bindir/rexstage" html-links status 2>/dev/null | grep -q '^Off'; then
  echo
  echo "Note: local .html files are not yet routed to RexStage.app."
  echo "      Run \"rexstage html-links on\" (or set RexStage.app in Finder Get Info) if you want Cmd+click on .html in Rex to open in RexStage."
fi

echo
echo "rexstage is installed. Press Shift-Cmd-B in Rex, or run: rexstage open example.com"
