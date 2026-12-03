#!/bin/sh
#
# This library is free software; you can redistribute it and/or
# modify it under the terms of the GNU Lesser General Public
# License as published by the Free Software Foundation; either
# version 2.1 of the License, or (at your option) any later version.
#
# This library is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU
# Lesser General Public License for more details.
#
# You should have received a copy of the GNU Lesser General Public
# License along with this library; if not, write to the Free Software
# Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA 02110-1301 USA

# Exercises rsssend's argument handling: usage or
# parse errors exit 2 with the diagnostic on stderr and nothing on
# stdout, an address the library rejects or a malformed --gpio exits 1
# with nothing on stdout, and valid input still produces the exact
# codeword on stdout with an empty stderr. Takes the path to the
# rsssend binary as $1; run by `make test`.

BIN=$1
if [ -z "$BIN" ]; then
	echo "usage: $0 <path-to-rsssend>" >&2
	exit 2
fi

# The version the library header declares, read the way the Makefile
# reads it.
HDR=$(dirname "$0")/../librsswitch.h
VERSION=$(awk '$2 == "LIBRSSWITCH_VERSION_MAJOR" {a = $3}
	$2 == "LIBRSSWITCH_VERSION_MINOR" {b = $3}
	$2 == "LIBRSSWITCH_VERSION_PATCH" {c = $3}
	END {print a "." b "." c}' "$HDR")

ERRFILE=$(mktemp)
trap 'rm -f "$ERRFILE"' EXIT

total=0
passed=0

# check DESC EXPECTED_STATUS EXPECTED_STDOUT STDERR_MODE STDERR_TEXT ARGS...
#   STDERR_MODE: empty | contains | not-contains | any
check()
{
	desc=$1
	exp_status=$2
	exp_stdout=$3
	mode=$4
	text=$5
	shift 5

	out=$("$BIN" "$@" 2>"$ERRFILE")
	status=$?
	err=$(cat "$ERRFILE")

	ok=1
	[ "$status" -eq "$exp_status" ] || ok=0
	[ "$out" = "$exp_stdout" ] || ok=0

	case $mode in
	empty)
		[ -z "$err" ] || ok=0
		;;
	contains)
		printf '%s\n' "$err" | grep -qF -- "$text" || ok=0
		;;
	not-contains)
		if printf '%s\n' "$err" | grep -qF -- "$text"; then
			ok=0
		fi
		;;
	any)
		:
		;;
	esac

	total=$((total + 1))
	if [ "$ok" -eq 1 ]; then
		passed=$((passed + 1))
	else
		echo "FAIL $desc (status=$status want=$exp_status" \
		     "stdout='$out' want='$exp_stdout' stderr='$err')" >&2
	fi
}

# A well formed config is 63 characters of chip name, a colon and the
# line number, here padded with zeros: the library keeps 79 characters.
GPIO79=$(printf '%063d' 0 | tr 0 a):$(printf '%015d' 17)
GPIO80=$(printf '%063d' 0 | tr 0 a):$(printf '%016d' 17)

# --- usage to stderr, distinct exit codes ---------------------------
check "no arguments" 2 "" contains "Usage:"
check "valid pollin on" 0 "0FFF0000F00F" empty ""  1 17 23 1
check "library-rejected group" 1 "" contains "rsssend:"  1 32 0 1

# --- --version prints the loaded library's version -------------------
check "version" 0 "$VERSION" empty ""  --version
check "version with extra argument" 2 "" contains "Usage:"  --version extra
check "misspelt version" 2 "" contains "Usage:"  --versions

# --- strtoul validation, one bad argument at a time -----------------
check "invalid dev" 2 "" contains "invalid DEV 'abc'"  abc 0 0 1
check "invalid group" 2 "" contains "invalid GROUP 'abc'"  1 abc 0 1
check "invalid socket" 2 "" contains "invalid SOCKET 'x'"  1 0 x 1
check "invalid data" 2 "" contains "invalid DATA 'y'"  1 0 0 y
check "empty group" 2 "" contains "invalid GROUP ''"  1 "" 0 1
check "leading minus" 2 "" contains "invalid GROUP '-1'"  1 -1 0 1
check "leading plus" 2 "" contains "invalid GROUP '+1'"  1 +1 0 1
check "leading space" 2 "" contains "invalid GROUP"  1 " 1" 0 1
check "trailing space" 2 "" contains "invalid GROUP"  1 "1 " 0 1
check "trailing garbage" 2 "" contains "invalid GROUP '17x'"  1 17x 0 1
check "hex" 2 "" contains "invalid GROUP '0x11'"  1 0x11 0 1
check "overflow uint32" 2 "" contains "invalid GROUP"  1 4294967296 0 1
check "overflow huge" 2 "" contains "invalid GROUP"  1 99999999999999999999 0 1
check "dev out of range" 2 "" contains "invalid DEV '3'"  3 0 0 1
check "data out of range" 2 "" contains "invalid DATA '2'"  1 0 0 2

# --- the exact codewords for valid input ---------------------------
check "rev off group2 socket1" 0 "FF1FF1F00010" empty ""  0 2 1 1
check "pollin max group/socket" 0 "0000000000F0" empty ""  1 31 31 0
check "rev on group3 socket2" 0 "FFF1FF100001" empty ""  0 3 2 0
check "leading zeros" 0 "0FFF0000F00F" empty ""  1 017 023 1
check "rev group out of range" 1 "" contains "rsssend:"  0 4 0 1
check "pollin group uint32-max" 1 "" contains "rsssend:"  1 4294967295 0 1

# --- Brennenstuhl RCR 1000 N: the Pollin codewords, ranges as type 1 ---
check "usage names the Brennenstuhl type" 2 "" contains "2 = Brennenstuhl RCR 1000 N"
check "valid brennenstuhl on" 0 "000000FFFF0F" empty ""  2 31 1 1
check "valid brennenstuhl off" 0 "000000FFFFF0" empty ""  2 31 1 0
check "brennenstuhl library-rejected group" 1 "" contains "rsssend:"  2 32 0 1
check "brennenstuhl library-rejected socket" 1 "" contains "rsssend:"  2 0 32 1
check "brennenstuhl data out of range" 2 "" contains "invalid DATA '2'"  2 0 0 2

# --- left-to-right order, --gpio only at positions 5/6 --------------
check "first bad arg names DEV" 2 "" contains "invalid DEV"  abc def 0 1
check "first bad arg not GROUP" 2 "" not-contains "GROUP"  abc def 0 1
check "gpio option accepted" 0 "0FFF0000F00F" empty ""  1 17 23 1 --gpio gpiochip0:17
check "gpio bare number refused" 1 "" contains "rsssend: malformed --gpio '49'"  1 17 23 1 --gpio 49
check "gpio without line refused" 1 "" contains "rsssend: malformed --gpio 'gpiochip0'"  1 17 23 1 --gpio gpiochip0
check "gpio empty refused" 1 "" contains "rsssend: malformed --gpio ''"  1 17 23 1 --gpio ""
check "gpio path refused" 1 "" contains "rsssend: malformed --gpio '/dev/gpiochip0:17'"  1 17 23 1 --gpio /dev/gpiochip0:17
check "gpio dot dot chip refused" 1 "" contains "rsssend: malformed --gpio '..:3'"  1 17 23 1 --gpio ..:3
check "gpio 79 characters accepted" 0 "0FFF0000F00F" empty ""  1 17 23 1 --gpio "$GPIO79"
check "gpio 80 characters refused" 1 "" contains "rsssend: malformed --gpio '$GPIO80'"  1 17 23 1 --gpio "$GPIO80"
check "usage error before gpio check" 2 "" contains "invalid DEV 'abc'"  abc 17 23 1 --gpio 49
check "gpio missing value" 2 "" any ""  1 17 23 1 --gpio
check "trailing extra arg" 2 "" any ""  1 17 23 1 extra
check "gpio plus extra arg" 2 "" any ""  1 17 23 1 --gpio x extra
check "unknown option" 2 "" any ""  1 17 23 1 --verbose x

# --- edge cases: no arguments / empty-string sole argument ----------
check "empty string sole argument" 2 "" any ""  ""

echo "$passed/$total checks passed" >&2

[ "$passed" -eq "$total" ] || exit 1
exit 0
