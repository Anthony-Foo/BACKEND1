#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET="$ROOT/common"
SOURCE_DIR="${COURSE_COMMON:-}"
BASE='https://raw.githubusercontent.com/nader-sehat/UCLA-ECE-180DA-DW-2026/main/OoOFinalProject-Files/common'
FILES=(rv32_ooo_pkg.sv frontend_backend_if.sv backend_memory_if.sv csr_accelerator_if.sv)
mkdir -p "$TARGET"
for file in "${FILES[@]}"; do
  if [[ -s "$TARGET/$file" ]]; then
    echo "Using $TARGET/$file"
    continue
  fi
  if [[ -n "$SOURCE_DIR" ]]; then
    cp "$SOURCE_DIR/$file" "$TARGET/$file"
  else
    if command -v curl >/dev/null 2>&1; then
      curl --fail --location --show-error --silent "$BASE/$file" -o "$TARGET/$file.tmp"
    elif command -v wget >/dev/null 2>&1; then
      wget -q "$BASE/$file" -O "$TARGET/$file.tmp"
    else
      echo "Please install curl/wget or set COURSE_COMMON=/absolute/path/to/course/common" >&2
      exit 1
    fi
    mv "$TARGET/$file.tmp" "$TARGET/$file"
  fi
  [[ -s "$TARGET/$file" ]] || { echo "Missing/empty shared file: $file" >&2; exit 1; }
  echo "Added official course file: $file"
done
