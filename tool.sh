#!/bin/bash

# Helper script to invoke `bindgen.cr`

# macOS before 12.3 has no `readlink -f`, but coreutils' greadlink
BASE="$(dirname "$(readlink -f "$0" 2>/dev/null || greadlink -f "$0")")"

CLANG_DIR="$BASE/clang"
PARSER="$CLANG_DIR/parser"
SOURCE_FILE="$BASE/src/bindgen.cr"

function print_clang_error {
  echo "  Bindgen requires a full installation of Clang, its libraries and development"
  echo "  headers.  Please install these first, and restart this script."
  echo "  You can also manually run 'cmake . && make' in clang/ for debugging this issue."
  echo "  Full path to clang/: $CLANG_DIR"
}

# `make` leaves the tool alone if the change doesn't concern it.  CMake refuses
# the cache of another directory, left if this one was moved or copied.
function build_parser {
  (
    cd "$CLANG_DIR" || exit
    if [ -f CMakeCache.txt ] && ! grep -qxF "CMAKE_HOME_DIRECTORY:INTERNAL=$CLANG_DIR" CMakeCache.txt; then
      rm -rf CMakeCache.txt CMakeFiles
    fi

    cmake . && make && touch parser
  )
}

# Is a source newer than the clang tool, for example after an upgrade?  The
# build writes `generated.hpp` itself.
function parser_outdated {
  [ -n "$(cd "$CLANG_DIR" && find src include CMakeLists.txt crystal.cmake llvm.cmake find_clang.cr \
    -type f ! -name generated.hpp -newer parser -print -quit 2>/dev/null)" ]
}

if [ ! -f "$PARSER" ]; then
  echo "** clang/parser not found.  Building now." >&2
  build_parser >&2 || { print_clang_error >&2; exit 1; }
elif parser_outdated; then
  echo "** clang/parser is older than its sources.  Building it again." >&2
  build_parser >&2 || {
    print_clang_error >&2
    echo "** Going on with the outdated clang/parser." >&2
  }
fi

OLD_PWD="$PWD"
cd "$BASE"

# Build bindgen itself, unless it's up to date.
BINARY="$BASE/bin/bindgen"

# The sources, and the shards they use.
SOURCES=(src assets builtin_types.yml shard.yml shard.lock lib)

# The binary reads files of the directory it was built in, which this one isn't
# any more if it was moved or copied.
BUILT_IN="$BASE/bin/.built_in"

function binary_moved {
  [ -f "$BUILT_IN" ] && [ "$(cat "$BUILT_IN")" != "$BASE" ]
}

if [ ! -x "$BINARY" ] || binary_moved || [ -n "$(find "${SOURCES[@]}" -newer "$BINARY" -print -quit 2>/dev/null)" ]; then
  if ! command -v crystal > /dev/null; then
    echo "** Can't build bin/bindgen: \`crystal\` isn't in your \$PATH." >&2
    exit 127
  fi

  echo "** Building bin/bindgen." >&2
  mkdir -p bin
  crystal build "$SOURCE_FILE" -o "$BINARY" || {
    echo "** Building bin/bindgen failed.  Did you run \`shards install\` in $BASE?" >&2
    exit 1
  }
  echo "$BASE" > "$BUILT_IN"
fi

# Paths, also the one of `--chdir`, are relative to the directory of the user.
cd "$OLD_PWD"
exec "$BINARY" "$@"
