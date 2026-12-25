# shellcheck shell=bash
# Which changed files change what a release ships. Sourced (in bash, from the
# repository's root) by release.sh. From zfls's changes.sh.

# matches FILE GLOB...: whether FILE matches one of the globs
matches() {
  local f=$1 pat
  shift
  for pat in "$@"; do
    # shellcheck disable=SC2254
    case "$f" in $pat) return 0 ;; esac
  done
  return 1
}

mapfile -t not_shipped < <(grep -vE '^\s*(#|$)' .github/workflows/not-shipped.txt)

# keeps_release FILE REV: whether the change to FILE from REV to HEAD leaves
# what a release ships as it was: FILE is listed in not-shipped.txt, is again
# as it was at REV, or is Zig source in which only whole-line comments and
# blank lines changed.
keeps_release() {
  local f=$1 rev=$2
  matches "$f" "${not_shipped[@]}" && return 0
  git diff --quiet "$rev" HEAD -- "$f" && return 0
  case "$f" in *.zig) ;; *) return 1 ;; esac
  # the lines added and removed, from the first hunk on
  ! git diff -U0 "$rev" HEAD -- "$f" | sed -n '/^@@/,$p' | grep '^[-+]' |
    grep -qvE '^[-+][[:space:]]*(//.*)?$'
}

# shipped_change REV: the first file changed since REV that changes what a
# release ships, or nothing. CI's own commits (the next version begun on dev,
# marked [skip ci]) do not count.
shipped_change() {
  local f changed
  changed=$(git log --format= --name-only --invert-grep --grep='\[skip ci\]' "$1..HEAD" | sort -u)
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    keeps_release "$f" "$1" && continue
    echo "$f"
    return
  done <<< "$changed"
}
