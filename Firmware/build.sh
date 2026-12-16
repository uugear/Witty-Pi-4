#!/usr/bin/env bash
# Build firmware for Witty Pi 4, Witty Pi 4 Mini and Witty Pi 4 L3V7
#
# Requires: Arduino IDE 1.8.x (for arduino-builder), ATTinyCore 1.5.2, python3
# Default paths can be overridden with environment variables, e.g.:
#   ARDUINO_IDE=/opt/arduino-1.8.19 ARDUINO_DATA=~/.arduino15 ./build.sh
set -euo pipefail
cd "$(dirname "$0")"                     # -> Firmware/

case "$(uname -s)" in
  Darwin)
    ARDUINO_IDE=${ARDUINO_IDE:-/Applications/Arduino-1.8.19.app/Contents/Java}
    ARDUINO_DATA=${ARDUINO_DATA:-$HOME/Library/Arduino15} ;;
  Linux)
    ARDUINO_IDE=${ARDUINO_IDE:-$HOME/arduino-1.8.19}
    ARDUINO_DATA=${ARDUINO_DATA:-$HOME/.arduino15} ;;
  *)
    echo "ERROR: unsupported OS: $(uname -s)" >&2; exit 1 ;;
esac
AB=$ARDUINO_IDE
GCC=$ARDUINO_DATA/packages/arduino/tools/avr-gcc/7.3.0-atmel3.6.1-arduino7
CORE=$ARDUINO_DATA/packages/ATTinyCore/hardware/avr/1.5.2

for p in "$AB/arduino-builder" "$GCC/bin/avr-gcc" "$CORE/boards.txt"; do
  if [[ ! -e "$p" ]]; then
    echo "ERROR: not found: $p" >&2
    echo "Install Arduino IDE 1.8.x and ATTinyCore 1.5.2, or set ARDUINO_IDE / ARDUINO_DATA" >&2
    exit 1
  fi
done
command -v python3 >/dev/null || { echo "ERROR: python3 not found" >&2; exit 1; }

FQBN="ATTinyCore:avr:attinyx41:chip=841,LTO=enable,clock=8internal,eesave=aenable,bod=2v7,bodact=enabled,bodpd=enabled,pinmapping=old,wiremode=slave,millis=disabled,neopixelport=porta"
OUT="$PWD/build"

# Read FIRMWARE_REVISION from a sketch (must be exactly one numeric #define, 0-255)
read_rev() {  # $1 = .ino file
  local rev
  rev=$(awk '{ sub(/\r$/, "") } $1 == "#define" && $2 == "FIRMWARE_REVISION" { print $3 }' "$1")
  if ! [[ "$rev" =~ ^[0-9]+$ ]] || (( 10#$rev > 255 )); then
    echo "ERROR: cannot read a single numeric FIRMWARE_REVISION from $1 (got: '$rev')" >&2
    return 1
  fi
  echo $((10#$rev))
}

# Build one firmware image; the output path is left in BUILT_HEX
build() {  # $1 = sketch folder, $2 = extra compiler flags, $3 = board name
  local sketch="$PWD/$1/$1.ino"
  local rev
  rev=$(read_rev "$sketch")
  echo "=== $3 (Rev $rev) ==="
  rm -rf "$OUT/$3"
  mkdir -p "$OUT/$3"
  "$AB/arduino-builder" -compile -logger=human \
    -hardware "$AB/hardware" -hardware "$ARDUINO_DATA/packages" \
    -tools "$AB/tools-builder" -tools "$AB/hardware/tools/avr" -tools "$ARDUINO_DATA/packages" \
    -built-in-libraries "$AB/libraries" \
    -fqbn="$FQBN" -ide-version=10819 -build-path "$OUT/$3" \
    -prefs=runtime.tools.avr-gcc.path="$GCC" \
    -prefs="compiler.cpp.extra_flags=$2" \
    "$sketch"
  BUILT_HEX="$OUT/${3}_Rev$rev.hex"
  cp "$OUT/$3/$1.ino.hex" "$BUILT_HEX"
}

rm -f "$OUT"/*.hex
build WittyPi4      "-DWP4_PRODUCT=1" WittyPi4;       WP4_HEX=$BUILT_HEX
build WittyPi4      "-DWP4_PRODUCT=2" WittyPi4_Mini;  MINI_HEX=$BUILT_HEX
build WittyPi4_L3V7 ""                WittyPi4_L3V7

# Witty Pi 4 and Mini share one source: only the firmware ID may differ
python3 - "$WP4_HEX" "$MINI_HEX" <<'EOF'
import sys
def load(p):
    b = {}
    for l in open(p):
        if l[7:9] == '00':
            a = int(l[3:7], 16)
            for i, x in enumerate(bytes.fromhex(l[9:9 + 2 * int(l[1:3], 16)])):
                b[a + i] = x
    return b
a, m = load(sys.argv[1]), load(sys.argv[2])
d = [k for k in set(a) | set(m) if a.get(k) != m.get(k)]
assert a.keys() == m.keys() and len(d) == 1, f"WP4 vs Mini: unexpected diff of {len(d)} bytes"
print("OK: WP4 and Mini differ only in firmware ID")
EOF

# Checksums for the release notes
(cd "$OUT" && shasum -a 256 *.hex)
