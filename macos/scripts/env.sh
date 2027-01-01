# Sourced by the macOS build scripts (copied to $BAR_BUILD_ROOT/scripts on the Mac).
#   B                      BAR_BUILD_ROOT, default $HOME/build/bar
#   wrap KIND COMMAND...   a heavy step, under BAR_WRAP (BAR_WRAP KIND -- COMMAND...) or
#                          directly when that is empty. Unset, BAR_WRAP comes from the
#                          local.conf that ios/Makefile copies to $B/src. Wrap once: the
#                          command runs with BAR_WRAPPED=1, and inside a wrapped step
#                          wrap runs it directly.
B=${BAR_BUILD_ROOT:-$HOME/build/bar}
[ "${BAR_WRAP+set}" = set ] || BAR_WRAP=$(cat "$B/local.conf" "$B/src/local.conf" 2>/dev/null | sed -n "s/^BAR_WRAP=//p" | tail -1)
export BAR_WRAP
wrap() { local k=$1; shift; if [ -n "$BAR_WRAP" ] && [ -z "${BAR_WRAPPED:-}" ]; then $BAR_WRAP "$k" -- env BAR_WRAPPED=1 "$@"; else "$@"; fi; }
export PATH=/opt/homebrew/bin:/opt/homebrew/opt/bison/bin:/opt/homebrew/opt/flex/bin:$PATH
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK=1
