# Sourced by the app scripts: the settings in local.conf (local.conf.example lists
# them). Looks at the checkout's root, then at $BAR_BUILD_ROOT/local.conf (a build
# from a clean checkout, such as a CI worktree, finds its settings there). A variable
# already in the environment wins over the file.
_bar_conf_load() {
  local f=$1 line k
  [ -f "$f" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    [[ $line =~ ^(BAR_[A-Z0-9_]+)=(.*)$ ]] || continue
    k=${BASH_REMATCH[1]}
    [ -n "${!k+x}" ] || export "$k=${BASH_REMATCH[2]}"
  done < "$f"
  BAR_CONF_FILE=$f
}
BAR_CONF_FILE=
_bar_conf_load "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/local.conf" \
  || _bar_conf_load "${BAR_BUILD_ROOT:-$HOME/build/bar}/local.conf" || true
[ -n "${BAR_BUILD_ROOT:-}" ] || BAR_BUILD_ROOT=$HOME/build/bar
[ -n "${BAR_BUNDLE_ID:-}" ] || BAR_BUNDLE_ID=com.example.bar
export BAR_BUILD_ROOT BAR_BUNDLE_ID

# bar_wrap KIND COMMAND...: a heavy step, under BAR_WRAP when set. Wrap once: the
# command runs with BAR_WRAPPED=1, and inside a wrapped step it runs directly.
bar_wrap() {
  local kind=$1; shift
  if [ -n "${BAR_WRAP:-}" ] && [ -z "${BAR_WRAPPED:-}" ]; then "$BAR_WRAP" "$kind" -- env BAR_WRAPPED=1 "$@"; else "$@"; fi
}

# bar_app_icon APP_DIR: BAR_APP_ICON (a 1024 x 1024 PNG; a relative path is from the
# local.conf it is set in) as a generated asset catalog, used in place of BAR's icon.
# A BAR_ART_AT_RUNTIME build without one uses the project's own icon, Art/ (LICENSE).
# Otherwise the catalog is removed and BAR's icon (scripts/lobby-art.sh) is the app's.
bar_app_icon() {
  local cat=$1/Resources/Local.generated.xcassets icon=${BAR_APP_ICON:-}
  rm -rf "$cat"
  BAR_ICON_SET=
  if [ -z "$icon" ] && [ "${BAR_ART_AT_RUNTIME:-}" = 1 ]; then icon=$1/Art/prebuilt-icon-1024.png; fi
  [ -n "$icon" ] || return 0
  case $icon in /*) ;; *) icon=$(dirname "${BAR_CONF_FILE:-.}")/$icon ;; esac
  [ -f "$icon" ] || { echo "BAR_APP_ICON: no file $icon" >&2; return 1; }
  [ "$(sips -g pixelWidth -g pixelHeight "$icon" | awk '/pixel/{print $2}' | tr '\n' ' ')" = "1024 1024 " ] \
    || { echo "BAR_APP_ICON: $icon is not a 1024 x 1024 image" >&2; return 1; }
  mkdir -p "$cat/LocalIcon.appiconset"
  echo '{ "info" : { "author" : "xcode", "version" : 1 } }' > "$cat/Contents.json"
  cp "$icon" "$cat/LocalIcon.appiconset/icon-1024.png"
  cp "$1/Resources/Assets.xcassets/AppIcon.appiconset/Contents.json" "$cat/LocalIcon.appiconset/"
  echo "[app] icon from $icon"
  BAR_ICON_SET=LocalIcon
}

# bar_xcconfig FILE: the settings the Xcode build reads (Base.xcconfig includes it).
bar_xcconfig() {
  bar_app_icon "$(dirname "$(dirname "$1")")"
  {
    echo "// Generated from local.conf by scripts/conf.sh. Do not edit or commit."
    echo "BAR_BUNDLE_ID_BASE = $BAR_BUNDLE_ID"
    [ -n "${BAR_TEAM_ID:-}" ] && echo "DEVELOPMENT_TEAM = $BAR_TEAM_ID"
    [ -n "$BAR_ICON_SET" ] && echo "BAR_APP_ICON_SET = $BAR_ICON_SET"
    # lobby-art.sh --check, run by the Xcode build, reads it from the environment.
    echo "BAR_ART_AT_RUNTIME = ${BAR_ART_AT_RUNTIME:-}"
    # Info.plist values (project.yml); // would start a comment, so URLs are split.
    local k v sep='/$()/'
    for k in BAR_LOBBY_HOST BAR_LOBBY_PORT BAR_CONTENT_URL BAR_PUSH_URL BAR_GAME_HOST; do
      v=${!k:-}
      echo "$k = ${v//\/\//$sep}"
    done
  } > "$1"
}

# bar_entitlements FILE: push only with somewhere to send the token. A free Apple
# account cannot sign aps-environment, so it is left out otherwise.
bar_entitlements() {
  if [ -n "${BAR_PUSH_URL:-}" ]; then
    /usr/libexec/PlistBuddy -c 'Add :aps-environment string development' "$1" 2>/dev/null \
      || /usr/libexec/PlistBuddy -c 'Set :aps-environment development' "$1"
  else
    /usr/libexec/PlistBuddy -c 'Delete :aps-environment' "$1" 2>/dev/null || true
  fi
}
